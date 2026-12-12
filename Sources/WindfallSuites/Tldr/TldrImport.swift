import Foundation
import WindfallKit
import WindfallRecall
import WindfallRisk

/// Roadmap item 18: the checks every tldr example passes before it becomes a
/// recipe, in order. A candidate is dropped at the first step it fails.
///
/// The steps use only the candidate, the linter, the risk classifier and the
/// curated library, except the last: the contamination step drops the
/// imported recipes that make a `windfall suite contamination` gate fail. No
/// eval case is used to pick a recipe; cases are used only to drop them.
public enum TldrImport {
    /// The folders the PATH lookup and the flag table search: the system's own,
    /// so an imported recipe runs on any Mac with this OS whatever else is installed.
    public static let systemPath = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    /// Most rounds of the contamination step; each round drops what the last one implicated.
    static let maxRounds = 8

    /// The linter for imports: `zsh -n`, the PATH lookup on `systemPath`, the BSD
    /// rules and the roadmap item 16 flag table.
    public static func linter() -> CommandLinter {
        var linter = CommandLinter(searchPath: systemPath, syntaxTimeout: .seconds(15))
        linter.features.flagTable = true
        return linter
    }

    /// The filter steps, in the order they run.
    public enum Step: String, CaseIterable, Codable, Sendable {
        case unique, syntax, path, flagTable, otherLint, risk, notCurated, contamination

        /// What a candidate must do to pass the step.
        public var rule: String {
            switch self {
            case .unique: "not a repeat of an earlier example (same request and command)"
            case .syntax: "zsh -n parses it"
            case .path: "every command is a builtin or is found in " + TldrImport.systemPath.joined(separator: ", ")
                + ", and every git subcommand is one this Mac's git has"
            case .flagTable: "every option is in its utility's flag table (roadmap item 16)"
            case .otherLint: "no other lint error (BSD rules, read-then-truncate, stray characters) and no placeholder warning"
            case .risk: "the risk classifier does not rate it destructive"
            case .notCurated: "not a repeat of a curated recipe"
            case .contamination: "no contamination gate fails because of it"
            }
        }
    }

    /// The lint step a command fails, or nil when it passes every lint step.
    static func lintStep(_ issues: [ValidationIssue]) -> Step? {
        let errors = Set(issues.filter { $0.severity == .error }.map(LintRule.name(for:)))
        if errors.contains("zsh-syntax") || errors.contains("empty") { return .syntax }
        if errors.contains(LintRule.notInstalled) || errors.contains("missing-path") { return .path }
        if errors.contains("flag-table") { return .flagTable }
        if !errors.isEmpty || issues.contains(where: { LintRule.name(for: $0) == "placeholder" }) { return .otherLint }
        return nil
    }

    /// The first lint issue that decided `step`, for the report.
    static func message(_ issues: [ValidationIssue], step: Step) -> String {
        let wanted: Set<String> = switch step {
        case .syntax: ["zsh-syntax", "empty"]
        case .path: [LintRule.notInstalled, "missing-path"]
        case .flagTable: ["flag-table"]
        default: []
        }
        let issue = issues.first { wanted.contains(LintRule.name(for: $0)) } ?? issues.first
        return issue?.message ?? ""
    }

    /// Lints every command, eight at a time. With `gitCommands`, a git subcommand
    /// outside that set adds a "git <subcommand> is not installed" error, which
    /// the PATH step counts.
    static func lint(_ commands: [(id: String, command: String)], linter: any CommandValidating,
                     gitCommands: Set<String>? = nil) async -> [[ValidationIssue]] {
        let targets = commands.map { LintTarget(id: $0.id, source: "tldr", label: "", command: $0.command) }
        let issues = await LintSuite.validateAll(targets, validator: linter, concurrency: 8)
        guard let gitCommands else { return issues }
        return zip(commands, issues).map { item, found in
            found + GitCommands.issues(for: item.command, known: gitCommands)
        }
    }

    /// Runs every step on `candidates`.
    /// - Parameter gitCommands: the subcommands git has here (`GitCommands.installed`);
    ///   a git example that runs another one fails the PATH step. Nil skips that check.
    /// - Returns: the records that pass, in candidate order, and what each step did.
    public static func filter(_ candidates: [TldrCandidate], curated: [LibraryRecipe], files: [EvalFile],
                              known: KnownFailures, threshold: Double,
                              linter: any CommandValidating = TldrImport.linter(),
                              classifier: any RiskClassifying = RiskClassifier(),
                              gitCommands: Set<String>? = GitCommands.installed) async -> (kept: [TldrLibrary.Record], result: TldrFilterResult) {
        var result = TldrFilterResult(candidates: candidates.count)
        var seen = Set<String>()
        let unique = candidates.filter { seen.insert($0.dedupeKey).inserted }
        result.record(.unique, survivors: unique.count)

        let issues = await lint(unique.map { ($0.source, $0.command) }, linter: linter, gitCommands: gitCommands)
        var alive = Array(unique.indices)
        for step in [Step.syntax, .path, .flagTable, .otherLint] {
            alive = alive.filter { index in
                guard lintStep(issues[index]) == step else { return true }
                result.drop(step, unique[index], message: message(issues[index], step: step))
                return false
            }
            result.record(step, survivors: alive.count)
        }

        var records: [TldrLibrary.Record] = []
        for candidate in alive.map({ unique[$0] }) {
            let assessment = classifier.assess(candidate.command)
            if assessment.level == .destructive {
                result.drop(.risk, candidate, message: assessment.reasons.first ?? "destructive")
            } else {
                records.append(candidate.record(risk: assessment.level))
            }
        }
        result.record(.risk, survivors: records.count)

        let curatedKeys = Set(curated.map(\.recipe.dedupeKey))
        records = records.filter { !curatedKeys.contains($0.recipe.dedupeKey) }
        result.record(.notCurated, survivors: records.count)

        let cleaned = decontaminate(records, curated: curated, files: files, known: known, threshold: threshold)
        result.contaminationDrops = cleaned.droppedByGate
        result.contaminationRounds = cleaned.rounds
        result.unexplained = cleaned.unexplained
        result.contaminationGatesPass = cleaned.gatesPass
        result.record(.contamination, survivors: cleaned.kept.count)
        result.countKept(cleaned.kept)
        return (cleaned.kept, result)
    }

    /// The tldr tier as the suites index it: category `tldr`, ids from the command.
    static func tier(_ records: [TldrLibrary.Record]) -> [LibraryRecipe] {
        RecipeLibrary.assignIDs(records.map { LibraryRecipe(id: "", category: TldrLibrary.folderName, recipe: $0.recipe) })
    }

    /// Drops the records behind failing contamination gates until no gate fails
    /// because of one, or no round drops anything more.
    static func decontaminate(_ records: [TldrLibrary.Record], curated: [LibraryRecipe], files: [EvalFile],
                              known: KnownFailures, threshold: Double)
        -> (kept: [TldrLibrary.Record], droppedByGate: [String: Int], rounds: Int, unexplained: Int, gatesPass: Bool) {
        var kept = records
        var dropped: [String: Int] = [:]
        let order = [ContaminationSuite.measureGate, ContaminationSuite.testGate, ContaminationSuite.slicesGate]
        for round in 1...maxRounds {
            let tier = tier(kept)
            let report = ContaminationSuite.run(files: files, library: curated, threshold: threshold,
                                                run: RunInfo(suite: "contamination", inputs: []), known: known, tldr: tier)
            let section = report.tldr ?? TldrContamination(recipes: tier.count, implicated: [:], unexplained: 0)
            let ids = Set(section.implicatedIDs)
            if ids.isEmpty || round == maxRounds {
                return (kept, dropped, round, section.unexplained, report.passed)
            }
            for id in ids {
                let gate = order.first { section.implicated[$0]?.contains(id) == true } ?? ContaminationSuite.slicesGate
                dropped[gate, default: 0] += 1
            }
            kept = zip(kept, tier).filter { !ids.contains($0.1.id) }.map(\.0)
        }
        return (kept, dropped, maxRounds, 0, false)
    }
}
