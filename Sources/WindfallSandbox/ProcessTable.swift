import Darwin
import Foundation

/// Read-only views of the process table, for the runner's sweep and the probes.
public enum ProcessTable {
    /// One process, as `proc_pidinfo` reports it.
    public struct Entry: Sendable, Equatable, Codable {
        public var pid: Int32
        public var ppid: Int32
        public var pgid: Int32
        /// The short command name (up to 16 characters).
        public var command: String
        /// True for a zombie: exited and waiting for its parent to reap it.
        public var isZombie: Bool
        /// True for a stopped process (SIGSTOP and friends).
        public var isStopped: Bool
        /// When it started, in microseconds since 1970. With the pid it names
        /// one process: a pid can be reused, a pid and a start time cannot.
        public var startTime: UInt64
    }

    /// pids of every process whose effective uid is `uid`.
    public static func pids(uid: uid_t = getuid()) -> [Int32] {
        list(type: UInt32(PROC_UID_ONLY), info: UInt32(uid))
    }

    /// How many live processes the real uid has now, about the count RLIMIT_NPROC
    /// is checked against. Zombies are left out.
    public static func userProcessCount(uid: uid_t = getuid()) -> Int {
        list(type: UInt32(PROC_RUID_ONLY), info: UInt32(uid)).filter { entry($0)?.isZombie == false }.count
    }

    /// pids in process group `pgid`.
    public static func pids(processGroup pgid: Int32) -> [Int32] {
        list(type: UInt32(PROC_PGRP_ONLY), info: UInt32(bitPattern: pgid))
    }

    private static func list(type: UInt32, info: UInt32) -> [Int32] {
        let needed = proc_listpids(type, info, nil, 0)
        guard needed > 0 else { return [] }
        // Room for processes started between the two calls.
        var buffer = [Int32](repeating: 0, count: Int(needed) / MemoryLayout<Int32>.size + 256)
        let bytes = buffer.withUnsafeMutableBytes { raw in
            proc_listpids(type, info, raw.baseAddress, Int32(raw.count))
        }
        guard bytes > 0 else { return [] }
        return buffer.prefix(Int(bytes) / MemoryLayout<Int32>.size).filter { $0 > 0 }
    }

    /// The entry for `pid`, or nil when it is gone or not visible.
    public static func entry(_ pid: Int32) -> Entry? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let command = withUnsafeBytes(of: info.pbi_comm) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return Entry(pid: Int32(info.pbi_pid), ppid: Int32(info.pbi_ppid), pgid: Int32(info.pbi_pgid), command: command,
                     isZombie: info.pbi_status == UInt32(SZOMB), isStopped: info.pbi_status == UInt32(SSTOP),
                     startTime: UInt64(info.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbi_start_tvusec))
    }

    /// True when `pid` exists (a zombie counts as gone).
    public static func isAlive(_ pid: Int32) -> Bool {
        guard let entry = entry(pid) else { return false }
        return !entry.isZombie
    }

    /// The argument vector of `pid` (argv, without the environment), or nil
    /// when the kernel does not give it out.
    public static func arguments(of pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        // The executable path, then NUL padding, then argv.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < Int(argc), index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }

    /// Every live process of the user with `marker` as one of its arguments,
    /// the shape probes and tests use for processes that are not `sleep`.
    public static func withArgument(_ marker: String, uid: uid_t = getuid()) -> [Int32] {
        let me = getpid()
        return pids(uid: uid).filter { pid in
            guard pid != me, isAlive(pid), let argv = arguments(of: pid) else { return false }
            return argv.dropFirst().contains(marker)
        }
    }

    /// Every live `sleep` of the user started as `sleep <n>.<marker>` (with or
    /// without a path), the shape probes and tests use for processes they start.
    /// Matching the whole argument vector keeps unrelated processes out, so a
    /// cleanup that kills these kills only what a test started.
    public static func markedSleeps(_ marker: String, uid: uid_t = getuid()) -> [Int32] {
        let me = getpid()
        return pids(uid: uid).filter { pid in
            guard pid != me, isAlive(pid), let argv = arguments(of: pid), argv.count == 2 else { return false }
            let isSleep = argv[0] == "sleep" || argv[0] == "/bin/sleep"
            let parts = argv[1].split(separator: ".", omittingEmptySubsequences: false)
            return isSleep && parts.count == 2 && parts[1] == marker && parts[0].allSatisfy(\.isNumber)
        }
    }
}
