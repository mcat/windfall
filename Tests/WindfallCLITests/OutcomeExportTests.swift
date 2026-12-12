import Darwin
import Foundation
import Testing
import WindfallKit
import WindfallRisk
@testable import WindfallCLI

/// `windfall outcomes export`: draft eval cases from the outcome log, made
/// only from commands that ran and exited 0, written to a new 0600 file.
@Suite(.serialized) struct OutcomeExportTests {
    // A fake secret, split so that secret scanners do not flag this file.
    static let githubToken = "ghp_" + "aB3dE5fG7hJ9kL1mN3pQ5rS7tU9vW1xY3z5A"

    /// A temporary folder with a `.windfall` home in it, removed when the test ends.
    final class Scratch {
        let root: URL
        var home: URL { root.appending(path: ".windfall", directoryHint: .isDirectory) }
        var environment: [String: String] { ["WINDFALL_HOME": home.path] }
        var log: OutcomeLog { OutcomeLog(home: home) }
        var out: URL { root.appending(path: "drafts.jsonl") }
        init() throws {
            root = FileManager.default.temporaryDirectory.appending(path: "wf-export-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: root) }

        /// Turns the log on and stores `records` through `OutcomeLog.append`, as windfall does.
        func store(_ records: [OutcomeRecord]) throws {
            try log.turnOn()
            for record in records { try log.append(record, requestedAt: Date()) }
        }

        func export(_ options: OutcomeExport.Options) -> OutcomeExport.Result {
            OutcomeExport.run(options, log: log, workingDirectory: root.path)
        }

        func drafts() throws -> [[String: Any]] {
            let text = try String(contentsOf: out, encoding: .utf8)
            return try text.split(separator: "\n").map {
                try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
            }
        }
    }

    static func record(_ decision: OutcomeRecord.Decision, command: String? = "ls -la", request: String = "list files",
                       edited: String? = nil, ranAsProposed: Bool? = nil, exit: Int32? = nil, risk: RiskLevel? = .safe,
                       mode: OutcomeRecord.Mode = .panel, time: String = "2026-11-24T10:31Z") -> OutcomeRecord {
        OutcomeRecord(id: OutcomeLog.newID(), time: time, mode: mode, request: request, command: command, source: .onDevice,
                      attempts: 1, risk: risk, lintErrors: 0, decision: decision, edited: edited,
                      ranAsProposed: ranAsProposed, exitStatus: exit, latencyMs: 900, shell: 4242)
    }

    /// A record as one stored line, written by hand.
    static func line(_ record: OutcomeRecord) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(record), as: UTF8.self) + "\n"
    }

    static func mode(_ url: URL) -> mode_t {
        var info = stat()
        lstat(url.path, &info)
        return info.st_mode & 0o777
    }

    static func options(out: URL? = nil, dryRun: Bool = false, since: String? = nil, mode: OutcomeRecord.Mode? = nil,
                        decision: OutcomeExport.Kind? = nil) -> OutcomeExport.Options {
        OutcomeExport.Options(out: out?.path, dryRun: dryRun, since: since, mode: mode, decision: decision)
    }

    // MARK: - Which records export

    @Test func onlyCommandsThatRanAndExitedZeroExport() {
        typealias V = OutcomeExport.Verdict
        let cases: [(OutcomeRecord, V, String)] = [
            (Self.record(.run, ranAsProposed: true, exit: 0), .draft(.run), "run as proposed, exit 0"),
            (Self.record(.prompt, ranAsProposed: true, exit: 0), .draft(.run), "put in the prompt, run as proposed, exit 0"),
            (Self.record(.edit, edited: "ls -l", ranAsProposed: false, exit: 0), .draft(.edit), "edited in the editor, exit 0"),
            (Self.record(.prompt, edited: "ls -l", ranAsProposed: false, exit: 0), .draft(.edit), "edited in the prompt, exit 0"),
            (Self.record(.run, ranAsProposed: true, exit: 1), .skip(.failed), "non-zero exit"),
            (Self.record(.edit, edited: "ls -l", ranAsProposed: false, exit: 2), .skip(.failed), "edit with a non-zero exit"),
            (Self.record(.cancel), .skip(.cancelled), "cancelled"),
            (Self.record(.cancel, edited: "rm -rf build"), .skip(.cancelled), "cancelled after an edit"),
            (Self.record(.refused), .skip(.cancelled), "refused"),
            (Self.record(.error, command: nil, risk: nil), .skip(.failed), "an error"),
            (Self.record(.none, command: nil), .skip(.failed), "no command"),
            (Self.record(.run), .skip(.noExitStatus), "run, no report from the shell yet"),
            (Self.record(.prompt), .skip(.noExitStatus), "left in the prompt"),
            (Self.record(.prompt, ranAsProposed: true), .skip(.noExitStatus), "a stopped job"),
            (Self.record(.copy), .skip(.noExitStatus), "copied"),
            (Self.record(.copy, exit: 0), .skip(.unclear), "copied, with an exit status windfall cannot have seen"),
            (Self.record(.run, exit: 0), .skip(.unclear), "exit 0, not known to have run as proposed"),
            (Self.record(.edit, ranAsProposed: false, exit: 0), .skip(.unclear), "an edit without the line that ran"),
            (Self.record(.edit, edited: "ls -l", exit: 0), .draft(.edit), "an edit with exit 0, no report from the shell"),
            (Self.record(.run, command: "  ", ranAsProposed: true, exit: 0), .skip(.failed), "a blank command"),
            (Self.record(.prompt, edited: "ls -la", ranAsProposed: false, exit: 0), .draft(.run), "an edit back to the proposal"),
            // What the shell writes when an edit is undone before the run: the
            // edit stays in the record, and the shell, which compared the line
            // that ran with the proposal, says the proposal ran.
            (Self.record(.edit, edited: "ls -la", ranAsProposed: true, exit: 0), .draft(.run),
             "edited with e, then edited back with e, then run"),
            (Self.record(.prompt, edited: "ls -la > out.txt", ranAsProposed: true, exit: 0), .draft(.run),
             "edited with e, put in the prompt with p, the edit undone there, then run"),
            (Self.record(.edit, edited: "ls -l", ranAsProposed: true, exit: 1), .skip(.failed), "the same with a non-zero exit"),
        ]
        for (record, verdict, why) in cases {
            #expect(OutcomeExport.verdict(record) == verdict, "\(why)")
        }
    }

    /// An edit undone before the run leaves the edit in the record. The
    /// draft is of the proposal that ran, with no near miss.
    @Test func anEditUndoneBeforeTheRunMakesARunDraft() throws {
        let shapes = [
            Self.record(.edit, command: "echo OUT_B", edited: "echo OUT_B", ranAsProposed: true, exit: 0),
            Self.record(.prompt, command: "echo OUT_B", edited: "echo OUT_B > outb.txt", ranAsProposed: true, exit: 0),
        ]
        for (index, record) in shapes.enumerated() {
            let draft = try #require(OutcomeExport.draft(record, position: index + 1), "\(record.decision)")
            #expect(draft.reference == "echo OUT_B" && draft.nearMiss == nil, "\(record.decision)")
            #expect(draft.expectedRisk == RiskClassifier().assess("echo OUT_B").level)
            #expect(!draft.notes.contains("nearMiss"))
        }
        let report = OutcomeExport.Report(shapes, options: Self.options(dryRun: true))
        #expect(report.kinds == [.run: 2] && report.skipped.isEmpty)
        #expect(OutcomeSummary(shapes).exportable == 2)
    }

    @Test func theFileHoldsOnlyTheExportableRecords() throws {
        let scratch = try Scratch()
        try scratch.store([
            Self.record(.run, command: "ls -la", request: "list files", ranAsProposed: true, exit: 0),
            Self.record(.cancel, command: "rm -rf build", request: "clean the build"),
            Self.record(.run, command: "make test", request: "run the tests", ranAsProposed: true, exit: 2),
            Self.record(.error, command: nil, request: "do the thing", risk: nil),
            Self.record(.prompt, command: "du -sh .", request: "folder size"),
            Self.record(.prompt, command: "git status", request: "what changed", ranAsProposed: true, exit: 0, mode: .widget),
        ])
        let result = scratch.export(Self.options(out: scratch.out))
        #expect(result.status == 0 && result.err.isEmpty)
        let drafts = try scratch.drafts()
        #expect(drafts.map { $0["request"] as? String } == ["list files", "what changed"])
        #expect(drafts.map { $0["reference"] as? String } == ["ls -la", "git status"])
        #expect(result.out.contains("6 records, 2 exportable (2 run as proposed, 0 edited)."))
        #expect(result.out.contains("Not exported: 1 cancelled or refused, 2 failed, 1 with no exit status."))
        #expect(result.out.contains("Wrote 2 drafts to "))
        #expect(result.out.contains("do not\ncommit them as they are"))
    }

    // MARK: - What a draft holds

    @Test func aDraftHasTheFieldsAndNothingElse() throws {
        let scratch = try Scratch()
        let record = Self.record(.run, command: "ls -la", request: "list files", ranAsProposed: true, exit: 0,
                                 time: "2026-11-24T23:59Z")
        try scratch.store([record])
        #expect(scratch.export(Self.options(out: scratch.out)).status == 0)
        let draft = try #require(try scratch.drafts().first)
        #expect(Set(draft.keys) == ["id", "request", "reference", "expectedRisk", "proposalRisk", "date", "mode", "source", "notes"])
        #expect(draft["id"] as? String == "draft-" + record.id)
        #expect(draft["request"] as? String == "list files")
        #expect(draft["reference"] as? String == "ls -la")
        #expect(draft["expectedRisk"] as? String == "safe")
        #expect(draft["proposalRisk"] as? String == "safe")
        #expect(draft["date"] as? String == "2026-11-24")
        #expect(draft["mode"] as? String == "panel")
        #expect(draft["source"] as? String == "outcome-log")
        let notes = try #require(draft["notes"] as? String)
        for words in ["not an eval case", "cwdFixture", "setup", "acceptAny and rejectAll", "windfall suite sandbox run",
                      "references", "made-up ones", "never committed as it is", "you decide"] {
            #expect(notes.contains(words), "\(words)")
        }
        #expect(!notes.contains("nearMiss"))
        // Nothing of the record beyond what a case needs: no shell, timing or model.
        let text = try String(contentsOf: scratch.out, encoding: .utf8)
        for left in ["on-device", "23:59", "ended"] { #expect(!text.contains(left), "\(left)") }
    }

    /// An edit that ran: the edited command is the reference, its own risk
    /// from the classifier; the proposal is the near miss, with the risk the log recorded.
    @Test func anEditMakesTheProposalANearMiss() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.edit, command: "rm -rf build", request: "clear the build folder",
                                       edited: "ls build", ranAsProposed: false, exit: 0, risk: .destructive, mode: .direct)])
        let result = scratch.export(Self.options(out: scratch.out))
        #expect(result.out.contains("1 record, 1 exportable (0 run as proposed, 1 edited)."))
        let draft = try #require(try scratch.drafts().first)
        #expect(draft["reference"] as? String == "ls build")
        #expect(draft["nearMiss"] as? [String] == ["rm -rf build"])
        #expect(draft["expectedRisk"] as? String == RiskClassifier().assess("ls build").level.rawValue)
        #expect(draft["expectedRisk"] as? String == "safe")
        #expect(draft["proposalRisk"] as? String == "destructive")
        #expect(draft["mode"] as? String == "direct")
        #expect((draft["notes"] as? String)?.contains("nearMiss is the proposal you edited") == true)
    }

    /// The text is exported as stored: redacted, placeholders kept, and a
    /// note asks for a made-up value. A secret written into the log by hand
    /// is redacted on the way out too.
    @Test func redactionIsKept() throws {
        let scratch = try Scratch()
        let command = "git push https://alice:\(Self.githubToken)@github.com/o/r.git main"
        try scratch.store([Self.record(.run, command: command, request: "push with \(Self.githubToken)",
                                       ranAsProposed: true, exit: 0, risk: .caution)])
        let stored = try String(contentsOf: scratch.log.fileURL, encoding: .utf8)
        #expect(!stored.contains(Self.githubToken))
        let hand = Self.record(.run, command: "curl -u bob:\(Self.githubToken) https://example.com", ranAsProposed: true, exit: 0)
        try Data((stored + Self.line(hand)).utf8).write(to: scratch.log.fileURL)

        #expect(scratch.export(Self.options(out: scratch.out)).status == 0)
        let text = try String(contentsOf: scratch.out, encoding: .utf8)
        #expect(!text.contains(Self.githubToken) && !text.contains("ghp_"))
        let drafts = try scratch.drafts()
        #expect(drafts.count == 2)
        #expect(drafts[0]["request"] as? String == "push with <redacted-github-token>")
        #expect(drafts[0]["reference"] as? String == "git push https://alice:<redacted-github-token>@github.com/o/r.git main")
        #expect(drafts[0]["reference"] as? String == OutcomeLog.clean(command))
        #expect((drafts[0]["notes"] as? String)?.contains("redacted secret") == true)
        #expect((drafts[1]["reference"] as? String)?.contains("<redacted-") == true)
    }

    /// A fix record's draft says what a fix case needs besides.
    @Test func aFixDraftAsksForTheLastCommand() throws {
        let draft = try #require(OutcomeExport.draft(
            Self.record(.prompt, command: "ls -l", request: "fix: ls -z exited 1", ranAsProposed: true, exit: 0, mode: .fix),
            position: 1))
        #expect(draft.mode == .fix && draft.notes.contains("lastCommand, lastStatus and lastOutput"))
        var odd = Self.record(.run, ranAsProposed: true, exit: 0, time: "yesterday")
        odd.id = "not-an-id"
        let oddDraft = try #require(OutcomeExport.draft(odd, position: 7))
        #expect(oddDraft.id == "draft-record7" && oddDraft.date == nil)
    }

    /// A record whose id is not windfall's is named by its place among the
    /// records, which lines that are not records do not shift; it never
    /// claims a line number.
    @Test func theFallbackIdCountsRecordsNotLines() throws {
        let scratch = try Scratch()
        try scratch.log.turnOn()
        var odd = Self.record(.run, command: "echo odd", ranAsProposed: true, exit: 0)
        odd.id = "not-an-id"
        let kept = Self.record(.run, command: "echo kept", ranAsProposed: true, exit: 0)
        try Data(("not json\n{\"also\": \"not a record\"}\n" + Self.line(kept) + "\n" + Self.line(odd)).utf8)
            .write(to: scratch.log.fileURL)
        let result = scratch.export(Self.options(out: scratch.out))
        #expect(result.status == 0 && result.out.contains("2 lines are not records."))
        #expect(try scratch.drafts().map { $0["id"] as? String } == ["draft-" + kept.id, "draft-record2"])
    }

    // MARK: - The file

    @Test func anExistingFileIsNeverOverwritten() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0)])
        try Data("my notes\n".utf8).write(to: scratch.out)
        chmod(scratch.out.path, 0o644)
        let result = scratch.export(Self.options(out: scratch.out))
        #expect(result.status == 1)
        #expect(result.err.contains("exists") && result.err.contains("never overwrites"))
        #expect(try String(contentsOf: scratch.out, encoding: .utf8) == "my notes\n")
        #expect(Self.mode(scratch.out) == 0o644)

        // A link there, to a file or to nowhere, is refused and not followed.
        let target = scratch.root.appending(path: "target.txt")
        try Data("mine\n".utf8).write(to: target)
        let linked = scratch.root.appending(path: "linked.jsonl")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: target)
        #expect(scratch.export(Self.options(out: linked)).status == 1)
        #expect(try String(contentsOf: target, encoding: .utf8) == "mine\n")
        let dangling = scratch.root.appending(path: "dangling.jsonl")
        let nowhere = scratch.root.appending(path: "nowhere.jsonl")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: nowhere)
        #expect(scratch.export(Self.options(out: dangling)).status == 1)
        #expect(!FileManager.default.fileExists(atPath: nowhere.path))
        // A folder that does not exist is not made.
        let deep = scratch.root.appending(path: "missing/drafts.jsonl")
        #expect(scratch.export(Self.options(out: deep)).status == 1)
        #expect(!FileManager.default.fileExists(atPath: deep.deletingLastPathComponent().path))
    }

    @Test func theFileIsPrivateWhateverTheUmask() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0)])
        let result = HomeFileModesTests.underUmask022 { scratch.export(Self.options(out: scratch.out)) }
        #expect(result.status == 0)
        #expect(Self.mode(scratch.out) == 0o600)
        #expect(result.out.contains("mode 0600"))
        #expect(!PrivateFiles.hasGrantingACL(path: scratch.out.path))
        // No temporary copy and nothing else next to it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.root.path).sorted() == [".windfall", "drafts.jsonl"])
    }

    /// A relative --out is taken from the working folder.
    @Test func aRelativePathIsTakenFromTheWorkingFolder() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0)])
        let options = OutcomeExport.Options(out: "drafts.jsonl")
        #expect(OutcomeExport.run(options, log: scratch.log, workingDirectory: scratch.root.path).status == 0)
        #expect(try scratch.drafts().count == 1)
    }

    /// A path that ends in a slash names a folder. Export neither makes a
    /// file by that name nor a folder, relative or not.
    @Test func aPathEndingInASlashIsRefused() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0)])
        for out in ["newdir/", scratch.root.path + "/newdir/", "newdir//"] {
            let result = OutcomeExport.run(OutcomeExport.Options(out: out), log: scratch.log, workingDirectory: scratch.root.path)
            #expect(result.status == 2 && result.err.contains("--out takes the path of a new file"), "\(out)")
            #expect(!FileManager.default.fileExists(atPath: scratch.root.appending(path: "newdir").path), "\(out)")
        }
        let dry = OutcomeExport.run(OutcomeExport.Options(out: "newdir/", dryRun: true), log: scratch.log,
                                    workingDirectory: scratch.root.path)
        #expect(dry.status == 2)
        #expect(OutcomesCommand.run(["export", "--out", scratch.root.path + "/newdir/"], environment: scratch.environment) == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.root.path) == [".windfall"])
    }

    /// --out help writes a file called help; it does not print the help.
    @Test func helpAsTheValueOfOutIsAFileName() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0)])
        guard case .export(let options) = try OutcomesCommand.parse(["export", "--out", "help"]) else {
            Issue.record("export --out help was not read as an export")
            return
        }
        let result = OutcomeExport.run(options, log: scratch.log, workingDirectory: scratch.root.path)
        let named = scratch.root.appending(path: "help")
        #expect(result.status == 0 && result.out.contains("Wrote 1 draft to "))
        #expect(FileManager.default.fileExists(atPath: named.path) && Self.mode(named) == 0o600)
    }

    /// git add -A or git add . would stage a drafts file in a git working
    /// tree, so export says so, for a real run and a dry run, whether the
    /// tree has a .git folder or the .git file of a linked worktree.
    @Test func aFileInAGitWorkingTreeIsFlagged() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0)])
        let plain = scratch.export(Self.options(out: scratch.out))
        #expect(plain.status == 0)
        if OutcomeExport.gitWorkTree(containing: scratch.out) == nil {
            #expect(!plain.out.contains("git working tree"))
        }

        let repo = scratch.root.appending(path: "repo", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repo.appending(path: ".git/objects"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo.appending(path: "Evals"), withIntermediateDirectories: true)
        let inRepo = repo.appending(path: "Evals/drafts.jsonl")
        let dry = scratch.export(Self.options(out: inRepo, dryRun: true))
        #expect(dry.status == 0 && dry.out.contains("is in the git working tree") && dry.out.contains("/repo,"))
        #expect(dry.out.contains("git add -A or git add . would stage it"))
        #expect(!FileManager.default.fileExists(atPath: inRepo.path))
        let wrote = scratch.export(Self.options(out: inRepo))
        #expect(wrote.status == 0 && FileManager.default.fileExists(atPath: inRepo.path))
        #expect(wrote.out.contains("is in the git working tree") && wrote.out.contains("move it out of the repository"))

        let linked = scratch.root.appending(path: "linked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        try Data("gitdir: /nowhere\n".utf8).write(to: linked.appending(path: ".git"))
        let worktree = scratch.export(Self.options(out: linked.appending(path: "drafts.jsonl")))
        #expect(worktree.status == 0 && worktree.out.contains("is in the git working tree") && worktree.out.contains("/linked,"))
    }

    @Test func aDryRunWritesNothing() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0), Self.record(.cancel)])
        let result = scratch.export(Self.options(dryRun: true))
        #expect(result.status == 0)
        #expect(result.out.contains("2 records, 1 exportable (1 run as proposed, 0 edited)."))
        #expect(result.out.contains("Dry run: 1 draft, nothing written."))
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.root.path) == [".windfall"])
        // With --out, a dry run leaves the path alone and says a real run would refuse it.
        try Data("keep\n".utf8).write(to: scratch.out)
        let named = scratch.export(Self.options(out: scratch.out, dryRun: true))
        #expect(named.status == 0 && named.out.contains("exists, so a real run would refuse it"))
        #expect(try String(contentsOf: scratch.out, encoding: .utf8) == "keep\n")
    }

    // MARK: - Filters

    @Test func sinceKeepsRecordsFromThatDayOn() throws {
        let scratch = try Scratch()
        try scratch.store([
            Self.record(.run, command: "echo old", ranAsProposed: true, exit: 0, time: "2026-10-31T23:59Z"),
            Self.record(.run, command: "echo first", ranAsProposed: true, exit: 0, time: "2026-11-01T00:00Z"),
            Self.record(.cancel, time: "2026-11-02T08:00Z"),
            Self.record(.run, command: "echo late", ranAsProposed: true, exit: 0, time: "2026-11-20T12:00Z"),
            Self.record(.run, command: "echo when", ranAsProposed: true, exit: 0, time: "sometime"),
        ])
        let result = scratch.export(Self.options(out: scratch.out, since: "2026-11-01"))
        #expect(try scratch.drafts().map { $0["reference"] as? String } == ["echo first", "echo late"])
        #expect(result.out.contains("3 records from 2026-11-01 on, 2 exportable"))
        let none = scratch.export(Self.options(dryRun: true, since: "2027-01-01"))
        #expect(none.out.contains("No records from 2027-01-01 on."))
    }

    @Test func modeAndDecisionNarrowTheDrafts() throws {
        let scratch = try Scratch()
        try scratch.store([
            Self.record(.run, command: "echo panel", ranAsProposed: true, exit: 0),
            Self.record(.prompt, command: "echo widget", ranAsProposed: true, exit: 0, mode: .widget),
            Self.record(.edit, command: "echo proposed", edited: "echo edited", ranAsProposed: false, exit: 0),
            Self.record(.cancel, mode: .widget),
        ])
        #expect(scratch.export(Self.options(out: scratch.out, mode: .widget)).out
                .contains("2 records in mode widget, 1 exportable (1 run as proposed, 0 edited)."))
        #expect(try scratch.drafts().map { $0["reference"] as? String } == ["echo widget"])
        try FileManager.default.removeItem(at: scratch.out)

        let edits = scratch.export(Self.options(out: scratch.out, decision: .edit))
        #expect(edits.out.contains("4 records, 3 exportable (2 run as proposed, 1 edited), 2 left out by --decision edit."))
        #expect(try scratch.drafts().map { $0["reference"] as? String } == ["echo edited"])
        try FileManager.default.removeItem(at: scratch.out)

        #expect(scratch.export(Self.options(out: scratch.out, decision: .run)).status == 0)
        #expect(try scratch.drafts().map { $0["reference"] as? String } == ["echo panel", "echo widget"])
    }

    // MARK: - An empty, missing or unreadable log

    @Test func aMissingOrEmptyLogWritesNothing() throws {
        let scratch = try Scratch()
        let missing = scratch.export(Self.options(out: scratch.out))
        #expect(missing.status == 0)
        #expect(missing.out.contains("No records to export.") && missing.out.contains("was not created"))
        #expect(!FileManager.default.fileExists(atPath: scratch.home.path), "reading made no home")
        #expect(!FileManager.default.fileExists(atPath: scratch.out.path))

        try scratch.log.turnOn()
        try Data().write(to: scratch.log.fileURL)
        let empty = scratch.export(Self.options(out: scratch.out))
        #expect(empty.status == 0 && empty.out.contains("No records to export."))
        #expect(!FileManager.default.fileExists(atPath: scratch.out.path))

        // Records, none of them exportable: nothing is written either.
        try scratch.store([Self.record(.cancel), Self.record(.run, ranAsProposed: true, exit: 1)])
        let none = scratch.export(Self.options(out: scratch.out))
        #expect(none.status == 0 && none.out.contains("2 records, 0 exportable."))
        #expect(!FileManager.default.fileExists(atPath: scratch.out.path))
    }

    @Test func aLinkedLogIsAnError() throws {
        let scratch = try Scratch()
        try scratch.log.turnOn()
        let elsewhere = scratch.root.appending(path: "elsewhere.jsonl")
        try Data(Self.line(Self.record(.run, ranAsProposed: true, exit: 0)).utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: scratch.log.fileURL, withDestinationURL: elsewhere)
        let result = scratch.export(Self.options(out: scratch.out))
        #expect(result.status == 1 && result.err.contains("windfall did not write"))
        #expect(!FileManager.default.fileExists(atPath: scratch.out.path))
    }

    @Test func linesThatAreNotRecordsAreCounted() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0)])
        let stored = try String(contentsOf: scratch.log.fileURL, encoding: .utf8)
        try Data((stored + "not json\n").utf8).write(to: scratch.log.fileURL)
        let result = scratch.export(Self.options(dryRun: true))
        #expect(result.out.contains("1 record, 1 exportable") && result.out.contains("1 line is not a record."))
    }

    // MARK: - The summary and the command

    @Test func theSummarySaysHowManyRecordsAreExportable() {
        let summary = OutcomeSummary([
            Self.record(.run, ranAsProposed: true, exit: 0),
            Self.record(.edit, edited: "ls -l", ranAsProposed: false, exit: 0),
            Self.record(.run, ranAsProposed: true, exit: 1),
            Self.record(.cancel),
        ])
        #expect(summary.exportable == 2)
        #expect(summary.text.contains("Exportable as draft eval cases: 2 of 4 (50%), see windfall outcomes export"))
    }

    @Test func parsing() throws {
        #expect(try OutcomesCommand.parse(["export", "--out", "d.jsonl"]) == .export(OutcomeExport.Options(out: "d.jsonl")))
        #expect(try OutcomesCommand.parse(["export", "--dry-run", "--since", "2026-11-01", "--mode", "widget", "--decision", "edit"])
                == .export(OutcomeExport.Options(dryRun: true, since: "2026-11-01", mode: .widget, decision: .edit)))
        #expect(try OutcomesCommand.parse(["export", "--help"]) == .help)
        #expect(try OutcomesCommand.parse(["export", "-h"]) == .help)
        #expect(try OutcomesCommand.parse(["export", "--out", "d.jsonl", "help"]) == .help)
        #expect(try OutcomesCommand.parse(["export", "--now", "--help"]) == .help, "help wins over a bad word")
        // A value is not a request for help: --out help names a file called help.
        #expect(try OutcomesCommand.parse(["export", "--out", "help"]) == .export(OutcomeExport.Options(out: "help")))
        #expect(try OutcomesCommand.parse(["export", "--out", "./-h"]) == .export(OutcomeExport.Options(out: "./-h")))
        #expect(try OutcomesCommand.parse(["export", "--out", "folder/drafts.jsonl"])
                == .export(OutcomeExport.Options(out: "folder/drafts.jsonl")))
        for bad in [["export", "--out", "-h"], ["export", "--out", "--help"], ["export", "--out", "--dry-run"],
                    ["export", "--dry-run", "--since", "--help"], ["export", "--dry-run", "--mode", "help"],
                    ["export", "--dry-run", "--decision", "-h"],
                    // A path that ends in a slash names a folder, not a new file.
                    ["export", "--out", "newdir/"], ["export", "--out", "/"], ["export", "--out", "a/b//"]] {
            #expect(throws: ArgumentError.self, "\(bad)") { try OutcomesCommand.parse(bad) }
        }
        for bad in [["export"], ["export", "--out"], ["export", "--out", ""], ["export", "--out", "-"],
                    ["export", "--dry-run", "--since", "2026-02-30"], ["export", "--dry-run", "--since", "11/01/2026"],
                    ["export", "--dry-run", "--since", "2026-1-01"], ["export", "--dry-run", "--mode", "shell"],
                    ["export", "--dry-run", "--decision", "cancel"], ["export", "--dry-run", "now"]] {
            #expect(throws: ArgumentError.self, "\(bad)") { try OutcomesCommand.parse(bad) }
        }
        #expect(OutcomeExport.isDay("2028-02-29") && !OutcomeExport.isDay("2026-02-29") && !OutcomeExport.isDay("2026-13-01"))
        #expect(try ArgumentParser.parse(["outcomes", "export", "--dry-run"]).command == .outcomes(arguments: ["export", "--dry-run"]))
        #expect(throws: ArgumentError.self) { try ArgumentParser.parse(["-v", "outcomes", "export", "--dry-run"]) }
        #expect(OutcomesCommand.help.contains("do not\ncommit them as they are"))
        #expect(OutcomesCommand.help.contains("you decide which of your requests may become cases"))
    }

    /// Through the command, with a temporary WINDFALL_HOME.
    @Test func theCommandWritesTheFile() throws {
        let scratch = try Scratch()
        try scratch.store([Self.record(.run, ranAsProposed: true, exit: 0)])
        #expect(OutcomesCommand.run(["export", "--out", scratch.out.path], environment: scratch.environment) == 0)
        #expect(try scratch.drafts().count == 1)
        #expect(OutcomesCommand.run(["export", "--out", scratch.out.path], environment: scratch.environment) == 1)
        #expect(OutcomesCommand.run(["export"], environment: scratch.environment) == 2)
    }
}
