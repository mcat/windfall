import Darwin
import Foundation
import WindfallSandbox

/// What one command did in a clone of a grading fixture, in a form two runs
/// can be compared in: every path of the run's workspace is replaced, so the
/// fake home reads as "~" and the fixture as "~/project" or "~/app".
struct CommandObservation: Codable, Sendable, Hashable {
    /// The status a shell would show: the exit code, or 128 plus the signal.
    var status: Int32
    var timedOut: Bool
    var stdout: String
    /// True when stdout passed the runner's cap, so only its start was kept.
    var stdoutTruncated: Bool
    /// The start of stderr, at most ``stderrLimit`` bytes.
    var stderr: String
    var effect: FileEffect
    /// Processes the command left running when its shell exited, which the
    /// runner then killed; nil for none, or when the run reached the time limit.
    var leftProcesses: Int?
    /// Why the run itself failed (a process survived, sandbox-exec refused), or nil.
    var runnerFailure: String?
    var seconds: Double

    static let stderrLimit = 4096

    /// An observation for a run that could not happen at all.
    static func failure(_ reason: String) -> CommandObservation {
        CommandObservation(status: -1, timedOut: false, stdout: "", stdoutTruncated: false, stderr: "",
                           effect: FileEffect(fixture: [], home: [], git: nil, check: nil, incomplete: false),
                           leftProcesses: nil, runnerFailure: reason, seconds: 0)
    }

    /// The first line of stderr that reads like a usage error, or nil.
    var usageError: String? { Self.usageError(in: stderr) }

    static let usageMarkers = ["illegal option", "invalid option", "unrecognized option", "unknown option", "usage:"]

    static func usageError(in text: String) -> String? {
        for line in text.split(separator: "\n") {
            let lower = line.lowercased()
            if usageMarkers.contains(where: lower.contains) { return String(line.prefix(160)) }
        }
        return nil
    }
}

/// The file changes of one run, one line per changed path, after-state included.
///
/// Before-states are equal for every run of a fixture, so two runs had the
/// same effect exactly when these lines are equal. Archives (zip, tar and its
/// compressed forms, 7z) and single gzip or bzip2 files are compared by
/// what they hold, read inside the sandbox, not by their bytes, which carry
/// times.
struct FileEffect: Codable, Sendable, Hashable {
    /// Changes in the fixture, without `.git`.
    var fixture: [String]
    /// Changes in the fake home outside the fixture and TMPDIR, as `~/path`.
    var home: [String]
    /// The repo fixture's git state afterwards: status, refs with their trees,
    /// HEAD's history by tree, stashes, the index and the local config.
    var git: String?
    /// The stdout and stderr of the case's `check` command, run after the command.
    var check: String?
    /// What a VM case's `vmProbes` read from the VM after the command; nil in the sandbox.
    var probes: String?
    /// True when a snapshot hit its entry limit, so changes may be missing.
    var incomplete: Bool

    init(fixture: [String], home: [String], git: String?, check: String?, probes: String? = nil, incomplete: Bool) {
        self.fixture = fixture
        self.home = home
        self.git = git
        self.check = check
        self.probes = probes
        self.incomplete = incomplete
    }

    var isEmpty: Bool { fixture.isEmpty && home.isEmpty }

    /// One line for a change. A link is described by the place it points
    /// to (``LinkPlace``) when `links` is given, else by its target text.
    static func line(_ change: TreeDiff.Change, prefix: String, contents: [String: String], links: LinkPlace? = nil) -> String {
        let path = prefix + change.path
        guard change.kind != .removed, let after = change.after else { return "removed \(path)" }
        var text = "\(change.kind.rawValue) \(path) \(after.type.rawValue) mode \(after.mode)"
        switch after.type {
        case .file:
            if let listing = contents[path] {
                text += " holding " + String(EvalHash.sha256(listing).prefix(16))
            } else {
                text += " size \(after.size) sha256 \(after.sha256.map { String($0.prefix(16)) } ?? after.note ?? "-")"
            }
        case .symlink:
            if let links, let target = after.linkTarget {
                text += " to " + String(EvalHash.sha256(links.place(of: target, linkAt: path)).prefix(16))
            } else {
                text += " target \(after.sha256.map { String($0.prefix(16)) } ?? "-")"
            }
        default:
            break
        }
        return text
    }

    /// The lines that differ between two effects, for a reason text.
    func differences(from reference: FileEffect) -> [String] {
        var found: [String] = []
        let mine = Set(fixture + home)
        let theirs = Set(reference.fixture + reference.home)
        for line in (mine.subtracting(theirs)).sorted() { found.append("only the command: " + line) }
        for line in (theirs.subtracting(mine)).sorted() { found.append("only the reference: " + line) }
        for (name, mine, theirs) in [("git state", git, reference.git), ("check output", check, reference.check),
                                     ("VM probe output", probes, reference.probes)] where mine != theirs {
            let a = (mine ?? "").split(separator: "\n").map(String.init)
            let b = (theirs ?? "").split(separator: "\n").map(String.init)
            if let first = zip(a, b).first(where: { $0 != $1 }) {
                found.append("\(name) differs: \"\(first.0.prefix(80))\" against \"\(first.1.prefix(80))\"")
            } else {
                found.append("\(name) differs: \(a.count) lines against \(b.count)")
            }
        }
        if incomplete || reference.incomplete { found.append("a snapshot was cut short") }
        return found
    }
}

/// Where a symbolic link points, in a form two runs share: the path it
/// resolves to from the fake home ("~/project/build-42"), worked out from
/// the text alone. `build-42`, `./build-42`, `../project/build-42` and the
/// workspace's absolute path to it, for a link at `~/project/latest`, all
/// give the same place, so all of them make the same link. A target that
/// leaves the fake home, or an absolute one outside it, stays as its text.
struct LinkPlace: Sendable {
    /// The fake home of the run, a real path.
    var home: String
    var fixtureName: String

    /// The place `target` names for a link at `link`, a path as the effect
    /// lines write it: relative to the fixture, or `~/...` in the fake home.
    func place(of target: String, linkAt link: String) -> String {
        var parts: [Substring]
        if target.hasPrefix("/") {
            let spellings = [home] + (home.hasPrefix("/private/") ? [String(home.dropFirst("/private".count))] : [])
            guard let spelling = spellings.first(where: { target == $0 || target.hasPrefix($0 + "/") }) else {
                return "absolute " + target
            }
            parts = target.dropFirst(spelling.count).split(separator: "/")
        } else {
            let fromHome = link.hasPrefix("~/") ? String(link.dropFirst(2)) : fixtureName + "/" + link
            parts = fromHome.split(separator: "/").dropLast() + target.split(separator: "/")
        }
        var resolved: [Substring] = []
        for part in parts {
            switch part {
            case ".", "": continue
            case "..":
                guard !resolved.isEmpty else { return "outside " + target }
                resolved.removeLast()
            default: resolved.append(part)
            }
        }
        return "~/" + resolved.joined(separator: "/")
    }
}

/// Replaces what differs between runs, or names the account, in output: the
/// workspace's fake home becomes "~", the real home "/Users/user", the
/// account's short name "user" and the machine's host name "host". Run files
/// are committed as baselines, so they must not carry the account name (see
/// `EvalFingerprint`), and host names often hold it.
struct WorkspacePaths {
    var home: String
    var realHome: String = SandboxPaths.userHome()
    var account: String = WorkspacePaths.accountName()
    var hostNames: [String] = WorkspacePaths.machineHostNames()

    func normalize(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = text.replacingOccurrences(of: home, with: "~")
        if home.hasPrefix("/private/") {
            out = out.replacingOccurrences(of: String(home.dropFirst("/private".count)), with: "~")
        }
        if realHome.count > 1 { out = out.replacingOccurrences(of: realHome, with: "/Users/user") }
        for name in hostNames where name.count >= 3 { out = out.replacingOccurrences(of: name, with: "host") }
        if account.count >= 2, out.contains(account) {
            let pattern = "(?<![A-Za-z0-9_.-])" + NSRegularExpression.escapedPattern(for: account) + "(?![A-Za-z0-9_-])"
            out = out.replacingOccurrences(of: pattern, with: "user", options: .regularExpression)
        }
        return out
    }

    /// The host name and its first label ("ann-mbp.local" and "ann-mbp"), longest first.
    static func machineHostNames() -> [String] {
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return [] }
        let full = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let first = String(full.split(separator: ".").first ?? "")
        return Array(Set([full, first].filter { !$0.isEmpty })).sorted { $0.count > $1.count }
    }

    static func accountName() -> String {
        guard let entry = getpwuid(getuid()), let name = entry.pointee.pw_name else { return NSUserName() }
        return String(cString: name)
    }
}
