import Foundation
import Testing
@testable import WindfallVM

/// The argument lists the VM tier hands to tart and ssh.
@Suite struct VMCommandLineTests {
    static let config = VMConfig(base: "windfall-base", user: "windfall", identityFile: "/k/id_ed25519",
                                 knownHostsFile: "/k/known_hosts", hostKeyAlias: "windfall-vm", tart: "/opt/homebrew/bin/tart")

    @Test func sshUsesTheKeyThePinnedHostKeyAndSeparateWords() throws {
        let arguments = try VMCommandLines.ssh(Self.config, ip: "192.168.128.4", remote: ["/bin/zsh", "-f", "wf/lib.zsh", "init"])
        #expect(arguments == [
            "-F", "/dev/null", "-i", "/k/id_ed25519", "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "PasswordAuthentication=no", "-o", "KbdInteractiveAuthentication=no", "-o", "ForwardAgent=no",
            "-o", "ForwardX11=no", "-o", "ClearAllForwardings=yes", "-o", "ControlMaster=no", "-o", "ControlPath=none",
            "-o", "HostKeyAlias=windfall-vm", "-o", "UserKnownHostsFile=/k/known_hosts", "-o", "GlobalKnownHostsFile=/dev/null",
            "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=5",
            "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=3", "-o", "LogLevel=ERROR", "-T",
            "windfall@192.168.128.4", "--", "/bin/zsh", "-f", "wf/lib.zsh", "init",
        ])
    }

    /// No ssh_config, the account's or the system's, reaches the grader's ssh: `ssh -G` prints
    /// what ssh would use, and nothing there may forward the agent or send the host's locale.
    @Test func sshReadsNoConfigFileAndForwardsNothing() throws {
        let options = VMCommandLines.sshOptions(Self.config)
        #expect(options.prefix(2) == ["-F", "/dev/null"])
        let result = try HostProcess.runBlocking("/usr/bin/ssh", ["-G"] + options + ["windfall@192.168.128.4"], timeout: 10)
        let settings = Set(result.stdoutText.split(separator: "\n").map { $0.lowercased() })
        #expect(result.status == 0, "\(result.stderrText)")
        for wanted in ["forwardagent no", "forwardx11 no", "clearallforwardings yes", "passwordauthentication no",
                       "kbdinteractiveauthentication no", "batchmode yes", "stricthostkeychecking true", "globalknownhostsfile /dev/null"] {
            #expect(settings.contains(wanted), "\(wanted)")
        }
        #expect(!settings.contains { $0.hasPrefix("sendenv ") || $0.hasPrefix("localforward ") || $0.hasPrefix("remoteforward ") })
    }

    @Test func tartRunGoesThroughTheSupervisor() {
        let run = VMCommandLines.run(name: "wf-grade-7-abcdef")
        let arguments = VMSupervisor.arguments(parent: 7, tart: "/t/tart", name: "wf-grade-7-abcdef", log: "/l.log", run: run)
        #expect(arguments.first == "-e" && arguments[1] == VMSupervisor.script)
        #expect(Array(arguments.dropFirst(2)) == ["7", "/t/tart", "wf-grade-7-abcdef", "/l.log"] + run)
        // The program's syntax, without running it.
        let checked = try? HostProcess.runBlocking(VMSupervisor.perl, ["-c", "-e", VMSupervisor.script], timeout: 10)
        #expect(checked?.status == 0, "\(checked?.stderrText ?? "")")
    }

    @Test func hostReachIsReadFromTheInitStep() throws {
        #expect(VMHostReach(parsing: "open 192.168.128.1") == VMHostReach(state: .open, host: "192.168.128.1"))
        #expect(VMHostReach(parsing: "closed 192.168.128.1\n") == VMHostReach(state: .closed, host: "192.168.128.1"))
        #expect(VMHostReach(parsing: "unknown") == VMHostReach(state: .unknown, host: ""))
        #expect(VMHostReach(parsing: "").state == .unknown && VMHostReach(parsing: "open x; rm").host == "")
        // Isolation is checked only when the config asks for it, and only a closed host passes.
        try VMHostReach(state: .open, host: "192.168.128.1").check(required: false)
        try VMHostReach(state: .closed, host: "192.168.128.1").check(required: true)
        #expect(throws: VMError.self) { try VMHostReach(state: .open, host: "192.168.128.1").check(required: true) }
        #expect(throws: VMError.self) { try VMHostReach(state: .unknown, host: "").check(required: true) }
        let json = #"{"base":"b","user":"u","identityFile":"/k","knownHostsFile":"/h","hostKeyAlias":"a","requireHostIsolation":true}"#
        #expect(try JSONDecoder().decode(VMConfig.self, from: Data(json.utf8)).requireHostIsolation == true)
        #expect(Self.config.requireHostIsolation == nil)
        #expect(VMLibrary.script.contains("wf_section host-reach; wf_host_reach"))
    }

    @Test func sshRefusesWordsTheLoginShellWouldReinterpret() {
        #expect(throws: VMError.self) { try VMCommandLines.ssh(Self.config, ip: "192.168.128.4", remote: ["rm -rf ~"]) }
        #expect(throws: VMError.self) { try VMCommandLines.ssh(Self.config, ip: "192.168.128.4", remote: ["$(id)"]) }
        #expect(throws: VMError.self) { try VMCommandLines.ssh(Self.config, ip: "host; true", remote: ["true"]) }
        #expect(VMCommandLines.isPlainWord("wf/lib.zsh") && VMCommandLines.isPlainWord("tpl/ab12.tar"))
        #expect(!VMCommandLines.isPlainWord("") && !VMCommandLines.isPlainWord("a b") && !VMCommandLines.isPlainWord("a'b"))
    }

    @Test func tartRunsTheCloneHeadlessOnTheHostOnlyNetwork() {
        #expect(VMCommandLines.clone(base: "windfall-base", name: "wf-grade-1-abc") == ["clone", "windfall-base", "wf-grade-1-abc"])
        #expect(VMCommandLines.run(name: "wf-grade-1-abc")
                == ["run", "wf-grade-1-abc", "--no-graphics", "--no-audio", "--no-clipboard", "--net-host"])
        #expect(VMCommandLines.ip(name: "wf-grade-1-abc", wait: 5) == ["ip", "wf-grade-1-abc", "--wait", "5"])
        #expect(VMCommandLines.stop(name: "wf-grade-1-abc") == ["stop", "wf-grade-1-abc", "--timeout", "2"])
        #expect(VMCommandLines.delete(name: "wf-grade-1-abc") == ["delete", "wf-grade-1-abc"])
        #expect(VMCommandLines.list == ["list", "--format", "json"])
        #expect(VMCommandLines.tartEnvironment(["HOME": "/h"]) == ["HOME": "/h", "TART_NO_AUTO_PRUNE": "1"])
    }

    @Test func cloneNamesCarryThePrefixAndTheOwnerPid() {
        let name = VMClone.newName(pid: 4321)
        #expect(name.hasPrefix("wf-grade-4321-") && name.count == "wf-grade-4321-".count + 6)
        #expect(VMClone.isCloneName(name))
        #expect(VMRegistry.ownerPID(of: name) == 4321)
        // Only the grader's own form is a clone name; names others gave with the prefix are not.
        for other in ["windfall-base", "wf-grade-", "my-wf-grade-1", "wf-grade-1 x", "wf-grade-probe1", "wf-grade-1-abcdefg",
                      "wf-grade-1-ABCDEF", "wf-grade-review-sweep43545", "wf-grade-review-grading-imtoyk", "wf-grade-12-abc-de",
                      "wf-grade-x1-abcdef", "wf-grade--abcdef"] {
            #expect(!VMClone.isCloneName(other), "\(other)")
            #expect(VMRegistry.ownerPID(of: other) == nil, "\(other)")
        }
    }

    @Test func aBaseWithTheClonePrefixIsRefused() {
        var config = Self.config
        config.base = "wf-grade-base"
        #expect(throws: VMError.self) { try config.validate() }
    }

    @Test func leftoversAreCloneNamesWhoseOwnerIsGone() {
        let listing = Data("""
            [{"Name": "windfall-base", "Running": false}, {"Name": "wf-grade-100-aaaaaa", "Running": true},
             {"Name": "wf-grade-200-bbbbbb", "Running": true}, {"Name": "wf-grade-probe1", "Running": false},
             {"Name": "wf-grade-review-grading-imtoyk", "Running": true}, {"Name": "wf-grade-review-sweep43545", "Running": false},
             {"Name": "wf-grade-300-cccccc", "Running": true}, {"Name": "other-vm", "Running": true}]
            """.utf8)
        let found = VMRegistry.leftovers(inListing: listing, ownPID: 300, isAlive: { $0 == 200 })
        // 100 is gone, 200 is alive, 300 is this process; the names of another form are someone else's clones.
        #expect(found == ["wf-grade-100-aaaaaa"])
        #expect(VMRegistry.leftovers(inListing: Data("not json".utf8)).isEmpty)
    }

    @Test func addressesAreDottedQuads() {
        #expect(VMCommandLines.isAddress("192.168.128.4"))
        for bad in ["192.168.128", "192.168.128.256", "a.b.c.d", "1.2.3.4 ", ""] { #expect(!VMCommandLines.isAddress(bad), "\(bad)") }
    }

    @Test func configExpandsTheHomeFolder() throws {
        let json = #"{"base":"windfall-base","user":"windfall","identityFile":"~/.windfall/vm/id_ed25519","knownHostsFile":"~/.windfall/vm/known_hosts","hostKeyAlias":"windfall-vm"}"#
        let config = try JSONDecoder().decode(VMConfig.self, from: Data(json.utf8))
        #expect(config.identityFile == NSHomeDirectory() + "/.windfall/vm/id_ed25519")
        #expect(config.tart == VMConfig.defaultTart)
    }
}
