import Darwin
import Dispatch
import Foundation
import Synchronization
import Testing
import WindfallApp
import WindfallKit
@testable import WindfallCLI

/// The opt-in outcome log (roadmap item 10): off by default, one redacted
/// line per proposal, capped, locked, never written through a link.
@Suite(.serialized) struct OutcomeLogTests {
    // Fake secrets, split so that secret scanners do not flag this file.
    static let githubToken = "ghp_" + "aB3dE5fG7hJ9kL1mN3pQ5rS7tU9vW1xY3z5A"
    static let openAIKey = "sk-" + "proj-Q8x2Lr7Tn4Vw9Yb3Kd6Fh1Jm5Pq0Rs8Uz"

    /// A temporary folder with a `.windfall` home in it, removed when the test ends.
    final class Scratch {
        let root: URL
        var home: URL { root.appending(path: ".windfall", directoryHint: .isDirectory) }
        var environment: [String: String] { ["WINDFALL_HOME": home.path] }
        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "wf-outcomes-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: root) }
    }

    static func result(_ command: String = "ls -lt", risk: RiskLevel = .safe, errors: Int = 0, attempts: Int = 1,
                       escalated: Bool = false, source: ProposalSource = .onDevice) -> AgentResult {
        let issues = (0..<errors).map { ValidationIssue(severity: .error, message: "error \($0)") }
            + [ValidationIssue(severity: .warning, message: "a warning")]
        return AgentResult(
            proposal: Proposal(command: command, explanation: "", source: source),
            risk: RiskAssessment(level: risk), issues: issues, attempts: attempts, escalated: escalated,
            latency: .milliseconds(1234)
        )
    }

    static func record(_ decision: OutcomeRecord.Decision, id: String = OutcomeLog.newID(), command: String? = "ls",
                       edited: String? = nil, exit: Int32? = nil) -> OutcomeRecord {
        OutcomeRecord(id: id, time: "2026-11-24T10:31Z", mode: .panel, request: "list files", command: command,
                      decision: decision, edited: edited, exitStatus: exit, latencyMs: 10)
    }

    /// A stored line written by hand, with the fields the re-ask rule reads:
    /// the shell it came from and when it ended, to the second.
    static func storedLine(_ decision: String, shell: Int32, ended: Date, exit: Int? = nil) -> String {
        let exitField = exit.map { ",\"exit\":\($0)" } ?? ""
        return "{\"version\":1,\"id\":\"\(OutcomeLog.newID())\",\"time\":\"\(OutcomeLog.minute(ended))\",\"mode\":\"panel\","
            + "\"request\":\"list files\",\"command\":\"ls\",\"decision\":\"\(decision)\",\"reask\":false,\"latencyMs\":1,"
            + "\"shell\":\(shell),\"ended\":\"\(ISO8601DateFormatter().string(from: ended))\"\(exitField)}\n"
    }

    static func mode(_ url: URL) -> mode_t {
        var info = stat()
        lstat(url.path, &info)
        return info.st_mode & 0o777
    }

    // MARK: - Opt-in

    @Test func offByDefault() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        #expect(!log.isOn)
        #expect(OutcomeDraft.start(.panel, options: GlobalOptions(), environment: scratch.environment) == nil)
        #expect(!FileManager.default.fileExists(atPath: scratch.home.path), "checking wrote nothing")
    }

    @Test func onAndOffUseOnlyTheMarker() throws {
        let scratch = try Scratch()
        try FileManager.default.createDirectory(at: scratch.home, withIntermediateDirectories: true)
        let config = scratch.home.appending(path: "config.json")
        try Data("{\"escalate\": \"never\"}\n".utf8).write(to: config)
        chmod(config.path, 0o644)
        let log = OutcomeLog(environment: scratch.environment)

        try log.turnOn()
        #expect(log.isOn)
        #expect(Self.mode(log.markerURL) == 0o600)
        #expect(OutcomeDraft.start(.panel, options: GlobalOptions(), environment: scratch.environment) != nil)
        #expect(try log.turnOff())
        #expect(!log.isOn)
        #expect(try !log.turnOff())
        #expect(OutcomeDraft.start(.panel, options: GlobalOptions(), environment: scratch.environment) == nil)
        #expect(try String(contentsOf: config, encoding: .utf8) == "{\"escalate\": \"never\"}\n")
        #expect(Self.mode(config) == 0o644)
    }

    /// The zsh integration names the id, or marks the line private.
    @Test func theShellNamesTheIdOrKeepsTheLineOut() throws {
        let scratch = try Scratch()
        try OutcomeLog(environment: scratch.environment).turnOn()
        var environment = scratch.environment
        environment[OutcomeLog.idEnvironmentKey] = "0123456789abcdef"
        #expect(OutcomeDraft.start(.widget, options: GlobalOptions(), environment: environment)?.id == "0123456789abcdef")
        environment[OutcomeLog.idEnvironmentKey] = OutcomeLog.privateLine
        #expect(OutcomeDraft.start(.widget, options: GlobalOptions(), environment: environment) == nil)
        for bad in ["", "0123456789ABCDEF", "0123456789abcde", "../../etc/passwd", "0123456789abcdef0"] {
            environment[OutcomeLog.idEnvironmentKey] = bad
            let draft = try #require(OutcomeDraft.start(.widget, options: GlobalOptions(), environment: environment))
            #expect(draft.id != bad && OutcomeLog.isValidID(draft.id), "\(bad)")
        }
    }

    // MARK: - Records

    @Test func aRecordHasEveryField() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let draft = try #require(OutcomeDraft.start(.panel, options: GlobalOptions(), environment: scratch.environment))
        draft.record(Self.result("mv a b", risk: .caution, errors: 2, attempts: 3), request: "rename a",
                     source: .escalated, action: .prompt("mv a b"))

        let line = try String(contentsOf: log.fileURL, encoding: .utf8)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        #expect(Set(json.keys) == ["version", "id", "time", "mode", "request", "command", "source", "attempts", "risk",
                                   "lintErrors", "decision", "reask", "latencyMs", "ended", "shell"])
        let record = try #require(log.load().records.first)
        #expect(record.version == 1)
        #expect(record.id == draft.id && OutcomeLog.isValidID(record.id))
        #expect(record.time == OutcomeLog.minute(draft.requestedAt))
        #expect(record.time.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\dZ/) != nil)
        #expect(record.mode == .panel)
        #expect(record.request == "rename a")
        #expect(record.command == "mv a b")
        #expect(record.source == .escalated)
        #expect(record.attempts == 3)
        #expect(record.risk == .caution)
        #expect(record.lintErrors == 2)
        #expect(record.decision == .prompt)
        #expect(record.edited == nil && record.ranAsProposed == nil && record.exitStatus == nil)
        #expect(record.reask == false)
        #expect(record.latencyMs == 1234)

        // The shell's report adds the exit status under the key "exit".
        #expect(try log.update(id: draft.id) { $0.exitStatus = 2; $0.ranAsProposed = true })
        let updated = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(updated.contains("\"exit\":2") && updated.contains("\"ranAsProposed\":true"))
        #expect(try !log.update(id: OutcomeLog.newID()) { $0.exitStatus = 9 })
    }

    @Test func minutesAreUTC() {
        #expect(OutcomeLog.minute(Date(timeIntervalSince1970: 1_795_000_000)) == "2026-11-18T11:06Z")
        #expect(OutcomeLog.minute(Date(timeIntervalSince1970: 59)) == "1970-01-01T00:00Z")
    }

    @Test func failuresAreRecordedWithoutACommand() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let draft = try #require(OutcomeDraft.start(.fix, options: GlobalOptions(), environment: scratch.environment))
        draft.recordFailure(request: "fix: make test exited 2", decision: .error)
        draft.recordFailure(request: "fix: ls exited 1", decision: .none, result: Self.result(attempts: 2), source: .onDevice)
        let records = log.load().records
        #expect(records.map(\.decision) == [.error, .none])
        #expect(records.allSatisfy { $0.command == nil && $0.mode == .fix })
        #expect(records[1].attempts == 2 && records[1].source == .onDevice)
    }

    @Test func secretsAreRedactedBeforeTheyAreStored() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let draft = try #require(OutcomeDraft.start(.direct, options: GlobalOptions(), environment: scratch.environment))
        let command = "git push https://alice:\(Self.githubToken)@github.com/o/r.git main"
        draft.record(Self.result(command), request: "push with key \(Self.openAIKey)", source: .onDevice,
                     outcome: .ran(command: "mysql -u root -pS3cretPass! shop", status: 1))
        #expect(try log.update(id: draft.id) { $0.edited = "curl -u bob:\(Self.githubToken) https://example.com" })

        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        for secret in [Self.githubToken, Self.openAIKey, "S3cretPass!"] { #expect(!text.contains(secret)) }
        let record = try #require(log.load().records.first)
        #expect(record.request == "push with key <redacted-openai-key>")
        #expect(record.command == "git push https://alice:<redacted-github-token>@github.com/o/r.git main")
        #expect(record.edited?.contains("<redacted-github-token>") == true)
        #expect(record.decision == .edit && record.exitStatus == 1 && record.ranAsProposed == false)
    }

    /// Redaction runs before the cut, so a secret past the limit is gone and one across it is redacted whole.
    @Test func longTextIsCutAfterRedaction() {
        let long = String(repeating: "x", count: OutcomeLog.textLimit - 10) + " token " + Self.githubToken
        let cleaned = OutcomeLog.clean(long)
        #expect(cleaned.count == OutcomeLog.textLimit)
        #expect(!cleaned.contains("ghp_"))
        #expect(OutcomeLog.clean("ls -la") == "ls -la")
    }

    // MARK: - Cap and lock

    @Test func theNewestLinesAreKept() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(home: scratch.home, maxRecords: 3)
        try log.turnOn()
        for index in 1...5 {
            try log.append(Self.record(.run, command: "echo \(index)"), requestedAt: Date())
        }
        #expect(log.load().records.map(\.command) == ["echo 3", "echo 4", "echo 5"])
        #expect(OutcomeLog.defaultMaxRecords == 5000)
        #expect(OutcomeLog(home: scratch.home).maxRecords == 5000)
    }

    /// Two shells that write at once both keep their lines: appends and the shell's reports.
    @Test func concurrentWritersKeepEveryLine() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(home: scratch.home)
        try log.turnOn()
        let ids = (0..<20).map { _ in OutcomeLog.newID() }
        for id in ids { try log.append(Self.record(.run, id: id), requestedAt: Date()) }
        let failures = Mutex(0)
        DispatchQueue.concurrentPerform(iterations: 60) { index in
            do {
                if index < 40 {
                    try OutcomeLog(home: scratch.home).append(Self.record(.cancel, command: "echo \(index)"), requestedAt: Date())
                } else {
                    let id = ids[index - 40]
                    let found = try OutcomeLog(home: scratch.home).update(id: id) { $0.exitStatus = Int32(index) }
                    if !found { failures.withLock { $0 += 1 } }
                }
            } catch {
                failures.withLock { $0 += 1 }
            }
        }
        #expect(failures.withLock { $0 } == 0)
        let records = log.load().records
        #expect(records.count == 60)
        #expect(Set(records.compactMap(\.command).filter { $0.hasPrefix("echo ") }).count == 40)
        #expect(records.filter { $0.exitStatus != nil }.count == 20)
        #expect(Self.mode(log.fileURL) == 0o600)
        #expect(Self.mode(log.lockURL) == 0o600)
    }

    // MARK: - Re-ask

    @Test func theReaskRule() {
        let now = Date()
        let soon = now.addingTimeInterval(-30)
        let late = now.addingTimeInterval(-61)
        #expect(OutcomeLog.isReask(previous: Self.record(.cancel), previousAt: soon, requestedAt: now))
        #expect(!OutcomeLog.isReask(previous: Self.record(.cancel), previousAt: late, requestedAt: now))
        #expect(OutcomeLog.isReask(previous: Self.record(.cancel), previousAt: now.addingTimeInterval(-60), requestedAt: now))
        #expect(OutcomeLog.isReask(previous: Self.record(.edit), previousAt: soon, requestedAt: now))
        #expect(OutcomeLog.isReask(previous: Self.record(.prompt, edited: "ls -l"), previousAt: soon, requestedAt: now))
        #expect(OutcomeLog.isReask(previous: Self.record(.run, exit: 1), previousAt: soon, requestedAt: now))
        #expect(!OutcomeLog.isReask(previous: Self.record(.run, exit: 0), previousAt: soon, requestedAt: now))
        #expect(!OutcomeLog.isReask(previous: Self.record(.run), previousAt: soon, requestedAt: now))
        #expect(!OutcomeLog.isReask(previous: Self.record(.copy), previousAt: soon, requestedAt: now))
        #expect(!OutcomeLog.isReask(previous: Self.record(.error, command: nil), previousAt: soon, requestedAt: now))
        #expect(!OutcomeLog.isReask(previous: Self.record(.none, command: nil), previousAt: soon, requestedAt: now))
        #expect(!OutcomeLog.isReask(previous: nil, previousAt: soon, requestedAt: now))
    }

    /// The re-ask rule reads each record's own end time and shell, not the
    /// time of the log's last write: an exit reported for an older record,
    /// or a cancel in another shell, does not make a request a re-ask.
    @Test func reaskUsesTheEndTimeAndShellOfEachRecord() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let shell = getppid()
        let now = Date()
        func reask(_ lines: [String]) throws -> Bool {
            try Data(lines.joined().utf8).write(to: log.fileURL)
            let draft = try #require(OutcomeDraft.start(.panel, options: GlobalOptions(), environment: scratch.environment))
            draft.record(Self.result(), request: "list files", source: .onDevice, action: .run("ls -lt"))
            return try #require(log.load().records.last).reask
        }
        // A cancel 30 s ago in this shell.
        #expect(try reask([Self.storedLine("cancel", shell: shell, ended: now - 30)]))
        // A cancel 90 s ago, though the log was written just now.
        #expect(try !reask([Self.storedLine("cancel", shell: shell, ended: now - 90)]))
        // The last line is a cancel 65 s ago; an older record's exit 0 came in a second ago.
        #expect(try !reask([Self.storedLine("prompt", shell: shell, ended: now - 1, exit: 0),
                            Self.storedLine("cancel", shell: shell, ended: now - 65)]))
        // The most recent end in this shell was a failure, after another record's success.
        #expect(try reask([Self.storedLine("run", shell: shell, ended: now - 20, exit: 1),
                           Self.storedLine("run", shell: shell, ended: now - 40, exit: 0)]))
        // A cancel just now in another shell.
        #expect(try !reask([Self.storedLine("cancel", shell: shell + 1, ended: now)]))
    }

    /// Each write stores when the record ended, to the second, and which shell asked.
    @Test func recordsKeepTheirEndAndShell() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let draft = try #require(OutcomeDraft.start(.panel, options: GlobalOptions(), environment: scratch.environment))
        draft.record(Self.result(), request: "list files", source: .onDevice, action: .prompt("ls -lt"))
        let first = try #require(log.load().records.first)
        #expect(first.shell == getppid())
        let ended = try #require(first.ended)
        #expect(ended.wholeMatch(of: /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ/) != nil)
        #expect(OutcomeLog.second(Date(timeIntervalSince1970: 1_795_000_000)) == "2026-11-18T11:06:40Z")
        #expect(try log.update(id: draft.id, at: Date().addingTimeInterval(90)) { $0.exitStatus = 0 })
        let updated = try #require(log.load().records.first)
        #expect(updated.ended != nil && updated.ended != ended && updated.shell == getppid())
    }

    // MARK: - Modes and decisions

    @Test func modesAndDecisions() {
        #expect(OutcomeDraft.mode(.emit) == .panel)
        #expect(OutcomeDraft.mode(.widget) == .widget)
        #expect(OutcomeDraft.mode(.direct) == .direct)
        #expect(Set(OutcomeRecord.Mode.allCases.map(\.rawValue)) == ["panel", "widget", "direct", "next", "fix"])

        #expect(OutcomeDraft.decision(.run("ls")) == .run)
        #expect(OutcomeDraft.decision(.edit("ls")) == .edit)
        #expect(OutcomeDraft.decision(.prompt("ls")) == .prompt)
        #expect(OutcomeDraft.decision(.copied) == .copy)
        #expect(OutcomeDraft.decision(.cancelled) == .cancel)

        let ran = OutcomeDraft.answer(.ran(command: "ls", status: 0), proposed: "ls")
        #expect(ran.decision == .run && ran.edited == nil && ran.ranAsProposed == true && ran.exitStatus == 0)
        let edited = OutcomeDraft.answer(.ran(command: "ls -l", status: 2), proposed: "ls")
        #expect(edited.decision == .edit && edited.edited == "ls -l" && edited.ranAsProposed == false && edited.exitStatus == 2)
        #expect(OutcomeDraft.answer(.emitted("ls"), proposed: "ls").decision == .prompt)
        #expect(OutcomeDraft.answer(.copied("ls -1"), proposed: "ls").edited == "ls -1")
        #expect(OutcomeDraft.answer(.cancelled, proposed: "ls").decision == .cancel)
        #expect(OutcomeDraft.answer(.refused("ls"), proposed: "ls").decision == .refused)
    }

    @Test func sources() {
        #expect(OutcomeDraft.source(Self.result(), escalation: .onFailure) == .onDevice)
        let remote = Self.result(escalated: true, source: .remote(provider: "fm", model: "pcc"))
        #expect(OutcomeDraft.source(remote, escalation: .onFailure) == .escalated)
        #expect(OutcomeDraft.source(remote, escalation: .always) == .remote)
        #expect(OutcomeDraft.source(Self.result(source: .recipe(reason: "exact match")), escalation: .never) == .recipe)
    }

    /// `windfall --emit --edited` updates the record the shell named.
    @Test func editsInTheEditor() {
        var record = Self.record(.edit, command: "ls")
        EditedOutcome.apply(.run("ls -l"), command: "ls -l", unchanged: false, to: &record)
        #expect(record.decision == .edit && record.edited == "ls -l")
        var same = Self.record(.edit, command: "ls")
        EditedOutcome.apply(.run("ls"), command: "ls", unchanged: true, to: &same)
        #expect(same.decision == .run && same.edited == nil)
        // A second round that leaves the first edit as it was keeps it.
        EditedOutcome.apply(.edit("ls -l"), command: "ls -l", unchanged: false, to: &same)
        EditedOutcome.apply(.run("ls -l"), command: "ls -l", unchanged: true, to: &same)
        #expect(same.decision == .edit && same.edited == "ls -l")
        var cancelled = Self.record(.edit, command: "ls")
        EditedOutcome.apply(.cancelled, command: "rm -rf build", unchanged: false, to: &cancelled)
        #expect(cancelled.decision == .cancel && cancelled.edited == "rm -rf build")
    }

    @Test func theEditedStepRecordsOnlyWhenTheShellNamedTheRecord() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let id = OutcomeLog.newID()
        try log.append(Self.record(.edit, id: id, command: "ls"), requestedAt: Date())
        EditedOutcome.record(.run("ls -l"), command: "ls -l", unchanged: false, options: GlobalOptions(), environment: scratch.environment)
        #expect(log.load().records.first?.edited == nil)
        var environment = scratch.environment
        environment[OutcomeLog.idEnvironmentKey] = id
        EditedOutcome.record(.run("ls -l"), command: "ls -l", unchanged: false, options: GlobalOptions(), environment: environment)
        #expect(log.load().records.first?.edited == "ls -l")
    }

    // MARK: - Files

    /// A log that is a link is left alone: no write through it, no read of its target.
    @Test func aLinkedLogIsRefused() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(home: scratch.home)
        try log.turnOn()
        let elsewhere = scratch.root.appending(path: "elsewhere.txt")
        try Data("keep me\n".utf8).write(to: elsewhere)
        chmod(elsewhere.path, 0o644)
        try FileManager.default.createSymbolicLink(at: log.fileURL, withDestinationURL: elsewhere)

        #expect(throws: PrivateFileError.notWindfalls(log.fileURL.path)) {
            try log.append(Self.record(.run), requestedAt: Date())
        }
        #expect(throws: PrivateFileError.notWindfalls(log.fileURL.path)) { try log.forget() }
        #expect(throws: PrivateFileError.notWindfalls(log.fileURL.path)) { try log.update(id: OutcomeLog.newID()) { _ in } }
        #expect(log.load().problem != nil)
        #expect(try String(contentsOf: elsewhere, encoding: .utf8) == "keep me\n")
        #expect(Self.mode(elsewhere) == 0o644)
        var info = stat()
        #expect(lstat(log.fileURL.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK)
    }

    /// A hard link at the log's path would make a rewrite read another file of yours.
    @Test func aHardLinkedLogIsRefused() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(home: scratch.home)
        try log.turnOn()
        let thesis = scratch.root.appending(path: "thesis.txt")
        try Data("chapter 1\n".utf8).write(to: thesis)
        try #require(link(thesis.path, log.fileURL.path) == 0)
        #expect(throws: PrivateFileError.notWindfalls(log.fileURL.path)) {
            try log.append(Self.record(.run), requestedAt: Date())
        }
        #expect(try String(contentsOf: thesis, encoding: .utf8) == "chapter 1\n")
    }

    @Test func linkedMarkerAndLockAreNotFollowed() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(home: scratch.home)
        try FileManager.default.createDirectory(at: scratch.home, withIntermediateDirectories: true)
        let target = scratch.root.appending(path: "target.txt")
        try Data("mine\n".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: log.markerURL, withDestinationURL: target)
        #expect(!log.isOn, "a link is not the marker")
        try log.turnOn()
        #expect(log.isOn)
        #expect(try String(contentsOf: target, encoding: .utf8) == "mine\n")
        try log.turnOff()
        #expect(FileManager.default.fileExists(atPath: target.path))

        try log.turnOn()
        try FileManager.default.createSymbolicLink(at: log.lockURL, withDestinationURL: target)
        #expect(throws: PrivateFileError.self) {
            try log.append(Self.record(.run), requestedAt: Date())
        }
        #expect(try String(contentsOf: target, encoding: .utf8) == "mine\n")
    }

    /// In a folder that is not windfall's own, an outcomes.jsonl with other lines is someone else's.
    @Test func someoneElsesLogIsLeftAlone() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: "project", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let log = OutcomeLog(home: home)
        try log.turnOn()
        let text = "{\"event\":\"deploy\"}\n"
        try Data(text.utf8).write(to: log.fileURL)
        #expect(throws: OutcomeLogError.notWindfalls(log.fileURL.path, lines: 1)) {
            try log.append(Self.record(.run), requestedAt: Date())
        }
        #expect(throws: OutcomeLogError.notWindfalls(log.fileURL.path, lines: 1)) { try log.forget() }
        #expect(try String(contentsOf: log.fileURL, encoding: .utf8) == text)
    }

    /// A proposal that was open when the log was turned off and forgotten
    /// writes nothing afterwards, and an update after off changes nothing.
    @Test func turningTheLogOffStopsAProposalInProgress() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let draft = try #require(OutcomeDraft.start(.panel, options: GlobalOptions(), environment: scratch.environment))
        try log.turnOff()
        try log.forget()
        draft.record(Self.result(), request: "list files", source: .onDevice, action: .run("ls -lt"))
        draft.recordFailure(request: "list files", decision: .error)
        #expect(!FileManager.default.fileExists(atPath: log.fileURL.path))
        #expect(!FileManager.default.fileExists(atPath: log.lockURL.path))

        try log.turnOn()
        let id = OutcomeLog.newID()
        try log.append(Self.record(.prompt, id: id), requestedAt: Date())
        try log.turnOff()
        #expect(try !log.update(id: id) { $0.exitStatus = 5 })
        #expect(log.load().records.first?.exitStatus == nil)
    }

    /// forget also deletes a temporary copy that a killed write left behind,
    /// and only a regular file of yours: a link with that name stays.
    @Test func forgetDeletesALeftoverTemporaryCopy() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let leftover = scratch.home.appending(path: ".outcomes.jsonl.99999.tmp")
        try Data("{\"request\":\"list files\"}\n".utf8).write(to: leftover)
        chmod(leftover.path, 0o600)
        let target = scratch.root.appending(path: "keep.txt")
        try Data("mine\n".utf8).write(to: target)
        let linked = scratch.home.appending(path: ".outcomes.jsonl.88888.tmp")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: target)

        // With no log, then with one.
        #expect(try log.forget() == 0)
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        try Data("{}\n".utf8).write(to: leftover)
        try log.append(Self.record(.run), requestedAt: Date())
        #expect(try log.forget() == 1)
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        var info = stat()
        #expect(lstat(linked.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK)
        #expect(try String(contentsOf: target, encoding: .utf8) == "mine\n")
    }

    /// In a home not called .windfall, an outcomes-on that windfall did not
    /// write is not the marker: it does not turn the log on, and on and off
    /// leave it alone. A marker with a second name is not one in any home.
    @Test func aMarkerWindfallDidNotWriteIsLeftAlone() throws {
        let scratch = try Scratch()
        let home = scratch.root.appending(path: "project", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let log = OutcomeLog(home: home)
        let notes = "my own notes about outcomes\n"
        try Data(notes.utf8).write(to: log.markerURL)
        #expect(!log.isOn)
        #expect(throws: PrivateFileError.notWindfalls(log.markerURL.path)) { try log.turnOn() }
        #expect(throws: PrivateFileError.notWindfalls(log.markerURL.path)) { try log.turnOff() }
        #expect(try String(contentsOf: log.markerURL, encoding: .utf8) == notes)

        // An empty file of yours is the marker.
        try Data().write(to: log.markerURL)
        #expect(log.isOn)
        #expect(try log.turnOff())
        #expect(!FileManager.default.fileExists(atPath: log.markerURL.path))

        let own = OutcomeLog(home: scratch.home)
        try own.turnOn()
        #expect(own.isOn)
        try #require(link(own.markerURL.path, scratch.root.appending(path: "second-name").path) == 0)
        #expect(!own.isOn)
    }

    @Test func forgetDeletesTheLog() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(home: scratch.home)
        #expect(try log.forget() == 0)
        try log.turnOn()
        try log.append(Self.record(.run), requestedAt: Date())
        try log.append(Self.record(.cancel), requestedAt: Date())
        #expect(try log.forget() == 2)
        #expect(!FileManager.default.fileExists(atPath: log.fileURL.path))
        #expect(log.load().records.isEmpty)
    }

    // MARK: - The command

    @Test func parsing() throws {
        #expect(try OutcomesCommand.parse([]) == .status)
        #expect(try OutcomesCommand.parse(["on"]) == .on)
        #expect(try OutcomesCommand.parse(["off"]) == .off)
        #expect(try OutcomesCommand.parse(["show"]) == .show(last: 20))
        #expect(try OutcomesCommand.parse(["show", "--last", "5"]) == .show(last: 5))
        #expect(try OutcomesCommand.parse(["summary"]) == .summary)
        #expect(try OutcomesCommand.parse(["forget"]) == .forget)
        #expect(try OutcomesCommand.parse(["record", "--id", "0123456789abcdef", "--exit", "130", "--changed"])
                == .record(id: "0123456789abcdef", report: .ran(exitStatus: 130, changed: true)))
        #expect(try OutcomesCommand.parse(["record", "--id", "0123456789abcdef"])
                == .record(id: "0123456789abcdef", report: .ran(exitStatus: nil, changed: false)))
        #expect(try OutcomesCommand.parse(["record", "--id", "0123456789abcdef", "--cancelled"])
                == .record(id: "0123456789abcdef", report: .cancelled))
        for bad in [["show", "--last", "0"], ["on", "now"], ["record", "--id", "x", "--exit", "1"],
                    ["record", "--id", "0123456789abcdef", "--exit", "x"],
                    ["record", "--id", "0123456789abcdef", "--cancelled", "--exit", "1"],
                    ["record", "--id", "0123456789abcdef", "--cancelled", "--changed"], ["everything"]] {
            #expect(throws: ArgumentError.self, "\(bad)") { try OutcomesCommand.parse(bad) }
        }
        #expect(try ArgumentParser.parse(["outcomes", "show", "--last", "3"]).command == .outcomes(arguments: ["show", "--last", "3"]))
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["-v", "outcomes", "on"]) }
        // A request that only starts with the word stays a request after --.
        #expect(try ArgumentParser.parse(["--", "outcomes", "of", "the", "tests"]).command
                == .propose(request: "outcomes of the tests", widget: false))
    }

    /// `wf outcomes of the last build` is a request: the zsh integration sends
    /// it with --emit, and the parser takes it as one. Behind flags, `outcomes`
    /// alone, with its own words or with a flag is still put in the wrong place.
    @Test func outcomesBehindFlagsIsARequestUnlessItsWordsFollow() throws {
        #expect(try ArgumentParser.parse(["--emit", "outcomes", "of", "the", "last", "build"]).command
                == .flow(.emit(request: "outcomes of the last build")))
        #expect(try ArgumentParser.parse(["-v", "outcomes", "please"]).command
                == .propose(request: "outcomes please", widget: false))
        for bad in [["-v", "outcomes"], ["--emit", "outcomes", "show"], ["--emit", "outcomes", "summary"],
                    ["-v", "outcomes", "--last", "3"], ["--emit", "outcomes", "record", "--id", "x"]] {
            #expect(throws: ArgumentError.self, "\(bad)") { try ArgumentParser.parse(bad) }
        }
    }

    /// The parser and `_windfall_wf_direct` agree on the words that make `outcomes` the log's command.
    @Test func theParserAndTheShellKnowTheSameOutcomesWords() throws {
        let line = try #require(ShellScript.zsh.split(separator: "\n").first { $0.contains("(outcomes) [[") })
        let list = try #require(line.firstMatch(of: /== \(([a-z|]+)\|-\*\)/)).1
        #expect(Set(list.split(separator: "|").map(String.init)) == ArgumentParser.outcomesWords)
    }

    @Test func theShellsReportUpdatesTheRecord() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        let id = OutcomeLog.newID()
        try log.turnOn()
        try log.append(Self.record(.prompt, id: id, command: "make"), requestedAt: Date())
        #expect(OutcomesCommand.run(["record", "--id", id, "--exit", "2"], environment: scratch.environment) == 0)
        let record = try #require(log.load().records.first)
        #expect(record.exitStatus == 2 && record.ranAsProposed == true && record.edited == nil)
        // Off: the report changes nothing.
        try log.turnOff()
        #expect(OutcomesCommand.run(["record", "--id", id, "--exit", "7"], environment: scratch.environment) == 0)
        #expect(log.load().records.first?.exitStatus == 2)
    }

    /// The shell's other reports: a cancel (a command it was given that did
    /// not run), and a run whose exit status it could not see (a stopped job).
    @Test func theShellReportsACancelAndARunWithNoStatus() throws {
        let scratch = try Scratch()
        let log = OutcomeLog(environment: scratch.environment)
        try log.turnOn()
        let placed = OutcomeLog.newID()
        let stopped = OutcomeLog.newID()
        try log.append(Self.record(.prompt, id: placed, command: "make"), requestedAt: Date())
        try log.append(Self.record(.prompt, id: stopped, command: "sleep 30"), requestedAt: Date())
        #expect(OutcomesCommand.run(["record", "--id", placed, "--cancelled"], environment: scratch.environment) == 0)
        #expect(OutcomesCommand.run(["record", "--id", stopped], environment: scratch.environment) == 0)
        let records = log.load().records
        #expect(records[0].decision == .cancel && records[0].exitStatus == nil && records[0].ranAsProposed == nil)
        #expect(records[1].decision == .prompt && records[1].exitStatus == nil && records[1].ranAsProposed == true)
    }

    /// A command put in the prompt whose fate is not known is left out of the
    /// rates and counted on its own; the header's counts are singular for one.
    @Test func promptRecordsWithNoKnownOutcomeAreLeftOutOfTheRates() {
        var open = Self.record(.prompt)
        open.mode = .widget
        var ran = Self.record(.prompt, exit: 0)
        ran.mode = .widget
        ran.ranAsProposed = true
        let summary = OutcomeSummary([open, ran])
        #expect(summary.byMode.map(\.0) == ["widget"])
        #expect(summary.byMode.first?.1 == OutcomeSummary.Rates(accept: 1, edit: 0, cancel: 0))
        #expect(summary.text.contains("1 left in the prompt with no known outcome"))
        #expect(OutcomeSummary([Self.record(.error, command: nil)]).text.contains("(1 error)."))
        #expect(OutcomeSummary([Self.record(.error, command: nil), Self.record(.error, command: nil)]).text.contains("(2 errors)."))
    }

    @Test func theSummary() {
        var records: [OutcomeRecord] = []
        func add(_ decision: OutcomeRecord.Decision, risk: RiskLevel? = .safe, mode: OutcomeRecord.Mode = .panel,
                 source: OutcomeRecord.Source? = .onDevice, edited: String? = nil, exit: Int32? = nil, reask: Bool = false) {
            var record = Self.record(decision, edited: edited, exit: exit)
            record.risk = risk
            record.mode = mode
            record.source = source
            record.reask = reask
            records.append(record)
        }
        add(.run, exit: 0)
        add(.run, exit: 1)
        add(.prompt, mode: .widget, edited: "ls -l", exit: 0)
        add(.cancel, risk: .destructive, reask: true)
        add(.copy, risk: .caution, source: .escalated)
        add(.cancel, risk: .caution, source: .escalated)
        add(.error, risk: nil, source: nil)
        let summary = OutcomeSummary(records)
        #expect(summary.byRisk.map(\.0) == ["safe", "caution", "destructive"])
        #expect(summary.byRisk[0].1 == OutcomeSummary.Rates(accept: 2, edit: 1, cancel: 0))
        #expect(summary.byMode.map(\.0) == ["panel", "widget"])
        #expect(summary.withExit == 3 && summary.nonZero == 1)
        #expect(summary.reasks == 1)
        #expect(summary.escalated == OutcomeSummary.Rates(accept: 1, edit: 0, cancel: 1))
        #expect(summary.errors == 1)
        let text = summary.text
        #expect(text.contains("Run commands that exited non-zero: 1 of 3 (33%)"))
        #expect(text.contains("Re-asked within 60 s: 1 of 7 (14%)"))
        #expect(text.contains("Escalated proposals accepted: 1 of 2 (50%)"))
        #expect(text.contains("  safe             3     67%     33%      0%"))
        #expect(OutcomeSummary([]).text == "Nothing logged yet.\n")
    }

    /// `show` prints commands with their control characters shown, never sent.
    @Test func showEscapesControlCharacters() {
        let record = Self.record(.run, command: "printf '\u{1B}]0;pwned\u{07}'", edited: "ls\u{202E}txt.exe")
        let text = OutcomesCommand.show([record])
        #expect(!text.contains("\u{1B}") && !text.contains("\u{07}") && !text.contains("\u{202E}"))
        #expect(text.contains("^[") && text.contains("\\u202e"))

        let two = OutcomesCommand.show([Self.record(.run, command: "ls"), Self.record(.cancel, command: "pwd")])
        #expect(two.contains("  command  ls\n\n"))
    }
}
