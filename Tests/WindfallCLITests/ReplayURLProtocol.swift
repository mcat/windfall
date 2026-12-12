import Foundation
import Synchronization

/// A canned HTTP reply for the confidence replay tests.
struct ReplayReply: Sendable {
    var status: Int
    var body: String
}

/// A URLProtocol that records requests and answers from a per-host handler.
/// It is registered even during replay, so any network attempt is counted.
final class ReplayURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, Data) -> ReplayReply

    private static let handlers = Mutex<[String: Handler]>([:])
    private static let recorded = Mutex<[String: Int]>([:])

    static func register(_ handler: @escaping Handler) -> String {
        let host = "replay-\(UUID().uuidString.lowercased()).test"
        handlers.withLock { $0[host] = handler }
        return host
    }

    static func requestCount(for host: String) -> Int {
        recorded.withLock { $0[host] ?? 0 }
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReplayURLProtocol.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host() ?? ""
        Self.recorded.withLock { $0[host, default: 0] += 1 }
        guard let handler = Self.handlers.withLock({ $0[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let reply = handler(request, Data())
        let response = HTTPURLResponse(
            url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}