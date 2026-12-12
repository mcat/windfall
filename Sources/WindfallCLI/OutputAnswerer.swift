import Foundation
import WindfallApp
import WindfallKit
import WindfallModel

/// Asks the model about an output: the remote one when `--remote` or the
/// config says always, the on-device one otherwise, with the remote as a
/// fallback for `onFailure`, as `Agent.explain` does. Every call has the
/// same 30 s limit as a command proposal.
struct OutputAnswerer {
    let primary: any CommandGenerating
    let remote: (any OutputAnswering)?
    let escalation: WindfallApp.EscalationPolicy
    var seconds = Composition.onDeviceTimeLimit

    init(parts: Composition, escalation: WindfallApp.EscalationPolicy) {
        // The fake model never reaches the network.
        self.init(primary: parts.primary, remote: Composition.usesFakeModel ? nil : parts.remote, escalation: escalation)
    }

    /// An answerer on given generators, as the eval builds it.
    init(primary: any CommandGenerating, remote: (any OutputAnswering)?, escalation: WindfallApp.EscalationPolicy) {
        self.primary = primary
        self.remote = remote
        self.escalation = escalation
    }

    func answer(_ question: OutputQuestion, context: ShellContext) async throws -> OutputAnswer {
        try await sourcedAnswer(question, context: context).answer
    }

    /// The answer and which model gave it, for the outcome log. The same calls as `answer`.
    func sourcedAnswer(_ question: OutputQuestion, context: ShellContext) async throws -> (answer: OutputAnswer, source: OutcomeRecord.Source) {
        if escalation == .always, let remote {
            return (try await limited("remote") { try await remote.answer(question, context: context) }, .remote)
        }
        do {
            let primary = primary
            return (try await limited(primary.name) { try await Self.ask(primary, question, context: context) }, .onDevice)
        } catch {
            guard escalation == .onFailure, let remote else { throw error }
            return (try await limited("remote") { try await remote.answer(question, context: context) }, .escalated)
        }
    }

    /// The output prompt when the generator has one. A generator without it,
    /// such as the test fake, gets the classic explain call with the output as
    /// piped input and the command as the last command.
    static func ask(_ generator: any CommandGenerating, _ question: OutputQuestion, context: ShellContext) async throws -> OutputAnswer {
        if let answering = generator as? any OutputAnswering {
            return try await answering.answer(question, context: context)
        }
        var plain = context
        plain.lastCommand = question.command
        plain.lastExitStatus = question.status
        let excerpt = question.output.map { OutputExcerpt.make($0, maxBytes: 6000, alreadyCut: question.outputWasCut) }
        plain.stdinExcerpt = excerpt?.text
        let text = try await generator.explain(question.question ?? question.command ?? "", context: plain)
        return OutputAnswer(text: text, outputCut: excerpt?.cut ?? question.outputWasCut)
    }

    private func limited<T: Sendable>(_ name: String, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let seconds = seconds
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw GenerationTimeout(generator: name, seconds: seconds)
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw GenerationTimeout(generator: name, seconds: seconds) }
            return first
        }
    }
}
