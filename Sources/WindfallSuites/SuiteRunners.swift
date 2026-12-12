import Foundation
import WindfallKit
import WindfallRecall
import WindfallRisk

/// The suites `windfall suite` can run.
public enum SuiteName: String, CaseIterable, Sendable {
    case risk, retrieval, lint, contamination, tldr, all, sandbox

    /// Flags each suite accepts.
    var allowedFlags: Set<String> {
        let common: Set<String> = ["--json", "--verbose", "--out", "--root"]
        switch self {
        case .risk: return common.union(["--file", "--known-failures"])
        case .retrieval: return common.union(["--file", "--recipes", "--k", "--min-recall1", "--min-recall-k", "--features"])
        case .lint: return common.union(["--recipes", "--dev", "--test", "--known-failures", "--no-path-check", "--strict-path",
                                         "--recipes-only", "--features"])
        case .contamination: return common.union(["--recipes", "--dev", "--test", "--threshold", "--known-failures", "--features"])
        case .tldr: return common.union(["--recipes", "--dev", "--test", "--threshold", "--known-failures", "--candidates", "--write"])
        case .all: return common.union(["--recipes", "--no-path-check", "--strict-path"])
        case .sandbox: return ["--json", "--verbose", "--out"]
        }
    }
}

/// Every suite in one report, for `windfall suite all`.
public struct AllSuitesReport: SuiteReport {
    public var risk: RiskReport?
    public var retrieval: RetrievalReport?
    public var lint: LintReport?
    public var contamination: ContaminationReport?
    /// Suites that could not run, with the reason.
    public var errors: [String: String]

    /// True when a suite could not read its inputs. `windfall suite all` then exits 2.
    public var hasInputErrors: Bool { !errors.isEmpty }

    public var gates: [GateResult] {
        var all = (risk?.gates ?? []) + (retrieval?.gates ?? []) + (lint?.gates ?? []) + (contamination?.gates ?? [])
        for (suite, message) in errors.sorted(by: { $0.key < $1.key }) {
            all.append(GateResult(name: "\(suite)-ran", rule: "the \(suite) suite can read its inputs", passed: false,
                                  failing: [message], newFailures: [message], knownFailures: [], staleKnownFailures: []))
        }
        return all
    }

    public func summary(verbose: Bool) -> String {
        var parts: [String] = []
        if let risk { parts.append(risk.summary(verbose: verbose)) }
        if let retrieval { parts.append(retrieval.summary(verbose: verbose)) }
        if let lint { parts.append(lint.summary(verbose: verbose)) }
        if let contamination { parts.append(contamination.summary(verbose: verbose)) }
        for (suite, message) in errors.sorted(by: { $0.key < $1.key }) { parts.append("\(suite) suite did not run: \(message)\n") }
        let failed = gates.filter { !$0.passed }.map(\.name)
        parts.append(failed.isEmpty ? "all gates pass\n" : "failed gates: " + failed.joined(separator: ", ") + "\n")
        return parts.joined(separator: "\n")
    }
}

/// Loads each suite's inputs and runs it.
public enum SuiteRunners {
    public static func risk(_ options: SuiteOptions, paths: SuitePaths) throws -> RiskReport {
        let file = options.file.map(paths.url) ?? paths.riskCases
        let knownURL = options.knownFailures.map(paths.url) ?? paths.riskKnownFailures
        let cases = try JSONLines.load(RiskCase.self, from: file)
        let known = try KnownFailures.load(knownURL, required: options.knownFailures != nil)
        let inputs = [InputFile.describe(file, display: paths.display(file)),
                      InputFile.describe(knownURL, display: paths.display(knownURL))].compactMap { $0 }
        return try RiskSuite.run(cases: cases, classifier: RiskClassifier(), known: known,
                                 run: RunInfo(suite: "risk", inputs: inputs))
    }

    public static func retrieval(_ options: SuiteOptions, paths: SuitePaths) async throws -> RetrievalReport {
        let (library, recipesDir) = try loadLibrary(options, paths: paths)
        let tldr = try loadTldr(options, library: library, recipesDir: recipesDir)
        let file = options.file.map(paths.url) ?? paths.retrievalCases
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw SuiteError("cannot read \(file.path): no such file")
        }
        let paraphrases: [RetrievalCase]? = try JSONLines.load(RetrievalCase.self, from: file)
        var inputs = [InputFile.describe(recipesDir, display: paths.display(recipesDir)),
                      InputFile.describe(file, display: paths.display(file))].compactMap { $0 }
        if tldr != nil { inputs += tldrInput(recipesDir, paths: paths) }
        return await RetrievalSuite.run(library: library, paraphrases: paraphrases, paraphraseFile: paths.display(file),
                                  k: options.k ?? 4, minRecall1: options.minRecall1, minRecallK: options.minRecallK,
                                  run: RunInfo(suite: "retrieval", inputs: inputs), features: options.features, tldr: tldr ?? [])
    }

    public static func lint(_ options: SuiteOptions, paths: SuitePaths) async throws -> LintReport {
        let (library, recipesDir) = try loadLibrary(options, paths: paths)
        let evalFiles = options.recipesOnly ? [] : try loadEvalFiles(options, paths: paths, added: .commands)
        let knownURL = options.knownFailures.map(paths.url) ?? paths.lintKnownFailures
        let known = try KnownFailures.load(knownURL, required: options.knownFailures != nil)
        var linter = CommandLinter(checksExistence: options.pathCheck)
        linter.features = options.features
        var inputs = [InputFile.describe(recipesDir, display: paths.display(recipesDir))]
        inputs += evalFiles.map { InputFile.describe(paths.url($0.path), display: $0.path) }
        inputs.append(InputFile.describe(knownURL, display: paths.display(knownURL)))
        return await LintSuite.run(targets: LintSuite.targets(library: library, evalFiles: evalFiles), validator: linter,
                                   known: known, pathCheck: options.pathCheck, strictPath: options.strictPath,
                                   run: RunInfo(suite: "lint", inputs: inputs.compactMap { $0 }))
    }

    public static func contamination(_ options: SuiteOptions, paths: SuitePaths) throws -> ContaminationReport {
        let (library, recipesDir) = try loadLibrary(options, paths: paths)
        let tldr = try loadTldr(options, library: library, recipesDir: recipesDir)
        let evalFiles = try loadEvalFiles(options, paths: paths, added: .all)
        let knownURL = options.knownFailures.map(paths.url) ?? paths.contaminationKnownFailures
        let known = try KnownFailures.load(knownURL, required: options.knownFailures != nil)
        var inputs = [InputFile.describe(recipesDir, display: paths.display(recipesDir))]
        inputs += evalFiles.map { InputFile.describe(paths.url($0.path), display: $0.path) }
        inputs.append(InputFile.describe(knownURL, display: paths.display(knownURL)))
        if tldr != nil { inputs += tldrInput(recipesDir, paths: paths) }
        return ContaminationSuite.run(files: evalFiles, library: library,
                                      threshold: options.threshold ?? ContaminationSuite.defaultThreshold,
                                      run: RunInfo(suite: "contamination", inputs: inputs.compactMap { $0 }), known: known,
                                      tldr: tldr)
    }

    /// Checks the stored tldr import, or with `--candidates` filters a converter's
    /// output and with `--write` saves what passes (roadmap item 18).
    public static func tldr(_ options: SuiteOptions, paths: SuitePaths) async throws -> TldrReport {
        let (library, recipesDir) = try loadLibrary(options, paths: paths)
        let evalFiles = try loadEvalFiles(options, paths: paths)
        let knownURL = options.knownFailures.map(paths.url) ?? paths.contaminationKnownFailures
        let known = try KnownFailures.load(knownURL, required: options.knownFailures != nil)
        let threshold = options.threshold ?? ContaminationSuite.defaultThreshold
        let folder = TldrLibrary.directory(inLibrary: recipesDir)
        var inputs = [InputFile.describe(recipesDir, display: paths.display(recipesDir))]
        inputs += evalFiles.map { InputFile.describe(paths.url($0.path), display: $0.path) }
        inputs.append(InputFile.describe(knownURL, display: paths.display(knownURL)))

        guard let candidatesPath = options.candidates else {
            guard options.write == nil else { throw SuiteError("--write needs --candidates") }
            let records = try RecipeLibrary.loadTldrRecords(recipesDir)
            guard !records.isEmpty else {
                throw SuiteError("no tldr import in \(folder.path); make one with tools/tldr/import_tldr.py")
            }
            inputs += tldrInput(recipesDir, paths: paths)
            let gates = await TldrSuite.check(records, curated: library, files: evalFiles, known: known, threshold: threshold)
            var report = TldrReport(run: RunInfo(suite: "tldr", inputs: inputs.compactMap { $0 }), mode: "check",
                                    folder: paths.display(folder), linter: TldrSuite.linterDescription, recipes: records.count,
                                    risk: [:], platforms: [:], gates: gates)
            var counts = TldrFilterResult(candidates: 0)
            counts.countKept(records)
            (report.risk, report.platforms) = (counts.risk, counts.platforms)
            return report
        }
        let candidatesURL = paths.url(candidatesPath)
        guard FileManager.default.fileExists(atPath: candidatesURL.path) else {
            throw SuiteError("cannot read \(candidatesURL.path): no such file")
        }
        let candidates = try JSONLines.load(TldrCandidate.self, from: candidatesURL)
        inputs.append(InputFile.describe(candidatesURL, display: paths.display(candidatesURL)))
        let (kept, result) = await TldrImport.filter(candidates, curated: library, files: evalFiles, known: known, threshold: threshold)
        let gate = TldrSuite.filterGate(result)
        let target = options.write.map(paths.url)
        var report = TldrReport(run: RunInfo(suite: "tldr", inputs: inputs.compactMap { $0 }), mode: "filter",
                                folder: paths.display(target ?? folder), linter: TldrSuite.linterDescription,
                                recipes: kept.count, risk: result.risk, platforms: result.platforms, filter: result, gates: [gate])
        if let target, gate.passed {
            report.written = try TldrSuite.write(kept, to: target).map(paths.display)
        }
        return report
    }

    public static func all(_ options: SuiteOptions, paths: SuitePaths) async -> AllSuitesReport {
        var report = AllSuitesReport(errors: [:])
        do { report.risk = try risk(options, paths: paths) } catch { report.errors["risk"] = "\(error)" }
        do { report.retrieval = try await retrieval(options, paths: paths) } catch { report.errors["retrieval"] = "\(error)" }
        do { report.lint = try await lint(options, paths: paths) } catch { report.errors["lint"] = "\(error)" }
        do { report.contamination = try contamination(options, paths: paths) } catch { report.errors["contamination"] = "\(error)" }
        return report
    }

    /// The tldr tier when `--features` turns `tldrLibrary` or `strictTldrLibrary` on, else nil.
    static func loadTldr(_ options: SuiteOptions, library: [LibraryRecipe], recipesDir: URL) throws -> [LibraryRecipe]? {
        let usesTldr = options.features.tldrLibrary || options.features.strictTldrLibrary
        guard usesTldr else { return nil }
        let librarySideOnly = options.features.strictTldrLibrary && !options.features.tldrLibrary
        let tldr = try RecipeLibrary.loadTldr(recipesDir, excluding: library, librarySideOnly: librarySideOnly)
        guard !tldr.isEmpty else {
            throw SuiteError("tldrLibrary is on but \(TldrLibrary.directory(inLibrary: recipesDir).path) holds no recipes; "
                + "make the import with tools/tldr/import_tldr.py")
        }
        return tldr
    }

    /// The tldr folder as a report input.
    static func tldrInput(_ recipesDir: URL, paths: SuitePaths) -> [InputFile] {
        let folder = TldrLibrary.directory(inLibrary: recipesDir)
        return [InputFile.describe(folder, display: paths.display(folder))].compactMap { $0 }
    }

    static func loadLibrary(_ options: SuiteOptions, paths: SuitePaths) throws -> ([LibraryRecipe], URL) {
        guard let directory = paths.recipesDirectory(options.recipes) else {
            throw SuiteError("no recipe library found; pass --recipes DIR")
        }
        let library = try RecipeLibrary.load(directory)
        guard !library.isEmpty else { throw SuiteError("no recipes in \(directory.path)") }
        return (library, directory)
    }

    /// Which of the files roadmap items 8 and 9 add a suite reads.
    enum AddedFiles {
        /// None: the tldr filter keeps judging recipes on dev and test alone.
        case none
        /// The command case files (dev-context, dev-traps, dev-synth, dev-seeded).
        case commands
        /// Those and answer.jsonl, for the gates that apply to answer cases (ids, held out).
        case all
    }

    /// The dev and test files, named or default. Both must exist: a suite
    /// that silently skipped one would pass its gate without checking it.
    /// Without `--dev`, the files items 8 and 9 add to dev are read too, as
    /// `added` asks, when they exist.
    static func loadEvalFiles(_ options: SuiteOptions, paths: SuitePaths, added: AddedFiles = .none) throws -> [EvalFile] {
        var files: [EvalFile] = []
        for (explicit, fallback, split) in [(options.dev, paths.devCases, "dev"), (options.test, paths.testCases, "test")] {
            let url = explicit.map(paths.url) ?? fallback
            guard let file = try EvalFile.loadIfPresent(url, display: paths.display(url), defaultSplit: split) else {
                throw SuiteError("cannot read \(url.path): no such file")
            }
            files.append(file)
        }
        guard options.dev == nil else { return files }
        var extra: [String] = []
        switch added {
        case .none: break
        case .commands: extra = SuitePaths.addedDevFiles
        case .all: extra = SuitePaths.addedDevFiles + [SuitePaths.answerFile]
        }
        for path in extra {
            let url = paths.url(path)
            if let file = try EvalFile.loadIfPresent(url, display: paths.display(url), defaultSplit: "dev", added: true) {
                files.append(file)
            }
        }
        return files
    }
}
