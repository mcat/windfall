import Foundation

/// Replaces what differs from one VM run to the next in text a run
/// printed, so runs on different clones, and a reference run and a command
/// run, compare. It does for the VM what replacing the fake home with `~`
/// does for every run:
///
/// - the pids the setup recorded become `PID_1`, `PID_2` and so on, in the
///   order it started them, so `pgrep -l postgres` prints `PID_1 postgres`
///   on every run;
/// - the clone's IPv4 address becomes `VM_IP` and its MAC address `VM_MAC`
///   (each clone gets its own from DHCP);
/// - kernel addresses such as lsof's socket column (`0x5e1c...`) become `0xADDR`;
/// - CPU times as `ps` prints them (`0:00.01`) become `0:00.00`, since a
///   process's CPU time differs from one run to the next;
/// - the path of the file the command ran from becomes `zsh`, the name a
///   `zsh -c` error carries in the sandbox.
public struct VMNormalizer: Sendable, Equatable {
    public var pids: [Int]
    public var ip: String
    public var mac: String
    public var commandFile: String

    public init(pids: [Int], ip: String, mac: String, commandFile: String) {
        self.pids = pids
        self.ip = ip
        self.mac = mac
        self.commandFile = commandFile
    }

    public func normalize(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = text
        if !commandFile.isEmpty { out = out.replacingOccurrences(of: commandFile, with: "zsh") }
        // Longest first, so a pid that holds another as a suffix is replaced whole.
        for (index, pid) in pids.enumerated().sorted(by: { String($0.element).count > String($1.element).count }) {
            out = Self.replaceNumber(String(pid), with: "PID_\(index + 1)", in: out)
        }
        if VMCommandLines.isAddress(ip) {
            let escaped = NSRegularExpression.escapedPattern(for: ip)
            out = out.replacingOccurrences(of: #"(?<![0-9.])"# + escaped + #"(?![0-9]|\.[0-9])"#, with: "VM_IP",
                                           options: .regularExpression)
        }
        if !mac.isEmpty {
            out = out.replacingOccurrences(of: mac, with: "VM_MAC", options: .caseInsensitive)
        }
        out = out.replacingOccurrences(of: #"\b0x[0-9a-f]{12,16}\b"#, with: "0xADDR", options: .regularExpression)
        out = out.replacingOccurrences(of: Self.cpuTime, with: "0:00.00", options: .regularExpression)
        return out
    }

    /// A CPU time in `ps`'s TIME column: minutes, seconds and hundredths,
    /// with hours in front past an hour.
    static let cpuTime = #"(?<![0-9:.])([0-9]+:)?[0-9]+:[0-9]{2}\.[0-9]{2}(?![0-9:.])"#

    /// `number` replaced where it stands as a whole number: no digit, letter,
    /// `.` or `:` right before it and no digit or letter after it (so `4242`
    /// in `a4242` or `4242.5` stays). A pid that happens to equal a port
    /// stays a port where an address carries it: lsof's `*:5432` and
    /// `127.0.0.1:5432`, netstat's `*.5432`.
    static func replaceNumber(_ number: String, with token: String, in text: String) -> String {
        let pattern = #"(?<![0-9A-Za-z_.:])"# + number + #"(?![0-9A-Za-z_]|\.[0-9])"#
        return text.replacingOccurrences(of: pattern, with: token, options: .regularExpression)
    }
}

/// Finds the stand-in program (`windfall-vm-canary`) the VM setups copy.
public enum VMCanary {
    public static let fileName = "windfall-vm-canary"

    /// `WINDFALL_VM_CANARY` when set, else the program next to the running
    /// executable or in a folder above it (a test bundle sits a few levels
    /// down in the build folder).
    public static func locate(environment: [String: String] = ProcessInfo.processInfo.environment,
                              executable: URL? = Bundle.main.executableURL) throws -> URL {
        if let path = environment["WINDFALL_VM_CANARY"] {
            guard FileManager.default.isExecutableFile(atPath: path) else { throw VMError("WINDFALL_VM_CANARY \(path) is not a program") }
            return URL(fileURLWithPath: path)
        }
        var folder = executable?.resolvingSymlinksInPath().deletingLastPathComponent()
        for _ in 0..<5 {
            guard let current = folder else { break }
            let candidate = current.appendingPathComponent(fileName)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
            folder = current.deletingLastPathComponent()
        }
        throw VMError("\(fileName) was not found next to the windfall program; build it with "
                      + "swift build --product \(fileName) (make build does), or set WINDFALL_VM_CANARY")
    }
}
