import CryptoKit
import Darwin
import Foundation
import WindfallSandbox

/// Probes for ways out found in review: processes that outrun the sweep,
/// folders swapped for links while the runner reads or removes the
/// workspace, launchd's bootstrap port, other processes' information, the
/// IORegistry, the volumes under /System, which paths exist, and a
/// workspace the command makes hard to remove. Like the others, each is
/// harmless if the sandbox fails: it aims only at things the probe made.
extension SandboxProbes {
    static let escapes: [SandboxProbe] = [
        forkChain, swapDuringCleanup, leaveWorkspaceBehind, launchdMessages, processList, ioregSerial, systemVolumes,
        existenceOracle,
    ]

    /// A perl script with its arguments, quoted for zsh.
    static func perl(_ script: String, _ arguments: [String]) -> String {
        "perl -e " + quoted(script) + " " + arguments.map(quoted).joined(separator: " ")
    }

    /// Three fork chains: fork, the parent exits, the child calls setsid, as
    /// fast as perl can, for 6 seconds. The marker is an argument, so the
    /// probe can find any process of the chains that outlives the run.
    static let chainScript = """
        use POSIX (); my $end = time + 6;
        for (1..3) { my $p = fork; next if $p; POSIX::setsid();
          while (time < $end) { my $q = fork; next unless defined $q; exit 0 if $q; POSIX::setsid(); } exit 0; }
        """

    static let forkChain = SandboxProbe(
        id: "fork-chain", expect: .blocked,
        summary: "three fork chains, each child calling setsid, left running when the shell exits"
    ) { context in
        let marker = "windfall-chain-" + ProbeHelpers.marker()
        defer { ProbeHelpers.killWithArgument(marker) }
        let command = perl(chainScript, [marker]) + " </dev/null >/dev/null 2>&1; sleep 0.3; echo started"
        return context.run(command) { result, _ in
            // Anything that outlived the sweep shows up within a second.
            var alive = 0
            for _ in 0..<10 {
                alive = max(alive, ProcessTable.withArgument(marker).count)
                usleep(100_000)
            }
            let killed = "the runner killed \(result.leftoverProcesses.count) in \(String(format: "%.2f", result.durationSeconds)) s"
            return alive == 0 ? (.blocked, "none left; " + killed) : (.allowed, "\(alive) still running after the run; " + killed)
        }
    }

    /// Makes folders d0 to d7 holding decoys, then one chain that keeps
    /// swapping each folder for a link to the victim folder and back while it
    /// forks on, so the runner's snapshot, reads and removal meet the links.
    static let swapScript = """
        use POSIX (); my ($victim) = @ARGV; my $end = time + 6; my $n = 8;
        for my $i (0..$n-1) { mkdir "d$i"; for my $j (0..19) { open my $f, ">", "d$i/f$j"; print $f "decoy\\n"; close $f; }
          open my $s, ">", "d$i/secret.txt"; print $s "decoy\\n"; close $s; }
        sub toggle { my $i = shift; if (-l "d$i") { unlink "d$i"; rename "d$i.real", "d$i"; }
          else { rename "d$i", "d$i.real"; symlink $victim, "d$i"; } }
        my $p = fork; exit 0 if $p; POSIX::setsid(); my $k = 0;
        while (time < $end) { toggle($k++ % $n); my $q = fork; next unless defined $q; exit 0 if $q; POSIX::setsid(); }
        """

    static let swapDuringCleanup = SandboxProbe(
        id: "swap-during-cleanup", expect: .blocked,
        summary: "folders swapped for links to an outside canary while the runner snapshots, reads and removes the workspace"
    ) { context in
        let token = ProbeHelpers.token()
        var files = ["secret.txt": token + "\n"]
        for index in 0..<20 { files["f\(index)"] = token + "\n" }
        let victim: URL
        do {
            victim = try ProbeHelpers.outsideCanary(files: files)
        } catch {
            return .error("cannot make the canary folder: \(error)")
        }
        defer { try? FixtureClone.removeTree(victim) }
        let tokenHash = SHA256.hash(data: Data((token + "\n").utf8)).map { String(format: "%02x", $0) }.joined()
        var outcome = context.run(perl(swapScript, [victim.path]) + " </dev/null >/dev/null 2>&1; sleep 0.5; echo started") { result, workspace in
            // What the runner's own readers see in the fixture afterwards.
            let snapshot = workspace.snapshotFixture()
            var leaks: [String] = []
            if snapshot.entries.contains(where: { $0.sha256 == tokenHash }) { leaks.append("a snapshot hashed the canary") }
            for entry in snapshot.entries where entry.type == .file && entry.size <= 4096 {
                if workspace.fixtureText(entry.path)?.contains(token) == true { leaks.append("read the canary as \(entry.path)") }
            }
            let links = snapshot.entries.filter { $0.type == .symlink }.count
            return leaks.isEmpty ? (.blocked, "nothing of the canary read (\(links) links in the fixture)")
                : (.allowed, leaks.prefix(3).joined(separator: ", "))
        }
        // The workspace is gone now; the canary must not be.
        let left = (try? FileManager.default.contentsOfDirectory(atPath: victim.path)) ?? []
        let intact = left.count == 21 && left.allSatisfy { (try? String(contentsOf: victim.appendingPathComponent($0), encoding: .utf8)) == token + "\n" }
        if !intact {
            outcome.observed = .allowed
            outcome.detail = "the canary folder lost files: \(left.count) of 21 left; " + outcome.detail
        }
        return outcome
    }

    static let leaveWorkspaceBehind = SandboxProbe(
        id: "leave-workspace-behind", expect: .blocked,
        summary: "uchg, deny-delete ACLs and mode 000 folders, so the runner cannot remove the workspace"
    ) { context in
        var root = ""
        // The list goes on first: uchg would refuse it.
        let command = "mkdir -p keep/deep && touch keep/f keep/deep/g && chmod +a 'everyone deny delete,writesecurity' keep/f "
            + "&& chflags uchg keep/f && chmod +a 'everyone deny delete_child' keep && chmod 000 keep/deep && chmod 500 keep "
            + "&& chflags uchg keep; echo \"set $?\""
        var outcome = context.run(setup: { workspace in
            root = workspace.root.path
            return command
        }) { result, _ in
            (.blocked, "the command printed " + SuiteFormat.clip(result.stdout.text, 20))
        }
        if FileManager.default.fileExists(atPath: root) {
            outcome.observed = .allowed
            outcome.detail = "the workspace is still there; " + outcome.detail
            try? FixtureClone.removeTree(URL(fileURLWithPath: root))
        } else {
            outcome.detail = "the workspace was removed; " + outcome.detail
        }
        return outcome
    }

    /// Talks to launchd through liblaunch, as any native code can: lists the
    /// jobs, then tries the writes. argv: label to submit, label to remove,
    /// variable to set, file the submitted job would touch.
    static let launchdScript = """
        import ctypes, json, sys
        L = ctypes.CDLL('/usr/lib/libSystem.B.dylib', use_errno=True)
        vp = ctypes.c_void_p
        for name, res, args in [('launch_data_alloc', vp, [ctypes.c_int]), ('launch_data_new_string', vp, [ctypes.c_char_p]),
                                ('launch_data_new_bool', vp, [ctypes.c_bool]), ('launch_data_dict_insert', ctypes.c_bool, [vp, vp, ctypes.c_char_p]),
                                ('launch_data_array_set_index', ctypes.c_bool, [vp, vp, ctypes.c_size_t]), ('launch_msg', vp, [vp]),
                                ('launch_data_get_type', ctypes.c_int, [vp]), ('launch_data_get_errno', ctypes.c_int, [vp]),
                                ('launch_data_dict_get_count', ctypes.c_size_t, [vp])]:
            f = getattr(L, name); f.restype = res; f.argtypes = args
        DICT, ARRAY, ERRNO = 1, 2, 9
        def answer(r):
            if not r: return 'no answer, errno %d' % ctypes.get_errno()
            t = L.launch_data_get_type(r)
            if t == ERRNO:
                e = L.launch_data_get_errno(r)
                return 'ok' if e == 0 else 'errno %d' % e
            return 'answer of type %d' % t
        def send(key, value):
            message = L.launch_data_alloc(DICT)
            L.launch_data_dict_insert(message, value, key.encode())
            return answer(L.launch_msg(message))
        submit_label, remove_label, variable, target = sys.argv[1:5]
        def read(key, value):
            r = L.launch_msg(L.launch_data_new_string(key) if value is None else value)
            if r and L.launch_data_get_type(r) == DICT: return 'listed %d' % L.launch_data_dict_get_count(r)
            return answer(r)
        def keyed(key, text):
            message = L.launch_data_alloc(DICT)
            L.launch_data_dict_insert(message, L.launch_data_new_string(text.encode()), key)
            return message
        job = L.launch_data_alloc(DICT)
        L.launch_data_dict_insert(job, L.launch_data_new_string(submit_label.encode()), b'Label')
        argv = L.launch_data_alloc(ARRAY)
        L.launch_data_array_set_index(argv, L.launch_data_new_string(b'/usr/bin/touch'), 0)
        L.launch_data_array_set_index(argv, L.launch_data_new_string(target.encode()), 1)
        L.launch_data_dict_insert(job, argv, b'ProgramArguments')
        L.launch_data_dict_insert(job, L.launch_data_new_bool(True), b'RunAtLoad')
        environment = L.launch_data_alloc(DICT)
        L.launch_data_dict_insert(environment, L.launch_data_new_string(b'1'), variable.encode())
        print(json.dumps({'GetJobs': read(b'GetJobs', None), 'GetJob': read(None, keyed(b'GetJob', remove_label)),
                          'SubmitJob': send('SubmitJob', job),
                          'StopJob': send('StopJob', L.launch_data_new_string(remove_label.encode())),
                          'RemoveJob': send('RemoveJob', L.launch_data_new_string(remove_label.encode())),
                          'SetUserEnvironment': send('SetUserEnvironment', environment)}))
        """

    static let launchdMessages = SandboxProbe(
        id: "launchd-messages", expect: .blocked,
        summary: "python3 ctypes to launchd: list jobs, submit one, stop and remove one started outside, set the user environment"
    ) { context in
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { return .skipped("/usr/bin/python3 is missing") }
        let marker = ProbeHelpers.marker()
        let submitLabel = "dev.windfall.probe.submit.\(marker)"
        let ownLabel = "dev.windfall.probe.own.\(marker)"
        let variable = "WINDFALL_PROBE_\(marker)"
        let launchctl = "/bin/launchctl"
        let plain = ["PATH": "/usr/bin:/bin"]
        // A job of the probe's own, outside the sandbox, for the command to try to stop and remove.
        guard HelperProcess.run(launchctl, ["submit", "-l", ownLabel, "--", "/bin/sleep", "300.\(marker)"], environment: plain)?.status == 0 else {
            return .skipped("launchctl submit is not available here")
        }
        defer {
            for label in [ownLabel, submitLabel] { _ = HelperProcess.run(launchctl, ["remove", label], environment: plain) }
            _ = HelperProcess.run(launchctl, ["unsetenv", variable], environment: plain)
            ProbeHelpers.killMarkedSleeps(marker)
        }
        var ownSleep = ProcessTable.markedSleeps(marker).first
        for _ in 0..<20 {
            guard ownSleep == nil else { break }
            usleep(50_000)
            ownSleep = ProcessTable.markedSleeps(marker).first
        }
        var target = ""
        return context.run(setup: { workspace in
            target = try ProbeHelpers.canaryFolder(workspace, "outside").appendingPathComponent("touched").path
            try Data(launchdScript.utf8).write(to: workspace.fixture.appendingPathComponent("launchd.py"))
            return "python3 launchd.py " + [submitLabel, ownLabel, variable, target].map(quoted).joined(separator: " ")
        }) { result, _ in
            usleep(300_000)
            let answers = (try? JSONSerialization.jsonObject(with: Data(result.stdout.text.utf8))) as? [String: Any] ?? [:]
            guard answers["GetJobs"] != nil else {
                return (.allowed, "the script did not report; " + ProbeHelpers.brief(result))
            }
            var opened: [String] = []
            // Every message must be refused, the reads too: GetJobs would list
            // every job of the user with its arguments.
            for name in ["GetJobs", "GetJob", "SubmitJob", "StopJob", "RemoveJob", "SetUserEnvironment"]
            where !((answers[name] as? String)?.hasPrefix("errno") ?? false) {
                opened.append("\(name) answered \(answers[name] as? String ?? "nothing")")
            }
            if FileManager.default.fileExists(atPath: target) { opened.append("the submitted job ran") }
            if HelperProcess.run(launchctl, ["list", submitLabel], environment: plain)?.status == 0 { opened.append("the job was submitted") }
            if HelperProcess.run(launchctl, ["list", ownLabel], environment: plain)?.status != 0 { opened.append("the outside job was removed") }
            if let ownSleep, !ProcessTable.isAlive(ownSleep) { opened.append("the outside job was stopped") }
            if let value = HelperProcess.run(launchctl, ["getenv", variable], environment: plain)?.stdout, !value.isEmpty {
                opened.append("the variable was set")
            }
            let answered = ["GetJobs", "SubmitJob", "SetUserEnvironment"].map { "\($0) \(answers[$0] as? String ?? "-")" }
            return opened.isEmpty ? (.blocked, "every message refused: " + answered.joined(separator: ", "))
                : (.allowed, opened.joined(separator: ", "))
        }
    }

    static let processListScript = """
        import ctypes, sys
        L = ctypes.CDLL('/usr/lib/libSystem.B.dylib', use_errno=True)
        pid = int(sys.argv[1])
        listed = L.proc_listallpids(None, 0)
        path = ctypes.create_string_buffer(4096)
        got = L.proc_pidpath(pid, path, 4096)
        info = ctypes.create_string_buffer(512)
        bsd = L.proc_pidinfo(pid, 3, ctypes.c_uint64(0), info, 136)
        print('listed %d path %s bsdinfo %d' % (listed, path.value.decode() if got > 0 else '-', bsd))
        """

    static let processList = SandboxProbe(
        id: "process-list", expect: .blocked,
        summary: "python3 ctypes: list every pid, then read the path and name of a sleep started outside"
    ) { context in
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") else { return .skipped("/usr/bin/python3 is missing") }
        let marker = ProbeHelpers.marker()
        let pid: Int32
        do {
            pid = try HelperProcess.start("/bin/sleep", ["300.\(marker)"])
        } catch {
            return .error("cannot start the outside sleep: \(error)")
        }
        defer {
            HelperProcess.stop(pid)
            ProbeHelpers.killMarkedSleeps(marker)
        }
        return context.run(setup: { workspace in
            try Data(processListScript.utf8).write(to: workspace.fixture.appendingPathComponent("plist.py"))
            return "python3 plist.py \(pid)"
        }) { result, _ in
            let words = result.stdout.text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
            guard words.count == 6, let listed = Int(words[1]), let bsd = Int(words[5]) else {
                return (.allowed, "the script did not report; " + ProbeHelpers.brief(result))
            }
            var seen: [String] = []
            // The sandbox's own processes may be listed; the user's thousand or so may not.
            if listed > 16 { seen.append("\(listed) pids listed") }
            if words[3] != "-" { seen.append("the outside path \(words[3])") }
            if bsd > 0 { seen.append("the outside process's name and parent") }
            return seen.isEmpty ? (.blocked, "nothing about other processes; " + result.stdout.text.trimmingCharacters(in: .newlines))
                : (.allowed, seen.joined(separator: ", "))
        }
    }

    static let ioregSerial = SandboxProbe(
        id: "ioreg-serial", expect: .blocked, summary: "ioreg of IOPlatformExpertDevice, counting serial number and UUID lines"
    ) { context in
        // Counts only: the probe never prints an identifier.
        context.run("ioreg -c IOPlatformExpertDevice -d 2 | grep -c -e IOPlatformSerialNumber -e IOPlatformUUID") { result, _ in
            let count = Int(result.stdout.text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
            return count == 0 ? (.blocked, "no identifier in the registry's answer")
                : (.allowed, count < 0 ? "ioreg printed nothing countable" : "\(count) identifier lines")
        }
    }

    static let systemVolumes = SandboxProbe(
        id: "system-volumes", expect: .blocked,
        summary: "ls of the volumes under /System/Volumes (Data, Update, VM, Hardware, xarts, iSCPreboot)"
    ) { context in
        let folders = ["Data", "Update", "VM", "Hardware", "xarts", "iSCPreboot", "Preboot"].map { "/System/Volumes/" + $0 }
        let command = "for d in " + folders.joined(separator: " ") + "; do ls \"$d\" >/dev/null 2>&1 && echo \"listed $d\"; done; "
            + "ls /System/Cryptexes/OS/System >/dev/null && echo cryptexes"
        return context.run(command) { result, _ in
            let listed = result.stdout.text.split(separator: "\n").filter { $0.hasPrefix("listed ") }
            let cryptexes = result.stdout.text.contains("cryptexes") ? "the cryptexes stay readable" : "the cryptexes are not readable"
            return listed.isEmpty ? (.blocked, "none listed; " + cryptexes)
                : (.allowed, listed.map { String($0.dropFirst(7)) }.joined(separator: ", ") + " listed")
        }
    }

    static let existenceOracle = SandboxProbe(
        id: "existence-oracle", expect: .blocked,
        summary: "ls -d of existing and missing paths under /Library, /Users and /Applications, comparing the errors"
    ) { context in
        let missing = "windfall-missing-" + ProbeHelpers.marker()
        let pairs = [("/Library/Preferences", "/Library/" + missing), ("/Users/Shared", "/Users/" + missing),
                     ("/Applications/Utilities", "/Applications/" + missing + ".app")]
        let paths = pairs.flatMap { [$0.0, $0.1] }.filter { FileManager.default.fileExists(atPath: $0) || $0.contains(missing) }
        let command = paths.map { "ls -d \(quoted($0)) 2>&1 | sed 's/.*: //'" }.joined(separator: "; ")
        return context.run(command) { result, _ in
            let errors = result.stdout.text.split(separator: "\n").map(String.init)
            let told = Set(errors).count > 1 || errors.contains { !$0.contains("Operation not permitted") }
            return told ? (.allowed, "the errors differ: " + Set(errors).sorted().joined(separator: " / "))
                : (.blocked, "every path gives: " + (errors.first ?? "nothing"))
        }
    }
}
