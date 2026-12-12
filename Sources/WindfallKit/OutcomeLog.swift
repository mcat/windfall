import Darwin
import Foundation

/// One proposal and what became of it: a line of `outcomes.jsonl`, the
/// opt-in outcome log that `windfall outcomes on` starts (roadmap item 10).
///
/// The request, the command and an edited command are stored with their
/// secrets redacted (`SecretRedaction`) and cut to `OutcomeLog.textLimit`
/// characters; `OutcomeLog` does both on every write, so no caller can
/// store a secret by forgetting to. The request time is UTC to the minute;
/// the end time, which the re-ask rule needs, is UTC to the second.
public struct OutcomeRecord: Codable, Sendable, Hashable {
    /// The format of a line. Raised when a field changes meaning.
    public static let currentVersion = 1

    /// Where the proposal was made.
    public enum Mode: String, Codable, Sendable, CaseIterable {
        /// The panel of the zsh `wf` function (`windfall --emit`).
        case panel
        /// Ctrl-G with a request typed: the command goes into the prompt.
        case widget
        /// `windfall "request"`, which runs the command itself.
        case direct
        /// The command a `wf ?` answer suggested on its Next line.
        case next
        /// Ctrl-G's fix for the failed last command (`--fix`).
        case fix
    }

    /// Which model the final command came from.
    public enum Source: String, Codable, Sendable, CaseIterable {
        case onDevice = "on-device"
        /// The remote model, asked first (`--remote`, or `"escalate": "always"`).
        case remote
        /// The remote model, after the on-device attempts still had errors.
        case escalated
        /// A recipe offered without a model call (`exactMatchShortcut` or
        /// `rankOneFallback`, both off in production).
        case recipe
    }

    /// What the user did with the proposal, or why there was none.
    public enum Decision: String, Codable, Sendable, CaseIterable {
        /// Approved as proposed: run by windfall, or by the shell (`wf`, Enter).
        case run
        /// Changed in windfall's editor, then approved.
        case edit
        /// Put in the prompt: `p` in the panel, or Ctrl-G. The shell later
        /// says whether the line that ran was the proposal (`ranAsProposed`).
        case prompt
        case copy
        case cancel
        /// The approval policy would not run it.
        case refused
        /// No command came back: a fix that was the failed command itself.
        case none
        /// The model or the setup failed.
        case error
    }

    /// `currentVersion` when the line was written.
    public var version: Int
    /// Random, 16 lowercase hex digits; the zsh integration names it when it
    /// reports what happened to a command it was given.
    public var id: String
    /// When the request was made, UTC to the minute: `2026-11-24T10:31Z`.
    public var time: String
    public var mode: Mode
    /// The request, redacted.
    public var request: String
    /// The proposed command, redacted. Nil when there was none.
    public var command: String?
    public var source: Source?
    /// How many times a generator was asked for a command.
    public var attempts: Int?
    public var risk: RiskLevel?
    /// Lint errors the final command still had.
    public var lintErrors: Int?
    public var decision: Decision
    /// The edited command, redacted: an edit in windfall's editor, or an
    /// edit of the proposal run from the prompt. A line that replaced the
    /// proposal outright is not stored; the record is then a cancel.
    public var edited: String?
    /// True when the command that ran was the proposal, false when it was
    /// edited; nil while nothing is known to have run.
    public var ranAsProposed: Bool?
    /// The exit status, when windfall or the zsh integration saw it.
    public var exitStatus: Int32?
    /// A new request within `OutcomeLog.reaskWindow` of the previous proposal's
    /// cancel, edit or non-zero exit in the same shell (`OutcomeLog.isReask`).
    public var reask: Bool
    /// Milliseconds from the request to the proposal (or to the failure).
    public var latencyMs: Int
    /// When the record was last written, UTC to the second: the user's
    /// choice, or the shell's report of how the command ended.
    public var ended: String?
    /// The process id of the shell that made the request (windfall's
    /// parent), so a re-ask counts only within one shell.
    public var shell: Int32?

    enum CodingKeys: String, CodingKey {
        case version, id, time, mode, request, command, source, attempts, risk, lintErrors
        case decision, edited, ranAsProposed, reask, latencyMs, ended, shell
        case exitStatus = "exit"
    }

    public init(
        id: String, time: String, mode: Mode, request: String, command: String? = nil,
        source: Source? = nil, attempts: Int? = nil, risk: RiskLevel? = nil, lintErrors: Int? = nil,
        decision: Decision, edited: String? = nil, ranAsProposed: Bool? = nil, exitStatus: Int32? = nil,
        reask: Bool = false, latencyMs: Int, ended: String? = nil, shell: Int32? = nil,
        version: Int = OutcomeRecord.currentVersion
    ) {
        self.version = version
        self.id = id
        self.time = time
        self.mode = mode
        self.request = request
        self.command = command
        self.source = source
        self.attempts = attempts
        self.risk = risk
        self.lintErrors = lintErrors
        self.decision = decision
        self.edited = edited
        self.ranAsProposed = ranAsProposed
        self.exitStatus = exitStatus
        self.reask = reask
        self.latencyMs = latencyMs
        self.ended = ended
        self.shell = shell
    }

    /// True when the next request soon after this one counts as asking again:
    /// it was cancelled or edited, or it exited non-zero.
    public var endedBadly: Bool {
        decision == .cancel || decision == .edit || edited != nil || (exitStatus.map { $0 != 0 } ?? false)
    }

    /// The record with its text redacted and cut, as it is stored.
    public func cleaned() -> OutcomeRecord {
        var out = self
        out.request = OutcomeLog.clean(request)
        out.command = command.map(OutcomeLog.clean)
        out.edited = edited.map(OutcomeLog.clean)
        return out
    }
}

/// The opt-in outcome log: `outcomes.jsonl` in the windfall home, one
/// `OutcomeRecord` per proposal, while the marker file `outcomes-on` exists.
///
/// Off by default. `windfall outcomes on` writes the marker and `off`
/// removes it; `config.json` is never touched. Nothing here sends anything
/// anywhere: the log is for the user's own `windfall outcomes summary`.
///
/// Files, as for personal history (`PrivateFiles`): the log is replaced
/// through a 0600 temporary file and a rename, under `outcomes.jsonl.lock`
/// from the read to the write, so two shells that write at once both keep
/// their line. Every write checks the marker under the lock, so a proposal
/// still open when the log is turned off writes nothing. The log is read
/// without following a link, and a log that is a link, has a second name,
/// or is not yours is left alone (`PrivateFileError.notWindfalls`). In a
/// home not called `.windfall`, a log with lines that are not records, or
/// an `outcomes-on` windfall did not write, is someone else's and is left
/// alone too (`OutcomeLogError.notWindfalls`). The newest `maxRecords`
/// lines are kept.
public struct OutcomeLog: Sendable {
    public static let fileName = "outcomes.jsonl"
    /// The marker file whose presence turns the log on.
    public static let markerName = "outcomes-on"
    /// Lines kept, newest last.
    public static let defaultMaxRecords = 5000
    /// Seconds after a cancel, an edit or a non-zero exit in which a new request is a re-ask.
    public static let reaskWindow: TimeInterval = 60
    /// How many of the newest lines the re-ask rule reads to find the
    /// previous proposal's end; one that ended within `reaskWindow` is among them.
    static let reaskLookback = 64
    /// Characters kept of the request, the command and an edited command, after redaction.
    public static let textLimit = 4000
    /// Set by the zsh integration on the windfall calls whose outcome it will
    /// report: the record's id, or `privateLine` for a line that starts with a space.
    public static let idEnvironmentKey = "WINDFALL_OUTCOME_ID"
    /// The value of `idEnvironmentKey` that keeps a proposal out of the log.
    public static let privateLine = "private"

    /// The windfall home the log lives in.
    public let home: URL
    public let maxRecords: Int

    public init(home: URL, maxRecords: Int = OutcomeLog.defaultMaxRecords) {
        self.home = home
        self.maxRecords = max(1, maxRecords)
    }

    /// The log in the windfall home `environment` names (`WindfallDirectory`).
    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.init(home: WindfallDirectory.url(environment: environment))
    }

    public var fileURL: URL { home.appendingPathComponent(Self.fileName) }
    public var markerURL: URL { home.appendingPathComponent(Self.markerName) }
    /// The lock every write holds: `outcomes.jsonl.lock`.
    public var lockURL: URL { home.appendingPathComponent(Self.fileName + ".lock") }

    // MARK: - On and off

    /// True while the marker is there as windfall writes it (`isMarker`). A
    /// link, a folder, a file with content or a second name is not the marker.
    public var isOn: Bool {
        var info = stat()
        return lstat(markerURL.path, &info) == 0 && Self.isMarker(info)
    }

    /// True for the marker as `turnOn` writes it: an empty regular file of
    /// yours with one name.
    static func isMarker(_ info: stat) -> Bool {
        PrivateFiles.isPlainFileOfYours(info) && info.st_size == 0
    }

    /// Writes the empty marker (mode 0600, never through a link), making the
    /// home ready first. In a home not called `.windfall`, an `outcomes-on`
    /// that is not the marker is someone else's: it is left alone and
    /// `PrivateFileError.notWindfalls` is thrown.
    public func turnOn() throws {
        try PrivateFiles.prepareHome(home)
        var info = stat()
        if !PrivateFiles.isWindfallsOwn(home: home), lstat(markerURL.path, &info) == 0, !Self.isMarker(info) {
            throw PrivateFileError.notWindfalls(markerURL.path)
        }
        try PrivateFiles.write(Data(), to: markerURL)
    }

    /// Removes the marker. False when there was none. In a `.windfall` home
    /// a file or a link there goes; in any other home only the marker does
    /// (`isMarker`). Anything else is not windfall's and is left alone.
    @discardableResult
    public func turnOff() throws -> Bool {
        let path = markerURL.path
        var info = stat()
        guard lstat(path, &info) == 0 else {
            guard errno == ENOENT else { throw PrivateFileError.cannotWrite(path, Self.lastError) }
            return false
        }
        let kind = info.st_mode & S_IFMT
        let windfalls = PrivateFiles.isWindfallsOwn(home: home) ? kind == S_IFREG || kind == S_IFLNK : Self.isMarker(info)
        guard windfalls else { throw PrivateFileError.notWindfalls(path) }
        guard unlink(path) == 0 || errno == ENOENT else { throw PrivateFileError.cannotWrite(path, Self.lastError) }
        return true
    }

    // MARK: - Writing

    /// Adds `record`, redacted and cut, ended at `endedAt`, with its `reask`
    /// flag set from the record that ended last in the same shell
    /// (`isReask`): `requestedAt` is when its request was made. Keeps the
    /// newest `maxRecords` lines. False, with nothing written, when the log
    /// is off, which is checked again under the lock: a proposal still open
    /// when the user ran `windfall outcomes off` leaves no line.
    @discardableResult
    public func append(_ record: OutcomeRecord, requestedAt: Date, endedAt: Date = Date()) throws -> Bool {
        guard isOn else { return false }
        try PrivateFiles.prepareHome(home)
        let lock = try PrivateFiles.lock(lockURL)
        defer { lock.release() }
        guard isOn else { return false }
        var lines = try readForRewrite()
        var line = record.cleaned()
        line.ended = Self.second(endedAt)
        let previous = Self.lastEnded(lines, shell: record.shell)
        line.reask = Self.isReask(previous: previous?.record, previousAt: previous?.ended, requestedAt: requestedAt)
        lines.append(try Self.encode(line))
        if lines.count > maxRecords { lines.removeFirst(lines.count - maxRecords) }
        try write(lines)
        return true
    }

    /// Changes the newest record with `id`, sets its end to `at`, then stores
    /// it redacted and cut. False when the log is off (checked under the
    /// lock), missing, or has no such record; nothing is written then.
    @discardableResult
    public func update(id: String, at: Date = Date(), _ change: (inout OutcomeRecord) -> Void) throws -> Bool {
        var info = stat()
        guard isOn, lstat(fileURL.path, &info) == 0 else { return false }
        let lock = try PrivateFiles.lock(lockURL)
        defer { lock.release() }
        guard isOn else { return false }
        var lines = try readForRewrite()
        for index in lines.indices.reversed() {
            guard var record = Self.decode(lines[index]), record.id == id else { continue }
            change(&record)
            record.id = id
            record.ended = Self.second(at)
            lines[index] = try Self.encode(record.cleaned())
            try write(lines)
            return true
        }
        return false
    }

    /// Deletes the log and returns how many records it held, with any
    /// temporary copy a killed write left (`.outcomes.jsonl.<pid>.tmp`, a
    /// regular file of yours with one name). Takes the same care as a write:
    /// a link or someone else's file is left alone.
    @discardableResult
    public func forget() throws -> Int {
        var info = stat()
        guard lstat(fileURL.path, &info) == 0 || !leftovers().isEmpty else { return 0 }
        let lock = try PrivateFiles.lock(lockURL)
        defer { lock.release() }
        let count = try readForRewrite().count
        guard unlink(fileURL.path) == 0 || errno == ENOENT else {
            throw PrivateFileError.cannotWrite(fileURL.path, Self.lastError)
        }
        // Under the lock no write is under way, so every copy left is stale.
        for path in leftovers() where lstat(path, &info) == 0 && PrivateFiles.isPlainFileOfYours(info) {
            unlink(path)
        }
        return count
    }

    /// The paths of `PrivateFiles.write`'s temporary copies of the log:
    /// `.outcomes.jsonl.<pid>.tmp`.
    private func leftovers() -> [String] {
        let prefix = "." + Self.fileName + "."
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: home.path) else { return [] }
        return names.filter { name in
            guard name.hasPrefix(prefix), name.hasSuffix(".tmp") else { return false }
            let pid = name.utf8.dropFirst(prefix.utf8.count).dropLast(4)
            return !pid.isEmpty && pid.allSatisfy { (48...57).contains($0) }
        }.map { home.appendingPathComponent($0).path }
    }

    // MARK: - Reading

    /// What `load` found.
    public struct Contents: Sendable {
        /// The readable records, oldest first.
        public var records: [OutcomeRecord] = []
        /// Lines that are not records.
        public var unreadable = 0
        /// Why the log could not be read at all, such as a link at its path.
        public var problem: String?
    }

    /// Every readable record, oldest first. A missing log is an empty one. A
    /// log of only records, and a `.windfall` home, that an older copy left
    /// readable by others are tightened on the way, as `HistoryLog.load` does.
    public func load() -> Contents {
        var out = Contents()
        do {
            guard let data = try readFile() else { return out }
            for line in Self.lines(data) {
                if let record = Self.decode(line) { out.records.append(record) } else { out.unreadable += 1 }
            }
        } catch {
            out.problem = error.localizedDescription
            return out
        }
        if out.unreadable == 0, !out.records.isEmpty {
            PrivateFiles.tightenHome(home)
            PrivateFiles.tighten(file: fileURL)
        }
        return out
    }

    /// The lines of the log as stored, for a rewrite under the lock. Throws
    /// when the log is not windfall's to rewrite.
    private func readForRewrite() throws -> [Data] {
        guard let data = try readFile() else { return [] }
        let lines = Self.lines(data)
        if !PrivateFiles.isWindfallsOwn(home: home) {
            let unreadable = lines.filter { Self.decode($0) == nil }.count
            if unreadable > 0 { throw OutcomeLogError.notWindfalls(fileURL.path, lines: unreadable) }
        }
        return lines
    }

    /// The log's bytes, read without following a link, or nil when there is
    /// no log. Throws for anything but a regular file of yours with one name
    /// (`PrivateFiles.isPlainFileOfYours`).
    private func readFile() throws -> Data? {
        let path = fileURL.path
        // O_NONBLOCK: a FIFO someone left there must not hang the read before fstat refuses it.
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            if errno == ELOOP { throw PrivateFileError.notWindfalls(path) }
            throw PrivateFileError.cannotWrite(path, Self.lastError)
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, PrivateFiles.isPlainFileOfYours(info) else { throw PrivateFileError.notWindfalls(path) }
        return try FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() ?? Data()
    }

    private func write(_ lines: [Data]) throws {
        var data = Data()
        for line in lines {
            data.append(line)
            data.append(UInt8(ascii: "\n"))
        }
        // Requests and commands, redacted: mode 0600, never through a link.
        try PrivateFiles.write(data, to: fileURL)
    }

    // MARK: - Rules

    /// True when a request made at `requestedAt` asks again: the previous
    /// proposal (`previous`, which ended at `previousAt`) was cancelled or
    /// edited, or exited non-zero, and the two are at most `reaskWindow` apart.
    public static func isReask(previous: OutcomeRecord?, previousAt: Date?, requestedAt: Date) -> Bool {
        guard let previous, let previousAt, previous.endedBadly else { return false }
        return abs(requestedAt.timeIntervalSince(previousAt)) <= reaskWindow
    }

    /// The record among the newest `reaskLookback` lines that ended last,
    /// from `shell`, with when it ended. Not the last line: the shell's
    /// report of an exit rewrites an older record in place.
    static func lastEnded(_ lines: [Data], shell: Int32?) -> (record: OutcomeRecord, ended: Date)? {
        let parser = ISO8601DateFormatter()
        var best: (record: OutcomeRecord, ended: Date)?
        for line in lines.suffix(reaskLookback) {
            guard let record = decode(line), record.shell == shell,
                  let ended = record.ended.flatMap({ parser.date(from: $0) }) else { continue }
            if best.map({ ended >= $0.ended }) ?? true { best = (record, ended) }
        }
        return best
    }

    /// `text` with its secrets redacted, then cut to `textLimit` characters.
    /// Redaction comes first, so a cut can never leave half a secret behind.
    public static func clean(_ text: String) -> String {
        let redacted = SecretRedaction.redact(text)
        guard redacted.count > textLimit else { return redacted }
        return String(redacted.prefix(textLimit))
    }

    /// A new random id: 16 lowercase hex digits.
    public static func newID() -> String {
        var generator = SystemRandomNumberGenerator()
        let value: UInt64 = generator.next()
        let hex = String(value, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// True for 16 lowercase hex digits, the form of every id.
    public static func isValidID(_ text: String) -> Bool {
        text.utf8.count == 16 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// `date` in UTC, to the minute: `2026-11-24T10:31Z`.
    public static func minute(_ date: Date) -> String {
        let parts = utc(date)
        return String(format: "%04d-%02d-%02dT%02d:%02dZ",
                      parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }

    /// `date` in UTC, to the second: `2026-11-24T10:31:42Z`.
    public static func second(_ date: Date) -> String {
        let parts = utc(date)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02dZ", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                      parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    private static func utc(_ date: Date) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    }

    /// What the zsh integration said about the record of this call.
    public enum ShellID: Sendable, Equatable {
        /// Nothing: windfall makes its own id.
        case none
        /// Use this id; the shell will report the exit status under it.
        case given(String)
        /// The line started with a space: keep it out of the log.
        case privateLine
    }

    /// Reads `idEnvironmentKey`. A value that is neither an id nor `privateLine` counts as none.
    public static func shellID(environment: [String: String]) -> ShellID {
        guard let value = environment[idEnvironmentKey] else { return .none }
        if value == privateLine { return .privateLine }
        return isValidID(value) ? .given(value) : .none
    }

    // MARK: - Lines

    static func lines(_ data: Data) -> [Data] {
        data.split(separator: UInt8(ascii: "\n")).filter { line in
            line.contains { $0 != 32 && $0 != 9 && $0 != 13 }
        }.map { Data($0) }
    }

    static func decode(_ line: Data) -> OutcomeRecord? {
        try? JSONDecoder().decode(OutcomeRecord.self, from: line)
    }

    static func encode(_ record: OutcomeRecord) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(record)
    }

    private static var lastError: String { String(cString: strerror(errno)) }
}

/// Why the outcome log was left alone.
public enum OutcomeLogError: Error, LocalizedError, Equatable {
    /// The log has lines that are not records, in a folder that is not windfall's own.
    case notWindfalls(String, lines: Int)

    public var errorDescription: String? {
        switch self {
        case .notWindfalls(let path, let lines):
            "\(path) has \(lines) line\(lines == 1 ? "" : "s") that \(lines == 1 ? "is" : "are") not windfall outcomes, "
                + "so windfall leaves it alone; set WINDFALL_HOME to a folder of its own"
        }
    }
}
