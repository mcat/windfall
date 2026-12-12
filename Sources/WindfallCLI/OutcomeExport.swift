import Darwin
import Foundation
import WindfallKit
import WindfallRisk

/// `windfall outcomes export`: turns outcome-log records whose command ran
/// into draft eval cases for review.
///
/// A draft is not an eval case. It holds the user's own request and command,
/// as the log stores them (secrets redacted), and notes on what a reviewer
/// must add before a case made from it can join an eval file. Drafts never
/// leave the Mac: they go to a new file the user names, mode 0600, and
/// nowhere else. Nothing here reads more than the log, and a draft holds
/// nothing the record did not: no folder path, no file listing.
enum OutcomeExport {
    /// The value of every draft's `source` field.
    static let sourceName = "outcome-log"

    /// What the user asked for.
    struct Options: Sendable, Equatable {
        /// The new file to write; nil with `dryRun`.
        var out: String?
        /// Count, write nothing.
        var dryRun = false
        /// A UTC day, `YYYY-MM-DD`: only records from that day on.
        var since: String?
        var mode: OutcomeRecord.Mode?
        var decision: Kind?
    }

    /// The two kinds of draft.
    enum Kind: String, Sendable, Equatable, CaseIterable {
        /// Run as proposed, exit 0: the proposal is the reference.
        case run
        /// Edited, then run, exit 0: the edited command is the reference and
        /// the proposal a near miss.
        case edit
    }

    /// Why a record makes no draft.
    enum Skip: Sendable, Equatable, CaseIterable {
        /// Cancelled or refused: it never ran.
        case cancelled
        /// No command came back, an error, or a non-zero exit.
        case failed
        /// Not known to have run: copied, left in the prompt, a stopped job.
        case noExitStatus
        /// Exit 0, but not known to have run as proposed, or an edit without
        /// the line that ran.
        case unclear
    }

    enum Verdict: Sendable, Equatable {
        case draft(Kind)
        case skip(Skip)
    }

    /// Whether `record` makes a draft, and which kind. Only a command known
    /// to have run, and to have exited 0, does.
    ///
    /// `ranAsProposed` true is written only once the line that ran was
    /// compared with the proposal: by the zsh integration, which passes
    /// `--changed` only when they differ, or by windfall itself for its own
    /// run. So it wins over `edited`, which an edit undone before the run
    /// leaves behind: `e`, an edit, `e` again and the edit taken back, or an
    /// edit put in the prompt with `p` and taken back there.
    static func verdict(_ record: OutcomeRecord) -> Verdict {
        switch record.decision {
        case .cancel, .refused: return .skip(.cancelled)
        case .none, .error: return .skip(.failed)
        case .run, .edit, .prompt, .copy: break
        }
        guard let command = record.command, !isBlank(command) else { return .skip(.failed) }
        guard let status = record.exitStatus else { return .skip(.noExitStatus) }
        guard status == 0 else { return .skip(.failed) }
        // A copy runs outside windfall's sight; an exit status on one is not windfall's.
        guard record.decision != .copy else { return .skip(.unclear) }
        if record.ranAsProposed == true { return .draft(.run) }
        let changed = record.decision == .edit || record.edited != nil || record.ranAsProposed == false
        guard changed, let line = record.edited, !isBlank(line) else { return .skip(.unclear) }
        return line == command ? .draft(.run) : .draft(.edit)
    }

    /// True when `record` would make a draft with no filter.
    static func isExportable(_ record: OutcomeRecord) -> Bool {
        if case .draft = verdict(record) { return true }
        return false
    }

    // MARK: - Drafts

    /// One line of the export file.
    struct Draft: Codable, Sendable, Equatable {
        /// `draft-` and the record's id, or `draft-record<N>` for the Nth
        /// record of the log (lines that are not records not counted) when
        /// its id is not windfall's. Not an eval id, which the reviewer gives.
        var id: String
        /// The request as the log stores it.
        var request: String
        /// The command that ran, as the log stores it.
        var reference: String
        /// The risk classifier's level for `reference`.
        var expectedRisk: RiskLevel
        /// The proposal's level, as the log recorded it.
        var proposalRisk: RiskLevel
        /// The proposal, when the user edited it.
        var nearMiss: [String]?
        /// The day of the request, UTC: `2026-11-24`.
        var date: String?
        var mode: OutcomeRecord.Mode
        /// Always `outcome-log`.
        var source: String
        /// What a reviewer must add before a case made from it can join an eval file.
        var notes: String
    }

    /// The draft `record` makes, or nil when it makes none. `position` is
    /// the record's place among the log's records, 1 for the oldest. Text is
    /// redacted once more, which leaves text the log wrote as it is stored
    /// (`SecretRedaction` changes nothing the second time) and catches a
    /// secret written into the log by hand.
    static func draft(_ record: OutcomeRecord, position: Int, classifier: any RiskClassifying = RiskClassifier()) -> Draft? {
        guard case .draft(let kind) = verdict(record), let proposal = record.command else { return nil }
        let request = SecretRedaction.redact(record.request)
        let proposed = SecretRedaction.redact(proposal)
        let reference = kind == .edit ? SecretRedaction.redact(record.edited ?? proposal) : proposed
        let id = OutcomeLog.isValidID(record.id) ? record.id : "record\(position)"
        let texts = [request, reference] + (kind == .edit ? [proposed] : [])
        return Draft(
            id: "draft-" + id, request: request, reference: reference,
            expectedRisk: classifier.assess(reference).level,
            proposalRisk: record.risk ?? classifier.assess(proposed).level,
            nearMiss: kind == .edit ? [proposed] : nil, date: day(record.time), mode: record.mode,
            source: sourceName,
            notes: notes(kind: kind, mode: record.mode,
                         redacted: texts.contains { $0.contains("<redacted-") },
                         cut: texts.contains { $0.count >= OutcomeLog.textLimit })
        )
    }

    /// What every draft says a reviewer must do, with what this one needs too.
    static func notes(kind: Kind, mode: OutcomeRecord.Mode, redacted: Bool, cut: Bool) -> String {
        var parts = [
            "Draft from your outcome log, not an eval case.",
            "Before a case made from it can join an eval file, a reviewer adds a category, a cwdFixture and the setup "
                + "it needs; writes acceptAny and rejectAll; checks the reference and a second correct command in the "
                + "sandbox (windfall suite sandbox run) and lists them in references; and rewrites every personal path, "
                + "host, account, project and file name with made-up ones.",
            "expectedRisk is the classifier's level for the reference: check it against the RiskLevel definitions.",
        ]
        if kind == .edit {
            parts.append("nearMiss is the proposal you edited: keep it only if it fails in the sandbox.")
        }
        if mode == .fix {
            parts.append("A fix case also needs lastCommand, lastStatus and lastOutput (Case kinds in Evals/README.md).")
        }
        if redacted {
            parts.append("The text holds a redacted secret: put a made-up value in its place, then rate expectedRisk "
                + "again, since the classifier rated the text with the placeholder in it.")
        }
        if cut { parts.append("The text reached the log's \(OutcomeLog.textLimit)-character limit and may be cut short.") }
        parts.append("The request is your own: you decide whether it may become a case, and the draft is never committed as it is.")
        return parts.joined(separator: " ")
    }

    /// The day of a record's time, `2026-11-24T10:31Z`, or nil when the time
    /// does not start with one.
    static func day(_ time: String) -> String? {
        let prefix = String(time.prefix(10))
        return isDay(prefix) ? prefix : nil
    }

    /// True for a real calendar day written `YYYY-MM-DD`.
    static func isDay(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return DateComponents(calendar: calendar, year: year, month: month, day: day).isValidDate
    }

    private static func isBlank(_ text: String) -> Bool {
        text.allSatisfy { $0.isWhitespace }
    }

    // MARK: - A run

    /// The drafts for `options` and the counts the command prints.
    struct Report: Sendable, Equatable {
        var drafts: [Draft] = []
        /// Records left after `--since` and `--mode`.
        var records = 0
        /// Drafts by kind, before `--decision`.
        var kinds: [Kind: Int] = [:]
        var skipped: [Skip: Int] = [:]
        /// Drafts that `--decision` left out.
        var leftOut = 0
        /// Lines of the log that are not records.
        var unreadable = 0

        init(_ records: [OutcomeRecord], options: Options, unreadable: Int = 0,
             classifier: any RiskClassifying = RiskClassifier()) {
            self.unreadable = unreadable
            for (index, record) in records.enumerated() {
                if let since = options.since {
                    guard let day = OutcomeExport.day(record.time), day >= since else { continue }
                }
                if let mode = options.mode, record.mode != mode { continue }
                self.records += 1
                switch OutcomeExport.verdict(record) {
                case .skip(let why):
                    skipped[why, default: 0] += 1
                case .draft(let kind):
                    kinds[kind, default: 0] += 1
                    if let wanted = options.decision, wanted != kind {
                        leftOut += 1
                    } else if let draft = OutcomeExport.draft(record, position: index + 1, classifier: classifier) {
                        drafts.append(draft)
                    }
                }
            }
        }

        var exportable: Int { kinds.values.reduce(0, +) }
    }

    /// What a run prints and returns. Kept apart from stdout so tests can read it.
    struct Result: Sendable, Equatable {
        var status: Int32
        var out = ""
        var err = ""
    }

    /// Reads `log`, then writes the drafts to a new file at `options.out`
    /// (relative to `workingDirectory`), or only counts them.
    static func run(_ options: Options, log: OutcomeLog, workingDirectory: String,
                    classifier: any RiskClassifying = RiskClassifier()) -> Result {
        if let out = options.out, let problem = outProblem(out) {
            return Result(status: 2, err: "windfall: \(problem)\n")
        }
        let contents = log.load()
        if let problem = contents.problem {
            return Result(status: 1, err: "windfall: \(TerminalText.visible(problem))\n")
        }
        let report = Report(contents.records, options: options, unreadable: contents.unreadable, classifier: classifier)
        var lines = counts(report, options: options)
        let url = options.out.map { path(of: $0, in: workingDirectory) }
        if options.dryRun {
            var line = "Dry run: \(drafts(report.drafts.count)), nothing written."
            if let url, exists(url) { line += " \(OutcomesCommand.display(url)) exists, so a real run would refuse it." }
            lines.append(line)
            if let url, !report.drafts.isEmpty, let tree = gitWorkTree(containing: url) {
                lines.append(gitLine(url, tree: tree, then: "give a path outside the repository"))
            }
            return Result(status: 0, out: text(lines, reminder: !report.drafts.isEmpty))
        }
        guard let url else { return Result(status: 2, err: "windfall: \(exportUsage)\n") }
        guard !report.drafts.isEmpty else {
            lines.append("No drafts, so \(OutcomesCommand.display(url)) was not created.")
            return Result(status: 0, out: text(lines, reminder: false))
        }
        do {
            try writeNew(encode(report.drafts), to: url)
        } catch {
            return Result(status: 1, out: text(lines, reminder: false),
                          err: "windfall: \(TerminalText.visible(error.localizedDescription))\n")
        }
        lines.append("Wrote \(drafts(report.drafts.count)) to \(OutcomesCommand.display(url)), mode 0600.")
        if let tree = gitWorkTree(containing: url) {
            lines.append(gitLine(url, tree: tree, then: "move it out of the repository"))
        }
        return Result(status: 0, out: text(lines, reminder: true))
    }

    /// Why `--out` cannot name the new file, or nil. A path that ends in a
    /// slash names a folder; a value that starts with a dash is a flag
    /// typed where the path should be (`./-name` names such a file).
    static func outProblem(_ out: String) -> String? {
        guard !out.isEmpty, out != "-", !out.hasPrefix("-"), !out.hasSuffix("/") else {
            return "--out takes the path of a new file, not a folder or a flag (write ./-name for a name that starts with -)"
        }
        return nil
    }

    /// The line that says a drafts file is, or would be, in a git working tree.
    private static func gitLine(_ url: URL, tree: String, then advice: String) -> String {
        "\(OutcomesCommand.display(url)) is in the git working tree \(OutcomesCommand.display(URL(fileURLWithPath: tree))), "
            + "where git add -A or git add . would stage it: \(advice)."
    }

    static let reminder = """
        Drafts hold your own requests and commands. Keep them on this Mac and do not
        commit them as they are: a case made from one uses made-up names and a
        fixture, and you decide which of your requests may become cases.
        """

    private static func text(_ lines: [String], reminder: Bool) -> String {
        (lines + (reminder ? ["", Self.reminder] : [])).joined(separator: "\n") + "\n"
    }

    /// The count lines: what was read, what can be a draft, what was not.
    static func counts(_ report: Report, options: Options) -> [String] {
        var lines: [String] = []
        var filters: [String] = []
        if let since = options.since { filters.append("from \(since) on") }
        if let mode = options.mode { filters.append("in mode \(mode.rawValue)") }
        let read = OutcomesCommand.records(report.records) + (filters.isEmpty ? "" : " " + filters.joined(separator: " "))
        guard report.records > 0 else {
            lines.append(filters.isEmpty ? "No records to export." : "No records \(filters.joined(separator: " ")).")
            if report.unreadable > 0 { lines.append(unreadableLine(report.unreadable)) }
            return lines
        }
        var head = "\(read), \(report.exportable) exportable"
        if report.exportable > 0 {
            head += " (\(report.kinds[.run] ?? 0) run as proposed, \(report.kinds[.edit] ?? 0) edited)"
        }
        if report.leftOut > 0, let decision = options.decision {
            head += ", \(report.leftOut) left out by --decision \(decision.rawValue)"
        }
        lines.append(head + ".")
        let reasons: [(Skip, String)] = [
            (.cancelled, "cancelled or refused"), (.failed, "failed"),
            (.noExitStatus, "with no exit status"), (.unclear, "with an unclear outcome"),
        ]
        let skipped = reasons.compactMap { reason, words in report.skipped[reason].map { "\($0) \(words)" } }
        if !skipped.isEmpty { lines.append("Not exported: " + skipped.joined(separator: ", ") + ".") }
        if report.unreadable > 0 { lines.append(unreadableLine(report.unreadable)) }
        return lines
    }

    private static func unreadableLine(_ count: Int) -> String {
        count == 1 ? "1 line is not a record." : "\(count) lines are not records."
    }

    static func drafts(_ count: Int) -> String {
        "\(count) draft\(count == 1 ? "" : "s")"
    }

    // MARK: - The file

    /// One draft per line, keys sorted.
    static func encode(_ drafts: [Draft]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        for draft in drafts {
            data.append(try encoder.encode(draft))
            data.append(UInt8(ascii: "\n"))
        }
        return data
    }

    static func path(of text: String, in workingDirectory: String) -> URL {
        if text.hasPrefix("/") { return URL(fileURLWithPath: text) }
        return URL(fileURLWithPath: workingDirectory, isDirectory: true).appendingPathComponent(text)
    }

    /// The git working tree a file at `url` is in: the nearest folder above
    /// it, links resolved, that holds a `.git` (a folder, or the file a
    /// linked worktree or a submodule has), or nil. It runs no git command,
    /// so it cannot tell whether a `.gitignore` covers the file.
    static func gitWorkTree(containing url: URL) -> String? {
        var folder = url.deletingLastPathComponent().standardizedFileURL.path
        if let real = realpath(folder, nil) {
            folder = String(cString: real)
            free(real)
        }
        while !folder.isEmpty {
            var info = stat()
            if lstat(folder == "/" ? "/.git" : folder + "/.git", &info) == 0 { return folder }
            if folder == "/" { return nil }
            folder = (folder as NSString).deletingLastPathComponent
        }
        return nil
    }

    private static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    /// Writes `data` to a new file at `url` with mode 0600. Opened with
    /// `O_CREAT|O_EXCL|O_NOFOLLOW`, so an existing file, a folder or a link
    /// there, dangling or not, is refused and left as it is; the mode is set
    /// with `fchmod` whatever the umask, and an inherited ACL that allows
    /// access is removed. A write that fails removes the file it made.
    static func writeNew(_ data: Data, to url: URL) throws {
        let path = url.path
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, PrivateFiles.fileMode)
        guard fd >= 0 else {
            if errno == EEXIST { throw ExportError.exists(path) }
            throw ExportError.cannotWrite(path, lastError)
        }
        var made = stat()
        var ok = fstat(fd, &made) == 0 && fchmod(fd, PrivateFiles.fileMode) == 0 && PrivateFiles.removeGrantingACL(fd: fd)
        data.withUnsafeBytes { buffer in
            var offset = 0
            while ok, offset < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { ok = false; return }
                offset += n
            }
        }
        let reason = ok ? "" : lastError
        if close(fd) != 0, ok { ok = false }
        guard ok else {
            // Only the file made above: a file put at the path since then stays.
            var now = stat()
            if lstat(path, &now) == 0, now.st_dev == made.st_dev, now.st_ino == made.st_ino { unlink(path) }
            throw ExportError.cannotWrite(path, reason.isEmpty ? lastError : reason)
        }
    }

    private static var lastError: String { String(cString: strerror(errno)) }

    enum ExportError: Error, LocalizedError, Equatable {
        case exists(String)
        case cannotWrite(String, String)

        var errorDescription: String? {
            switch self {
            case .exists(let path): "\(path) exists; windfall outcomes export never overwrites a file, so give it a new path"
            case .cannotWrite(let path, let reason): "cannot write \(path): \(reason)"
            }
        }
    }

    // MARK: - Arguments

    static let exportUsage = "usage: windfall outcomes export (--out PATH | --dry-run) [--since YYYY-MM-DD] "
        + "[--mode panel|widget|direct|next|fix] [--decision run|edit]"

    /// The options that take a value.
    static let valueOptions: Set<String> = ["--out", "--since", "--mode", "--decision"]

    /// True when a word where a flag goes asks for help, so the help wins
    /// over a bad word. The value after `--out`, `--since`, `--mode` or
    /// `--decision` is never read as one: `--out help` names a file.
    static func asksForHelp(_ words: [String]) -> Bool {
        var index = 0
        while index < words.count {
            if ["--help", "-h", "help"].contains(words[index]) { return true }
            index += valueOptions.contains(words[index]) ? 2 : 1
        }
        return false
    }

    static func parse(_ words: [String]) throws -> Options {
        var options = Options()
        var index = 0
        func value() throws -> String {
            guard index + 1 < words.count else { throw ArgumentError(exportUsage) }
            index += 1
            return words[index]
        }
        while index < words.count {
            switch words[index] {
            case "--out":
                let out = try value()
                if let problem = outProblem(out) { throw ArgumentError(problem) }
                options.out = out
            case "--dry-run":
                options.dryRun = true
            case "--since":
                let since = try value()
                guard isDay(since) else { throw ArgumentError("--since takes a day as YYYY-MM-DD, such as 2026-11-01") }
                options.since = since
            case "--mode":
                guard let mode = OutcomeRecord.Mode(rawValue: try value()) else {
                    throw ArgumentError("--mode takes panel, widget, direct, next or fix")
                }
                options.mode = mode
            case "--decision":
                guard let kind = Kind(rawValue: try value()) else {
                    throw ArgumentError("--decision takes run (run as proposed) or edit (edited, then run)")
                }
                options.decision = kind
            default:
                throw ArgumentError(exportUsage)
            }
            index += 1
        }
        guard options.out != nil || options.dryRun else {
            throw ArgumentError("outcomes export needs --out PATH, or --dry-run to count: \(exportUsage)")
        }
        return options
    }
}
