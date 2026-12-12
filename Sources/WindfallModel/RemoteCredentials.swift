import Darwin
import Foundation
import Synchronization
import WindfallKit

/// When a remote gets the API key and the configured headers.
///
/// A key sent over plain http to another machine can be read by anyone on
/// the way, so windfall sends `Authorization` and `headers` only over https,
/// or over http to this Mac: localhost, 127.0.0.0/8 or ::1, parsed from the
/// request's URL, never matched as text. A remote on plain http elsewhere
/// still gets the request, without them, and a warning says so once per run.
/// Any other scheme is refused: URLSession sends a `ws://` request as plain
/// http too. A redirect is never followed (`RemoteHTTP`), since the check
/// sees only the first URL.
extension RemoteConfig {
    /// True when a request to `url` may carry the API key and `headers`:
    /// https, or http to a loopback host. Every other scheme gets neither.
    public static func sendsCredentials(to url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "https":
            return true
        case "http":
            guard let host = url.host(percentEncoded: false) else { return false }
            return isLoopback(host: host)
        default:
            return false
        }
    }

    /// True for the schemes a remote may use: https, and http.
    public static func usesSupportedScheme(_ url: URL) -> Bool {
        ["https", "http"].contains(url.scheme?.lowercased() ?? "")
    }

    /// The warning for a request to `url` that goes without the API key and
    /// headers, or nil when they are sent. One line, without a "windfall:" prefix.
    public static func plainHTTPWarning(for url: URL) -> String? {
        guard !sendsCredentials(to: url) else { return nil }
        guard usesSupportedScheme(url) else { return schemeProblem(url) }
        let host = url.host(percentEncoded: false).map { TerminalText.visible($0) } ?? "the remote"
        return "plain http to \(host), so no API key or headers are sent; use https"
    }

    /// Why `url` cannot be a remote, or nil when its scheme is https or http.
    public static func schemeProblem(_ url: URL) -> String? {
        guard !usesSupportedScheme(url) else { return nil }
        let scheme = url.scheme.map { TerminalText.visible($0) + "://" } ?? "no scheme"
        return "the remote's baseURL uses \(scheme), so nothing is sent; use https (or http for this Mac)"
    }

    /// The warning for this config's Chat Completions URL, or nil. See `plainHTTPWarning(for:)`.
    public var plainHTTPWarning: String? {
        chatCompletionsURL.flatMap(Self.plainHTTPWarning(for:))
    }

    /// Sets `Authorization: Bearer <key>` from `apiKeyEnv` and every entry of
    /// `headers` on `request`, unless `sendsCredentials(to:)` says no for its URL.
    /// Returns false when they were left out.
    @discardableResult
    public func addCredentials(to request: inout URLRequest, environment: [String: String]) -> Bool {
        guard let url = request.url, Self.sendsCredentials(to: url) else { return false }
        if let envName = apiKeyEnv, let key = environment[envName], !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        return true
    }

    /// True for `localhost`, an IPv4 address in 127.0.0.0/8 and the IPv6
    /// address ::1, with or without brackets. Addresses are parsed with
    /// `inet_pton`, so `127.0.0.1.example.com`, `localhost.example.com` or a
    /// shortened form such as `127.1` do not count.
    public static func isLoopback(host: String) -> Bool {
        var name = host
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        if name.lowercased() == "localhost" { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, name, &v4) == 1 {
            return UInt32(bigEndian: v4.s_addr) >> 24 == 127
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, name, &v6) == 1 {
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            return bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
        }
        return false
    }
}

/// Every request to a remote goes through here: a run, `wf ?` and
/// `windfall doctor`.
public enum RemoteHTTP {
    /// `session.data(for:)` without following redirects: a 3xx comes back as
    /// the answer. URLSession would follow it on its own, dropping
    /// `Authorization` on a change of origin but keeping every configured
    /// header and, for a 307, the body, to a URL `sendsCredentials` never saw.
    public static func data(for request: URLRequest, session: URLSession) async throws -> (Data, URLResponse) {
        try await session.data(for: request, delegate: RefuseRedirects())
    }

    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            nil
        }
    }
}

/// Warnings shown at most once per process, such as the one for a remote on
/// plain http, which a run may call many times.
public final class OneTimeWarnings: Sendable {
    /// Writes to stderr. On a terminal it first clears the line, where a spinner may be drawing.
    public static let standardError = OneTimeWarnings { line in
        let clear = isatty(STDERR_FILENO) != 0 ? "\r\u{1B}[2K" : ""
        FileHandle.standardError.write(Data((clear + "windfall: " + TerminalText.visible(line) + "\n").utf8))
    }

    private let shown = Mutex<Set<String>>([])
    private let sink: @Sendable (String) -> Void

    /// - Parameter sink: shows one warning line.
    public init(sink: @escaping @Sendable (String) -> Void) {
        self.sink = sink
    }

    /// Shows `line` unless it was shown before.
    public func show(_ line: String) {
        let first = shown.withLock { $0.insert(line).inserted }
        if first { sink(line) }
    }
}
