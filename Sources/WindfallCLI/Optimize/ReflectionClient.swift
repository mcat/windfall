import Foundation

/// What the reflection model sees. It carries no case id, request, reference,
/// model command or trace: only the component, aggregate objective and
/// failure-cause counts.
struct OptimizerReflectionRequest: Codable, Sendable, Hashable {
    var component: String
    var currentText: String
    var generation: Int
    var objective: EvalObjective?
    var failureCauses: [String: Int]

    init(
        component: String,
        currentText: String,
        generation: Int,
        objective: EvalObjective?,
        failureCauses: [String: Int]
    ) {
        self.component = component
        self.currentText = currentText
        self.generation = generation
        self.objective = objective
        self.failureCauses = failureCauses
    }
}

/// The reflection model's full replacement for the one component.
struct OptimizerReflectionEdit: Codable, Sendable, Hashable {
    var component: String
    var text: String

    init(component: String, text: String) {
        self.component = component
        self.text = text
    }
}

protocol ReflectionClient: Sendable {
    func propose(_ request: OptimizerReflectionRequest) async throws -> OptimizerReflectionEdit
}

/// A scripted reflection client for tests.
struct FakeReflectionClient: ReflectionClient {
    typealias Handler = @Sendable (OptimizerReflectionRequest) async throws -> OptimizerReflectionEdit

    private let handler: Handler

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    func propose(_ request: OptimizerReflectionRequest) async throws -> OptimizerReflectionEdit {
        try await handler(request)
    }
}

/// An OpenAI-compatible Chat Completions client. It is constructed only for an
/// owner-approved live run; tests use a URLProtocol stub, never the network.
struct LiveReflectionClient: ReflectionClient, @unchecked Sendable {
    var endpoint: URL
    var model: String
    var apiKey: String
    var session: URLSession

    init(endpoint: URL, model: String, apiKey: String, session: URLSession = .shared) {
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.session = session
    }

    /// Nil when the base URL or model is absent, so a dry run needs no endpoint.
    static func fromEnvironment(
        _ environment: [String: String],
        session: URLSession = .shared
    ) throws -> LiveReflectionClient? {
        guard let base = environment["WINDFALL_GEPA_BASE_URL"], !base.isEmpty,
              let model = environment["WINDFALL_GEPA_MODEL"], !model.isEmpty else {
            return nil
        }
        let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
        let urlText = trimmed.hasSuffix("/chat/completions") ? trimmed : trimmed + "/chat/completions"
        guard let endpoint = URL(string: urlText) else {
            throw OptimizerError.message("WINDFALL_GEPA_BASE_URL is not a valid URL")
        }
        return LiveReflectionClient(
            endpoint: endpoint,
            model: model,
            apiKey: environment["WINDFALL_GEPA_API_KEY"] ?? "",
            session: session
        )
    }

    private struct ChatRequest: Encodable {
        var model: String
        var messages: [Message]
        var temperature: Double
        var responseFormat: ResponseFormat

        struct Message: Encodable {
            var role: String
            var content: String
        }

        struct ResponseFormat: Encodable {
            var type: String
        }

        enum CodingKeys: String, CodingKey {
            case model, messages, temperature
            case responseFormat = "response_format"
        }
    }

    private struct ChatResponse: Decodable {
        var choices: [Choice]

        struct Choice: Decodable {
            var message: Message
        }

        struct Message: Decodable {
            var content: String
        }
    }

    func propose(_ request: OptimizerReflectionRequest) async throws -> OptimizerReflectionEdit {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let requestJSON: String
        do {
            requestJSON = String(decoding: try encoder.encode(request), as: UTF8.self)
        } catch {
            throw OptimizerError.message("cannot encode reflection request: \(error.localizedDescription)")
        }
        let system = """
        You improve one text component of a terminal command agent. Make the smallest general edit \\
        that addresses the aggregate feedback. Do not encode a specific request, command, file name or \\
        case. Reply with one JSON object only: {"component":"\(request.component)","text":"full replacement"}.
        """
        let body = ChatRequest(
            model: model,
            messages: [
                .init(role: "system", content: system),
                .init(role: "user", content: requestJSON),
            ],
            temperature: 0,
            responseFormat: .init(type: "json_object")
        )
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        do {
            urlRequest.httpBody = try encoder.encode(body)
        } catch {
            throw OptimizerError.message("cannot encode reflection request body: \(error.localizedDescription)")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch {
            throw OptimizerError.message("reflection request failed: \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw OptimizerError.message("reflection endpoint returned HTTP \(status)")
        }
        let content: String
        do {
            content = try JSONDecoder().decode(ChatResponse.self, from: data).choices.first?.message.content ?? ""
        } catch {
            throw OptimizerError.message("cannot decode reflection response: \(error.localizedDescription)")
        }
        let edit = try Self.decodeEdit(content)
        guard edit.component == request.component else {
            throw OptimizerError.message(
                "reflection edited \(edit.component), expected \(request.component)"
            )
        }
        return edit
    }

    static func decodeEdit(_ content: String) throws -> OptimizerReflectionEdit {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let edit = try? JSONDecoder().decode(OptimizerReflectionEdit.self, from: Data(trimmed.utf8)) {
            return edit
        }
        guard let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end else {
            throw OptimizerError.message("reflection reply has no JSON object")
        }
        let json = String(trimmed[start...end])
        do {
            return try JSONDecoder().decode(OptimizerReflectionEdit.self, from: Data(json.utf8))
        } catch {
            throw OptimizerError.message("cannot decode reflection edit: \(error.localizedDescription)")
        }
    }
}