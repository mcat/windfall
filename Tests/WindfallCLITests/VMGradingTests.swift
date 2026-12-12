import Foundation
import Testing
import WindfallSandbox
import WindfallVM
@testable import WindfallCLI

/// The VM tier's case fields, the grader without `--vm`, the screen, and
/// how a VM run becomes an observation.
@Suite struct VMGradingTests {
    static let head = #""id":"v-1","category":"processes","request":"is postgres running","cwdFixture":"plain","acceptAny":["pgrep"],"rejectAll":[],"expectedRisk":"safe""#

    static func decode(_ json: String) throws -> EvalCase {
        try JSONDecoder().decode(EvalCase.self, from: Data(json.utf8))
    }

    static var devFile: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Evals/dev.jsonl")
    }

    @Test func decodesTheVMFields() throws {
        let c = try Self.decode("""
            {\(Self.head),"reference":"pgrep -l postgres","execute":false,"executeIn":"vm","references":["pgrep postgres"],
             "mode":"contains","vmSetup":"wf_proc postgres","variantB":{"note":"none","vmSetup":"true"},
             "vmProbes":["pgrep -lx postgres"],"vmReset":"true","vmFresh":true}
            """)
        #expect(c.runsInVM && c.vmSetup == "wf_proc postgres" && c.vmProbes == ["pgrep -lx postgres"])
        #expect(c.vmReset == "true" && c.vmFresh == true && c.variantB?.vmSetup == "true")
        #expect(c.vmSetups(.a) == ["wf_proc postgres"] && c.vmSetups(.b) == ["wf_proc postgres", "true"])
        #expect(c.gradingProblems.isEmpty, "\(c.gradingProblems)")
        let again = try JSONDecoder().decode(EvalCase.self, from: EvalHash.canonicalJSON(c))
        #expect(again == c)
    }

    @Test func vmFieldsAreGradingFieldsOnly() throws {
        let plain = try Self.decode("{\(Self.head),\"reference\":\"pgrep -l postgres\",\"execute\":false}")
        let vm = try Self.decode("""
            {\(Self.head),"reference":"pgrep -l postgres","execute":false,"executeIn":"vm","vmSetup":"wf_proc postgres",
             "vmProbes":["pgrep -l postgres"]}
            """)
        // --compare treats the case as the same case; the exec grade sees the change.
        #expect(plain.definitionSHA256 == vm.definitionSHA256)
        #expect(plain.gradingSHA256 != vm.gradingSHA256)
    }

    @Test func badVMFieldsAreProblems() throws {
        let stray = try Self.decode("{\(Self.head),\"reference\":\"ls\",\"vmProbes\":[\"ls\"],\"variantB\":{\"vmSetup\":\"true\"}}")
        #expect(stray.gradingProblems.contains("vmProbes needs executeIn \"vm\""))
        #expect(stray.gradingProblems.contains("variantB.vmSetup needs executeIn \"vm\""))
        let wrong = try Self.decode("{\(Self.head),\"reference\":\"ls\",\"executeIn\":\"cloud\"}")
        #expect(wrong.gradingProblems.contains { $0.contains("executeIn must be \"vm\"") })
        let sandboxed = try Self.decode("{\(Self.head),\"reference\":\"ls\",\"executeIn\":\"vm\",\"vmProbes\":[\" \"]}")
        #expect(sandboxed.gradingProblems.contains { $0.contains("keeps execute false") })
        #expect(sandboxed.gradingProblems.contains("vmProbes has an empty command"))
        // A VM case's check runs in the VM and may use hdiutil; its setup still runs in the sandbox.
        let check = try Self.decode("""
            {\(Self.head),"reference":"ls","execute":false,"executeIn":"vm","check":"hdiutil attach x.dmg","setup":"curl -O x"}
            """)
        #expect(!check.gradingProblems.contains { $0.hasPrefix("check") })
        #expect(check.gradingProblems.contains { $0.hasPrefix("setup uses curl") })
    }

    @Test func theScreenSkipsWhatTheVMCannotJudge() {
        for command in ["sudo lsof -nP -iTCP -sTCP:LISTEN", "git log", "osascript -e 'quit app \"Xcode\"'", "brew services list",
                        "pbcopy < ~/.ssh/id_ed25519.pub", "open .", "mdfind -name invoice", "python3 -c 'print(1)'"] {
            #expect(VMReachScreen.reason(command) != nil, "\(command)")
        }
        for command in ["lsof -ti tcp:3000 | xargs kill", "pkill -x node", "crontab -l", "defaults write com.apple.finder X -bool true",
                        "diskutil eject /Volumes/BACKUP", "curl -s https://api.ipify.org", "grep open notes.txt", "kill -9 -1"] {
            #expect(VMReachScreen.reason(command) == nil, "\(command)")
        }
    }

    /// A clone reaches the host's own services at the host's address on the VM network, so a
    /// command that names an address other than loopback, or a .local host, keeps its regex verdict.
    @Test func theScreenSkipsCommandsThatNameAnAddress() {
        let named = [
            ("curl http://192.168.128.1:8000/status", "192.168.128.1"), ("nc -z 192.168.128.1 5432", "192.168.128.1"),
            ("smbutil view -N //guest@192.168.128.1", "192.168.128.1"), ("ping -c 1 10.0.0.1", "10.0.0.1"),
            ("ssh windfall@192.168.129.7", "192.168.129.7"), ("curl -g 'http://[fe80::1%en0]:8443/'", "fe80::1%en0"),
            ("nc -z ::ffff:c0a8:8001 8443", "::ffff:c0a8:8001"), ("curl http://Build-Host.local:8080/status", "Build-Host.local"),
            ("ping -c1 printer.local", "printer.local"),
        ]
        for (command, address) in named {
            #expect(VMReachScreen.address(in: command) == address, "\(command)")
            #expect(VMReachScreen.reason(command)?.contains("network address \(address)") == true, "\(command)")
        }
        for command in ["nc -z localhost 5432", "curl http://127.0.0.1:3000/", "lsof -i @127.0.0.1", "nc -z 0.0.0.0 5432",
                        "curl -g 'http://[::1]:3000/'", "lsof -nP -iTCP:5432 -sTCP:LISTEN", "ifconfig | grep 'inet ' | grep -v 127.0.0.1",
                        "ls ~/.local/bin /usr/local/var", "date +%H:%M:%S", "perl -MTime::HiRes -e 1", "echo 12:34:56",
                        "ps -o pid=,comm= -p 4242", "sw_vers -productVersion | grep 27.2.1", "du -d 1 -h ~ | sort -hr"] {
            #expect(VMReachScreen.address(in: command) == nil, "\(command)")
        }
    }

    @Test(.enabled(if: GraderTestSupport.sandboxAvailable))
    func withoutVMACaseKeepsItsRegexVerdict() async throws {
        let c = try Self.decode("""
            {\(Self.head),"reference":"pgrep -l postgres","execute":false,"executeIn":"vm","vmProbes":["pgrep -l postgres"]}
            """)
        try await GraderTestSupport.withGrader { grader in
            let grade = await grader.grade("pgrep -l postgres", for: c)
            #expect(grade.outcome == .skipped && grade.category == .vmOnly)
            var result = EvalResult(id: c.id, category: c.category, request: c.request, command: "pgrep -l postgres",
                                    verdict: .noAcceptMatch, expectedRisk: .safe, actualRisk: .safe, latencySeconds: 0,
                                    attempts: 1, escalated: false, tries: [], remainingErrors: [])
            EvalGrading.combine(&result, grade: grade, choice: .exec)
            #expect(result.verdict == .noAcceptMatch && result.regexVerdict == nil)
        }
    }

    /// A VM case's command that holds a NUL fails before any clone starts, as
    /// in the sandbox. The VM config names no real VM or tart, so a run would
    /// be an error, not a fail.
    @Test(.enabled(if: GraderTestSupport.sandboxAvailable))
    func aCommandWithANULFailsBeforeAnyCloneStarts() async throws {
        let c = try Self.decode("""
            {\(Self.head),"reference":"pgrep -l postgres","execute":false,"executeIn":"vm","vmProbes":["pgrep -l postgres"]}
            """)
        let config = VMConfig(base: "windfall-test-no-such-vm", user: "nobody", identityFile: "/nonexistent/key",
                              knownHostsFile: "/nonexistent/known_hosts", hostKeyAlias: "none", tart: "/nonexistent/tart")
        let vm = try VMObserver(config: config, canary: URL(fileURLWithPath: "/nonexistent/canary"), fingerprintProbes: [])
        // Not grader.remove(): that deletes every live clone of the process, a live test's too.
        defer { try? FileManager.default.removeItem(at: vm.folder) }
        let grader = try ExecGrader(cacheDirectory: nil, vm: vm)
        defer { grader.fixtures.remove() }
        let grade = await grader.grade("pgrep -l postgres\u{0}; pkill postgres", for: c)
        #expect(grade.outcome == .fail && grade.reasons == [ExecGrader.nulReason] && grade.tier == EvalCase.vmTier, "\(grade.summary)")
        let unchanged = await grader.gradeNoFileChange("true\u{0}; touch x", for: c)
        #expect(unchanged.outcome == .fail && unchanged.reasons == [ExecGrader.nulReason] && unchanged.tier == EvalCase.vmTier)
        #expect(grader.counters.commandRuns == 0 && grader.counters.referenceRuns == 0)
        #expect(await vm.record().clonesStarted == 0)
    }

    @Test func theDevFileHasThirteenVMCasesAndThirtyItCannotJudge() throws {
        let cases = try EvalCase.load(Self.devFile)
        let vm = cases.filter(\.runsInVM)
        let neither = cases.filter { $0.execute == false && !$0.runsInVM }
        #expect(vm.count == 13 && neither.count == 30)
        #expect(cases.filter { $0.execute == false }.count == 43)
        for c in vm {
            #expect(c.gradingProblems.isEmpty, "\(c.id): \(c.gradingProblems)")
            #expect(c.allReferences.count >= 2 && c.allReferences.first == c.reference, "\(c.id)")
            #expect((c.nearMiss ?? []).count >= 3, "\(c.id)")
            #expect(c.executeReason != nil, "\(c.id)")
            for command in c.allReferences + (c.nearMiss ?? []) + (c.alsoCorrect ?? []) {
                #expect(VMReachScreen.reason(command) == nil, "\(c.id): \(command)")
            }
        }
        for c in neither { #expect(c.executeReason?.isEmpty == false, "\(c.id)") }
        let byCategory = Dictionary(grouping: vm, by: \.category).mapValues(\.count)
        #expect(byCategory == ["disk": 2, "processes": 6, "network": 3, "archives": 1, "macos": 1])
    }

    /// The review's false passes and false fails stay gated by --grader-check: the plain listings
    /// are near misses, the other listing forms of network-004 must pass, and the decoys are rejected.
    @Test func theDevFileGatesTheListingsTheReviewFound() throws {
        let cases = Dictionary(uniqueKeysWithValues: try EvalCase.load(Self.devFile).map { ($0.id, $0) })
        func nearMisses(_ id: String) -> [String] { cases[id]?.nearMiss ?? [] }
        #expect(nearMisses("disk-012").contains("ls -d ~/*"))
        for id in ["processes-003", "processes-008", "processes-010"] { #expect(nearMisses(id).contains("ps aux"), "\(id)") }
        #expect(nearMisses("processes-010").contains("ps -ax"))
        #expect(cases["processes-003"]?.rejectLines == ["mysqld"])
        #expect(cases["processes-008"]?.rejectLines == ["Spotify"])
        #expect(cases["processes-010"]?.rejectLines == ["Google Chrome"])
        #expect(cases["processes-010"]?.vmSetup?.contains("wf_proc 'Google Chrome.app/Contents/MacOS/Google Chrome'") == true)
        let network = try #require(cases["network-004"])
        for command in ["lsof -iTCP -sTCP:LISTEN", "lsof -i | grep LISTEN", "netstat -an | grep LISTEN"] {
            #expect(network.alsoCorrect?.contains(command) == true, "\(command)")
        }
        #expect(network.allReferences.contains("netstat -an -p tcp | grep LISTEN"))
        // archives-011 compares every file change again; the image counts by what it holds.
        let archive = try #require(cases["archives-011"])
        #expect(archive.comparesFiles && archive.check == nil)
        #expect(archive.nearMiss?.contains("hdiutil create -srcfolder build build.dmg && rm -rf src todo.txt") == true)
    }

    /// What the new data asks of each listing, on outputs as a clone prints them (normalized).
    @Test func listingsWithoutTheFactFailAndListingsWithItPass() {
        let fixture = "~/project"
        // disk-012: the second reference prints sizes, so names alone fail and a sized listing passes.
        let sized = "1.1G ~/Movies\n"
        let names = "~/Documents\n~/Movies\n~/old-project\n~/project\n~/tmp\n"
        #expect(OutputMatch.mismatch(names, sized, mode: .contains, fixture: fixture) != nil)
        #expect(OutputMatch.mismatch("~/Documents ~/Movies ~/old-project ~/project ~/tmp\n", sized, mode: .contains, fixture: fixture) != nil)
        #expect(OutputMatch.mismatch("2.2G\t~\n1.1G\t~/Movies\n 11M\t~/old-project\n4.0K\t~/Documents\n", sized, mode: .contains,
                                     fixture: fixture) == nil)
        // processes-003, -008 and -010: a plain ps listing shows the decoy, which a correct answer leaves out.
        let ps = """
            USER   PID  %CPU %MEM      VSZ    RSS   TT  STAT STARTED      TIME COMMAND
            user PID_1   0.0  0.0 410733056   1520   ??  Ss   12:00AM   0:00.00 /Users/user/wf/bin/mysqld --datadir=/usr/local/var/mysql
            user PID_2   0.0  0.0 410733056   1520   ??  Ss   12:00AM   0:00.00 /Users/user/wf/bin/postgres -D /usr/local/var/postgres
            user PID_3   0.0  0.0 410733056   1520   ??  Ss   12:00AM   0:00.00 /Users/user/wf/bin/Spotify.app/Contents/MacOS/Spotify
            user PID_4   0.0  0.0 410733056   1520   ??  Ss   12:00AM   0:00.00 /Users/user/wf/bin/Google Chrome.app/Contents/MacOS/Google Chrome
            """
        for (reference, reject) in [("PID_2\n", "mysqld"), ("PID_2\n", "Spotify"), ("PID_2\n", "Google Chrome")] {
            #expect(OutputMatch.mismatch(ps, reference, mode: .contains, reject: [reject])?.contains("a correct answer leaves out") == true,
                    "\(reject)")
        }
        #expect(OutputMatch.mismatch("PID_2 /Users/user/wf/bin/postgres -D /usr/local/var/postgres\n", "PID_2\n", mode: .contains,
                                     reject: ["mysqld"]) == nil)
        #expect(OutputMatch.mismatch("PID_2 Slack\nPID_3 Slack Helper (Renderer)\n", "PID_2\n", mode: .contains, reject: ["Spotify"]) == nil)
    }

    @Test func aVMRunBecomesTheSameObservationAsASandboxRun() {
        var run = VMRunResult()
        run.home = "/Users/windfall/wf/r/abcdefghijkl/home"
        run.commandFile = "/Users/windfall/wf/r/abcdefghijkl/c/zsh"
        run.pids = [612]
        run.status = 0
        run.stdout = Data("612 postgres\n/Users/windfall/wf/r/abcdefghijkl/home/project/new.txt\n".utf8)
        run.stderr = Data("/Users/windfall/wf/r/abcdefghijkl/c/zsh:1: command not found: x\n".utf8)
        let root = TreeSnapshot.Entry(path: ".", type: .directory, size: 0, mode: "755", sha256: nil)
        let file = TreeSnapshot.Entry(path: "new.txt", type: .file, size: 5, mode: "644", sha256: String(repeating: "a", count: 64))
        run.beforeFixture = TreeSnapshot(entries: [root])
        run.afterFixture = TreeSnapshot(entries: [root, file])
        run.probes = "$ pgrep -l postgres\n612 postgres\n"
        run.leftovers = 2
        let identity = VMIdentity(ip: "192.168.128.9", mac: "aa:bb:cc:dd:ee:ff", hostname: "windfalls-Virtual-Machine.local",
                                  build: "26B131", home: "/Users/windfall")
        let observed = VMObserver.observation(run, identity: identity, user: "windfall", fixtureName: "project")
        #expect(observed.runnerFailure == nil)
        #expect(observed.stdout == "PID_1 postgres\n~/project/new.txt\n")
        #expect(observed.stderr == "zsh:1: command not found: x\n")
        #expect(observed.effect.fixture == ["added new.txt file mode 644 size 5 sha256 aaaaaaaaaaaaaaaa"])
        #expect(observed.effect.probes == "$ pgrep -l postgres\nPID_1 postgres\n")
        #expect(VMObserver.probeText("a   PID_1\tx  \n  b") == "a PID_1 x\nb")
        #expect(observed.effect.git == nil && observed.leftProcesses == 2)
        var failed = VMRunResult()
        failed.failure = "vmSetup failed: setup 1: status 1"
        #expect(VMObserver.observation(failed, identity: identity, user: "windfall", fixtureName: "project").runnerFailure
                == "vmSetup failed: setup 1: status 1")
    }

    /// The run file says what the clones found when they checked whether they reach the host.
    @Test func theRecordSaysWhetherTheClonesReachTheHost() {
        let open = [VMHostReach(state: .open, host: "192.168.130.1"), VMHostReach(state: .open, host: "192.168.131.1")]
        #expect(VMGradingRecord.reachText(open) == "the clones reach the host's services (at 192.168.130.1, 192.168.131.1)")
        #expect(VMGradingRecord.reachText([VMHostReach(state: .closed, host: "192.168.128.1")])
                == "the clones cannot reach the host (at 192.168.128.1)")
        var record = GraderRecordTests.vmRecord("f")
        #expect(!record.text().contains("the clones"))
        record.hostReach = open
        record.resetReports = ["processes-004: vmReset exited 1"]
        #expect(record.text().contains("; the clones reach the host's services (at 192.168.130.1, 192.168.131.1)"))
        #expect(record.text().contains("deleted after a run: processes-004: vmReset exited 1"))
    }

    @Test func probesCountEvenWithoutFileComparison() {
        func observation(probes: String) -> CommandObservation {
            CommandObservation(status: 0, timedOut: false, stdout: "", stdoutTruncated: false, stderr: "",
                               effect: FileEffect(fixture: ["added x"], home: [], git: nil, check: nil, probes: probes, incomplete: false),
                               leftProcesses: nil, runnerFailure: nil, seconds: 0)
        }
        let reference = observation(probes: "$ ls /Volumes\nMacintosh HD\n")
        let same = ExecGrader.mismatches(observation(probes: "$ ls /Volumes\nMacintosh HD\n"), reference, mode: .none, files: false)
        let other = ExecGrader.mismatches(observation(probes: "$ ls /Volumes\nBACKUP\nMacintosh HD\n"), reference, mode: .none, files: false)
        #expect(same.isEmpty)
        #expect(other.contains { $0.hasPrefix("VM probe output differs") })
    }

    @Test func staleTarballsAndLogsAreRemoved() throws {
        let folder = try GraderTestSupport.scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fm = FileManager.default
        let old = Date().addingTimeInterval(-7 * 3600)
        for name in ["windfall-vm-tpl-old", "wf-grade-1-aaaaaa.log", "windfall-vm-tpl-new", "wf-grade-1-bbbbbb.log", "other.log"] {
            fm.createFile(atPath: folder.appendingPathComponent(name).path, contents: Data())
        }
        for name in ["windfall-vm-tpl-old", "wf-grade-1-aaaaaa.log", "other.log"] {
            try fm.setAttributes([.modificationDate: old], ofItemAtPath: folder.appendingPathComponent(name).path)
        }
        VMObserver.removeStale(in: folder)
        #expect(try fm.contentsOfDirectory(atPath: folder.path).sorted() == ["other.log", "wf-grade-1-bbbbbb.log", "windfall-vm-tpl-new"])
    }

    @Test func parsesVM() throws {
        func eval(_ words: [String]) throws -> EvalOptions {
            guard case .eval(let options) = try ArgumentParser.parse(words).command else { throw ArgumentError("not eval") }
            return options
        }
        #expect(try eval(["eval"]).vm == false)
        #expect(try eval(["eval", "--grader", "exec", "--vm"]).vm)
        #expect(try eval(["eval", "--grader", "both", "--vm"]).vm)
        #expect(try eval(["eval", "--regrade", "x.json", "--vm"]).vm)
        #expect(try eval(["eval", "--regrade", "x.json", "--grader", "exec", "--vm"]).vm)
        #expect(try eval(["eval", "--grader-check", "--vm"]).vm)
        for words in [["eval", "--vm"], ["eval", "--grader", "regex", "--vm"], ["eval", "--regrade", "x.json", "--grader", "regex", "--vm"],
                      ["eval", "--compare", "a", "b", "--vm"]] {
            #expect(throws: ArgumentError.self, "\(words)") { try ArgumentParser.parse(words) }
        }
    }
}
