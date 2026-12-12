import Foundation

/// Decides, without a model, whether a request is about the output of the
/// last command ("which of these is biggest?", "why did it fail") or asks for
/// a new command ("find files over 100mb").
///
/// A request refers to the output when it starts with `?`, names it ("the
/// output", "this error", "above"), asks what happened ("why did", "what
/// went wrong", "what does EACCES mean"), or points at it with a pronoun
/// (it, this, that, these, those, them). A pronoun before a word for the
/// context, as in "this folder" or "this week", does not count, nor does a
/// relative "that" ("files that are big").
///
/// `strong` routes go to the output whatever is available. `weak` ones, an
/// action on a pronoun such as "kill it", use the output only when there is
/// one; otherwise windfall makes a command as before.
enum OutputRouter {
    enum Strength: Sendable, Equatable { case strong, weak }

    enum Route: Sendable, Equatable {
        /// Make a command, as windfall always did.
        case command
        /// Answer from the last output. `question` is nil for "explain what happened".
        case output(question: String?, strength: Strength)
    }

    static func route(_ request: String) -> Route {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("?") {
            let rest = text.drop(while: { $0 == "?" }).trimmingCharacters(in: .whitespaces)
            return .output(question: rest.isEmpty ? nil : rest, strength: .strong)
        }
        let words = Self.words(text)
        guard !words.isEmpty else { return .command }
        if isExplainOnly(words) { return .output(question: nil, strength: .strong) }
        let asks = asksAboutWhatHappened(words)
        let points = pointsAtOutput(words)
        guard asks || points else { return .command }
        let question = asks || questionWords.contains(words[0]) || explainVerbs.contains(words[0]) || text.hasSuffix("?")
        return .output(question: text, strength: question ? .strong : .weak)
    }

    /// "explain", "explain this", "what is this", "huh": nothing but a request to explain.
    static func isExplainOnly(_ words: [String]) -> Bool {
        let joined = words.joined(separator: " ")
        return explainOnly.contains(joined)
    }

    /// Lowercased words, with "what's" read as "what is" and "didn't" as "did not".
    static func words(_ text: String) -> [String] {
        var out: [String] = []
        let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
        for raw in lowered.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "-" || $0 == ";") }) {
            let word = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: "'-"))
            guard !word.isEmpty else { continue }
            if let expansion = contractions[word] { out.append(contentsOf: expansion) } else { out.append(word) }
        }
        return out
    }

    /// Past-tense questions and the phrases that only make sense about output.
    static func asksAboutWhatHappened(_ words: [String]) -> Bool {
        let text = " " + words.joined(separator: " ") + " "
        if outputPhrases.contains(where: { text.contains(" \($0) ") }) { return true }
        // "explain the error above", but not "files above 100mb".
        if words.last == "above" { return true }
        // "what does EACCES mean", "what do these flags mean"
        if let last = words.last, last == "mean" || last == "means", let first = words.first, first == "what" { return true }
        // "why did ...", "why didn't ...": past tense points at what just ran.
        if words.count >= 2, words[0] == "why", words[1] == "did" || words[1] == "was" { return true }
        return false
    }

    /// True when a pronoun in the request points at the output.
    ///
    /// A pronoun points there only when nothing before it could be what it
    /// stands for: in "find the log files and sort them", "them" is the log
    /// files, so the request asks for a command.
    static func pointsAtOutput(_ words: [String]) -> Bool {
        for (index, word) in words.enumerated() {
            let next = index + 1 < words.count ? words[index + 1] : nil
            let previous = index > 0 ? words[index - 1] : nil
            let pronoun: Bool
            switch word {
            case "it", "them", "they":
                pronoun = !(word == "it" && next.map(itIdioms.contains) == true)
            case "these", "those":
                pronoun = true
            case "this", "that":
                if let next, contextNouns.contains(next) {
                    pronoun = false
                } else if word == "that", let previous, !pronounBefore.contains(previous), next != nil {
                    pronoun = false
                } else {
                    pronoun = true
                }
            case "one", "ones":
                pronoun = previous.map(oneBefore.contains) == true
            default:
                pronoun = false
            }
            guard pronoun else { continue }
            // A word that could be the referent comes first: so does it for every later pronoun.
            return !hasReferent(words[..<index])
        }
        return false
    }

    /// True when `words` hold something a later pronoun could stand for: a
    /// word that is not a verb, a question or function word, or a pronoun.
    static func hasReferent(_ words: ArraySlice<String>) -> Bool {
        words.contains { word in
            !(notReferents.contains(word) || questionWords.contains(word) || explainVerbs.contains(word)
              || pronounBefore.contains(word) || oneBefore.contains(word) || pronouns.contains(word))
        }
    }

    // MARK: - Word lists

    static let questionWords: Set<String> = [
        "what", "why", "which", "how", "where", "who", "when", "whats", "is", "are", "was", "were",
        "did", "does", "do", "can", "could", "should", "would", "will", "has", "have", "any",
    ]

    static let explainVerbs: Set<String> = [
        "explain", "summarize", "summarise", "describe", "interpret", "translate", "decode", "tldr", "tl;dr", "eli5",
    ]

    static let explainOnly: Set<String> = [
        "explain", "explain this", "explain that", "explain it", "explain the output", "explain the error",
        "what is this", "what is that", "what happened", "what was that", "huh", "tldr", "tl;dr", "summarize",
        "summarise", "summarize this", "summarise this", "summarize that", "summarise that", "what went wrong",
        "why", "why did it fail", "what now",
    ]

    /// Phrases that name the output or ask what happened.
    static let outputPhrases: [String] = [
        "the output", "this output", "that output", "the error", "this error", "that error", "the errors",
        "these errors", "those errors", "the message", "this message", "that message", "the warning",
        "this warning", "these warnings", "the warnings", "the result", "the results", "these results",
        "the last output", "the previous output", "the above", "what happened", "what went wrong",
        "the stack trace", "this stack trace", "the traceback", "this traceback",
    ]

    /// Nouns that make "this" or "that" point at the context, not the output.
    static let contextNouns: Set<String> = [
        "folder", "directory", "dir", "repo", "repository", "project", "branch", "machine", "mac", "computer",
        "disk", "drive", "volume", "week", "month", "year", "day", "morning", "afternoon", "evening", "time",
        "session", "terminal", "window", "shell", "user", "account", "network", "wifi", "file", "path",
        "commit", "tab", "box", "host", "server", "laptop", "device", "system", "partition", "app",
    ]

    /// Words after which "that" is a pronoun, not the start of a relative clause.
    static let pronounBefore: Set<String> = [
        "is", "was", "does", "did", "do", "undo", "explain", "fix", "mean", "about", "of", "with", "without",
        "from", "like", "than", "to", "in", "on", "for", "by", "see", "show", "open", "copy", "kill", "stop",
        "delete", "remove", "rerun", "repeat", "run", "try", "why", "what", "how", "revert", "after", "before",
        "all", "redo", "save", "share", "sort", "filter", "count", "summarize", "summarise", "describe", "read",
        "translate", "and", "but", "or", "not", "change", "edit", "make", "get", "keep", "skip", "use", "do",
    ]

    /// Words before "one" that point at an item of the output: "the first one", "which one".
    static let oneBefore: Set<String> = [
        "first", "second", "third", "last", "biggest", "largest", "smallest", "newest", "oldest", "latest",
        "top", "which", "that", "this", "other", "slowest", "fastest", "failing", "failed", "red", "next",
    ]

    static let pronouns: Set<String> = ["it", "them", "they", "these", "those", "this", "that", "one", "ones"]

    /// Verbs and function words, which cannot be what a pronoun after them
    /// stands for: "kill it", "now sort them by size", "can you open the first one".
    /// A word missing here counts as a referent, and the request makes a command.
    static let notReferents: Set<String> = [
        // function words
        "a", "an", "the", "and", "or", "but", "then", "also", "so", "to", "into", "in", "on", "onto", "at",
        "by", "for", "from", "of", "off", "out", "up", "down", "over", "with", "without", "as", "all", "both",
        "each", "every", "some", "more", "most", "many", "much", "few", "just", "now", "again", "please", "me",
        "my", "i", "you", "your", "we", "us", "our", "can", "could", "would", "should", "will", "shall", "may",
        "might", "must", "be", "been", "being", "had", "not", "no", "ok", "okay", "go", "ahead", "let", "lets",
        "here", "there", "same", "quickly", "right", "away", "back",
        // verbs that act on something
        "kill", "stop", "restart", "start", "open", "close", "show", "list", "print", "sort", "filter", "count",
        "delete", "remove", "rm", "move", "rename", "copy", "cp", "mv", "rerun", "run", "retry", "fix", "undo",
        "redo", "revert", "reset", "make", "save", "share", "send", "edit", "view", "read", "check", "test",
        "find", "search", "grep", "keep", "skip", "use", "get", "change", "install", "uninstall", "update",
        "upgrade", "push", "pull", "commit", "stage", "add", "zip", "unzip", "compress", "extract", "cd", "chmod",
        "chown", "clean", "clear", "empty", "pipe", "paste", "highlight", "explain", "summarize", "summarise",
        "describe", "tell", "give", "put", "take", "try", "do", "see", "look", "group", "dedupe", "trim", "cut",
    ]

    /// Words after "it" that make it a dummy subject: "is it possible to ...".
    static let itIdioms: Set<String> = ["possible", "ok", "okay", "safe", "worth", "better", "true"]

    static let contractions: [String: [String]] = [
        "what's": ["what", "is"], "whats": ["what", "is"], "that's": ["that", "is"], "it's": ["it", "is"],
        "didn't": ["did", "not"], "doesn't": ["does", "not"], "isn't": ["is", "not"], "wasn't": ["was", "not"],
        "don't": ["do", "not"], "won't": ["will", "not"], "can't": ["can", "not"], "where's": ["where", "is"],
        "why's": ["why", "is"], "how's": ["how", "is"], "there's": ["there", "is"],
    ]
}
