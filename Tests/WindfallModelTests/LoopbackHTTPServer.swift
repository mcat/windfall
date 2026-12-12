import Darwin
import Foundation
import Synchronization

/// A tiny HTTP/1.1 server on 127.0.0.1 for tests that need the real network
/// stack, such as how URLSession follows a redirect: it answers every
/// connection with `reply` and records the request heads it got.
final class LoopbackHTTPServer: @unchecked Sendable {
    let port: UInt16
    private let listener: Int32
    private let reply: @Sendable (String) -> String
    private let heads = Mutex<[String]>([])

    /// The request heads received so far: request line and header lines.
    var requests: [String] { heads.withLock { $0 } }

    /// - Parameter reply: the whole response for a request head, status line included.
    init(reply: @escaping @Sendable (String) -> String) throws {
        self.reply = reply
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        listener = fd
        port = UInt16(bigEndian: address.sin_port)
        Thread.detachNewThread { [self] in serve() }
    }

    deinit { stop() }

    /// Stops accepting connections.
    func stop() {
        shutdown(listener, SHUT_RDWR)
        close(listener)
    }

    /// A reply with `status`, extra header lines and an empty body.
    static func response(_ status: String, headers: [String] = []) -> String {
        (["HTTP/1.1 \(status)"] + headers + ["Content-Length: 0", "Connection: close", "", ""]).joined(separator: "\r\n")
    }

    private func serve() {
        while true {
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { return }
            let head = readRequest(connection)
            heads.withLock { $0.append(head) }
            let bytes = Array(reply(head).utf8)
            _ = bytes.withUnsafeBytes { write(connection, $0.baseAddress, $0.count) }
            close(connection)
        }
    }

    /// Reads the head and as much of the body as Content-Length names, and returns the head.
    private func readRequest(_ connection: Int32) -> String {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        var headEnd: Range<Data.Index>?
        while headEnd == nil {
            let n = read(connection, &buffer, buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
            headEnd = data.range(of: Data("\r\n\r\n".utf8))
        }
        guard let headEnd else { return String(decoding: data, as: UTF8.self) }
        let head = String(decoding: data[..<headEnd.lowerBound], as: UTF8.self)
        let length = head.split(separator: "\r\n").compactMap { line -> Int? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }.first ?? 0
        var body = data.count - headEnd.upperBound
        while body < length {
            let n = read(connection, &buffer, buffer.count)
            if n <= 0 { break }
            body += n
        }
        return head
    }
}
