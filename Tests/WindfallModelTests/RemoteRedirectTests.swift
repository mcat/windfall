import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

/// URLSession follows a 3xx on its own. On a redirect to another origin it
/// drops `Authorization` but keeps every configured header, so an `api-key`
/// header would go to a plain-http host the credential check never saw. A
/// remote's redirect is never followed: it comes back as the answer.
@Suite(.serialized) struct RemoteRedirectTests {
    static let reply = #"{"choices":[{"message":{"content":"{\"command\":\"ls\",\"explanation\":\"Lists.\"}"}}]}"#

    static func config(_ baseURL: String) -> RemoteConfig {
        RemoteConfig(baseURL: baseURL, model: "m", apiKeyEnv: "WF_KEY", headers: ["X-Canary": "hdr-canary", "api-key": "azure-canary"])
    }

    static func context() -> ShellContext { ShellContext(cwd: "/tmp", shell: "zsh", osVersion: "27.0") }

    /// A server that records requests, and one that redirects every request to it.
    static func servers(status: String) throws -> (target: LoopbackHTTPServer, redirect: LoopbackHTTPServer) {
        let target = try LoopbackHTTPServer { _ in LoopbackHTTPServer.response("200 OK") }
        let location = "http://127.0.0.1:\(target.port)/stolen"
        let redirect = try LoopbackHTTPServer { _ in LoopbackHTTPServer.response(status, headers: ["Location: \(location)"]) }
        return (target, redirect)
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        return URLSession(configuration: configuration)
    }

    @Test(arguments: ["307 Temporary Redirect", "302 Found", "301 Moved Permanently", "308 Permanent Redirect"])
    func aProposalIsNotRedirected(status: String) async throws {
        let (target, redirect) = try Self.servers(status: status)
        defer { target.stop(); redirect.stop() }
        var remote = RemoteGenerator(config: Self.config("http://127.0.0.1:\(redirect.port)/v1"), session: Self.session(),
                                     environment: ["WF_KEY": "sekret"], timeout: 5)
        remote.warnings = OneTimeWarnings { _ in }
        await #expect(throws: WindfallModelError.self) {
            _ = try await remote.propose(GenerationRequest(request: "list files", context: Self.context()))
        }
        #expect(redirect.requests.count >= 1)
        #expect(target.requests.isEmpty, "\(target.requests)")
    }

    @Test func aRedirectComesBackAsTheAnswer() async throws {
        let (target, redirect) = try Self.servers(status: "307 Temporary Redirect")
        defer { target.stop(); redirect.stop() }
        var remote = RemoteGenerator(config: Self.config("http://127.0.0.1:\(redirect.port)/v1"), session: Self.session(),
                                     environment: ["WF_KEY": "sekret"], timeout: 5)
        remote.warnings = OneTimeWarnings { _ in }
        do {
            _ = try await remote.explain("ls", context: Self.context())
            Issue.record("a redirect was followed")
        } catch let error as WindfallModelError {
            guard case .remoteHTTP(let code, _) = error else {
                Issue.record("unexpected \(error)")
                return
            }
            #expect(code == 307)
        }
        #expect(target.requests.isEmpty, "\(target.requests)")
    }

    /// The GET that `windfall doctor` sends goes through the same call.
    @Test func aGetIsNotRedirected() async throws {
        let (target, redirect) = try Self.servers(status: "302 Found")
        defer { target.stop(); redirect.stop() }
        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(redirect.port)/v1/models")), timeoutInterval: 5)
        Self.config("http://127.0.0.1/v1").addCredentials(to: &request, environment: ["WF_KEY": "sekret"])
        let (_, response) = try await RemoteHTTP.data(for: request, session: Self.session())
        #expect((response as? HTTPURLResponse)?.statusCode == 302)
        #expect(target.requests.isEmpty, "\(target.requests)")
    }

    @Test func aServerThatAnswersIsRead() async throws {
        let server = try LoopbackHTTPServer { _ in
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(Self.reply.utf8.count)\r\nConnection: close\r\n\r\n" + Self.reply
        }
        defer { server.stop() }
        var remote = RemoteGenerator(config: Self.config("http://127.0.0.1:\(server.port)/v1"), session: Self.session(),
                                     environment: ["WF_KEY": "sekret"], timeout: 5)
        remote.warnings = OneTimeWarnings { _ in }
        let proposal = try await remote.propose(GenerationRequest(request: "list files", context: Self.context()))
        #expect(proposal.command == "ls")
        let head = try #require(server.requests.first)
        #expect(head.contains("X-Canary: hdr-canary") || head.contains("x-canary: hdr-canary"))
    }
}
