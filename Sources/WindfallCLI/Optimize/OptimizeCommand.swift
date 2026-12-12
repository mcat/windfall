import Foundation

public enum WindfallOptimize {
    public static func main(_ arguments: [String]) async -> Int32 {
        do {
            let options = try OptimizeOptions.parse(arguments)
            if options.help {
                print(OptimizeOptions.usage)
                return 0
            }
            return try await run(options)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            FileHandle.standardError.write(Data("windfall-optimize: \(message)\n".utf8))
            return 1
        }
    }

    private static func run(_ options: OptimizeOptions) async throws -> Int32 {
        let root = URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        let configURL = resolve(options.configPath, root: root)
        let workDirectory = resolve(options.workDirectory, root: root)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)

        let base = try OptimizerCandidateFactory.loadBase(configURL: configURL)
        let factory = OptimizerCandidateFactory(base: base, workDirectory: workDirectory)
        let corpus = try OpenDevCorpus.load(root: root)
        guard !corpus.train.isEmpty, !corpus.validation.isEmpty else {
            throw OptimizerError.message("the open dev split is empty; check the eval files")
        }
        let candidate = try factory.exportBase()

        if !options.live {
            let trainURL = workDirectory.appending(path: "train.jsonl")
            let validationURL = workDirectory.appending(path: "validation.jsonl")
            try OpenDevCorpus.write(corpus.train, to: trainURL)
            try OpenDevCorpus.write(corpus.validation, to: validationURL)
            print("dry run: no eval, reflection call or model call was made")
            print("open dev: \(corpus.cases.count) cases, \(corpus.train.count) train, \(corpus.validation.count) validation")
            print("train ids sha256: \(corpus.idHash(corpus.train))")
            print("validation ids sha256: \(corpus.idHash(corpus.validation))")
            print("base candidate: \(candidate.id)")
            print("candidate config: \(candidate.configURL.path)")
            print("budget: population \(options.population), generations \(options.generations), minibatch \(options.minibatch)")
            return 0
        }

        guard ProcessInfo.processInfo.environment["WINDFALL_GEPA_OWNER_APPROVED"] == "1" else {
            throw OptimizerError.message(
                "a live optimizer run needs the owner's approval: set WINDFALL_GEPA_OWNER_APPROVED=1"
            )
        }
        guard let reflection = try LiveReflectionClient.fromEnvironment(ProcessInfo.processInfo.environment) else {
            throw OptimizerError.message(
                "a live optimizer run needs WINDFALL_GEPA_BASE_URL and WINDFALL_GEPA_MODEL"
            )
        }
        let runner = SubprocessEvalRunner(
            binaryPath: options.evalBinary,
            workingDirectory: root,
            logDirectory: workDirectory.appending(path: "logs", directoryHint: .isDirectory)
        )
        let logURL = workDirectory.appending(path: "optimizer-log.jsonl")
        try? FileManager.default.removeItem(at: logURL)
        let optimizer = GEPAOptimizer(
            corpus: corpus,
            factory: factory,
            runner: runner,
            reflection: reflection,
            budget: OptimizerBudget(
                populationSize: options.population,
                generations: options.generations,
                minibatchSize: options.minibatch
            ),
            workDirectory: workDirectory,
            log: OptimizerRunLog(url: logURL)
        )
        let outcome = try await optimizer.run(base: candidate)
        print("case evaluations: \(outcome.caseEvaluations)")
        if let winner = outcome.winner {
            print("winner: \(winner.id)")
            print("winner config: \(winner.configURL.path)")
        } else {
            print("no winner")
        }
        print("run log: \(outcome.logURL.path)")
        return 0
    }

    private static func resolve(_ path: String, root: URL) -> URL {
        path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : root.appending(path: path)
    }
}

struct OptimizeOptions: Equatable {
    var configPath = ""
    var workDirectory = ""
    var evalBinary = ".build/release/windfall"
    var population = 4
    var generations = 5
    var minibatch = 16
    var live = false
    var help = false

    static let usage = """
    Usage: windfall-optimize --config BASE.json --work-dir DIR [options]

    Exports the four text components, builds a candidate config and, only with
    --live and the owner's approval, runs the GEPA-style search.

    Options:
      --config PATH        base EvalConfig JSON (required)
      --work-dir DIR       candidate, split and log folder (required)
      --eval-binary PATH   default .build/release/windfall
      --population N       default 4
      --generations N      default 5
      --minibatch N        default 16
      --live               run eval and reflection; needs WINDFALL_GEPA_OWNER_APPROVED=1,
                           WINDFALL_GEPA_BASE_URL and WINDFALL_GEPA_MODEL
      --help               this text

    Without --live it is a dry run: it exports the base candidate, writes the
    deterministic open dev split and makes no model or network call.
    """

    static func parse(_ arguments: [String]) throws -> OptimizeOptions {
        var options = OptimizeOptions()
        var index = 0
        func value(after flag: String) throws -> String {
            guard index + 1 < arguments.count else {
                throw OptimizerError.message("\(flag) needs a value")
            }
            index += 1
            return arguments[index]
        }
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--config": options.configPath = try value(after: argument)
            case "--work-dir": options.workDirectory = try value(after: argument)
            case "--eval-binary": options.evalBinary = try value(after: argument)
            case "--population":
                let text = try value(after: argument)
                guard let n = Int(text), (1...16).contains(n) else {
                    throw OptimizerError.message("--population needs 1 to 16")
                }
                options.population = n
            case "--generations":
                let text = try value(after: argument)
                guard let n = Int(text), (1...20).contains(n) else {
                    throw OptimizerError.message("--generations needs 1 to 20")
                }
                options.generations = n
            case "--minibatch":
                let text = try value(after: argument)
                guard let n = Int(text), (1...64).contains(n) else {
                    throw OptimizerError.message("--minibatch needs 1 to 64")
                }
                options.minibatch = n
            case "--live": options.live = true
            case "--help", "-h": options.help = true
            default:
                throw OptimizerError.message("unknown argument \(argument)\n" + usage)
            }
            index += 1
        }
        if !options.help {
            guard !options.configPath.isEmpty else { throw OptimizerError.message("--config is required") }
            guard !options.workDirectory.isEmpty else { throw OptimizerError.message("--work-dir is required") }
        }
        return options
    }
}