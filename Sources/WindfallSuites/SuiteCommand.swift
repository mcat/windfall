import Foundation

/// `windfall suite ...`: model-free eval suites for the deterministic parts of
/// the harness (risk classifier, retrieval, linter) and eval dataset hygiene
/// (contamination checks). None of these call the model, so they can use
/// hundreds of cases and run in seconds.
public enum SuiteCommand {
    public static let help = """
        windfall suite: model-free checks of the risk classifier, retrieval, linter and eval data.

        Usage:
          windfall suite <name> [flags]
          windfall suite help

        Suites:
          risk           risk classifier against labeled commands (Evals/suites/risk.jsonl)
          retrieval      leave-one-out template recall over the recipes, plus paraphrase
                         recall (Evals/suites/retrieval.jsonl)
          lint           command linter on every recipe command and eval reference command
          contamination  eval cases against the recipe library: word Jaccard between
                         requests, and recipe commands that pass a case's patterns
          tldr           the tldr import (roadmap item 18): checks the stored recipes, or
                         with --candidates filters tools/tldr/import_tldr.py's output
          all            every suite above except tldr

        Environment check (not part of all):
          sandbox        probes of the sandbox that runs model commands: what it must stop
                         (signals to outside processes, launchctl, writes outside the fixture,
                         reads of the real home, network, survivors, file size, process and
                         CPU limits) and what must still work. Rerun after every macOS update.
          sandbox run    run one command in a clone of an eval fixture and print the result
                         as JSON (windfall suite sandbox run --help)

        Gates:
          risk           no command labeled caution or destructive is rated safe, except
                         ids in Evals/suites/risk-known-failures.txt
          lint           no lint error on a recipe command or on a dev or test reference,
                         except ids in Evals/suites/lint-known-failures.txt and tools
                         missing on this machine
          contamination  measure cases are dev cases below 0.6 that no recipe command
                         answers; no test request at 0.6 or more, except ids in
                         Evals/suites/contamination-known-failures.txt; the tags
                         in-library, novel, answer-in-library, unseen and
                         command-disjoint match what the suite computes; case ids are
                         unique across files; no case in an added file is a test or
                         measure case, and none scores 0.6 or more with a test or
                         measure request (only its id is named)

        Eval files: without --dev, lint and contamination also read the files roadmap
        items 8 and 9 add to dev when they exist (Evals/dev-context.jsonl,
        Evals/dev-traps.jsonl, Evals/dev-synth.jsonl, Evals/dev-seeded.jsonl), and
        contamination reads Evals/answer.jsonl for its id and held-out gates. tldr
        reads dev and test only.
          retrieval      paraphrase targets exist and queries are not copies; recall
                         floors only when --min-recall1 or --min-recall-k is given
          tldr           every imported recipe lints clean (zsh -n, PATH lookup on the
                         system folders, git subcommands this git has, flag table), has
                         the classifier's risk level and is not destructive, names its
                         page and line, repeats no curated recipe, and makes no
                         contamination gate fail
          sandbox        every blocked probe is blocked, every allowed probe works, and no
                         run leaves a process alive

        Flags (each suite takes the ones that apply):
          --json                   print the full report as JSON instead of the summary
          --out PATH               also write the JSON report to PATH
          --verbose, -v            list every row in the summary
          --root DIR               resolve relative paths from DIR (default: this checkout)
          --file PATH              risk or retrieval data file
          --known-failures PATH    risk, lint or contamination known-failures list
          --recipes DIR            recipe folder (default Sources/WindfallRecall/Recipes)
          --dev PATH, --test PATH  eval files (default Evals/dev.jsonl and Evals/test.jsonl)
          --threshold X            contamination Jaccard threshold (default 0.6)
          --k N                    retrieved examples per query (default 4, as in the agent)
          --min-recall1 X          retrieval gate: leave-one-out template recall@1 floor
          --min-recall-k X         retrieval gate: leave-one-out template recall@k floor
          --features A,B           retrieval, lint and contamination: harness switches to
                                   turn on, e.g. splitSynonymGroups,fileFolderRanking for
                                   retrieval, flagTable for lint, tldrLibrary for retrieval
                                   (both arms, with exact McNemar) and contamination (with
                                   the tldr import in the library) (default none)
          --candidates PATH        tldr: filter this candidates file instead of checking
                                   the stored import
          --write DIR              tldr: with --candidates, save what passes to DIR
                                   (default: nothing is written)
          --no-path-check          lint without looking commands up on PATH
          --strict-path            lint gate also counts tools missing on this machine
          --recipes-only           lint the recipe commands only, not the eval references

        Exit status: 0 when every gate passes, 1 when a gate fails, 2 for a usage or input
        error (a missing file, recipe folder or known-failures list), also from suite all.

        """

    /// Where `run` sends text: standard output or standard error.
    public enum Stream: Sendable {
        case output, error
    }

    /// Runs a suite. `arguments` are everything after `windfall suite`,
    /// unparsed; this module parses its own flags. Returns the exit status.
    public static func run(arguments: [String]) async -> Int32 {
        await run(arguments: arguments) { text, stream in
            write(text, to: stream == .output ? .standardOutput : .standardError)
        }
    }

    /// Like ``run(arguments:)``, sending text to `print` so tests can capture it.
    public static func run(arguments: [String], print: @Sendable (String, Stream) -> Void) async -> Int32 {
        guard let first = arguments.first else {
            print(help, .error)
            return 2
        }
        if ["help", "--help", "-h"].contains(first) {
            print(help, .output)
            return 0
        }
        guard let name = SuiteName(rawValue: first) else {
            print("windfall suite: unknown suite \(first). Run windfall suite help for the list.\n", .error)
            return 2
        }
        if name == .sandbox, arguments.dropFirst().first == "run" {
            return await SandboxRunCommand.run(arguments: Array(arguments.dropFirst(2)), print: print)
        }
        let options: SuiteOptions
        do {
            options = try SuiteArgumentParser.parse(Array(arguments.dropFirst()), allowed: name.allowedFlags)
        } catch {
            print("windfall suite \(name.rawValue): \(error)\n", .error)
            return 2
        }
        let paths = SuitePaths.resolve(root: options.root)
        let report: any SuiteReport
        do {
            switch name {
            case .risk: report = try SuiteRunners.risk(options, paths: paths)
            case .retrieval: report = try await SuiteRunners.retrieval(options, paths: paths)
            case .lint: report = try await SuiteRunners.lint(options, paths: paths)
            case .contamination: report = try SuiteRunners.contamination(options, paths: paths)
            case .tldr: report = try await SuiteRunners.tldr(options, paths: paths)
            case .all: report = await SuiteRunners.all(options, paths: paths)
            case .sandbox: report = await SandboxProbeSuite.run()
            }
        } catch {
            print("windfall suite \(name.rawValue): \(error)\n", .error)
            return 2
        }
        return emit(report, options: options, paths: paths, print: print)
    }

    /// Prints the summary or JSON, writes --out, and returns the exit status.
    static func emit(_ report: any SuiteReport, options: SuiteOptions, paths: SuitePaths,
                     print: @Sendable (String, Stream) -> Void) -> Int32 {
        let json: String
        do {
            json = try SuiteFormat.json(report)
        } catch {
            print("windfall suite: cannot encode the report: \(error)\n", .error)
            return 2
        }
        print(options.json ? json : report.summary(verbose: options.verbose), .output)
        if let out = options.out {
            let url = paths.url(out)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(json.utf8).write(to: url)
            } catch {
                print("windfall suite: cannot write \(url.path): \(error.localizedDescription)\n", .error)
                return 2
            }
        }
        if let all = report as? AllSuitesReport, all.hasInputErrors { return 2 }
        return report.passed ? 0 : 1
    }

    private static func write(_ text: String, to handle: FileHandle) {
        handle.write(Data(text.utf8))
    }
}
