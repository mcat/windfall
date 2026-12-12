import Foundation

/// Whether a request names a file, folder or URL. `dropListingForPaths`
/// (roadmap item 15) leaves the cwd listing out of the prompt when it does,
/// because the model then took names from the listing instead of the request
/// (archives-011 used `scripts/` for "the build folder").
///
/// The request is split on whitespace. Each word is cleaned by removing
/// quotes, brackets and the punctuation `,;:!?` from both ends and dots from
/// the end. A request names a path when a cleaned word is:
///
/// 1. a URL: a scheme followed by `://`, such as `https://` or `ssh://`;
/// 2. a home path: it starts with `~`;
/// 3. a path with a slash, such as `src/app.ts`, `backup/` or `/`, unless it
///    is an English pair such as `and/or` or `tcp/udp`, or digits like `24/7`;
/// 4. a file name with a known extension, such as `server.log`, `MyApp.app`
///    or `archive.tar.gz`: some name before the first dot, no `*` or `?`, and
///    a last part in `knownExtensions`. `*.tmp`, `.log` and `tar.gz` are
///    file types, not names, and `api.example.com` is a host, not a file;
/// 5. a dotfile: a dot then a name whose parts are not all known extensions,
///    such as `.env`, `.gitignore` or `.DS_Store` (but not `.tar.bz2`);
/// 6. an entry of the listing, ignoring case and a trailing `/`, when the
///    entry has two or more characters and is not a common word;
/// 7. a name given to a folder: `the build folder`, `my logs dir`, `all
///    node_modules folders` (a determiner from `determiners`, then a word
///    that is not one of `genericWords`, then `folder`, `folders`,
///    `directory` or `dir`), or `a folder called build` (`folder`,
///    `directory`, `dir` or `file`, then `called` or `named`, then a word).
///
/// Anything else names nothing: "find empty directories", "whats taking up
/// space in this folder", "show folder sizes" and "biggest 10 files in my
/// home dir" keep the listing. `home` is one of the generic words, like
/// `current` and `largest`, so "my home dir" is not a folder's name.
enum PathMention {
    /// True when `request` names a file, folder or URL by the rules above.
    static func namesPath(_ request: String, listing: [String]) -> Bool {
        !mentions(in: request, listing: listing).isEmpty
    }

    /// The cleaned words that count as naming a path, in request order.
    static func mentions(in request: String, listing: [String]) -> [String] {
        let words = request.split(whereSeparator: \.isWhitespace).map { clean(String($0)) }
        let entries = Set(listing.compactMap(entryName))
        var found: [String] = []
        for (i, word) in words.enumerated() where !word.isEmpty {
            let lower = word.lowercased()
            if isURL(word) || word.hasPrefix("~") || isSlashPath(lower) || isFileName(lower) || isDotfile(lower) || entries.contains(lower) {
                found.append(word)
            } else if let name = folderName(words, at: i), !found.contains(name) {
                found.append(name)
            }
        }
        return found
    }

    /// Characters removed from both ends of a word before it is checked.
    static let edgePunctuation = CharacterSet(charactersIn: "\"'`()[]{}<>,;:!?")

    static func clean(_ word: String) -> String {
        var out = word.trimmingCharacters(in: edgePunctuation)
        while out.hasSuffix(".") { out.removeLast() }
        return out.trimmingCharacters(in: edgePunctuation)
    }

    static func isURL(_ word: String) -> Bool {
        word.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil
    }

    /// Slash words that are English, not paths.
    static let slashWords: Set<String> = [
        "and/or", "either/or", "w/", "w/o", "n/a", "i/o", "tcp/ip", "tcp/udp", "udp/tcp",
        "on/off", "yes/no", "true/false", "read/write", "input/output", "client/server",
    ]

    static func isSlashPath(_ lower: String) -> Bool {
        guard lower.contains("/"), !slashWords.contains(lower) else { return false }
        return lower.range(of: #"^[0-9]+/[0-9]+$"#, options: .regularExpression) == nil
    }

    /// Extensions that make a word a file name. Lowercase. Single letters that
    /// end abbreviations ("a.m.", "p.m.") are left out; `c` and `h` stay.
    static let knownExtensions: Set<String> = [
        "txt", "log", "csv", "tsv", "json", "jsonl", "ndjson", "yaml", "yml", "toml", "xml", "ini", "cfg", "conf", "plist",
        "md", "markdown", "rst", "html", "htm", "css", "scss", "js", "mjs", "cjs", "ts", "tsx", "jsx", "vue",
        "sh", "zsh", "bash", "fish", "py", "rb", "pl", "php", "go", "rs", "swift", "c", "h", "cc", "cpp", "hpp", "mm",
        "java", "kt", "kts", "gradle", "scala", "lua", "sql", "db", "sqlite", "sqlite3", "ipynb",
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "odt", "epub",
        "png", "jpg", "jpeg", "gif", "heic", "webp", "svg", "tif", "tiff", "bmp", "ico", "icns", "psd",
        "mp3", "mp4", "m4a", "m4v", "mov", "wav", "aac", "flac", "aiff", "mkv", "avi", "webm",
        "zip", "tar", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "dmg", "pkg", "iso", "img", "app", "ipa", "jar", "war",
        "pem", "crt", "cer", "p12", "pub", "lock", "bak", "tmp", "out", "so", "dylib", "wasm", "env",
        "xcodeproj", "xcworkspace", "xcconfig", "entitlements", "storyboard", "xib", "strings", "dat", "bin",
    ]

    /// Product names that look like file names.
    static let productNames: Set<String> = ["node.js", "next.js", "vue.js", "nuxt.js", "three.js", "d3.js", "chart.js", "express.js"]

    static func isFileName(_ lower: String) -> Bool {
        guard !lower.contains("*"), !lower.contains("?"), !productNames.contains(lower),
              let dot = lower.firstIndex(of: "."), dot != lower.startIndex else { return false }
        let stem = lower[..<dot]
        let parts = lower.split(separator: ".").map(String.init)
        guard stem.contains(where: { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }),
              let last = parts.last, knownExtensions.contains(last) else { return false }
        // "tar.gz" and "tar.xz" name a format, not a file.
        return !(stem == "tar" && parts.allSatisfy(knownExtensions.contains))
    }

    /// `.env` and `.gitignore` name files; `.log`, `.jpeg` and `.tar.bz2` are
    /// types. `.env` is both a dotfile and an extension, and names a file here.
    static func isDotfile(_ lower: String) -> Bool {
        guard lower.hasPrefix("."), lower.count > 1, !lower.contains("*") else { return false }
        let rest = lower.dropFirst()
        guard let first = rest.first, first.isLetter else { return false }
        return rest == "env" || !rest.split(separator: ".").map(String.init).allSatisfy(knownExtensions.contains)
    }

    /// Listing entries are matched only when they are not common words, so a
    /// file named "a" or "to" does not make every request name a path.
    static let commonWords: Set<String> = [
        "a", "an", "the", "to", "in", "on", "of", "at", "by", "it", "is", "and", "or", "for", "my", "me", "i", "all",
        "any", "this", "that", "here", "there", "with", "from", "into", "out", "up", "new", "old", "files", "file",
        "folder", "folders", "dir", "directory", "show", "list", "find", "make", "run", "open",
    ]

    /// An entry's name for matching, or nil for markers like "(4 more)" and for common words.
    static func entryName(_ entry: String) -> String? {
        var name = entry.lowercased()
        while name.hasSuffix("/") { name.removeLast() }
        guard name.count >= 2, !name.hasPrefix("("), !commonWords.contains(name) else { return nil }
        return name
    }

    static let folderNouns: Set<String> = ["folder", "folders", "directory", "dir"]

    /// Words that may come before a folder's name in rule 7.
    static let determiners: Set<String> = ["the", "my", "your", "our", "their", "a", "an", "every", "each", "all", "any"]

    /// Words before a folder noun that describe a folder rather than name one.
    static let genericWords: Set<String> = [
        "this", "that", "these", "those", "the", "a", "an", "my", "your", "our", "their", "his", "her", "its",
        "current", "home", "parent", "same", "whole", "entire", "new", "empty", "hidden", "other", "another",
        "each", "every", "any", "some", "all", "which", "what", "whose", "working", "given", "specific", "certain",
        "target", "destination", "source", "temp", "temporary", "top", "sub", "nested", "big", "bigger", "large",
        "larger", "small", "smaller", "old", "older", "newer", "recent", "first", "last", "next", "previous",
        "one", "two", "three", "few", "many", "both", "either", "own", "shared", "single", "specified",
        "user", "git", "repo", "local", "remote", "system", "root", "base", "containing", "enclosing", "in", "of",
        "to", "from", "into", "per", "right", "wrong", "correct", "default", "original", "top-level",
        "biggest", "largest", "smallest", "newest", "oldest", "latest", "earliest", "highest", "lowest", "best",
        "worst", "longest", "shortest", "deepest", "heaviest", "fastest", "slowest", "nearest",
    ]

    /// The folder name rule 7 finds at word `i`, a folder noun or "file", or nil.
    static func folderName(_ words: [String], at i: Int) -> String? {
        let word = words[i].lowercased()
        if folderNouns.contains(word), i > 1, determiners.contains(words[i - 2].lowercased()), isName(words[i - 1].lowercased()) {
            return words[i - 1]
        }
        if folderNouns.contains(word) || word == "file", i + 2 < words.count {
            let verb = words[i + 1].lowercased()
            if (verb == "called" || verb == "named") && !words[i + 2].isEmpty { return words[i + 2] }
        }
        return nil
    }

    /// A word that can be a folder name: letters, digits, `_`, `-` or `.`,
    /// with at least one letter, and not one of `genericWords`.
    static func isName(_ word: String) -> Bool {
        guard !word.isEmpty, !genericWords.contains(word),
              word.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }),
              word.contains(where: \.isLetter) else { return false }
        return true
    }
}
