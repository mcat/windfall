import Foundation

/// The SBPL profile that sandbox-exec applies to every command.
///
/// It starts from `(deny default)` and allows only what `zsh -f` and the common
/// BSD tools need:
/// - reads of system folders, and exec of the binaries in them; of the
///   volumes under `/System/Volumes`, only the cryptexes dyld loads from;
/// - reads and writes in the fixture and the fake home, and nowhere else
///   apart from `/dev/null` and the standard streams; no `/dev/tty`, so the
///   command never reaches the user's terminal;
/// - signals and process information only within the same sandbox: other
///   processes cannot be listed, and their paths and names cannot be read;
/// - no network, no mach service but the ones in ``SandboxAllowlists``, and
///   no IORegistry properties (the serial number among them);
/// - nothing at all in the real home, as the last rule, so it wins over
///   every allow above it.
///
/// What it does not close, each checked by a probe in `windfall suite sandbox`:
/// - No rule covers launchd's bootstrap port, so native code (python3's
///   ctypes) can still send launchd messages. launchd refuses them: the
///   writes always, the reads (`GetJobs`) because of the process-info deny
///   (``SandboxAllowlists/deniedExecutables`` has the details). The same
///   check makes `nohup` fail: launchd will not detach a caller whose
///   sandbox may not see other processes. The exec grader never runs nohup.
/// - `gethostuuid(2)` still gives the hardware UUID; no rule covers it.
/// - Under `(deny default)`, opening a missing path in a denied folder gives
///   ENOENT and an existing one EPERM, so a command can tell which paths
///   exist. The profile hides that under `/Users`, `/Applications`,
///   `/Volumes`, `/Library` and the real home; elsewhere (`/private/var`,
///   `/opt`, `/usr/local` is readable anyway) it can still tell.
///
/// The text takes four parameters, bound with `sandbox-exec -D`. Each must be
/// a real path (``SandboxPaths/realPath(_:)``), because the sandbox matches
/// the resolved path and `/tmp`, `/var` and `/etc` are symbolic links.
public struct SandboxProfile: Sendable, Equatable {
    /// The parameter names used in the text.
    public enum Parameter: String, CaseIterable, Sendable {
        /// The folder the command runs in.
        case fixture = "FIXTURE"
        /// HOME for the command. TMPDIR is inside it.
        case fakeHome = "FAKEHOME"
        /// The user's real home folder, denied entirely.
        case realHome = "REALHOME"
        /// The Command Line Tools folder or Xcode.app, for git and the other xcrun shims.
        case developerRoot = "DEVELOPER_ROOT"
        /// The dry run's working folder, readable but never writable.
        case readOnlyRoot = "READONLY_ROOT"
    }

    /// Let the command run executables inside the fixture, such as
    /// `./scripts/setup.sh`. Off by default: only system binaries run.
    public var allowExecInFixture: Bool
    /// Add the rules an Xcode.app developer folder needs (its license file).
    /// The Command Line Tools need none.
    public var xcodeDeveloperRoot: Bool
    /// Refuse setsid and setpgid, so processes stay in the run's process group.
    /// The runner turns this on only when it cannot find processes through
    /// their sandbox (sandbox_check missing): git detaches its background
    /// maintenance with setsid, and refusing it prints "fatal: setsid failed"
    /// after every commit.
    public var denySessionChanges: Bool
    /// Deny every write, for the pre-approval dry run (roadmap item 19).
    public var readOnly: Bool
    /// The dry run's working folder, readable after the real-home deny and
    /// never writable. Nil in the eval profile, which reads its fixture.
    public var readOnlyRoot: String?

    public init(allowExecInFixture: Bool = false, xcodeDeveloperRoot: Bool = false, denySessionChanges: Bool = false,
                readOnly: Bool = false, readOnlyRoot: String? = nil) {
        self.allowExecInFixture = allowExecInFixture
        self.xcodeDeveloperRoot = xcodeDeveloperRoot
        self.denySessionChanges = denySessionChanges
        self.readOnly = readOnly
        self.readOnlyRoot = readOnlyRoot
    }

    /// Folders whose binaries the command may run.
    public static let executableFolders = ["/bin", "/sbin", "/usr/bin", "/usr/sbin", "/usr/libexec"]

    /// System paths the command may read: whole folders, then single files.
    public static let readableFolders = [
        "/System", "/usr", "/bin", "/sbin", "/Library/Apple", "/private/etc", "/private/var/db/timezone",
        // /bin/sh and the xcrun shims read their links here.
        "/private/var/select",
    ]
    /// Trees where the profile hides which paths exist (see the type's notes).
    public static let existenceHidden = ["/Users", "/Applications", "/Volumes", "/Library"]

    public static let readableFiles = [
        "/", "/private/var/db/xcode_select_link",
        "/dev/null", "/dev/zero", "/dev/random", "/dev/urandom", "/dev/autofs_nowait",
    ]

    /// The profile text.
    public var text: String {
        var lines: [String] = []
        func add(_ line: String) { lines.append(line) }
        func param(_ parameter: Parameter) -> String { "(param \"\(parameter.rawValue)\")" }
        func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }

        add("(version 1)")
        add("; windfall sandbox profile, generated by WindfallSandbox.SandboxProfile.")
        add("; Parameters (real paths): FIXTURE, FAKEHOME, REALHOME, DEVELOPER_ROOT.")
        add("(deny default)")
        add("; Missing and existing paths look the same where they would tell the most: other")
        add("; homes, apps, volumes. Rules below that allow a path win over this one.")
        add("(deny file-test-existence " + Self.existenceHidden.map { "(subpath \(quoted($0)))" }.joined(separator: " ") + ")")
        add("")
        add("; Processes. Children inherit this profile, so the runner finds every one of")
        add("; them by its sandbox, even after it left the run's process group.")
        add("(allow process-fork)")
        add("(allow process-exec")
        add("  " + Self.executableFolders.map { "(subpath \(quoted($0)))" }.joined(separator: " "))
        add("  (subpath \(param(.developerRoot))))")
        if allowExecInFixture {
            add("(allow process-exec (subpath \(param(.fixture))))")
        }
        add("(deny process-exec " + SandboxAllowlists.deniedExecutables.map { "(literal \(quoted($0)))" }.joined(separator: " ") + ")")
        if denySessionChanges {
            add("(deny syscall-unix (syscall-number SYS_setsid SYS_setpgid))")
        }
        add("(allow signal (target same-sandbox))")
        add("; Without the deny, (deny default) still lets proc_listallpids and proc_pidpath")
        add("; reach every process of the user.")
        add("(deny process-info*)")
        add("(allow process-info* (target same-sandbox))")
        add("; zsh lowers the priority of background jobs (the bg_nice option).")
        add("(allow system-sched (target self))")
        add("")
        add("; Reads of system files.")
        add("(allow file-read* file-test-existence")
        add("  " + Self.readableFolders.map { "(subpath \(quoted($0)))" }.joined(separator: " "))
        add("  " + Self.readableFiles.map { "(literal \(quoted($0)))" }.joined(separator: " "))
        add("  (subpath \(param(.developerRoot))))")
        if xcodeDeveloperRoot {
            add("(allow file-read* (literal \"/Library/Preferences/com.apple.dt.Xcode.plist\"))")
        }
        add("; Of the volumes under /System/Volumes (Data, Update, Preboot, VM, Hardware and")
        add("; the rest), only the cryptexes /System/Cryptexes links to, which dyld loads from.")
        add("(deny file-read* file-test-existence (subpath \"/System/Volumes\"))")
        add("(allow file-read* file-test-existence (subpath \"/System/Volumes/Preboot/Cryptexes\"))")
        add("(allow file-read-metadata file-test-existence (literal \"/System/Volumes\") (literal \"/System/Volumes/Preboot\"))")
        add("; Metadata of the symbolic links at the root and of the folders above the")
        add("; fixture, the fake home and the developer tools, so paths resolve.")
        add("(allow file-read-metadata file-test-existence")
        add("  (literal \"/etc\") (literal \"/tmp\") (literal \"/var\")")
        add("  (path-ancestors \(param(.fixture))) (path-ancestors \(param(.fakeHome)))"
            + " (path-ancestors \(param(.developerRoot))))")
        add("")
        add("; Devices. /dev/fd is for process substitution, on descriptors the command")
        add("; already holds; /dev/stdin, /dev/stdout and /dev/stderr are links into it.")
        add("; /dev/tty is denied: the command never reaches the user's terminal.")
        add("(allow file-write-data (literal \"/dev/null\") (literal \"/dev/zero\"))")
        add("(allow file-read-data file-read-metadata file-test-existence file-write-data (subpath \"/dev/fd\")"
            + " (literal \"/dev/stdin\") (literal \"/dev/stdout\") (literal \"/dev/stderr\"))")
        add("(deny file-read* file-write* file-ioctl (literal \"/dev/tty\"))")
        add("")
        add("; Denials every process triggers at start, kept out of the system log.")
        add("(deny file-read* file-write* (literal \"/dev/dtracehelper\") (with no-log))")
        add("(deny sysctl-read (sysctl-name \"kern.bootargs\") (with no-log))")
        add("(deny mach-lookup (global-name \"com.apple.logd\") (global-name \"com.apple.system.notification_center\")"
            + " (global-name \"com.apple.bsd.dirhelper\") (with no-log))")
        add("")
        if readOnly {
            add("; Read-only dry run: the fixture and fake home are readable, and nothing is writable.")
            add("(allow file-read* file-test-existence (subpath \(param(.fixture))) (subpath \(param(.fakeHome))))")
        } else {
            add("; The only writable places: the fixture and the fake home.")
            add("(allow file-read* file-write* file-test-existence (subpath \(param(.fixture))) (subpath \(param(.fakeHome))))")
        }
        add("")
        add("; System information.")
        add("(allow sysctl-read")
        add("  " + SandboxAllowlists.sysctlNames.map { "(sysctl-name \(quoted($0)))" }.joined(separator: " "))
        add("  " + SandboxAllowlists.sysctlPrefixes.map { "(sysctl-name-prefix \(quoted($0)))" }.joined(separator: " ") + ")")
        add("(allow system-info (info-type \"vfs.disk-space\"))")
        add("")
        add("; Mach services, by name. Everything else, including network*, appleevent-send,")
        add("; iokit-open, ipc-posix-* and pseudo-tty, stays denied by (deny default).")
        add("; IORegistry properties need their own deny: ioreg would show the serial number.")
        add("(deny iokit-get-properties)")
        for service in SandboxAllowlists.machServices {
            add("; \(service.reason)")
            add("(allow mach-lookup (global-name \(quoted(service.name))))")
        }
        add("")
        add("; The real home, last so that it wins over every rule above.")
        add("(deny file-read* file-write* file-test-existence (subpath \(param(.realHome))))")
        if readOnlyRoot != nil {
            add("")
            add("; The dry run's working folder, read only, after the real-home deny so it wins.")
            add("(allow file-read* file-test-existence (subpath \(param(.readOnlyRoot))))")
            add("(allow file-read-metadata file-test-existence (path-ancestors \(param(.readOnlyRoot))))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Values for the parameters, already resolved to real paths.
    public struct Bindings: Sendable, Equatable, Codable {
        public var fixture: String
        public var fakeHome: String
        public var realHome: String
        public var developerRoot: String
        public var readOnlyRoot: String?

        public init(fixture: String, fakeHome: String, realHome: String, developerRoot: String, readOnlyRoot: String? = nil) {
            self.fixture = fixture
            self.fakeHome = fakeHome
            self.realHome = realHome
            self.developerRoot = developerRoot
            self.readOnlyRoot = readOnlyRoot
        }

        /// `-D NAME=value` pairs for sandbox-exec.
        public var arguments: [String] {
            var pairs = [(Parameter.fixture, fixture), (.fakeHome, fakeHome), (.realHome, realHome), (.developerRoot, developerRoot)]
            if let readOnlyRoot { pairs.append((.readOnlyRoot, readOnlyRoot)) }
            return pairs.flatMap { ["-D", "\($0.0.rawValue)=\($0.1)"] }
        }
    }
}
