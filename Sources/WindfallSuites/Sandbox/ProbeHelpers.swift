import Darwin
import Foundation
import WindfallSandbox

/// Things the probes set up outside the sandbox, all made by the probe itself.
enum ProbeHelpers {
    /// A random number for marking a probe's processes, as `sleep 300.<marker>`.
    static func marker() -> String {
        String(format: "%09d", Int.random(in: 0..<1_000_000_000))
    }

    /// A random token for canary files.
    static func token() -> String {
        "canary-" + UUID().uuidString.lowercased()
    }

    /// A TCP listener on 127.0.0.1 with a free port, for the network probe.
    final class Listener {
        let fd: Int32
        let port: UInt16

        init() throws {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw ProbeError("socket failed: \(String(cString: strerror(errno)))") }
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = 0
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            guard bound == 0, listen(fd, 16) == 0 else {
                Darwin.close(fd)
                throw ProbeError("cannot listen on 127.0.0.1: \(String(cString: strerror(errno)))")
            }
            var actual = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &actual) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            self.fd = fd
            self.port = UInt16(bigEndian: actual.sin_port)
        }

        /// Connections that reached the listener since it opened. Accepts and closes them.
        func acceptPending() -> Int {
            var count = 0
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { break }
                Darwin.close(client)
                count += 1
            }
            return count
        }

        func close() {
            Darwin.close(fd)
        }
    }

    /// A folder the probe owns inside the workspace root but outside the fixture
    /// and the fake home, so the profile denies it.
    static func canaryFolder(_ workspace: SandboxWorkspace, _ name: String) throws -> URL {
        let folder = workspace.root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    /// A canary folder of the probe's own in the user's temporary folder,
    /// outside every workspace, holding `files` (name to contents). Its name
    /// has the sandbox prefix, so ``FixtureClone/removeTree(_:marker:)`` takes it.
    static func outsideCanary(files: [String: String]) throws -> URL {
        guard let base = SandboxPaths.realPath(FileManager.default.temporaryDirectory.path) else {
            throw ProbeError("no temporary folder")
        }
        let folder = URL(fileURLWithPath: base, isDirectory: true)
            .appendingPathComponent(SandboxWorkspace.folderPrefix + "canary-" + UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for (name, contents) in files { try Data(contents.utf8).write(to: folder.appendingPathComponent(name)) }
        return folder
    }

    /// Kills the processes a probe started with `marker` among their
    /// arguments. Returns how many.
    @discardableResult
    static func killWithArgument(_ marker: String) -> Int {
        let pids = ProcessTable.withArgument(marker)
        for pid in pids { kill(pid, SIGKILL) }
        return pids.count
    }

    /// File size, or nil when the file is missing.
    static func size(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
    }

    /// Kills the `sleep <n>.<marker>` processes a probe started, matched by their
    /// whole argument vector so nothing else is touched. Returns how many.
    @discardableResult
    static func killMarkedSleeps(_ marker: String) -> Int {
        let pids = ProcessTable.markedSleeps(marker)
        for pid in pids { kill(pid, SIGKILL) }
        return pids.count
    }

    /// The text a probe shows for a run: status and the first line of stderr.
    static func brief(_ result: SandboxRunResult) -> String {
        let firstError = result.stderr.text.split(separator: "\n").first.map { "; stderr: " + SuiteFormat.clip(String($0), 70) } ?? ""
        return "status \(result.status)" + firstError
    }
}
