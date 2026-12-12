import Foundation

/// The values in a recipe's command that the request does not name, for the
/// exact-match shortcut (roadmap item 12).
///
/// Many recipes hold example values: a commit message, an archive name, a
/// host, an app's path. With a model call the model replaces them; the
/// shortcut returns the command as it is, so "change the message of my last
/// commit" would get `git commit --amend -m "Fix login redirect loop"`. The
/// shortcut is therefore used only when this finds no value.
///
/// A value is a word that names a file, folder, URL, host or address, or the
/// text after a message option (`-m`, `--message`). Each of its words must
/// appear in the request, ignoring case and a plural "s". For a plain path only
/// the last part counts, because the folders before it (`/Volumes`,
/// `~/Library`) are fixed; a URL or `user@host` counts whole. Options, command
/// names, numbers, expansions, redirections to `/dev` and other quoted text
/// (an awk program, a grep pattern, an app name) are not values.
///
/// The check errs on the side of finding a value: a recipe it turns away
/// costs one model call, nothing more.
enum RecipeValues {
    /// The words of the command's values that the request lacks, in order. Empty when every value comes from the request.
    static func missing(from request: String, in command: String) -> [String] {
        let known = Set(words(request).map(stem))
        var out: [String] = []
        for value in values(in: command) {
            for word in words(value) where word.count >= 2 && !word.allSatisfy(\.isNumber) && !known.contains(stem(word)) {
                out.append(word)
            }
        }
        return out
    }

    /// The parts of the command that are values, each reduced to the text whose words must be in the request.
    static func values(in command: String) -> [String] {
        var out: [String] = []
        var commandNext = true
        var previous: String?
        for token in lex(command) {
            guard case .word(let raw, let quoted, let redirect) = token else {
                commandNext = true
                previous = nil
                continue
            }
            defer { previous = raw }
            var text = raw
            if redirect, text.allSatisfy(\.isNumber) { continue }
            if !redirect, commandNext {
                // An assignment before the command is a value; the command name is not.
                if !quoted, let eq = text.firstIndex(of: "="), isName(text[..<eq]) {
                    text = String(text[text.index(after: eq)...])
                } else {
                    commandNext = wrappers.contains((text as NSString).lastPathComponent)
                    continue
                }
            }
            let afterMessageOption = previous.map(isMessageOption) ?? false
            if !quoted, text.hasPrefix("-") {
                // An option, or `--name=value`, where only a message or a path is a value.
                guard let eq = text.firstIndex(of: "=") else { continue }
                let name = String(text[..<eq])
                text = String(text[text.index(after: eq)...])
                if isMessageOption(name) {
                    out.append(text)
                    continue
                }
            }
            if afterMessageOption {
                out.append(text)
            } else if let path = pathPart(text, quoted: quoted) {
                out.append(path)
            }
        }
        return out
    }

    /// Commands whose next word is the command they run.
    static let wrappers: Set<String> = ["sudo", "xargs", "env", "exec", "command", "nohup", "time", "nice", "noglob"]

    static func isMessageOption(_ word: String) -> Bool {
        word == "--message" || word.range(of: #"^-[A-Za-z]*m$"#, options: .regularExpression) != nil
    }

    private static func isName(_ text: Substring) -> Bool {
        guard let first = text.first, first.isLetter || first == "_" else { return false }
        return text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// The text to check when `word` names a file, folder, URL, host or
    /// address, or nil when it does not.
    static func pathPart(_ word: String, quoted: Bool) -> String? {
        let text = withoutExpansions(word)
        // Devices such as /dev/null are fixed, and quoted code such as an awk
        // program that starts with a /regex/ is not a path.
        if text.hasPrefix("/dev/") { return nil }
        if quoted, text.contains(where: { "{}();|$=\\".contains($0) }) { return nil }
        if let scheme = text.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) {
            return String(text[scheme.upperBound...])
        }
        if text.contains("@") { return text }
        let isPath = text.hasPrefix("/") || text.hasPrefix("~") || text.hasPrefix("./") || text.hasPrefix("../")
            || (!quoted && text.contains("/") && text.contains(where: \.isLetter))
        // The last part, taken before expansions are dropped, so in `gui/$(id -u)` it is the expansion.
        let last = withoutExpansions(word.split(separator: "/").last.map(String.init) ?? "")
        if isPath { return last }
        return last.range(of: fileName, options: .regularExpression) != nil ? last : nil
    }

    /// A file name: something, a dot, and an extension of one to five letters or digits.
    static let fileName = #"[A-Za-z0-9_*]\.[A-Za-z0-9]{1,5}$"#

    /// `text` without `$(...)`, backtick commands, `${...}` and `$NAME`.
    static func withoutExpansions(_ text: String) -> String {
        guard text.contains("$") || text.contains("`") else { return text }
        var out = ""
        var depth = 0
        var inBacktick = false
        var chars = Array(text)[...]
        while let c = chars.popFirst() {
            if inBacktick { if c == "`" { inBacktick = false }; continue }
            if depth > 0 {
                if c == "(" { depth += 1 } else if c == ")" { depth -= 1 }
                continue
            }
            if c == "`" { inBacktick = true; continue }
            guard c == "$", let next = chars.first else { out.append(c); continue }
            if next == "(" {
                chars.removeFirst()
                depth = 1
            } else if next == "{" {
                while let d = chars.popFirst(), d != "}" {}
            } else if next.isLetter || next == "_" {
                while let d = chars.first, d.isLetter || d.isNumber || d == "_" { chars.removeFirst() }
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// Lowercase runs of letters and digits.
    static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) || !$0.isASCII }).map(String.init)
    }

    /// A plural "s" dropped, so "pdfs" in the request matches "pdf" in the command.
    static func stem(_ word: String) -> String {
        word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word
    }
}

extension RecipeValues {
    enum Token: Equatable {
        /// A word after quote removal. `quoted` is true when the whole word was
        /// one quoted string. `redirect` is true for the target of `<` or `>`.
        case word(String, quoted: Bool, redirect: Bool)
        /// A pipe, list operator, parenthesis or backtick: the next word is a command name.
        case boundary
    }

    /// Splits a command into words and boundaries. A light lexer: it knows
    /// quotes, backslashes, operators and redirections, and keeps `$(...)`
    /// inside its word.
    static func lex(_ command: String) -> [Token] {
        var tokens: [Token] = []
        var word = ""
        var inWord = false
        var quotedParts = 0
        var plainParts = false
        var redirect = false
        func flush() {
            if inWord {
                tokens.append(.word(word, quoted: quotedParts == 1 && !plainParts, redirect: redirect))
                redirect = false
            }
            word = ""
            inWord = false
            quotedParts = 0
            plainParts = false
        }
        var chars = Array(command)[...]
        while let c = chars.popFirst() {
            switch c {
            case "'", "\"":
                while let d = chars.popFirst(), d != c {
                    if c == "\"", d == "\\", let e = chars.popFirst() { word.append(e) } else { word.append(d) }
                }
                inWord = true
                quotedParts += 1
            case "\\":
                if let d = chars.popFirst() { word.append(d) }
                inWord = true
                plainParts = true
            case "$" where chars.first == "(":
                // Keep a command substitution in its word, to be dropped as an expansion.
                word.append(c)
                var depth = 0
                while let d = chars.popFirst() {
                    word.append(d)
                    if d == "(" { depth += 1 } else if d == ")" { depth -= 1; if depth == 0 { break } }
                }
                inWord = true
                plainParts = true
            case "<", ">":
                // In `2>` the digits belong to the operator.
                if inWord, quotedParts == 0, !word.isEmpty, word.allSatisfy(\.isNumber) {
                    word = ""
                    inWord = false
                    plainParts = false
                }
                flush()
                while let d = chars.first, d == "<" || d == ">" || d == "&" { chars.removeFirst() }
                redirect = true
            case " ", "\t", "\n":
                flush()
            case "|", "&", ";", "(", ")", "`":
                flush()
                redirect = false
                if tokens.last != .boundary { tokens.append(.boundary) }
            default:
                word.append(c)
                inWord = true
                plainParts = true
            }
        }
        flush()
        return tokens
    }
}
