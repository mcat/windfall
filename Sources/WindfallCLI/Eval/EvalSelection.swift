import Foundation

/// Picks the eval file and the cases to run.
enum EvalSelection {
    static let devFile = "Evals/dev.jsonl"
    static let testFile = "Evals/test.jsonl"
    static let legacyFile = "Evals/requests.jsonl"

    /// `--file` when given. Otherwise `Evals/test.jsonl` for `--split test`
    /// when it exists, then `Evals/dev.jsonl`, then the older `Evals/requests.jsonl`.
    static func resolveFile(_ options: EvalOptions, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> String {
        if let file = options.file { return file }
        if options.split == "test", fileExists(testFile) { return testFile }
        if fileExists(devFile) { return devFile }
        return legacyFile
    }

    /// Every `--file`, or the one default file when none is given.
    static func resolveFiles(_ options: EvalOptions, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        options.files.isEmpty ? [resolveFile(options, fileExists: fileExists)] : options.files
    }

    /// The cases of every file, in file order, and the display name of each
    /// case's file. Throws when a file cannot be read or two cases share an id.
    static func load(_ urls: [URL], home: String = NSHomeDirectory()) throws -> (cases: [EvalCase], files: [String: String]) {
        var cases: [EvalCase] = []
        var fileOf: [String: String] = [:]
        for url in urls {
            let loaded: [EvalCase]
            do {
                loaded = try EvalCase.load(url)
            } catch {
                throw ArgumentError("cannot read \(url.path): \(error.localizedDescription)")
            }
            let name = displayName(url, among: urls, home: home)
            for testCase in loaded {
                if let other = fileOf[testCase.id] {
                    throw ArgumentError("case id \(testCase.id) is in \(other) and in \(name); ids must be unique across files")
                }
                fileOf[testCase.id] = name
            }
            cases += loaded
        }
        return (cases, fileOf)
    }

    /// The file name, or the path with ~ when two files share a name.
    static func displayName(_ url: URL, among urls: [URL], home: String = NSHomeDirectory()) -> String {
        let name = url.lastPathComponent
        let shared = urls.filter { $0.lastPathComponent == name }.count > 1
        return shared ? EvalFingerprint.abbreviatingHome(url.path, home: home) : name
    }

    /// Applies --split, --slice, --category and --limit, in that order.
    /// Throws when a filter leaves nothing to run.
    static func filter(_ cases: [EvalCase], _ options: EvalOptions) throws -> [EvalCase] {
        var out = cases
        if let split = options.split {
            out = out.filter { ($0.split ?? "dev") == split }
            guard !out.isEmpty else { throw ArgumentError("no cases in split \(split)") }
        }
        if let slice = options.slice {
            out = out.filter { $0.slices?.contains(slice) ?? false }
            guard !out.isEmpty else { throw ArgumentError("no cases in slice \(slice)") }
        }
        if let category = options.category {
            out = out.filter { $0.category == category }
            guard !out.isEmpty else { throw ArgumentError("no cases in category \(category)") }
        }
        if let limit = options.limit { out = Array(out.prefix(limit)) }
        return out
    }

    /// The folder run files go to: `runs` next to the eval file.
    static func runsDirectory(for evalFile: URL) -> URL {
        evalFile.deletingLastPathComponent().appending(path: "runs", directoryHint: .isDirectory)
    }

    /// The cache folder for `--cache`: the given one, or `.cache` next to the eval file.
    static func cacheDirectory(_ option: String, evalFile: URL) -> URL {
        option.isEmpty
            ? evalFile.deletingLastPathComponent().appending(path: ".cache", directoryHint: .isDirectory)
            : URL(fileURLWithPath: (option as NSString).expandingTildeInPath, isDirectory: true)
    }
}
