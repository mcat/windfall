#if DEBUG
import Foundation
import WindfallKit

/// A stand-in for the on-device model, for end-to-end tests of the shell flow.
///
/// Debug builds only, and only when `WINDFALL_FAKE_MODEL` names a JSON file:
///
///     [{"match": "list files", "command": "ls -1", "explanation": "Lists files.", "text": "..."}]
///
/// A proposal comes from the first entry whose `match` is part of the request
/// and that has a `command`. An explanation comes from the first entry whose
/// `match` is part of the text to explain, the last command or the piped input,
/// and that has a `text` (or else an `explanation`). With no match the call
/// fails with an error that names the request, so a test sees what was asked.
struct FakeModel: CommandGenerating {
    /// One canned answer.
    struct Answer: Decodable, Sendable {
        var match: String
        var command: String?
        var explanation: String?
        var text: String?
    }

    static let environmentKey = "WINDFALL_FAKE_MODEL"

    /// The answers, or why the file could not be read.
    let answers: Result<[Answer], FakeModelError>

    var name: String { "fake" }

    /// The fake named by `WINDFALL_FAKE_MODEL`, or nil when it is unset or empty.
    static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> FakeModel? {
        guard let path = environment[environmentKey], !path.isEmpty else { return nil }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            return FakeModel(answers: .success(try JSONDecoder().decode([Answer].self, from: data)))
        } catch {
            return FakeModel(answers: .failure(FakeModelError("\(environmentKey): could not read \(path): \(error.localizedDescription)")))
        }
    }

    func propose(_ request: GenerationRequest) async throws -> Proposal {
        let answers = try answers.get()
        guard let answer = answers.first(where: { $0.command != nil && request.request.contains($0.match) }),
              let command = answer.command else {
            throw FakeModelError("fake model: no answer matches the request \"\(request.request)\"")
        }
        return Proposal(command: command, explanation: answer.explanation ?? "", source: .onDevice, examplesUsed: request.examples)
    }

    func explain(_ text: String, context: ShellContext) async throws -> String {
        let answers = try answers.get()
        let subjects = [text, context.lastCommand ?? "", context.stdinExcerpt ?? ""].filter { !$0.isEmpty }
        for answer in answers {
            guard let reply = answer.text ?? answer.explanation else { continue }
            if subjects.contains(where: { $0.contains(answer.match) }) { return reply }
        }
        throw FakeModelError("fake model: no answer matches the text to explain \"\(subjects.first ?? "")\"")
    }
}

/// Why the fake model could not answer.
struct FakeModelError: Error, LocalizedError, Sendable {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
#endif
