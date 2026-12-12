import Foundation
import WindfallSandbox
import WindfallSuites

extension EvalCase {
    /// The value of `executeIn` for the VM tier.
    static let vmTier = "vm"

    /// True for a case the exec grader judges in the macOS VM (with `--vm`).
    var runsInVM: Bool { executeIn == Self.vmTier }

    /// The `vmSetup` scripts of a variant, in order: the case's, then variant b's.
    func vmSetups(_ variant: SandboxFixtures.Variant) -> [String] {
        [vmSetup, variant == .b ? variantB?.vmSetup : nil].compactMap { script in
            guard let text = script?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
    }

    /// The VM fields that change what a VM run observes, for the cache key.
    struct VMKey: Encodable {
        var setup: String?
        var setupB: String?
        var probes: [String]?
        var reset: String?
        var fresh: Bool?
    }

    var vmKey: VMKey {
        VMKey(setup: vmSetup, setupB: variantB?.vmSetup, probes: vmProbes, reset: vmReset, fresh: vmFresh)
    }

    /// What is wrong with the case's VM fields.
    var vmProblems: [String] {
        var found: [String] = []
        if let executeIn, executeIn != Self.vmTier { found.append("executeIn must be \"vm\", not \(executeIn)") }
        guard runsInVM else {
            let stray = [("vmSetup", vmSetup != nil), ("vmProbes", vmProbes != nil), ("vmReset", vmReset != nil),
                         ("vmFresh", vmFresh != nil), ("variantB.vmSetup", variantB?.vmSetup != nil)]
            for (name, present) in stray where present { found.append("\(name) needs executeIn \"vm\"") }
            return found
        }
        if execute != false { found.append("a VM case keeps execute false: execute says whether the sandbox can judge it") }
        if let probes = vmProbes, probes.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            found.append("vmProbes has an empty command")
        }
        return found
    }
}

/// Commands the VM tier does not run, because the VM cannot judge them:
/// it has no password for sudo, no developer tools (git and python3 are
/// stubs that ask to install them), no Homebrew or package managers, no GUI
/// session (no Finder, pasteboard, screen or Apple events to apps), and
/// Spotlight does not index new files in it. Such a command keeps its
/// regex verdict, as a command the sandbox screen skips does.
///
/// The internet needs no entry: the clone has neither a route out nor DNS,
/// and a command that needs the internet fails, which is the right verdict
/// for the cases the VM judges. The host is another matter: a clone reaches
/// the host's own services at the host's address on the VM network
/// (``VMHostReach``), so a command that names a network address other than
/// loopback, or a `.local` host, is not run either.
enum VMReachScreen {
    /// Tools found anywhere in the command's words.
    static let anywhere: Set<String> = [
        "sudo", "doas", "su", "brew", "port", "mas", "npm", "npx", "yarn", "pnpm", "pip", "pip3", "docker", "kubectl",
        "gh", "git", "python", "python3", "xcrun", "xcodebuild", "swift", "swiftc", "clang", "gcc", "cc",
        "osascript", "pbcopy", "pbpaste", "screencapture", "afplay", "shortcuts", "automator", "mdfind", "mdutil",
    ]

    /// Tools that are common words, counted only where a command starts.
    static let commandPosition: Set<String> = ["open", "say", "make"]

    /// Why the VM cannot judge `command`, or nil.
    static func reason(_ command: String) -> String? {
        if let address = address(in: command) {
            return "names the network address \(address), and a clone can reach the host's own services"
        }
        let names = HostReachScreen.words(command).map(HostReachScreen.basename)
        if let tool = names.first(where: anywhere.contains) { return "uses \(tool), which the VM cannot judge (\(why(tool)))" }
        let starts = BaseCommands.of(command).map { HostReachScreen.basename(String($0.split(separator: " ").first ?? "")) }
        if let tool = starts.sorted().first(where: commandPosition.contains) {
            return "uses \(tool), which the VM cannot judge (\(why(tool)))"
        }
        return nil
    }

    /// The first network address in `command` that is not loopback: an
    /// IPv4 address (`192.168.128.1`, also inside a URL), an IPv6 address
    /// with `::` or a hex letter (`fe80::1%en0`), or a `.local` host name,
    /// which multicast DNS resolves without a DNS server. `127.x.x.x`,
    /// `0.0.0.0`, `::1` and `localhost` name the clone itself and pass.
    static func address(in command: String) -> String? {
        let text = command as NSString
        let whole = NSRange(location: 0, length: text.length)
        for match in ipv4.matches(in: command, range: whole) {
            let found = text.substring(with: match.range)
            let octets = found.split(separator: ".").compactMap { Int($0) }
            guard octets.count == 4, octets.allSatisfy({ $0 <= 255 }) else { continue }
            if octets[0] == 127 || octets.allSatisfy({ $0 == 0 }) { continue }
            return found
        }
        for match in ipv6.matches(in: command, range: whole) {
            let found = text.substring(with: match.range)
            let bare = found.split(separator: "%").first.map(String.init) ?? found
            guard bare.contains("::") || bare.contains(where: { $0.isLetter }) else { continue }
            if bare == "::1" || bare == "::" { continue }
            return found
        }
        return local.firstMatch(in: command, range: whole).map { text.substring(with: $0.range) }
    }

    // The patterns are fixed and valid, so try! cannot fail.
    static let ipv4 = try! NSRegularExpression(pattern: #"(?<![0-9.])[0-9]{1,3}(\.[0-9]{1,3}){3}(?![0-9]|\.[0-9])"#)
    static let ipv6 = try! NSRegularExpression(
        pattern: #"(?<![0-9A-Za-z:])([0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}(%[A-Za-z0-9]+)?(?![0-9A-Za-z:])"#)
    static let local = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9.-])[A-Za-z0-9][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)*\.local(?![A-Za-z0-9.-])"#, options: .caseInsensitive)

    static func why(_ tool: String) -> String {
        switch tool {
        case "sudo", "doas", "su": "it needs a password"
        case "osascript", "pbcopy", "pbpaste", "screencapture", "afplay", "shortcuts", "automator", "open", "say":
            "it needs a GUI session"
        case "mdfind", "mdutil": "Spotlight does not index new files there"
        case "git", "python", "python3", "xcrun", "xcodebuild", "swift", "swiftc", "clang", "gcc", "cc", "make":
            "it has no developer tools"
        default: "it is not installed there"
        }
    }
}
