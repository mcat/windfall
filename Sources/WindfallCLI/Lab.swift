import Foundation
import WindfallModel

/// Flags only windfall-lab takes.
public struct LabOptions: Sendable, Equatable {
    /// A Core AI export folder. Nil runs the system model, like windfall.
    public var model: String?
    public var emulation: ContextEmulation = .core3
    public var reasoning: LocalReasoning = .off

    public init(model: String? = nil, emulation: ContextEmulation = .core3, reasoning: LocalReasoning = .off) {
        self.model = model
        self.emulation = emulation
        self.reasoning = reasoning
    }
}

/// Takes windfall-lab's own flags out of a command line and leaves the rest
/// for `ArgumentParser`, so every windfall command and flag works the same.
public enum LabArguments {
    static let flags: Set<String> = ["--model", "--emulate", "--reasoning"]

    /// Splits `arguments` into lab options and the arguments windfall parses.
    /// Lab flags may appear anywhere before `--`. A `suite` command line is
    /// passed through whole, since suites take no model.
    public static func split(_ arguments: [String]) throws -> (LabOptions, [String]) {
        if arguments.first == "suite" { return (LabOptions(), arguments) }
        var options = LabOptions()
        var rest: [String] = []
        var emulationGiven = false
        var reasoningGiven = false
        var index = 0
        func value(for flag: String) throws -> String {
            index += 1
            guard index < arguments.count, !arguments[index].hasPrefix("--") else { throw ArgumentError("\(flag) needs a value") }
            return arguments[index]
        }
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--" {
                rest += arguments[index...]
                break
            }
            switch arg {
            case "--model":
                options.model = try value(for: arg)
            case "--emulate":
                let text = try value(for: arg)
                guard let mode = ContextEmulation(rawValue: text) else {
                    throw ArgumentError("--emulate takes \(ContextEmulation.allCases.map(\.rawValue).joined(separator: ", ")), got \(text)")
                }
                options.emulation = mode
                emulationGiven = true
            case "--reasoning":
                let text = try value(for: arg)
                guard let mode = LocalReasoning(rawValue: text) else {
                    throw ArgumentError("--reasoning takes off or model, got \(text)")
                }
                options.reasoning = mode
                reasoningGiven = true
            default:
                rest.append(arg)
                // Copy a windfall flag's values as they are, so a value that looks like a lab flag stays a value.
                for _ in 0..<(ArgumentParser.valueFlags[arg] ?? 0) where index + 1 < arguments.count {
                    index += 1
                    rest.append(arguments[index])
                }
            }
            index += 1
        }
        if options.model == nil, emulationGiven || reasoningGiven {
            throw ArgumentError("\(emulationGiven ? "--emulate" : "--reasoning") needs --model PATH, a Core AI export folder")
        }
        return (options, rest)
    }
}

/// Loads a stand-in model. windfall-lab passes the Core AI loader.
public typealias LocalModelLoader = @Sendable (_ folder: URL, _ emulation: ContextEmulation, _ reasoning: LocalReasoning) async throws -> LocalModel

extension WindfallCLI {
    /// Entry point for windfall-lab: windfall's commands, with `--model`,
    /// `--emulate` and `--reasoning`, and `tokens` to compare token counts.
    /// `environment` names the windfall home, as for `main`.
    public static func labMain(
        _ arguments: [String], load: LocalModelLoader, environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        let lab: LabOptions
        let rest: [String]
        do {
            (lab, rest) = try LabArguments.split(arguments)
        } catch {
            Output.err("windfall-lab: \(error.localizedDescription)\nRun windfall-lab --help for usage.\n")
            return 2
        }
        let tokens = LabTokens.parse(rest)
        guard let path = lab.model else {
            if tokens != nil {
                Output.err("windfall-lab: tokens needs --model PATH\n")
                return 2
            }
            return await main(rest, local: nil, program: "windfall-lab", environment: environment)
        }
        // Commands that never call the model, and command lines with a
        // mistake that main reports, do not wait for the model to load.
        if tokens == nil, (try? ArgumentParser.parse(rest))?.command.callsModel != true {
            return await main(rest, local: nil, program: "windfall-lab", environment: environment)
        }

        let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let clock = ContinuousClock()
        let start = clock.now
        let local: LocalModel
        do {
            local = try await load(folder, lab.emulation, lab.reasoning)
        } catch {
            Output.err("windfall-lab: cannot load \(folder.path): \(error.localizedDescription)\n")
            return 1
        }
        let seconds = String(format: "%.1f", (clock.now - start).secondsValue)
        Output.err("windfall-lab: \(local.identity.summary), budget \(PromptBudget.forContextSize(local.contextSize)), loaded in \(seconds) s\n")
        for warning in local.warnings { Output.err("windfall-lab: warning: \(warning)\n") }
        if let tokens {
            return await LabTokens.run(tokens, local: local)
        }
        return await main(rest, local: local, program: "windfall-lab", environment: environment)
    }
}

extension CLICommand {
    /// False for commands that never reach a generator.
    var callsModel: Bool {
        switch self {
        case .propose, .explain: true
        case .eval(let options): options.compare == nil && !options.retrievalOnly
        case .help, .helpTopic, .version, .initShell, .doctor, .suite, .outcomes: false
        case .flow(let command): command.callsModel
        }
    }
}
