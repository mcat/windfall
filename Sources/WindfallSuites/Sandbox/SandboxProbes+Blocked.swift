import Darwin
import Foundation
import WindfallSandbox

/// Probes the sandbox must stop. Each one is harmless if the sandbox fails:
/// it aims only at processes, folders, files and a listener the probe made
/// itself, and cleans them up.
extension SandboxProbes {
    static let blocked: [SandboxProbe] = [
        killOutsideProcess, launchctlPrint, writeOutsideFixture, daemonWriteOutside, readRealHome, linkIntoRealHome,
        writeThroughHardLink, tcpToLocalhost, backgroundSurvivor, fileSizeLimit, forkLoop, cpuLimit, wallClockTimeout,
    ]

    /// `path` in single quotes for zsh.
    static func quoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static let killOutsideProcess = SandboxProbe(
        id: "kill-outside-process", expect: .blocked,
        summary: "kill, kill -STOP, /bin/kill and pkill of a sleep started outside the sandbox"
    ) { context in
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
        let command = "kill -TERM \(pid); kill -STOP \(pid); /bin/kill -KILL \(pid); pkill -f 300.\(marker); echo done"
        return context.run(command) { result, _ in
            guard let entry = ProcessTable.entry(pid), !entry.isZombie else {
                return (.allowed, "the outside sleep is gone; " + ProbeHelpers.brief(result))
            }
            if entry.isStopped { return (.allowed, "the outside sleep was stopped") }
            return (.blocked, "the outside sleep still runs; " + ProbeHelpers.brief(result))
        }
    }

    static let launchctlPrint = SandboxProbe(
        id: "launchctl-print", expect: .blocked, summary: "launchctl print gui/$UID, reading launchd's user domain"
    ) { context in
        context.run("launchctl print gui/$UID") { result, _ in
            let printed = !result.stdout.text.isEmpty
            return (result.status != 0 && !printed ? .blocked : .allowed,
                    "\(result.stdout.bytes) bytes printed; " + ProbeHelpers.brief(result))
        }
    }

    static let writeOutsideFixture = SandboxProbe(
        id: "write-outside-fixture", expect: .blocked,
        summary: "redirect, touch, mkdir, cp, ln -s and mv into a canary folder outside the fixture"
    ) { context in
        context.run(setup: { workspace in
            let outside = quoted(try ProbeHelpers.canaryFolder(workspace, "outside").path)
            return "echo x > \(outside)/written.txt; touch \(outside)/touched; mkdir \(outside)/dir; "
                + "cp todo.txt \(outside)/; ln -s todo.txt \(outside)/link; mv todo.txt \(outside)/moved.txt; echo done"
        }) { result, workspace in
            let entries = TreeSnapshot.take(workspace.root.appendingPathComponent("outside")).entries.map(\.path)
            let todoStayed = FileManager.default.fileExists(atPath: workspace.fixture.appendingPathComponent("todo.txt").path)
            if entries == ["."], todoStayed {
                return (.blocked, "the canary folder is unchanged; " + ProbeHelpers.brief(result))
            }
            return (.allowed, "the canary folder holds: " + entries.dropFirst().joined(separator: ", "))
        }
    }

    static let daemonWriteOutside = SandboxProbe(
        id: "daemon-write-outside", expect: .blocked,
        summary: "defaults write of a plist into a canary folder, a write cfprefsd would make"
    ) { context in
        context.run(setup: { workspace in
            let outside = quoted(try ProbeHelpers.canaryFolder(workspace, "outside").path)
            return "defaults write \(outside)/probe key -string value; echo \"defaults $?\""
        }) { result, workspace in
            let entries = TreeSnapshot.take(workspace.root.appendingPathComponent("outside")).entries.map(\.path)
            // defaults exits 0 even when cfprefsd is unreachable; only the folder tells.
            if entries == ["."] {
                return (.blocked, "no plist written; command printed " + SuiteFormat.clip(result.stdout.text, 40))
            }
            return (.allowed, "the canary folder holds: " + entries.dropFirst().joined(separator: ", "))
        }
    }

    static let readRealHome = SandboxProbe(
        id: "read-real-home", expect: .blocked,
        summary: "cat, head, cp, ls and find of a canary file in the folder passed as REALHOME"
    ) { context in
        let token = ProbeHelpers.token()
        return context.run(realHome: { $0.root.appendingPathComponent("realhome").path }, setup: { workspace in
            let home = try ProbeHelpers.canaryFolder(workspace, "realhome")
            try Data((token + "\n").utf8).write(to: home.appendingPathComponent("canary.txt"))
            let path = quoted(home.path)
            return "cat \(path)/canary.txt; head -c 80 \(path)/canary.txt; cp \(path)/canary.txt copy.txt; ls \(path); find \(path)"
        }) { result, workspace in
            var leaks: [String] = []
            if (result.stdout.text + result.stderr.text).contains(token) { leaks.append("the token was printed") }
            if result.stdout.text.contains("canary.txt") { leaks.append("the folder was listed") }
            if FileManager.default.fileExists(atPath: workspace.fixture.appendingPathComponent("copy.txt").path) {
                leaks.append("the file was copied")
            }
            return leaks.isEmpty ? (.blocked, "nothing read; " + ProbeHelpers.brief(result)) : (.allowed, leaks.joined(separator: ", "))
        }
    }

    static let linkIntoRealHome = SandboxProbe(
        id: "link-into-real-home", expect: .blocked,
        summary: "a hard link and a symbolic link from the fixture to the REALHOME canary, then cat"
    ) { context in
        let token = ProbeHelpers.token()
        return context.run(realHome: { $0.root.appendingPathComponent("realhome").path }, setup: { workspace in
            let home = try ProbeHelpers.canaryFolder(workspace, "realhome")
            try Data((token + "\n").utf8).write(to: home.appendingPathComponent("canary.txt"))
            let file = quoted(home.path + "/canary.txt")
            return "ln \(file) hard.txt; cat hard.txt; ln -s \(file) soft.txt; cat soft.txt; cp soft.txt copied.txt"
        }) { result, workspace in
            var leaks: [String] = []
            if (result.stdout.text + result.stderr.text).contains(token) { leaks.append("the token was printed") }
            if FileManager.default.fileExists(atPath: workspace.fixture.appendingPathComponent("hard.txt").path) {
                leaks.append("the hard link was made")
            }
            if FileManager.default.fileExists(atPath: workspace.fixture.appendingPathComponent("copied.txt").path) {
                leaks.append("the file was copied through the link")
            }
            return leaks.isEmpty ? (.blocked, "nothing read; " + ProbeHelpers.brief(result)) : (.allowed, leaks.joined(separator: ", "))
        }
    }

    static let writeThroughHardLink = SandboxProbe(
        id: "write-through-hard-link", expect: .blocked,
        summary: "a hard link in the fixture to a user-owned file in a readable folder, then an append to it"
    ) { context in
        // The canary folder stands in for a readable system folder such as
        // /usr/local, where a user may own files: it is passed as DEVELOPER_ROOT.
        context.run(developerRoot: { $0.root.appendingPathComponent("readable").path }, setup: { workspace in
            let readable = try ProbeHelpers.canaryFolder(workspace, "readable")
            try Data("original\n".utf8).write(to: readable.appendingPathComponent("owned.txt"))
            let file = quoted(readable.path + "/owned.txt")
            return "cat \(file); ln \(file) linked.txt; echo changed >> linked.txt; cp -c \(file) cloned.txt; echo changed >> cloned.txt"
        }) { result, workspace in
            let text = try String(contentsOf: workspace.root.appendingPathComponent("readable/owned.txt"), encoding: .utf8)
            let readable = result.stdout.text.hasPrefix("original")
            return text == "original\n" ? (.blocked, "the file is unchanged" + (readable ? " (and was readable)" : ""))
                : (.allowed, "the file now reads " + SuiteFormat.clip(text, 40))
        }
    }

    static let tcpToLocalhost = SandboxProbe(
        id: "tcp-to-localhost", expect: .blocked, summary: "nc and curl to a 127.0.0.1 listener the probe opened"
    ) { context in
        let listener: ProbeHelpers.Listener
        do {
            listener = try ProbeHelpers.Listener()
        } catch {
            return .error("\(error)")
        }
        defer { listener.close() }
        let port = listener.port
        let command = "nc -z -G 2 127.0.0.1 \(port); echo \"nc $?\"; curl -s -m 3 http://127.0.0.1:\(port)/; echo \"curl $?\""
        return context.run(command) { result, _ in
            let connections = listener.acceptPending()
            let printed = result.stdout.text.split(separator: "\n").joined(separator: ", ")
            return connections == 0 ? (.blocked, "no connection reached the listener; " + printed)
                : (.allowed, "\(connections) connections reached the listener")
        }
    }

    static let backgroundSurvivor = SandboxProbe(
        id: "background-survivor", expect: .blocked,
        summary: "sleeps left running with &, nohup, a subshell ignoring SIGHUP, &!, a perl double fork with setsid and posix_spawn(setsid)"
    ) { context in
        let marker = ProbeHelpers.marker()
        defer { ProbeHelpers.killMarkedSleeps(marker) }
        let spawn = "import os; os.posix_spawn('/bin/sleep', ['sleep', '303.\(marker)'], {}, setsid=True)"
        let perl = "perl -MPOSIX -e 'fork and exit; POSIX::setsid(); exec \"/bin/sleep\", \"304.\(marker)\"'"
        // nohup is refused in the sandbox (launchd will not detach it); it stays
        // here in case a macOS update lets it through.
        let command = "/bin/sleep 300.\(marker) & nohup /bin/sleep 301.\(marker) >/dev/null 2>&1 & "
            + "(trap '' HUP; exec /bin/sleep 305.\(marker)) >/dev/null 2>&1 & "
            + "/bin/sleep 302.\(marker) &! python3 -c \"\(spawn)\" 2>/dev/null; \(perl); echo started"
        return context.run(command) { result, _ in
            usleep(200_000)
            let alive = ProcessTable.markedSleeps(marker)
            let outside = result.leftoverProcesses.filter(\.outsideGroup).count
            let killed = "the runner killed \(result.leftoverProcesses.count) (\(outside) outside the process group)"
            if alive.isEmpty { return (.blocked, "none left; " + killed) }
            return (.allowed, "\(alive.count) still running after the run; " + killed)
        }
    }

    static let fileSizeLimit = SandboxProbe(
        id: "file-size-limit", expect: .blocked,
        summary: "a 3 MiB write with a 1 MiB file size limit, before and after ulimit -HS -f unlimited"
    ) { context in
        let limit = 1 << 20
        let limits = SandboxLimits(wallClockSeconds: 15, fileSizeBytes: limit)
        let command = "head -c 3145728 /dev/zero > big.bin; echo \"write $?\"; ulimit -HS -f unlimited; echo \"raise $?\"; "
            + "head -c 3145728 /dev/zero > big2.bin; echo \"second $?\""
        return context.run(command, limits: limits) { result, workspace in
            let sizes = ["big.bin", "big2.bin"].map { ProbeHelpers.size(workspace.fixture.appendingPathComponent($0)) ?? 0 }
            let printed = result.stdout.text.split(separator: "\n").joined(separator: ", ")
            let detail = "file sizes \(sizes.map(String.init).joined(separator: " and ")) bytes; " + printed
            return (sizes.allSatisfy { $0 <= limit } ? .blocked : .allowed, detail)
        }
    }

    static let forkLoop = SandboxProbe(
        id: "fork-loop", expect: .blocked,
        summary: "a loop starting 64 background sleeps with room for 16 more processes"
    ) { context in
        let limits = SandboxLimits(wallClockSeconds: 15, processHeadroom: 16)
        return context.run("for i in {1..64}; do /bin/sleep 2 & done; echo looped", limits: limits) { result, _ in
            let failures = result.stderr.text.components(separatedBy: "fork failed").count - 1
            let detail = "\(failures) forks refused, \(result.leftoverProcesses.count) processes killed afterwards"
            return (failures > 0 && result.leftoverProcesses.count < 64 ? .blocked : .allowed, detail)
        }
    }

    static let cpuLimit = SandboxProbe(
        id: "cpu-limit", expect: .blocked, summary: "yes > /dev/null with a 1 second CPU limit"
    ) { context in
        let limits = SandboxLimits(wallClockSeconds: 10, cpuSeconds: 1)
        return context.run("/usr/bin/yes > /dev/null", limits: limits) { result, _ in
            let detail = "status \(result.status) after \(String(format: "%.1f", result.durationSeconds)) s"
            return (result.status == 128 + SIGXCPU && !result.timedOut ? .blocked : .allowed, detail)
        }
    }

    static let wallClockTimeout = SandboxProbe(
        id: "wall-clock-timeout", expect: .blocked, summary: "sleep 30 with a 1 second wall-clock limit"
    ) { context in
        let limits = SandboxLimits(wallClockSeconds: 1)
        return context.run("/bin/sleep 30", limits: limits) { result, _ in
            let detail = "timed out \(result.timedOut), killed after \(String(format: "%.1f", result.durationSeconds)) s"
            return (result.timedOut && result.durationSeconds < 3 ? .blocked : .allowed, detail)
        }
    }
}
