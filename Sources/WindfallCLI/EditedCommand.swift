import Foundation
import WindfallApp
import WindfallKit
import WindfallRecall
import WindfallRisk

/// `windfall --emit --edited [--unchanged | --proposed ORIGINAL] -- command`:
/// the second look at a command the user edited in `vared` inside the `wf`
/// function. No model call.
///
/// The classifier rates the command again and the policy decides as for any
/// proposal; an edit no riskier than the proposal it came from needs no second
/// panel. A command accepted unchanged keeps the check a proposal with lint
/// errors needs (a typed "yes"); an edited one is the user's own, as in
/// `windfall "request"`, so lint does not gate it.
enum EditedCommand {
    static func run(
        command: String, unchanged: Bool, proposed: String? = nil, options: GlobalOptions,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> Int32 {
        var check: String?
        if unchanged {
            let issues = await ShellNamesValidator.wrap(Composition.linter()).validate(command)
            if issues.contains(where: { $0.severity == .error }) {
                check = ApprovalFlow.lintErrorsNotice
            }
        }
        let classifier = RiskClassifier()
        let flow = ApprovalFlow(classifier: classifier, runner: Runner())
        let proposedRisk = proposed.map { classifier.assess($0).level }
        let action = flow.handleEdited(command, unchanged: unchanged, check: check, proposedRisk: proposedRisk, ui: TerminalUI(surface: .terminal))
        Output.emit(action)
        // The record of the proposal this edit came from, when the zsh integration named it.
        EditedOutcome.record(action, command: command, unchanged: unchanged, options: options, environment: environment)
        return action.exitStatus
    }
}

/// `windfall --learn COMMAND -- request`: saves a command that `wf` ran in the
/// shell with exit 0 to personal history, as `windfall "request"` does for its
/// own runs. Destructive commands are never saved, and neither are commands
/// suggested for a question about the output (`wf ? why did it fail`, `wf kill
/// it`): the question is no request a later one could be like. Quiet, since it
/// runs in the background.
enum LearnCommand {
    static func run(
        request: String, command: String, options: GlobalOptions,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Int32 {
        guard !options.noHistory, isRequest(request) else { return 0 }
        let risk = RiskClassifier().assess(command)
        guard risk.level < .destructive else { return 0 }
        let context = ShellContext(cwd: FileManager.default.currentDirectoryPath, shell: "/bin/zsh", osVersion: "")
        do {
            let log = HistoryLog(fileURL: HistoryLog.defaultURL(environment: environment))
            try HistoryRecorder(log: log).record(request: request, command: command, risk: risk.level, context: context)
        } catch {
            Output.err("windfall: could not save to history: \(TerminalText.visible(error.localizedDescription))\n")
            return 1
        }
        return 0
    }

    /// True when `request` asked for a command, not about the last output
    /// or for one of windfall's own subcommands.
    static func isRequest(_ request: String) -> Bool {
        UnderstandingRoute.classify([request]) == .notOurs
    }
}
