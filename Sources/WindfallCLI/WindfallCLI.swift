import Foundation
import WindfallKit
import WindfallModel
import WindfallSuites

/// Entry point for the windfall executable.
public enum WindfallCLI {
    /// Parses `arguments` (without the program name), runs the command and returns the exit status.
    public static func main(_ arguments: [String]) async -> Int32 {
        await main(arguments, local: nil, program: "windfall")
    }

    /// The same, with generation on `local` instead of the system model when
    /// it is set. windfall-lab calls this; `program` names it in messages.
    /// `environment` names the windfall home (config, personal history, the
    /// outcome log, captured output, the prewarm lock) and holds the zsh
    /// integration's variables.
    static func main(
        _ arguments: [String], local: LocalModel?, program: String,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        // Under --emit, stdout is run by the shell: from here on only an approved command reaches it.
        if Output.emitRequested(arguments) { Output.reserveStandardOutputForCommands() }
        // The outcome log's words never reach the routes that ask a model.
        if arguments.first == "outcomes" { return OutcomesCommand.run(Array(arguments.dropFirst()), environment: environment) }
        if let status = await UnderstandingRoute.run(arguments, local: local, environment: environment) { return status }
        let parsed: ParsedArguments
        do {
            parsed = try ArgumentParser.parse(arguments)
        } catch {
            let widget = arguments.contains("--widget")
            Output.err((widget ? "" : "\(program): ") + TerminalText.visible(error.localizedDescription, keepingNewlines: true) + "\n")
            if !widget { Output.err("Run \(program) --help for usage.\n") }
            return widget ? 1 : 2
        }

        switch parsed.command {
        case .help:
            // A bare `wf` gets the short version, so the prompt is not buried.
            if arguments.isEmpty, program == "windfall" {
                Output.out(Usage.short)
                return 0
            }
            Output.out(program == "windfall" ? Usage.text : Usage.text + Usage.labText)
            return 0
        case .helpTopic(.eval):
            Output.out(program == "windfall" ? Usage.evalHelp : Usage.evalHelp + Usage.labText)
            return 0
        case .helpTopic(.explain):
            Output.out(Usage.explainHelp)
            return 0
        case .version:
            Output.out("\(program) \(Usage.version)\n")
            return 0
        case .initShell:
            Output.out(ShellScript.zsh)
            return 0
        case .propose(let request, let widget):
            return await ProposeCommand.run(request: request, widget: widget, options: parsed.options, local: local, environment: environment)
        case .explain(let text):
            return await ExplainCommand.run(text: text, options: parsed.options, local: local, environment: environment)
        case .doctor:
            return await DoctorCommand.run(options: parsed.options, environment: environment)
        case .eval(let options):
            return await EvalCommand.run(options: options, global: parsed.options, local: local, environment: environment)
        case .suite(let arguments):
            return await SuiteCommand.run(arguments: arguments)
        case .outcomes(let arguments):
            return OutcomesCommand.run(arguments, environment: environment)
        case .flow(let command):
            return await command.run(options: parsed.options, local: local, environment: environment)
        }
    }
}
