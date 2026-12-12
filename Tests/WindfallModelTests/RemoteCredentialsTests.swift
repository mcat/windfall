import Foundation
import Synchronization
import Testing
import WindfallKit
@testable import WindfallModel

/// The API key and configured headers go over https, or over http to this
/// Mac only. A remote on plain http elsewhere gets the request without them,
/// and a warning says so once per run.
@Suite struct RemoteCredentialsTests {
    /// Warning lines collected instead of printed.
    final class Lines: Sendable {
        private let lines = Mutex<[String]>([])
        var all: [String] { lines.withLock { $0 } }
        func append(_ line: String) { lines.withLock { $0.append(line) } }
    }

    /// Warnings that go to the returned lines.
    static func collecting() -> (OneTimeWarnings, Lines) {
        let lines = Lines()
        return (OneTimeWarnings { lines.append($0) }, lines)
    }

    static func config(_ baseURL: String) -> RemoteConfig {
        RemoteConfig(baseURL: baseURL, model: "pcc", apiKeyEnv: "WF_KEY", headers: ["X-Team": "blue"])
    }

    static let message = [ChatWire.Message(role: "user", content: "hi")]

    @Test(arguments: ["127.0.0.1", "127.0.0.53", "127.255.255.254", "::1", "[::1]", "0:0:0:0:0:0:0:1", "localhost", "LocalHost"])
    func loopbackHosts(host: String) {
        #expect(RemoteConfig.isLoopback(host: host))
    }

    @Test(arguments: [
        "10.0.0.5", "128.0.0.1", "126.255.255.255", "0.0.0.0", "::", "::2", "::ffff:127.0.0.1", "fe80::1",
        "127.0.0.1.example.com", "localhost.example.com", "mylocalhost", "127.1", "0x7f000001", "example.com", "",
        // These reach this Mac too, but only exact forms count: the key is withheld (fail closed).
        "localhost.", "0x7f.1", "[::ffff:127.0.0.1]",
    ])
    func otherHosts(host: String) {
        #expect(!RemoteConfig.isLoopback(host: host))
    }

    @Test(arguments: [
        "https://api.example.com/v1", "https://10.0.0.5/v1", "http://127.0.0.1:1976/v1", "http://127.9.9.9/v1",
        "http://[::1]:1976/v1", "http://localhost:1976/v1", "HTTP://LOCALHOST/v1",
    ])
    func credentialsGo(baseURL: String) throws {
        let url = try #require(Self.config(baseURL).chatCompletionsURL)
        #expect(RemoteConfig.sendsCredentials(to: url))
        #expect(Self.config(baseURL).plainHTTPWarning == nil)
    }

    /// The host is parsed from the URL: text that looks like a loopback
    /// address elsewhere in it does not count.
    @Test(arguments: [
        "http://10.0.0.5:1976/v1", "http://api.example.com/v1", "HTTP://api.example.com/v1",
        "http://127.0.0.1.example.com/v1", "http://localhost@evil.example/v1", "http://evil.example/127.0.0.1/v1",
        "http://evil.example/v1?host=localhost", "http://[fe80::1]/v1",
    ])
    func credentialsStay(baseURL: String) throws {
        let url = try #require(Self.config(baseURL).chatCompletionsURL)
        #expect(!RemoteConfig.sendsCredentials(to: url))
        let warning = try #require(Self.config(baseURL).plainHTTPWarning)
        #expect(warning.contains("plain http to \(try #require(url.host(percentEncoded: false)))"))
        #expect(warning.contains("no API key or headers are sent"))
        #expect(!warning.contains("\n"))
    }

    @Test func aPlainHTTPRemoteGetsNoKeyOrHeaders() throws {
        let (warnings, sink) = Self.collecting()
        var remote = RemoteGenerator(config: Self.config("http://10.0.0.5:1976/v1"), environment: ["WF_KEY": "sekret"])
        remote.warnings = warnings
        let request = try remote.makeRequest(Self.message, structured: true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Team") == nil)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.url?.absoluteString == "http://10.0.0.5:1976/v1/chat/completions")
        // A run that makes many requests warns once.
        _ = try remote.makeRequest(Self.message, structured: false)
        #expect(sink.all == ["plain http to 10.0.0.5, so no API key or headers are sent; use https"])
    }

    @Test(arguments: ["https://api.example.com/v1", "http://127.0.0.1:1976/v1", "http://[::1]:1976/v1", "http://localhost:1976/v1"])
    func httpsAndLoopbackRemotesGetTheKeyAndHeaders(baseURL: String) throws {
        let (warnings, sink) = Self.collecting()
        var remote = RemoteGenerator(config: Self.config(baseURL), environment: ["WF_KEY": "sekret"])
        remote.warnings = warnings
        let request = try remote.makeRequest(Self.message, structured: true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sekret")
        #expect(request.value(forHTTPHeaderField: "X-Team") == "blue")
        #expect(sink.all.isEmpty)
    }

    /// The whole path, through the network stack: what reaches the server.
    @Test func whatAPlainHTTPServerReceives() async throws {
        let reply = #"{"choices":[{"message":{"content":"{\"command\":\"ls\",\"explanation\":\"Lists.\"}"}}]}"#
        let host = StubURLProtocol.register { _, _ in StubReply(status: 200, body: reply) }
        let (warnings, sink) = Self.collecting()
        var remote = RemoteGenerator(config: Self.config("http://\(host)/v1"), session: StubURLProtocol.makeSession(), environment: ["WF_KEY": "sekret"])
        remote.warnings = warnings
        _ = try await remote.propose(GenerationRequest(request: "list files", context: ShellContext(cwd: "/tmp", shell: "zsh", osVersion: "27.0")))
        _ = try await remote.explain("ls", context: ShellContext(cwd: "/tmp", shell: "zsh", osVersion: "27.0"))
        let sent = StubURLProtocol.requests(for: host)
        #expect(sent.count == 2)
        for (request, _) in sent {
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "X-Team") == nil)
        }
        #expect(sink.all.count == 1)
    }

    /// Only https and http are allowed. URLSession sends a ws:// request as
    /// plain cleartext HTTP, so a scheme check that only refused "http" let
    /// the key and headers go to any host in the clear.
    @Test(arguments: [
        "ws://10.0.0.5:1976/v1", "WS://10.0.0.5:1976/v1", "ws://127.0.0.1:1976/v1", "wss://api.example.com/v1",
        "ftp://api.example.com/v1", "file:///tmp/v1", "unix:///tmp/fm.sock", "httpx://api.example.com/v1",
        "api.example.com/v1", "//api.example.com/v1",
    ])
    func otherSchemesGetNoCredentials(baseURL: String) throws {
        let url = try #require(Self.config(baseURL).chatCompletionsURL)
        #expect(!RemoteConfig.sendsCredentials(to: url))
        #expect(!RemoteConfig.usesSupportedScheme(url))
        var request = URLRequest(url: url)
        #expect(!Self.config(baseURL).addCredentials(to: &request, environment: ["WF_KEY": "sekret"]))
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "X-Team") == nil)
    }

    /// A remote whose baseURL is not http or https is refused before anything is sent.
    @Test(arguments: ["ws://10.0.0.5:1976/v1", "WSS://api.example.com/v1", "ftp://api.example.com/v1"])
    func otherSchemesAreRefused(baseURL: String) throws {
        let remote = RemoteGenerator(config: Self.config(baseURL), environment: ["WF_KEY": "sekret"])
        #expect(throws: WindfallModelError.self) { try remote.makeRequest(Self.message, structured: true) }
        do {
            _ = try remote.makeRequest(Self.message, structured: true)
        } catch {
            #expect(error.localizedDescription.contains("https"), "\(error.localizedDescription)")
        }
    }

    @Test func eachWarningShowsOnce() {
        let (warnings, sink) = Self.collecting()
        warnings.show("a")
        warnings.show("b")
        warnings.show("a")
        #expect(sink.all == ["a", "b"])
    }
}
