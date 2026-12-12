import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// Opt-in tools for measuring the linter outside the unit tests. Each test is
/// skipped unless its environment variable is set, so `swift test` never
/// reads the eval files.
///
/// - `WINDFALL_LINT_DUMP_IN` and `WINDFALL_LINT_DUMP_OUT`: lint every command
///   in a JSON Lines file of strings and write one JSON line of issues per
///   command. `WINDFALL_LINT_DUMP_FEATURES` turns on harness switches, for
///   example `flagTable`. Used to capture golden output before a linter change
///   and to prove the off path still matches it.
@Suite("Lint dump (opt-in)")
struct LintDumpTests {
    static let environment = ProcessInfo.processInfo.environment

    @Test(.enabled(if: environment["WINDFALL_LINT_DUMP_IN"] != nil && environment["WINDFALL_LINT_DUMP_OUT"] != nil))
    func dumpIssues() async throws {
        let input = try #require(Self.environment["WINDFALL_LINT_DUMP_IN"])
        let output = try #require(Self.environment["WINDFALL_LINT_DUMP_OUT"])
        let commands = try LintDumpFile.commands(at: input)
        var linter = CommandLinter(syntaxTimeout: .seconds(15))
        linter.features = try LintDumpFile.features(Self.environment["WINDFALL_LINT_DUMP_FEATURES"] ?? "")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var lines: [String] = []
        for command in commands {
            let issues = await linter.validate(command)
            let row = LintDumpRow(command: command, issues: issues.map(LintDumpIssue.init))
            lines.append(String(decoding: try encoder.encode(row), as: UTF8.self))
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }

    /// `WINDFALL_FLAG_TABLE_DUMP_OUT`: the flag table of every binary in the
    /// system folders that has a page in /usr/share/man, and of every git
    /// subcommand, one line each, to read what the parser makes of this Mac.
    @Test(.enabled(if: environment["WINDFALL_FLAG_TABLE_DUMP_OUT"] != nil))
    func dumpFlagTables() throws {
        let output = try #require(Self.environment["WINDFALL_FLAG_TABLE_DUMP_OUT"])
        let fm = FileManager.default
        var lines: [String] = []
        var binaries: [String] = []
        for folder in ManPageLocator.systemBinaryFolders.sorted() {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] { binaries.append(folder + "/" + name) }
        }
        let clock = ContinuousClock()
        let start = clock.now
        var parsed = 0
        for binary in binaries.sorted() where binary != "/usr/bin/git" {
            guard let page = ManPageLocator.systemPage(for: binary) else { continue }
            parsed += 1
            let name = (binary as NSString).lastPathComponent
            let table = FlagTableStore().table(page: page, utility: name)
            lines.append(LintDumpFile.describe(table, utility: name, page: page))
        }
        let elapsed = clock.now - start
        if let manFolder = ManPageLocator.gitManFolder() {
            let store = FlagTableStore()
            let gitStart = clock.now
            _ = store.gitTable(subcommand: "log", manFolder: manFolder)
            lines.append("# git log table, with the pages it delegates to, parsed in \(clock.now - gitStart)")
            let pages = ((try? fm.contentsOfDirectory(atPath: manFolder)) ?? []).filter { $0.hasPrefix("git-") }.sorted()
            for page in pages {
                let sub = String(page.dropFirst(4).dropLast(2))
                lines.append(LintDumpFile.describe(store.gitTable(subcommand: sub, manFolder: manFolder),
                                                   utility: "git \(sub)", page: manFolder + "/" + page))
            }
            lines.append(LintDumpFile.describe(store.table(page: manFolder + "/git.1", utility: "git", git: true),
                                               utility: "git", page: manFolder + "/git.1"))
        }
        lines.append("# \(parsed) system pages parsed in \(elapsed)")
        try (lines.joined(separator: "\n") + "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }

    /// `WINDFALL_FLAG_EXAMPLES_OUT`: the pages whose parsed table their own
    /// examples contradict, so the store does not use it, with the first such
    /// example. Each line is a parser gap, an undocumented option, or a wrong example.
    @Test(.enabled(if: environment["WINDFALL_FLAG_EXAMPLES_OUT"] != nil))
    func manPageExamplesThatDisableTables() throws {
        let output = try #require(Self.environment["WINDFALL_FLAG_EXAMPLES_OUT"])
        let fm = FileManager.default
        var lines: [String] = []
        var count = 0
        for folder in ManPageLocator.systemBinaryFolders.sorted() {
            for name in ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted() where name != "git" {
                guard let page = ManPageLocator.systemPage(for: folder + "/" + name),
                      let text = ManPageLocator.read(page),
                      let table = MdocFlagParser.parse(text, utility: name, source: page) else { continue }
                let examples = ManPageExamples.mdoc(text, utility: name)
                count += examples.count
                if let bad = examples.first(where: { !ManPageExamples.agree(table, examples: [$0], utility: name) }) {
                    lines.append("\(name)\t\(bad)")
                }
            }
        }
        if let manFolder = ManPageLocator.gitManFolder() {
            for page in ((try? fm.contentsOfDirectory(atPath: manFolder)) ?? []).sorted() where page.hasPrefix("git-") {
                let sub = String(page.dropFirst(4).dropLast(2))
                guard let text = ManPageLocator.read(manFolder + "/" + page),
                      var table = GitManFlagParser.parse(text, utility: "git \(sub)", source: page) else { continue }
                for other in GitManFlagParser.delegates(text) where other != sub {
                    if let extraText = ManPageLocator.read(manFolder + "/git-\(other).1"),
                       let extra = GitManFlagParser.parse(extraText, utility: other, source: other) { table.merge(extra) }
                }
                let examples = ManPageExamples.git(text)
                count += examples.count
                if let bad = examples.first(where: { !ManPageExamples.agree(table, examples: [$0], utility: "git", subcommand: sub) }) {
                    lines.append("git \(sub)\t\(bad)")
                }
            }
        }
        lines.append("# \(count) examples, \(lines.count) tables disabled")
        try (lines.joined(separator: "\n") + "\n").write(toFile: output, atomically: true, encoding: .utf8)
    }
}

/// One linted command in a dump.
struct LintDumpRow: Codable {
    var command: String
    var issues: [LintDumpIssue]
}

/// One issue in a dump, with the fields the agent's retry prompt uses.
struct LintDumpIssue: Codable {
    var severity: String
    var message: String
    var fixHint: String?

    init(_ issue: ValidationIssue) {
        severity = issue.severity.rawValue
        message = issue.message
        fixHint = issue.fixHint
    }
}

/// Reading the dump's inputs.
enum LintDumpFile {
    /// One line per table: the utility, its page, and its options, a value marked `=` (required) or `?` (optional).
    static func describe(_ table: FlagTable?, utility: String, page: String) -> String {
        guard let table else { return "\(utility)\tNONE\t\(page)" }
        func mark(_ spec: FlagSpec) -> String {
            (spec.value == .required ? "=" : spec.value == .optional ? "?" : "") + (spec.consumesRest ? "..." : "")
        }
        let shorts = table.shorts.sorted { $0.key < $1.key }.map { String($0.key) + mark($0.value) }.joined()
        let words = table.words.sorted { $0.key < $1.key }.map { $0.key + mark($0.value) }.joined(separator: " ")
        let longs = table.longs.sorted { $0.key < $1.key }.map { $0.key + mark($0.value) }.joined(separator: " ")
        var traits: [String] = []
        if table.acceptsDashValue { traits.append("dash-value") }
        if table.verbFirst { traits.append("verb-first") }
        if table.permutes { traits.append("permutes") }
        return "\(utility)\t[\(traits.joined(separator: ","))]\tshort: \(shorts)\twords: \(words)\tlong: \(longs)\t\(page)"
    }

    /// Commands from a JSON Lines file whose lines are JSON strings.
    static func commands(at path: String) throws -> [String] {
        let text = try String(contentsOfFile: path, encoding: .utf8)
        return try text.split(separator: "\n").map { try JSONDecoder().decode(String.self, from: Data($0.utf8)) }
    }

    /// Switches named in a comma-separated list.
    static func features(_ list: String) throws -> HarnessFeatures {
        let names = list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let unknown = names.first(where: { !HarnessFeatures.fieldNames.contains($0) }) {
            throw CocoaError(.coderInvalidValue, userInfo: [NSDebugDescriptionErrorKey: "unknown feature \(unknown)"])
        }
        let json = "{" + names.map { "\"\($0)\": true" }.joined(separator: ", ") + "}"
        return try JSONDecoder().decode(HarnessFeatures.self, from: Data(json.utf8))
    }
}
