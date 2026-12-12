import Darwin
import Foundation
import WindfallApp
import WindfallKit

/// `windfall outcomes`: the opt-in, local-only outcome log (roadmap item 10).
/// See `OutcomeLog` for the file and `OutcomeDraft` for what is written when.
enum OutcomesCommand {
    enum Action: Sendable, Equatable {
        case on, off, status, summary, forget, help
        case show(last: Int)
        /// Draft eval cases from the records whose command ran (`OutcomeExport`).
        case export(OutcomeExport.Options)
        /// From the zsh integration: what became of a command it was given.
        case record(id: String, report: ShellReport)
    }

    /// What the zsh integration saw happen to a command it was given.
    enum ShellReport: Sendable, Equatable {
        /// The command ran. `exitStatus` is nil when the shell could not see
        /// it, as for a job stopped with Ctrl-Z. `changed` says the line that
        /// ran was an edit of the proposal; that line comes on stdin, never
        /// in the arguments.
        case ran(exitStatus: Int32?, changed: Bool)
        /// The command did not run: dropped from the prompt, replaced by an
        /// unrelated line, followed by another request, or cancelled in wf's
        /// editor. The line run instead, if any, is not sent.
        case cancelled
    }

    static let usage = "usage: windfall outcomes [on | off | status | show [--last N] | summary | export (--out PATH | --dry-run) | forget]"

    static func parse(_ words: [String]) throws -> Action {
        guard let first = words.first else { return .status }
        let rest = Array(words.dropFirst())
        switch first {
        case "on", "off", "status", "summary", "forget":
            guard rest.isEmpty else { throw ArgumentError(usage) }
            switch first {
            case "on": return .on
            case "off": return .off
            case "status": return .status
            case "summary": return .summary
            default: return .forget
            }
        case "show":
            if rest.isEmpty { return .show(last: 20) }
            guard rest.count == 2, rest[0] == "--last", let n = Int(rest[1]), n > 0 else {
                throw ArgumentError("usage: windfall outcomes show [--last N], N a positive number")
            }
            return .show(last: n)
        case "record":
            return try parseRecord(rest)
        case "export":
            if OutcomeExport.asksForHelp(rest) { return .help }
            return .export(try OutcomeExport.parse(rest))
        case "help", "--help", "-h":
            return .help
        default:
            throw ArgumentError(usage)
        }
    }

    static let recordUsage = "usage: windfall outcomes record --id ID [--exit STATUS] [--changed] | --id ID --cancelled"

    private static func parseRecord(_ words: [String]) throws -> Action {
        var id: String?
        var status: Int32?
        var exitGiven = false
        var changed = false
        var cancelled = false
        var index = 0
        while index < words.count {
            switch words[index] {
            case "--id" where index + 1 < words.count:
                id = words[index + 1]
                index += 1
            case "--exit" where index + 1 < words.count:
                exitGiven = true
                status = Int32(words[index + 1])
                index += 1
            case "--changed":
                changed = true
            case "--cancelled":
                cancelled = true
            default:
                throw ArgumentError(recordUsage)
            }
            index += 1
        }
        guard let id, OutcomeLog.isValidID(id) else { throw ArgumentError("outcomes record needs --id with 16 hex digits") }
        if exitGiven, status == nil { throw ArgumentError("outcomes record needs a number after --exit") }
        if cancelled {
            guard !exitGiven, !changed else { throw ArgumentError(recordUsage) }
            return .record(id: id, report: .cancelled)
        }
        return .record(id: id, report: .ran(exitStatus: status, changed: changed))
    }

    static func run(_ words: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> Int32 {
        let action: Action
        do {
            action = try parse(words)
        } catch {
            Output.err("windfall: \(error.localizedDescription)\n")
            return 2
        }
        let log = OutcomeLog(environment: environment)
        switch action {
        case .help:
            Output.out(help)
            return 0
        case .on:
            do {
                try log.turnOn()
            } catch {
                Output.err("windfall: could not turn the outcome log on: \(TerminalText.visible(error.localizedDescription))\n")
                return 1
            }
            Output.out(onText(log))
            return 0
        case .off:
            do {
                let wasOn = try log.turnOff()
                let count = log.load().records.count
                var text = wasOn ? "Outcome log off." : "The outcome log was already off."
                if count > 0 { text += " \(records(count)) stay in \(display(log.fileURL)); windfall outcomes forget deletes them." }
                Output.out(text + "\n")
                return 0
            } catch {
                Output.err("windfall: could not turn the outcome log off: \(TerminalText.visible(error.localizedDescription))\n")
                return 1
            }
        case .status:
            Output.out(status(log))
            return 0
        case .show(let last):
            let contents = log.load()
            if let problem = contents.problem {
                Output.err("windfall: \(TerminalText.visible(problem))\n")
                return 1
            }
            let style = TerminalStyle(enabled: isatty(STDOUT_FILENO) != 0 && (environment["NO_COLOR"] ?? "").isEmpty)
            Output.out(show(contents.records.suffix(last), style: style))
            return 0
        case .summary:
            let contents = log.load()
            if let problem = contents.problem {
                Output.err("windfall: \(TerminalText.visible(problem))\n")
                return 1
            }
            Output.out(OutcomeSummary(contents.records).text)
            return 0
        case .export(let options):
            let result = OutcomeExport.run(options, log: log, workingDirectory: FileManager.default.currentDirectoryPath)
            if !result.out.isEmpty { Output.out(result.out) }
            if !result.err.isEmpty { Output.err(result.err) }
            return result.status
        case .forget:
            do {
                let count = try log.forget()
                Output.out(count == 0 ? "Nothing to forget.\n" : "Deleted \(records(count)) from \(display(log.fileURL)).\n")
                return 0
            } catch {
                Output.err("windfall: could not delete \(display(log.fileURL)): \(TerminalText.visible(error.localizedDescription))\n")
                return 1
            }
        case .record(let id, let report):
            // Quiet: the zsh integration calls this in the background, only while the log is on.
            guard log.isOn else { return 0 }
            switch report {
            case .cancelled:
                _ = try? log.update(id: id) { $0.decision = .cancel }
            case .ran(let exitStatus, let changed):
                let line = changed ? readLine() : nil
                _ = try? log.update(id: id) { record in
                    record.exitStatus = exitStatus
                    record.ranAsProposed = !changed
                    if let line { record.edited = line }
                }
            }
            return 0
        }
    }

    /// The line that ran, from stdin, without its final line feed; at most
    /// 64 KB are read, more than a record keeps (`OutcomeLog.textLimit`).
    static func readLine() -> String? {
        guard Output.stdinHasData else { return nil }
        let data = FileHandle.standardInput.readData(ofLength: 64 * 1024)
        var text = String(decoding: data, as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }
        return text.isEmpty ? nil : text
    }

    // MARK: - Text

    static func records(_ count: Int) -> String {
        "\(count) record\(count == 1 ? "" : "s")"
    }

    /// A path with the home folder as ~, its control characters shown.
    static func display(_ url: URL) -> String {
        TerminalText.visible((url.path as NSString).abbreviatingWithTildeInPath)
    }

    static func onText(_ log: OutcomeLog) -> String {
        """
        Outcome log on. Each command windfall proposes adds a line to
          \(display(log.fileURL))
        with the request and the command (secrets redacted), the risk, what you
        chose, the exit status when known, the time to the minute and how long
        it took. It stays on this Mac, readable only by you, and keeps the
        newest \(OutcomeLog.defaultMaxRecords) lines. Lines that start with a space are not logged.

        windfall outcomes summary    rates by risk level and by mode
        windfall outcomes export     draft eval cases from commands that ran
        windfall outcomes off        stop logging
        windfall outcomes forget     delete the log

        """
    }

    static func status(_ log: OutcomeLog) -> String {
        let contents = log.load()
        var lines: [String] = []
        let count = contents.records.count
        if log.isOn {
            lines.append("Outcome log on: \(records(count)) in \(display(log.fileURL)).")
        } else {
            lines.append(count == 0 ? "Outcome log off. windfall outcomes on starts it."
                : "Outcome log off: \(records(count)) in \(display(log.fileURL)). windfall outcomes on starts it again.")
        }
        if let first = contents.records.first, let newest = contents.records.last {
            lines.append("From \(TerminalText.visible(first.time)) to \(TerminalText.visible(newest.time)).")
        }
        if contents.unreadable > 0 { lines.append("\(contents.unreadable) line\(contents.unreadable == 1 ? " is" : "s are") not records.") }
        if let problem = contents.problem { lines.append("windfall cannot read it: \(TerminalText.visible(problem))") }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Records, oldest first, separated by blank lines. Their text came from
    /// the model and the user, so control characters are shown, never sent.
    static func show<S: Sequence>(_ records: S, style: TerminalStyle = TerminalStyle(enabled: false)) -> String where S.Element == OutcomeRecord {
        var blocks: [String] = []
        for record in records {
            var head = [record.time, record.mode.rawValue]
            if let risk = record.risk { head.append(risk.rawValue) }
            var decision = record.decision.rawValue
            if let status = record.exitStatus { decision += ", exit \(status)" }
            if record.ranAsProposed == false { decision += ", changed" }
            if record.reask { decision += ", re-ask" }
            head.append(decision)
            var how: [String] = []
            if let source = record.source { how.append(source.rawValue) }
            if let attempts = record.attempts { how.append("\(attempts) attempt\(attempts == 1 ? "" : "s")") }
            if let errors = record.lintErrors, errors > 0 { how.append("\(errors) lint error\(errors == 1 ? "" : "s")") }
            how.append(String(format: "%.1f s", Double(record.latencyMs) / 1000))
            let header = TerminalText.visible(head.joined(separator: "  ") + "  (" + how.joined(separator: ", ") + ")")
            var entry = [style.dim(header), "  " + style.dim("request") + "  " + TerminalText.visible(record.request)]
            if let command = record.command { entry.append("  " + style.dim("command") + "  " + TerminalText.visible(command)) }
            if let edited = record.edited { entry.append("  " + style.dim("ran    ") + "  " + TerminalText.visible(edited)) }
            blocks.append(entry.joined(separator: "\n"))
        }
        return blocks.isEmpty ? "Nothing logged yet.\n" : blocks.joined(separator: "\n\n") + "\n"
    }

    static let help = """
        windfall outcomes: an opt-in log of what became of each proposal, kept on this Mac.

        Usage:
          windfall outcomes on           start logging (off by default)
          windfall outcomes off          stop logging; the log stays
          windfall outcomes status       on or off, and how many records
          windfall outcomes show [--last N]
                                         the newest N records (default 20)
          windfall outcomes summary      accept, edit and cancel rates by risk level
                                         and by mode, non-zero exits, re-asks, and
                                         how often an escalated proposal was accepted
          windfall outcomes export --out PATH [--since YYYY-MM-DD] [--mode MODE]
                                         [--decision run|edit]
                                         draft eval cases, one JSON line each, in a new
                                         file with mode 0600; --dry-run only counts them
          windfall outcomes forget       delete the log

        Each record holds the request and the command with secrets redacted, which
        model wrote it and in how many attempts, its risk, lint errors left, what
        you chose (run, edit, put in prompt, copy, cancel), the edited command, the
        exit status when known, whether you asked again within 60 s of a cancel,
        an edit or a failure in the same shell, the time to the minute, when the
        record was last written to the second, and how long it took. Cancelled and
        failed requests are kept too. With the zsh integration, what became of a
        command wf or Ctrl-G put in your prompt is recorded: run as proposed, run
        after an edit (the edited line is kept), or not run, which counts as a
        cancel. Lines that start with a space are not logged.
        The file is outcomes.jsonl in ~/.windfall (or WINDFALL_HOME), mode 0600,
        the newest 5000 lines.

        export makes a draft only from a command that ran and exited 0: run as
        proposed, or edited first, when your edit is the reference and the proposal
        a near miss. Cancelled and failed requests, and commands with no exit status,
        are counted, not exported. A draft holds the request and the command as the
        log stores them, secrets redacted, the classifier's risk for each, the day,
        the mode, and notes on what a reviewer must add: a fixture and its setup,
        patterns, references checked in the sandbox, and made-up names in place of
        your own paths and names. --since takes a UTC day, --mode panel, widget,
        direct, next or fix, and --decision run (as proposed) or edit. export never
        overwrites a file and sends nothing anywhere. Give --out a path outside any
        git repository, such as ~/windfall-drafts.jsonl; export says so when the
        file is in a git working tree, where git add -A would stage it.
        Drafts hold your own requests and commands. Keep them on this Mac and do not
        commit them as they are: a case made from one uses made-up names and a
        fixture, and you decide which of your requests may become cases.

        """
}

/// The numbers `windfall outcomes summary` prints.
struct OutcomeSummary {
    /// How a record counts in the rates.
    enum Bucket: Sendable, Equatable {
        case accept, edit, cancel
        /// Put in the prompt, with no word yet of whether it ran: outside the
        /// rates, counted on its own.
        case open
        /// No command, an error or a refusal: outside the rates.
        case other
    }

    /// Accept: run, or copied, as proposed; put in the prompt and run as
    /// proposed. Edit: changed in windfall's editor, or edited in the prompt
    /// and run. Cancel: no, in the panel or the editor, or left in the prompt
    /// and not run (the shell reports that as a cancel).
    static func bucket(_ record: OutcomeRecord) -> Bucket {
        switch record.decision {
        case .cancel: return .cancel
        case .none, .error, .refused: return .other
        case .edit: return .edit
        case .run, .copy: return record.edited != nil || record.ranAsProposed == false ? .edit : .accept
        case .prompt:
            if record.edited != nil || record.ranAsProposed == false { return .edit }
            return record.ranAsProposed == true ? .accept : .open
        }
    }

    struct Rates: Sendable, Equatable {
        var accept = 0, edit = 0, cancel = 0
        var total: Int { accept + edit + cancel }

        mutating func add(_ bucket: Bucket) {
            switch bucket {
            case .accept: accept += 1
            case .edit: edit += 1
            case .cancel: cancel += 1
            case .open, .other: break
            }
        }
    }

    let records: [OutcomeRecord]
    var byRisk: [(String, Rates)] = []
    var byMode: [(String, Rates)] = []
    var withExit = 0
    var nonZero = 0
    var reasks = 0
    var escalated = Rates()
    var noCommand = 0
    var errors = 0
    /// Put in the prompt with no known outcome.
    var open = 0
    /// Records `windfall outcomes export` would make a draft of.
    var exportable = 0

    init(_ records: [OutcomeRecord]) {
        self.records = records
        var risk: [RiskLevel: Rates] = [:]
        var mode: [OutcomeRecord.Mode: Rates] = [:]
        for record in records {
            let bucket = Self.bucket(record)
            let rated = bucket != .other && bucket != .open
            if let level = record.risk, rated { risk[level, default: Rates()].add(bucket) }
            if rated { mode[record.mode, default: Rates()].add(bucket) }
            if bucket == .open { open += 1 }
            if let status = record.exitStatus {
                withExit += 1
                if status != 0 { nonZero += 1 }
            }
            if record.reask { reasks += 1 }
            if record.source == .escalated { escalated.add(bucket) }
            if record.decision == .none { noCommand += 1 }
            if record.decision == .error { errors += 1 }
            if OutcomeExport.isExportable(record) { exportable += 1 }
        }
        byRisk = RiskLevel.allCases.compactMap { level in risk[level].map { (level.rawValue, $0) } }
        byMode = OutcomeRecord.Mode.allCases.compactMap { name in mode[name].map { (name.rawValue, $0) } }
    }

    static func percent(_ part: Int, of whole: Int) -> String {
        guard whole > 0 else { return "-" }
        return "\(Int((Double(part) * 100 / Double(whole)).rounded()))%"
    }

    static func share(_ part: Int, of whole: Int) -> String {
        "\(part) of \(whole) (\(percent(part, of: whole)))"
    }

    var text: String {
        guard let first = records.first, let last = records.last else { return "Nothing logged yet.\n" }
        var notes: [String] = []
        if noCommand > 0 { notes.append("\(noCommand) with no command") }
        if errors > 0 { notes.append("\(errors) error\(errors == 1 ? "" : "s")") }
        if open > 0 { notes.append("\(open) left in the prompt with no known outcome") }
        var lines = ["\(OutcomesCommand.records(records.count)) from \(TerminalText.visible(first.time)) to \(TerminalText.visible(last.time))"
            + (notes.isEmpty ? "." : " (" + notes.joined(separator: ", ") + ").")]
        for (title, rows) in [("By risk", byRisk), ("By mode", byMode)] where !rows.isEmpty {
            lines.append("")
            lines.append(title.padding(toLength: 14, withPad: " ", startingAt: 0) + "     n  accept    edit  cancel")
            for (name, rates) in rows {
                let cells = [rates.accept, rates.edit, rates.cancel].map { Self.percent($0, of: rates.total) }
                lines.append("  " + name.padding(toLength: 12, withPad: " ", startingAt: 0)
                    + String(rates.total).leftPadded(6) + cells.map { $0.leftPadded(8) }.joined())
            }
        }
        lines.append("")
        lines.append("Run commands that exited non-zero: \(Self.share(nonZero, of: withExit))")
        lines.append("Re-asked within 60 s: \(Self.share(reasks, of: records.count))")
        lines.append("Escalated proposals accepted: \(Self.share(escalated.accept, of: escalated.total))")
        lines.append("Exportable as draft eval cases: \(Self.share(exportable, of: records.count)), see windfall outcomes export")
        return lines.joined(separator: "\n") + "\n"
    }
}

private extension String {
    func leftPadded(_ width: Int) -> String {
        count >= width ? self : String(repeating: " ", count: width - count) + self
    }
}
