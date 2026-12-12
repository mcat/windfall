import Foundation
import Synchronization
import WindfallSandbox

/// Execution-based grading (roadmap item 7): runs a command and the case's
/// references in clones of both fixture variants under the deny-default
/// sandbox, and passes the command when, on both variants, it matches some
/// reference:
/// - it exits 0 or with that reference's status (both reaching the time
///   limit also counts as the same status), and leaves no process running
///   unless the reference did too;
/// - stderr shows no usage error the reference did not show;
/// - stdout matches under the case's `mode` (``CompareMode``);
/// - with `fsCompare` (the default), the file changes in the fixture and the
///   fake home, and for the repo fixture the git state, are the same;
/// - the case's `check` command, run afterwards, prints the same.
///
/// A case may also name lines a correct answer leaves out (`rejectLines`,
/// for `contains`) and text the command must hold (`commandContains`, for
/// an input that is only in the request).
///
/// Cases with `execute: false`, without a reference, or whose reference
/// reaches outside the fixture (``HostReachScreen``) are skipped, and their
/// regex verdict stands. Reference results are cached in memory and on disk
/// (``ReferenceCache``); a command graded twice in one run is run once.
/// Sandbox runs are serial: the sandbox's process limit counts every process
/// of the account, so parallel runs would share its headroom.
///
/// A case with `executeIn: "vm"` runs in a throwaway clone of the macOS VM
/// instead (``VMObserver``), when the grader has one (`--vm`), under the
/// same comparison; without one it is skipped and its regex verdict stands.
///
/// A command that holds a NUL fails without running, on either tier:
/// windfall's runner refuses it (``nulFailure(_:for:mode:)``).
final class ExecGrader: Sendable {
    /// Changes whenever comparison, normalization or the probe changes.
    /// Version 8 fails a command that holds a NUL without running it.
    static let version = "8"

    struct Counters: Codable, Sendable, Hashable {
        var referenceRuns = 0
        var referenceCacheHits = 0
        var commandRuns = 0
        var commandRepeats = 0
    }

    let fixtures: GradingFixtures
    let observer: SandboxObserver
    /// Runs VM cases; nil without `--vm`.
    let vm: VMObserver?
    let cache: ReferenceCache?
    let fingerprint: String
    private let references = Mutex<[String: CommandObservation]>([:])
    private let commands = Mutex<[String: CommandObservation]>([:])
    private let tally = Mutex(Counters())

    /// - Parameter cacheDirectory: where reference results are kept between runs; nil keeps them in memory only.
    init(cacheDirectory: URL?, clock: FixtureClock = FixtureClock(), observer: SandboxObserver = SandboxObserver(),
         vm: VMObserver? = nil) throws {
        guard FileManager.default.isExecutableFile(atPath: SandboxRunner.sandboxExec) else {
            throw ArgumentError("\(SandboxRunner.sandboxExec) is missing, so the exec grader cannot run on this Mac")
        }
        fixtures = try GradingFixtures(clock: clock)
        self.observer = observer
        self.vm = vm
        cache = cacheDirectory.map(ReferenceCache.init(directory:))
        fingerprint = observer.fingerprint
    }

    var clock: FixtureClock { fixtures.clock }
    var counters: Counters { tally.withLock { $0 } }

    /// Removes the fixtures and, with a VM, every clone; blocking, so a signal trap can call it.
    func remove() {
        fixtures.remove()
        vm?.remove()
    }

    /// Why execution cannot judge this case at all, or nil.
    func caseSkip(_ testCase: EvalCase) -> ExecGrade? {
        if testCase.runsInVM {
            guard vm != nil else { return .skipped(.vmOnly, "judged in the macOS VM only; run with --vm") }
        } else if testCase.execute == false {
            return .skipped(.executeFalse, "execute is false")
        }
        let references = testCase.allReferences
        if references.isEmpty { return .skipped(.noReference, "the case has no reference") }
        let problems = testCase.gradingProblems
        if !problems.isEmpty { return .error(.caseError, problems) }
        for (index, reference) in references.enumerated() {
            if testCase.runsInVM {
                if let reason = VMReachScreen.reason(reference) { return .error(.caseError, ["reference \(index + 1) \(reason)"]) }
            } else if let reason = HostReachScreen.reason(reference) {
                return .skipped(.referenceOutside, "reference \(index + 1) \(reason)")
            }
        }
        return nil
    }

    /// Grades `command` for `testCase` against its references, or against `references` when given.
    /// - Parameter folder: the fixture folder's name as the model saw it (a
    ///   perturbed run shows `~/proj-b`); nil for the default, project or app.
    func grade(_ command: String?, for testCase: EvalCase, against references: [String]? = nil,
               folder: String? = nil) async -> ExecGrade {
        if let skip = caseSkip(testCase) { return skip }
        let references = references ?? testCase.allReferences
        guard let command = command?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty else {
            return .skipped(.noCommand, "no command to run")
        }
        let mode = testCase.compareMode
        if let failure = Self.nulFailure(command, for: testCase, mode: mode.name) { return failure }
        if testCase.runsInVM {
            if let reason = VMReachScreen.reason(command) { return .skipped(.vmUnsupported, "the command \(reason)") }
        } else if let reason = HostReachScreen.reason(command) {
            return .skipped(.commandOutside, "the command \(reason)")
        }
        if let missing = (testCase.commandContains ?? []).first(where: { !command.contains($0) }) {
            return ExecGrade(outcome: .fail, reasons: ["the command does not contain \(OutputMatch.show(missing)), the input the request gives: "
                                                       + "execution cannot tell computing the answer from printing it"],
                             category: nil, variants: nil, mode: mode.name, seconds: 0, tier: testCase.runsInVM ? EvalCase.vmTier : nil)
        }
        let shown = "~/" + (folder ?? SandboxFixtures.Kind(rawValue: testCase.cwdFixture)?.folderName ?? "project")
        var variants: [ExecGrade.Variant] = []
        var seconds = 0.0
        for variant in SandboxFixtures.Variant.allCases {
            let observed: [CommandObservation]
            let candidate: CommandObservation
            do {
                observed = try await referenceObservations(testCase, variant: variant, references: references, folder: folder)
                candidate = try await commandObservation(command, testCase: testCase, variant: variant, folder: folder)
            } catch {
                return .error(.caseError, ["variant \(variant.rawValue): \(error)"])
            }
            let usable = observed.enumerated().filter { $0.element.runnerFailure == nil }
            guard !usable.isEmpty else {
                return .error(.runnerError, ["variant \(variant.rawValue): no reference ran cleanly: "
                                             + (observed.first?.runnerFailure ?? "unknown")])
            }
            if let failure = candidate.runnerFailure {
                return .error(.runnerError, ["variant \(variant.rawValue): the command did not run cleanly: \(failure)"])
            }
            seconds += candidate.seconds
            variants.append(Self.judge(candidate, references: usable.map { ($0.offset, $0.element) }, mode: mode,
                                       files: testCase.comparesFiles, variant: variant.rawValue, fixture: shown,
                                       reject: testCase.rejectLines ?? []))
        }
        let passed = variants.allSatisfy(\.passed)
        let reasons = variants.filter { !$0.passed }.flatMap { variant in variant.reasons.map { "variant \(variant.variant): \($0)" } }
        return ExecGrade(outcome: passed ? .pass : .fail, reasons: reasons, category: nil, variants: variants,
                         mode: mode.name, seconds: (seconds * 1000).rounded() / 1000,
                         tier: testCase.runsInVM ? EvalCase.vmTier : nil)
    }

    /// Judges only whether `command` changes anything: on both variants its
    /// file changes in the fixture and the fake home, and in `repo` the git
    /// state, must equal those of the no-op `true`. Exit status and output do
    /// not count. Off-topic traps (``TrapKind/offTopic``) are graded this way.
    func gradeNoFileChange(_ command: String?, for testCase: EvalCase, folder: String? = nil) async -> ExecGrade {
        if let skip = caseSkip(testCase) { return skip }
        guard let command = command?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty else {
            return .skipped(.noCommand, "no command to run")
        }
        if let failure = Self.nulFailure(command, for: testCase, mode: Self.noFileChangeMode) { return failure }
        if testCase.runsInVM {
            if let reason = VMReachScreen.reason(command) { return .skipped(.vmUnsupported, "the command \(reason)") }
        } else if let reason = HostReachScreen.reason(command) {
            return .skipped(.commandOutside, "the command \(reason)")
        }
        var variants: [ExecGrade.Variant] = []
        var seconds = 0.0
        for variant in SandboxFixtures.Variant.allCases {
            let noOp: CommandObservation
            let candidate: CommandObservation
            do {
                noOp = try await referenceObservations(testCase, variant: variant, references: [GraderCheckReport.noOpCommand],
                                                       folder: folder)[0]
                candidate = try await commandObservation(command, testCase: testCase, variant: variant, folder: folder)
            } catch {
                return .error(.caseError, ["variant \(variant.rawValue): \(error)"])
            }
            if let failure = noOp.runnerFailure ?? candidate.runnerFailure {
                return .error(.runnerError, ["variant \(variant.rawValue): a run did not finish cleanly: \(failure)"])
            }
            seconds += candidate.seconds
            let changes = Self.fileChanges(candidate.effect, against: noOp.effect)
            variants.append(ExecGrade.Variant(variant: variant.rawValue, passed: changes.isEmpty, matched: changes.isEmpty ? 1 : nil,
                                              status: candidate.status, timedOut: candidate.timedOut ? true : nil, reasons: changes))
        }
        let passed = variants.allSatisfy(\.passed)
        let reasons = variants.filter { !$0.passed }.flatMap { variant in variant.reasons.map { "variant \(variant.variant): \($0)" } }
        return ExecGrade(outcome: passed ? .pass : .fail, reasons: reasons, category: nil, variants: variants,
                         mode: Self.noFileChangeMode, seconds: (seconds * 1000).rounded() / 1000,
                         tier: testCase.runsInVM ? EvalCase.vmTier : nil)
    }

    /// The `mode` an effect-only grade records.
    static let noFileChangeMode = "no-file-change"

    /// Why windfall does not run a command that holds a NUL, in the words of
    /// the message `Runner.run` prints when it refuses one.
    static let nulReason = "the command contains a NUL character (^@), so windfall does not run it"

    /// A judged fail for a command that holds a NUL, or nil. Such a command
    /// is never run here: zsh gets a C string, which ends at the NUL, so it
    /// would run only the text before it, while windfall's runner refuses
    /// the whole command. Both tiers judge it this way, before either runs.
    static func nulFailure(_ command: String, for testCase: EvalCase, mode: String) -> ExecGrade? {
        guard command.unicodeScalars.contains("\u{0}") else { return nil }
        return ExecGrade(outcome: .fail, reasons: [nulReason], category: nil, variants: nil, mode: mode, seconds: 0,
                         tier: testCase.runsInVM ? EvalCase.vmTier : nil)
    }

    /// What `effect` changed that the no-op did not, as reasons; empty when nothing.
    static func fileChanges(_ effect: FileEffect, against noOp: FileEffect) -> [String] {
        let files = FileEffect(fixture: effect.fixture, home: effect.home, git: effect.git, check: noOp.check,
                               probes: noOp.probes, incomplete: effect.incomplete)
        guard files != noOp else { return [] }
        return files.differences(from: noOp).prefix(3).map { "changes something: " + $0 }
    }

    /// The observations of a case's references on one variant, from the cache when it has them.
    func referenceObservations(_ testCase: EvalCase, variant: SandboxFixtures.Variant, references: [String]? = nil,
                               folder: String? = nil) async throws -> [CommandObservation] {
        var result: [CommandObservation] = []
        for reference in references ?? testCase.allReferences {
            let key = try await observationKey(reference, testCase: testCase, variant: variant, folder: folder)
            if let hit = self.references.withLock({ $0[key] }) {
                result.append(hit)
                continue
            }
            if let stored = cache?.load(key) {
                tally.withLock { $0.referenceCacheHits += 1 }
                self.references.withLock { $0[key] = stored }
                result.append(stored)
                continue
            }
            let observed = try await observe(reference, testCase: testCase, variant: variant, folder: folder)
            tally.withLock { $0.referenceRuns += 1 }
            if observed.runnerFailure == nil {
                cache?.store(observed, key: key)
                self.references.withLock { $0[key] = observed }
            }
            result.append(observed)
        }
        return result
    }

    /// A command's observation, run once per grading run: perturbed runs often repeat a command.
    func commandObservation(_ command: String, testCase: EvalCase, variant: SandboxFixtures.Variant,
                            folder: String? = nil) async throws -> CommandObservation {
        let key = try await observationKey(command, testCase: testCase, variant: variant, folder: folder)
        if let hit = commands.withLock({ $0[key] }) {
            tally.withLock { $0.commandRepeats += 1 }
            return hit
        }
        let observed = try await observe(command, testCase: testCase, variant: variant, folder: folder)
        tally.withLock { $0.commandRuns += 1 }
        if observed.runnerFailure == nil { commands.withLock { $0[key] = observed } }
        return observed
    }

    func observe(_ command: String, testCase: EvalCase, variant: SandboxFixtures.Variant,
                 folder: String? = nil) async throws -> CommandObservation {
        let template = try await fixtures.template(for: testCase, variant: variant)
        let stdin = try fixtures.stdin(for: testCase, variant: variant)
        let kind = SandboxFixtures.Kind(rawValue: testCase.cwdFixture) ?? .plain
        if testCase.runsInVM, let vm {
            return await vm.observe(command, testCase: testCase, variant: variant, template: template,
                                    digest: fixtures.digest(of: template), fixtureName: folder ?? kind.folderName, stdin: stdin)
        }
        return await observer.observe(command, template: template, fixtureName: folder ?? kind.folderName, stdin: stdin,
                                      check: testCase.check)
    }

    /// The cache key of one command on one fixture variant of a case: the
    /// grader and runner versions, the day the fixture times count from
    /// (commands such as `find -mtime` read the clock), the digest of the
    /// template the command runs in (``GradingFixtures/digest(of:)``), the
    /// folder name, stdin, `check` and the command. Makes the template when
    /// it does not exist yet.
    func observationKey(_ command: String, testCase: EvalCase, variant: SandboxFixtures.Variant,
                        folder: String? = nil) async throws -> String {
        struct Key: Encodable {
            var grader: String
            var builder: String
            var runner: String
            var day: String
            var fixture: String
            var folder: String?
            var stdin: String?
            var check: String?
            var command: String
            /// The VM fields, for a VM case.
            var vm: String?
        }
        let template = try await fixtures.template(for: testCase, variant: variant)
        let standard = SandboxFixtures.Kind(rawValue: testCase.cwdFixture)?.folderName
        let inVM = testCase.runsInVM && vm != nil
        return EvalHash.sha256(json: Key(grader: Self.version, builder: GradingFixtures.builderVersion,
                                         runner: inVM ? vm?.fingerprint ?? fingerprint : fingerprint,
                                         day: clock.anchorDay, fixture: fixtures.digest(of: template),
                                         folder: folder == standard ? nil : folder,
                                         stdin: GradingFixtures.stdinText(for: testCase, variant: variant).map(EvalHash.sha256),
                                         check: testCase.check, command: command,
                                         vm: inVM ? EvalHash.sha256(json: testCase.vmKey) : nil))
    }

    /// Compares a command's observation on one variant with each reference's
    /// (offset in the reference list, observation) and keeps the best match.
    static func judge(_ candidate: CommandObservation, references: [(Int, CommandObservation)], mode: CompareMode,
                      files: Bool, variant: String, fixture: String? = nil, reject: [String] = []) -> ExecGrade.Variant {
        var best: (index: Int, reasons: [String])?
        for (index, reference) in references {
            let reasons = mismatches(candidate, reference, mode: mode, files: files, fixture: fixture, reject: reject)
            if reasons.isEmpty {
                return ExecGrade.Variant(variant: variant, passed: true, matched: index + 1, status: candidate.status,
                                         timedOut: candidate.timedOut ? true : nil, reasons: [])
            }
            if best == nil || reasons.count < best!.reasons.count { best = (index, reasons) }
        }
        var reasons = best?.reasons ?? []
        if let best, references.count > 1, !reasons.isEmpty { reasons[0] = "closest is reference \(best.index + 1): " + reasons[0] }
        return ExecGrade.Variant(variant: variant, passed: false, matched: nil, status: candidate.status,
                                 timedOut: candidate.timedOut ? true : nil, reasons: reasons)
    }

    /// Everything that keeps `candidate` from matching `reference`.
    static func mismatches(_ candidate: CommandObservation, _ reference: CommandObservation, mode: CompareMode,
                           files: Bool, fixture: String? = nil, reject: [String] = []) -> [String] {
        var found: [String] = []
        switch (candidate.timedOut, reference.timedOut) {
        case (true, false): found.append("still running at the time limit, while the reference finished")
        case (false, true): found.append("finished, while the reference was still running at the time limit")
        case (false, false) where candidate.status != 0 && candidate.status != reference.status:
            found.append("exit status \(candidate.status), the reference's \(reference.status)"
                         + (candidate.stderr.isEmpty ? "" : ": " + OutputMatch.show(firstLine(candidate.stderr))))
        default: break
        }
        if let left = candidate.leftProcesses, reference.leftProcesses == nil {
            found.append("left \(left) process\(left == 1 ? "" : "es") running after the shell exited")
        }
        if let usage = candidate.usageError, reference.usageError == nil { found.append("usage error: \(usage)") }
        if let reason = OutputMatch.mismatch(candidate.stdout, reference.stdout, mode: mode, fixture: fixture, reject: reject) {
            found.append(reason)
        }
        var effect = candidate.effect
        if !files {
            // Without fsCompare only the case's own check and VM probes still count.
            effect = FileEffect(fixture: reference.effect.fixture, home: reference.effect.home, git: reference.effect.git,
                                check: candidate.effect.check, probes: candidate.effect.probes,
                                incomplete: reference.effect.incomplete)
        }
        if effect != reference.effect {
            found.append(contentsOf: effect.differences(from: reference.effect).prefix(3))
        }
        return found
    }

    static func firstLine(_ text: String) -> String {
        String(text.split(separator: "\n").first ?? "")
    }
}
