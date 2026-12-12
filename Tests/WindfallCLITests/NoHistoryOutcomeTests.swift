import Foundation
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallCLI

/// `--no-history` keeps a request out of the outcome log as well as out of
/// personal history, on every path that starts or changes a record, as a line
/// that starts with a space does. Each test has a windfall home of its own
/// with the log on.
@Suite struct NoHistoryOutcomeTests {
    static let modes: [OutcomeRecord.Mode] = [.direct, .widget, .panel, .fix, .next]

    /// Every mode that starts a record (`windfall "request"`, Ctrl-G, `wf`,
    /// the fix and `wf ?`'s Next command) starts none under `--no-history`.
    @Test(arguments: modes)
    func noDraftUnderNoHistory(_ mode: OutcomeRecord.Mode) throws {
        let home = try TemporaryHome(outcomeLog: true)
        let given = home.environment(outcomeID: "0123456789abcdef")
        #expect(OutcomeDraft.start(mode, options: GlobalOptions(noHistory: true), environment: given) == nil)
        #expect(OutcomeDraft.start(mode, options: GlobalOptions(noHistory: true), environment: home.environment) == nil)
        #expect(OutcomeDraft.start(mode, options: GlobalOptions(), environment: given)?.id == "0123456789abcdef")
    }

    /// `--emit --edited --no-history` leaves the record the shell names as it
    /// was; without the flag the edit is recorded, as before.
    @Test func anEditUnderNoHistoryLeavesTheRecordAlone() throws {
        let home = try TemporaryHome(outcomeLog: true)
        let id = OutcomeLog.newID()
        try home.outcomeLog.append(Self.record(id: id), requestedAt: Date())
        let given = home.environment(outcomeID: id)

        EditedOutcome.record(.run("ls -la"), command: "ls -la", unchanged: false, options: GlobalOptions(noHistory: true), environment: given)
        #expect(home.outcomeRecords.map(\.decision) == [.prompt])
        #expect(home.outcomeRecords.first?.edited == nil)

        EditedOutcome.record(.run("ls -la"), command: "ls -la", unchanged: false, options: GlobalOptions(), environment: given)
        #expect(home.outcomeRecords.map(\.decision) == [.edit])
        #expect(home.outcomeRecords.first?.edited == "ls -la")
    }

    /// The zsh integration reports on a `wf --no-history` command as on any
    /// other: `--edited` after an edit with `e`, then `outcomes record` at the
    /// next prompt. Neither makes a record that was never started.
    @Test func laterCallsNeverStartARecord() throws {
        let home = try TemporaryHome(outcomeLog: true)
        let id = OutcomeLog.newID()
        let given = home.environment(outcomeID: id)
        EditedOutcome.record(.run("ls -la"), command: "ls -la", unchanged: false, options: GlobalOptions(), environment: given)
        #expect(OutcomesCommand.run(["record", "--id", id, "--exit", "0"], environment: home.environment) == 0)
        #expect(OutcomesCommand.run(["record", "--id", id, "--cancelled"], environment: home.environment) == 0)
        #expect(!FileManager.default.fileExists(atPath: home.outcomeLog.fileURL.path))

        // The same with other records in the log: none is added or changed.
        let other = OutcomeLog.newID()
        try home.outcomeLog.append(Self.record(id: other), requestedAt: Date())
        let before = try String(contentsOf: home.outcomeLog.fileURL, encoding: .utf8)
        EditedOutcome.record(.run("ls -la"), command: "ls -la", unchanged: false, options: GlobalOptions(), environment: given)
        #expect(OutcomesCommand.run(["record", "--id", id, "--exit", "0"], environment: home.environment) == 0)
        #expect(OutcomesCommand.run(["record", "--id", id, "--cancelled"], environment: home.environment) == 0)
        #expect(try String(contentsOf: home.outcomeLog.fileURL, encoding: .utf8) == before)
        #expect(home.outcomeRecords.map(\.id) == [other])
    }

    /// A line the zsh integration marked private (it starts with a space)
    /// saves nothing to personal history, as `--no-history` does. `cmd | wf
    /// request` runs `windfall "request"`, which saves the command it ran, so
    /// without this a private piped `wf` line still reached history.
    @Test func aPrivateLineSavesNothingToHistory() throws {
        let home = try TemporaryHome()
        let context = ShellContext(cwd: home.root.path, shell: "/bin/zsh", osVersion: "")
        let quiet: [(GlobalOptions, [String: String])] = [
            (GlobalOptions(), home.environment(outcomeID: OutcomeLog.privateLine)),
            (GlobalOptions(noHistory: true), home.environment),
            (GlobalOptions(noHistory: true), home.environment(outcomeID: "0123456789abcdef")),
        ]
        for (options, environment) in quiet {
            #expect(ProposeCommand.historyRecorder(options: options, environment: environment) == nil, "\(options)")
        }
        #expect(!home.hasHistory)

        let saved = try #require(ProposeCommand.historyRecorder(options: GlobalOptions(), environment: home.environment(outcomeID: "0123456789abcdef")))
        try saved.record(request: "list files", command: "ls -1", risk: .safe, context: context)
        #expect(home.hasHistory)
    }

    static func record(id: String) -> OutcomeRecord {
        OutcomeRecord(id: id, time: "2026-11-24T10:31Z", mode: .panel, request: "list files", command: "ls",
                      decision: .prompt, latencyMs: 10)
    }
}

/// The same through the built binary, as the zsh integration and scripts run
/// it: detached from any terminal, with the fake model, in a windfall home of
/// the test's own with the log on and an outcome id given as the shell gives one.
@Suite(.enabled(if: builtWindfall != nil, "build the windfall product first"))
struct NoHistoryOutcomeBinaryTests {
    /// A path that starts a record, and what it records without `--no-history`.
    struct Path: Sendable, CustomTestStringConvertible {
        var name: String
        var flags: [String]
        var rest: [String]
        var environment: [String: String] = [:]
        var mode: OutcomeRecord.Mode
        var decision: OutcomeRecord.Decision
        var out: String
        var testDescription: String { name }
    }

    static let failed = ["WINDFALL_LAST_COMMAND": "lsx_missing -1", "WINDFALL_LAST_STATUS": "127"]
    static let paths: [Path] = [
        Path(name: "windfall request", flags: [], rest: ["--", "list the files"], mode: .direct, decision: .cancel, out: ""),
        Path(name: "Ctrl-G request", flags: ["--widget"], rest: ["--", "list the files"], mode: .widget, decision: .prompt, out: "ls -1\n"),
        Path(name: "wf request", flags: ["--emit"], rest: ["--", "list the files"], mode: .panel, decision: .cancel, out: ""),
        Path(name: "Ctrl-G fix", flags: ["--widget", "--fix"], rest: [], environment: failed, mode: .fix, decision: .prompt, out: "ls -1\n"),
        Path(name: "wf fix", flags: ["--emit", "--fix"], rest: [], environment: failed, mode: .fix, decision: .cancel, out: ""),
    ]

    static let id = "0123456789abcdef"

    static func run(_ arguments: [String], home: TemporaryHome, environment extra: [String: String] = [:]) throws
        -> (out: String, err: String, status: Int32) {
        let fake = home.root.appending(path: "fake.json")
        try EmitOutputTests.fakeAnswers.write(to: fake, atomically: true, encoding: .utf8)
        var environment = [
            "HOME": home.root.path, "WINDFALL_HOME": home.home.path, "TMPDIR": home.root.path + "/",
            "PATH": "/usr/bin:/bin", "WINDFALL_FAKE_MODEL": fake.path, "NO_COLOR": "1",
            OutcomeLog.idEnvironmentKey: id,
        ]
        environment.merge(extra) { $1 }
        return try spawnDetached([try #require(builtWindfall)] + arguments, environment: environment, cwd: home.root.path)
    }

    @Test(arguments: paths)
    func noHistoryRecordsNothing(_ path: Path) throws {
        let home = try TemporaryHome(outcomeLog: true)
        let run = try Self.run(path.flags + ["--no-history"] + path.rest, home: home, environment: path.environment)
        #expect(run.out == path.out, "\(run.err)")
        #expect(home.outcomeRecords.isEmpty, "\(home.outcomeRecords)")
        #expect(!FileManager.default.fileExists(atPath: home.outcomeLog.fileURL.path))
        #expect(!home.hasHistory)
        #expect(home.outcomeLog.isOn)
    }

    @Test(arguments: paths)
    func withoutItTheRecordIsWrittenAsBefore(_ path: Path) throws {
        let home = try TemporaryHome(outcomeLog: true)
        let run = try Self.run(path.flags + path.rest, home: home, environment: path.environment)
        #expect(run.out == path.out, "\(run.err)")
        let records = home.outcomeRecords
        #expect(records.count == 1, "\(run.err)")
        #expect(records.first?.id == Self.id)
        #expect(records.first?.mode == path.mode)
        #expect(records.first?.decision == path.decision)
        #expect(!home.hasHistory)
    }

    /// `--emit --edited --no-history` changes no record; without the flag it
    /// records the edit, and for an id that has no record it makes none.
    @Test func anEditedCommand() throws {
        let edited = ["--emit", "--edited", "--proposed", "ls", "--", "ls -la"]
        let home = try TemporaryHome(outcomeLog: true)
        try home.outcomeLog.append(NoHistoryOutcomeTests.record(id: Self.id), requestedAt: Date())

        let quiet = try Self.run(["--no-history"] + edited, home: home)
        #expect(quiet.out == "ls -la\n" && quiet.status == 0, "\(quiet.err)")
        #expect(home.outcomeRecords.map(\.decision) == [.prompt])
        #expect(home.outcomeRecords.first?.edited == nil)

        let recorded = try Self.run(edited, home: home)
        #expect(recorded.out == "ls -la\n" && recorded.status == 0, "\(recorded.err)")
        #expect(home.outcomeRecords.map(\.decision) == [.edit])
        #expect(home.outcomeRecords.first?.edited == "ls -la")

        let fresh = try TemporaryHome(outcomeLog: true)
        let none = try Self.run(edited, home: fresh)
        #expect(none.out == "ls -la\n" && none.status == 0, "\(none.err)")
        #expect(!FileManager.default.fileExists(atPath: fresh.outcomeLog.fileURL.path))
    }

    /// The reports the zsh integration sends for a command it left in the
    /// prompt make no record for an id that was never started: after an exit,
    /// a changed line on stdin, or a cancel.
    @Test func shellReportsNeverStartARecord() throws {
        let home = try TemporaryHome(outcomeLog: true)
        for report in [["--exit", "0"], ["--exit", "1", "--changed"], ["--cancelled"]] {
            let run = try Self.run(["outcomes", "record", "--id", Self.id] + report, home: home)
            #expect(run.status == 0, "\(report): \(run.err)")
        }
        #expect(!FileManager.default.fileExists(atPath: home.outcomeLog.fileURL.path))
        #expect(home.outcomeLog.isOn)
    }
}
