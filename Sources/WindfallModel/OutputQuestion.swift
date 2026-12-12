import Foundation
import WindfallKit

/// A question about what a command printed: `wf ?`, `windfall explain` with
/// nothing to explain, or `wf "which of these is biggest?"`.
public struct OutputQuestion: Sendable, Hashable {
    /// The command line that printed the output. Nil for piped input.
    public var command: String?
    /// Its exit status, when known.
    public var status: Int32?
    /// What it printed, as plain text. Nil when windfall has no output.
    public var output: String?
    /// True when the output was already cut before it reached windfall, as
    /// when `windfall shell` kept only its head and tail.
    public var outputWasCut: Bool
    /// The user's question. Nil asks what happened.
    public var question: String?
    /// Two lines instead of up to six, for the Ctrl-G explain.
    public var brief: Bool

    public init(command: String?, status: Int32?, output: String?, outputWasCut: Bool = false, question: String? = nil, brief: Bool = false) {
        self.command = command
        self.status = status
        self.output = output
        self.outputWasCut = outputWasCut
        self.question = question
        self.brief = brief
    }

    /// Most lines in an answer.
    public var maxLines: Int { brief ? 2 : 6 }
}

/// The model's answer, and whether the output in the prompt was cut to fit.
public struct OutputAnswer: Sendable, Hashable {
    public var text: String
    /// True when part of the output was left out of the prompt.
    public var outputCut: Bool

    public init(text: String, outputCut: Bool) {
        self.text = text
        self.outputCut = outputCut
    }
}

/// A generator that can answer questions about a command's output.
public protocol OutputAnswering: Sendable {
    func answer(_ question: OutputQuestion, context: ShellContext) async throws -> OutputAnswer
}

extension OnDeviceGenerator: OutputAnswering {
    /// One call on the model with the output prompt, cut to fit its window.
    public func answer(_ question: OutputQuestion, context: ShellContext) async throws -> OutputAnswer {
        if model.isSystem, textResponder == nil { try Self.requireAvailable() }
        do {
            let window = contextSize()
            let assembled = try await budgetedBuilder(window: window).outputPrompt(for: question, context: context)
            let content: String
            if let textResponder {
                content = try await textResponder(ModelCall(
                    instructions: assembled.instructions, prompt: assembled.prompt, options: options,
                    tokenCount: assembled.tokenCount, contextSize: window, examplesUsed: [], listingCount: 0
                ))
            } else {
                content = try await model.text(instructions: assembled.instructions, prompt: assembled.prompt, options: options)
            }
            return OutputAnswer(text: OutputCleanup.lines(content, max: question.maxLines), outputCut: assembled.outputCut)
        } catch {
            throw WindfallModelError.from(error)
        }
    }
}

extension RemoteGenerator: OutputAnswering {
    /// The same prompt sent to the remote model, redacted when `redactSecrets` is on.
    public func answer(_ question: OutputQuestion, context: ShellContext) async throws -> OutputAnswer {
        let assembled = try await promptBuilder.outputPrompt(for: question, context: context)
        let request = try makeRequest([
            ChatWire.Message(role: "system", content: outgoing(assembled.instructions)),
            ChatWire.Message(role: "user", content: outgoing(assembled.prompt)),
        ], structured: false)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await RemoteHTTP.data(for: request, session: session)
        } catch {
            throw WindfallModelError.remoteUnreachable(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw WindfallModelError.remoteHTTP(status: status, body: String(decoding: data, as: UTF8.self))
        }
        guard let decoded = try? JSONDecoder().decode(ChatWire.Response.self, from: data),
              let content = decoded.choices.first?.message.content else {
            throw WindfallModelError.malformedResponse("unexpected Chat Completions response")
        }
        return OutputAnswer(text: OutputCleanup.lines(content, max: question.maxLines), outputCut: assembled.outputCut)
    }
}
