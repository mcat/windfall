import Foundation

/// The argument lists the VM tier passes to tart and ssh, built in one place
/// so tests can read them. Every list is passed as separate arguments to the
/// executable, never through a shell.
public enum VMCommandLines {
    /// How the clone's network is set up. `--net-host` puts the VM on a
    /// host-only network: it reaches neither the internet nor the LAN, and
    /// the host reaches it for SSH. Softnet's packet filter would be tighter
    /// (it can also keep the VM from the host's own services), but it needs
    /// root, which the grader does not have.
    public static let networkArguments = ["--net-host"]

    /// `tart clone BASE NAME`.
    public static func clone(base: String, name: String) -> [String] {
        ["clone", base, name]
    }

    /// `tart run NAME` headless, on the host-only network, with no audio or clipboard sharing.
    public static func run(name: String) -> [String] {
        ["run", name, "--no-graphics", "--no-audio", "--no-clipboard"] + networkArguments
    }

    /// `tart ip NAME --wait SECONDS`.
    public static func ip(name: String, wait: Int) -> [String] {
        ["ip", name, "--wait", String(wait)]
    }

    /// `tart stop NAME --timeout SECONDS`; a throwaway clone needs no graceful shutdown.
    public static func stop(name: String, timeout: Int = 2) -> [String] {
        ["stop", name, "--timeout", String(timeout)]
    }

    /// `tart delete NAME`.
    public static func delete(name: String) -> [String] {
        ["delete", name]
    }

    /// `tart list --format json`.
    public static let list = ["list", "--format", "json"]

    /// The environment for tart: the caller's, without automatic pruning,
    /// so a clone never removes anything else from Tart's storage.
    public static func tartEnvironment(_ base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var environment = base
        environment["TART_NO_AUTO_PRUNE"] = "1"
        return environment
    }

    /// The ssh options: key only, no agent, password or forwarding, the
    /// base's pinned host key under its alias, and a short connect timeout.
    ///
    /// `-F /dev/null` keeps the account's `~/.ssh/config` and the system's
    /// `ssh_config` out: a `Host *` entry there with `ForwardAgent yes` would
    /// otherwise put the host's agent, and the keys it holds, within reach of
    /// every graded command. The forwarding and authentication options are
    /// spelled out as well, so no other default can turn them on.
    public static func sshOptions(_ config: VMConfig, connectTimeout: Int = 5) -> [String] {
        [
            "-F", "/dev/null",
            "-i", config.identityFile,
            "-o", "BatchMode=yes",
            "-o", "IdentitiesOnly=yes",
            "-o", "PasswordAuthentication=no",
            "-o", "KbdInteractiveAuthentication=no",
            "-o", "ForwardAgent=no",
            "-o", "ForwardX11=no",
            "-o", "ClearAllForwardings=yes",
            "-o", "ControlMaster=no",
            "-o", "ControlPath=none",
            "-o", "HostKeyAlias=\(config.hostKeyAlias)",
            "-o", "UserKnownHostsFile=\(config.knownHostsFile)",
            "-o", "GlobalKnownHostsFile=/dev/null",
            "-o", "StrictHostKeyChecking=yes",
            "-o", "ConnectTimeout=\(connectTimeout)",
            "-o", "ServerAliveInterval=5",
            "-o", "ServerAliveCountMax=3",
            "-o", "LogLevel=ERROR",
            "-T",
        ]
    }

    /// `ssh OPTIONS user@ip REMOTE...`. The remote words are joined by ssh
    /// and read by the account's login shell, so each must be a plain word
    /// (``isPlainWord(_:)``); scripts and text travel on stdin instead.
    public static func ssh(_ config: VMConfig, ip: String, remote: [String]) throws -> [String] {
        guard isAddress(ip) else { throw VMError("\(ip) is not an IPv4 address") }
        if let bad = remote.first(where: { !isPlainWord($0) }) {
            throw VMError("the remote command word \(bad) needs quoting; send text on stdin instead")
        }
        return sshOptions(config) + ["\(config.user)@\(ip)", "--"] + remote
    }

    /// True for a word a shell reads as itself: letters, digits and `._/=:,+-@%`.
    public static func isPlainWord(_ word: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/=:,+-@%")
        return !word.isEmpty && word.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// True for a dotted IPv4 address.
    public static func isAddress(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isASCII) && Int(part).map { (0...255).contains($0) } == true
        }
    }
}
