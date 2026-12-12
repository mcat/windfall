import Foundation

/// A case's second fixture variant, from its `variantB` field.
///
/// The field takes three shapes, so a short note or a plain file list works:
/// - a string: a description only; variant b is the fixture type's default variant b;
/// - a list of paths: files added to the default variant b, each holding its own path
///   as text (a path ending in "/" is an empty folder);
/// - an object with the keys below, all optional.
///
/// Decoding never fails on an odd shape or an unknown key: those land in
/// ``problems``, and the exec grader reports the case as an error and keeps
/// the regex verdict, so a typo cannot stop a whole eval run.
public struct VariantSpec: Sendable, Hashable, Codable {
    public enum Form: String, Sendable, Hashable {
        case text, list, object
    }

    public var form: Form = .object
    public var description: String?
    /// "default" (the fixture type's default variant b, the default) or "a"
    /// (variant a's files and history, changed only by the keys here).
    public var base: String?
    /// Files to add or overwrite: relative path to contents.
    public var files: [String: String]?
    /// Paths from the list form.
    public var paths: [String]?
    /// Empty folders to make.
    public var dirs: [String]?
    /// Files or folders to leave out.
    public var remove: [String]?
    /// Files to make, or grow, to this many bytes (zero-filled). The JSON takes
    /// numbers or text with a k, m or g suffix (binary units).
    public var sizes: [String: Int]?
    /// Modification times, as in the case's own `mtimes`.
    public var mtimes: [String: String]?
    /// Permission bits in octal, such as "755".
    public var modes: [String: String]?
    /// Symbolic links: relative path to target text.
    public var links: [String: String]?
    /// Branches to create at HEAD (repo fixture only).
    public var branches: [String]?
    /// Commit the files of this spec before the uncommitted edit (repo fixture only).
    public var commit: Bool?
    /// Shell commands run after the case's `setup`, on variant b only.
    public var setup: String?
    /// For a VM case: a zsh script run in the VM after the case's `vmSetup`, on variant b only.
    public var vmSetup: String?
    /// Piped input on variant b, in place of the case's `stdin`, so a command
    /// that prints a fixed answer for variant a's input fails on b. Only the
    /// exec grader reads it; the model sees the case's `stdin`.
    public var stdin: String?
    /// What decoding could not take. Not encoded.
    public var problems: [String] = []

    /// The largest size a spec may ask for.
    static let maxSize = 64 << 20
    /// The largest file contents a spec may hold.
    static let maxFileBytes = 64 << 10

    public init(form: Form = .object, description: String? = nil, base: String? = nil, files: [String: String]? = nil,
                paths: [String]? = nil, dirs: [String]? = nil, remove: [String]? = nil, sizes: [String: Int]? = nil,
                mtimes: [String: String]? = nil, modes: [String: String]? = nil, links: [String: String]? = nil,
                branches: [String]? = nil, commit: Bool? = nil, setup: String? = nil) {
        self.form = form
        self.description = description
        self.base = base
        self.files = files
        self.paths = paths
        self.dirs = dirs
        self.remove = remove
        self.sizes = sizes
        self.mtimes = mtimes
        self.modes = modes
        self.links = links
        self.branches = branches
        self.commit = commit
        self.setup = setup
    }

    struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// A JSON scalar of any type, for the lenient maps.
    enum Scalar: Decodable {
        case text(String), number(Double), flag(Bool)

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .text(text)
            } else if let flag = try? container.decode(Bool.self) {
                self = .flag(flag)
            } else {
                self = .number(try container.decode(Double.self))
            }
        }
    }

    public init(from decoder: any Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let text = try? single.decode(String.self) {
                self.init(form: .text, description: text)
                return
            }
            if let list = try? single.decode([String].self) {
                self.init(form: .list, paths: list)
                return
            }
        }
        self.init()
        guard let container = try? decoder.container(keyedBy: AnyKey.self) else {
            problems.append("variantB must be a string, a list of paths or an object")
            return
        }
        func strings(_ key: AnyKey) -> [String]? {
            if let value = try? container.decode([String].self, forKey: key) { return value }
            problems.append("variantB.\(key.stringValue) must be a list of strings")
            return nil
        }
        func map(_ key: AnyKey) -> [String: String]? {
            if let value = try? container.decode([String: String].self, forKey: key) { return value }
            problems.append("variantB.\(key.stringValue) must be an object of strings")
            return nil
        }
        func scalars(_ key: AnyKey) -> [String: Scalar]? {
            if let value = try? container.decode([String: Scalar].self, forKey: key) { return value }
            problems.append("variantB.\(key.stringValue) must be an object of strings or numbers")
            return nil
        }
        for key in container.allKeys.sorted(by: { $0.stringValue < $1.stringValue }) {
            switch key.stringValue {
            case "description", "note", "notes":
                if let text = try? container.decode(String.self, forKey: key) {
                    description = description.map { $0 + " " + text } ?? text
                } else {
                    problems.append("variantB.\(key.stringValue) must be a string")
                }
            case "base":
                base = try? container.decode(String.self, forKey: key)
                if base == nil { problems.append("variantB.base must be \"default\" or \"a\"") }
            case "files": files = map(key)
            case "dirs": dirs = strings(key)
            case "remove": remove = strings(key)
            case "branches": branches = strings(key)
            case "links": links = map(key)
            case "setup":
                setup = try? container.decode(String.self, forKey: key)
                if setup == nil { problems.append("variantB.setup must be a string of shell commands") }
            case "vmSetup":
                vmSetup = try? container.decode(String.self, forKey: key)
                if vmSetup == nil { problems.append("variantB.vmSetup must be a string of shell commands") }
            case "stdin":
                stdin = try? container.decode(String.self, forKey: key)
                if stdin == nil { problems.append("variantB.stdin must be a string") }
            case "commit":
                commit = try? container.decode(Bool.self, forKey: key)
                if commit == nil { problems.append("variantB.commit must be true or false") }
            case "sizes":
                sizes = scalars(key).map { values in
                    values.compactMapValues { value in
                        let bytes = Self.bytes(value)
                        if bytes == nil { problems.append("variantB.sizes: cannot read a size from \(value)") }
                        return bytes
                    }
                }
            case "mtimes":
                mtimes = scalars(key).map { values in
                    values.compactMapValues { value in
                        switch value {
                        case .text(let text): return text
                        case .number(let seconds): return String(format: "%+.0fs", seconds)
                        case .flag: problems.append("variantB.mtimes takes times, not true or false"); return nil
                        }
                    }
                }
            case "modes":
                modes = scalars(key).map { values in
                    values.compactMapValues { value in
                        switch value {
                        case .text(let text): return text
                        case .number(let number) where number == number.rounded() && number >= 0: return String(Int(number))
                        default: problems.append("variantB.modes takes octal text such as \"755\""); return nil
                        }
                    }
                }
            default:
                problems.append("variantB has an unknown key \(key.stringValue)")
            }
        }
    }

    /// Bytes from a number or from text such as "11m", "512k" or "2048".
    static func bytes(_ value: Scalar) -> Int? {
        switch value {
        case .number(let number):
            guard number >= 0, number == number.rounded(), number <= Double(Int.max) else { return nil }
            return Int(number)
        case .text(let text):
            let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
            let units: [(String, Int)] = [("gb", 1 << 30), ("g", 1 << 30), ("mb", 1 << 20), ("m", 1 << 20),
                                          ("kb", 1 << 10), ("k", 1 << 10), ("b", 1), ("", 1)]
            for (suffix, factor) in units where trimmed.hasSuffix(suffix) {
                guard let number = Double(trimmed.dropLast(suffix.count)), number >= 0 else { continue }
                return Int(number * Double(factor))
            }
            return nil
        case .flag:
            return nil
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch form {
        case .text:
            var container = encoder.singleValueContainer()
            try container.encode(description ?? "")
        case .list:
            var container = encoder.singleValueContainer()
            try container.encode(paths ?? [])
        case .object:
            var container = encoder.container(keyedBy: AnyKey.self)
            func put<T: Encodable>(_ value: T?, _ name: String) throws {
                if let value { try container.encode(value, forKey: AnyKey(stringValue: name)) }
            }
            try put(description, "description")
            try put(base, "base")
            try put(files, "files")
            try put(dirs, "dirs")
            try put(remove, "remove")
            try put(sizes, "sizes")
            try put(mtimes, "mtimes")
            try put(modes, "modes")
            try put(links, "links")
            try put(branches, "branches")
            try put(commit, "commit")
            try put(setup, "setup")
            try put(vmSetup, "vmSetup")
            try put(stdin, "stdin")
        }
    }

    /// The files this spec adds, list form included.
    var addedFiles: [String: String] {
        var result = files ?? [:]
        for path in paths ?? [] where !path.hasSuffix("/") {
            result[path] = result[path] ?? path + "\n"
        }
        return result
    }

    /// The empty folders this spec adds, list form included.
    var addedFolders: [String] {
        (dirs ?? []) + (paths ?? []).filter { $0.hasSuffix("/") }.map { String($0.dropLast()) }
    }

    /// Everything wrong with this spec for a fixture of `kind`, decoding problems first.
    func validationProblems(kind: String) -> [String] {
        var found = problems
        if let base, base != "default", base != "a" { found.append("variantB.base must be \"default\" or \"a\", not \(base)") }
        let named = Array(addedFiles.keys) + addedFolders + (remove ?? []) + Array((sizes ?? [:]).keys)
            + Array((mtimes ?? [:]).keys.filter { $0 != "." }) + Array((modes ?? [:]).keys) + Array((links ?? [:]).keys)
        for path in Set(named).sorted() {
            if let problem = GradingPaths.problem(path) { found.append("variantB: \(problem)") }
        }
        for (path, contents) in addedFiles where contents.utf8.count > Self.maxFileBytes {
            found.append("variantB: \(path) is over \(Self.maxFileBytes) bytes")
        }
        for (path, size) in sizes ?? [:] where size > Self.maxSize {
            found.append("variantB: the size of \(path) is over \(Self.maxSize) bytes")
        }
        for (path, spec) in mtimes ?? [:] where FixtureClock.parse(spec) == nil {
            found.append("variantB: cannot read the time \(spec) of \(path)")
        }
        for (path, mode) in modes ?? [:] where Int(mode, radix: 8).map({ (0...0o777).contains($0) }) != true {
            found.append("variantB: mode \(mode) of \(path) is not octal from 0 to 777")
        }
        for (path, target) in links ?? [:] where target.isEmpty || target.contains("\0") {
            found.append("variantB: link \(path) needs a target")
        }
        if kind != "repo", branches != nil || commit != nil {
            found.append("variantB: branches and commit work only on the repo fixture")
        }
        for branch in branches ?? [] where !GradingPaths.isBranchName(branch) {
            found.append("variantB: \(branch) is not a plain branch name")
        }
        return found
    }
}
