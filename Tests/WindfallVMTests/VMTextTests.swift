import Foundation
import Testing
@testable import WindfallVM

/// Sections, jobs and the normalization of what a VM run prints.
@Suite struct VMTextTests {
    @Test func sectionsSplitOnMarkers() {
        let sections = VMSections("noise\n@@wf ip@@\n192.168.128.4\n@@wf stdout@@\naGk=\n@@wf empty@@\n@@wf ok@@\n")
        #expect(sections.preamble == "noise")
        #expect(sections.text("ip") == "192.168.128.4")
        #expect(sections.data("stdout") == Data("hi".utf8))
        #expect(sections.text("empty") == "")
        #expect(sections.finished)
        #expect(!VMSections("@@wf ip@@\n1.2.3.4\n").finished)
        #expect(VMSections("@@wf @@\n").sections.isEmpty)
    }

    @Test func jobsAreBase64LinesInOrder() {
        var job = VMJob()
        job.set("CMD", "echo 'a b' \"$HOME\"\n")
        job.setList("PROBE", ["one", "two"])
        let lines = String(decoding: job.data, as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(lines.count == 3)
        #expect(lines[0] == "CMD " + Data("echo 'a b' \"$HOME\"\n".utf8).base64EncodedString())
        #expect(lines[1].hasPrefix("PROBE_0001 ") && lines[2].hasPrefix("PROBE_0002 "))
    }

    @Test func pidsAddressesAndTheCommandFileAreReplaced() {
        let normalizer = VMNormalizer(pids: [523, 52], ip: "192.168.128.4", mac: "4e:ef:a6:c5:e2:a4",
                                      commandFile: "/Users/windfall/wf/r/abc/c/zsh")
        let text = """
            523 postgres
            52 node
            postgres  523 windfall 3u IPv4 0x8a3b9c0d1e2f3a4b 0t0 TCP *:5432 (LISTEN)
            inet 192.168.128.4 netmask 0xffffff00 broadcast 192.168.128.255
            ether 4E:EF:A6:C5:E2:A4
            /Users/windfall/wf/r/abc/c/zsh:1: command not found: nope
            5230 a523 523.5 1192.168.128.45
            """
        let out = normalizer.normalize(text).split(separator: "\n").map(String.init)
        #expect(out[0] == "PID_1 postgres")
        #expect(out[1] == "PID_2 node")
        #expect(out[2] == "postgres  PID_1 windfall 3u IPv4 0xADDR 0t0 TCP *:5432 (LISTEN)")
        #expect(out[3] == "inet VM_IP netmask 0xffffff00 broadcast 192.168.128.255")
        #expect(out[4] == "ether VM_MAC")
        #expect(out[5] == "zsh:1: command not found: nope")
        #expect(out[6] == "5230 a523 523.5 1192.168.128.45")
    }

    /// A stand-in whose pid equals a port in the output: the port stays a port (lsof's and
    /// netstat's address forms), so probes and references still read the same.
    @Test func aPidThatEqualsAPortLeavesThePortAlone() {
        let normalizer = VMNormalizer(pids: [5432, 5444], ip: "192.168.128.4", mac: "", commandFile: "")
        let text = """
            postgres  5432 windfall    3u  IPv4 0x8a3b9c0d1e2f3a4b      0t0  TCP *:5432 (LISTEN)
            redis     5444 windfall    3u  IPv4 0x8a3b9c0d1e2f3a4c      0t0  TCP 127.0.0.1:6379->127.0.0.1:5432 (ESTABLISHED)
            tcp4       0      0  *.5432                 *.*                    LISTEN
            5432 postgres
            kill: kill 5444 failed: no such process
            """
        let out = normalizer.normalize(text).split(separator: "\n").map(String.init)
        #expect(out[0] == "postgres  PID_1 windfall    3u  IPv4 0xADDR      0t0  TCP *:5432 (LISTEN)")
        #expect(out[1] == "redis     PID_2 windfall    3u  IPv4 0xADDR      0t0  TCP 127.0.0.1:6379->127.0.0.1:5432 (ESTABLISHED)")
        #expect(out[2] == "tcp4       0      0  *.5432                 *.*                    LISTEN")
        #expect(out[3] == "PID_1 postgres")
        #expect(out[4] == "kill: kill PID_2 failed: no such process")
    }

    /// ps's TIME column is the process's CPU time, which differs between runs.
    @Test func cpuTimesReadTheSameOnEveryRun() {
        let normalizer = VMNormalizer(pids: [4242], ip: "", mac: "", commandFile: "")
        let first = normalizer.normalize("  PID TTY           TIME CMD\n 4242 ??         0:00.01 /Users/windfall/wf/bin/Dropbox\n")
        let second = normalizer.normalize("  PID TTY           TIME CMD\n 4242 ??         0:00.02 /Users/windfall/wf/bin/Dropbox\n")
        #expect(first == second)
        #expect(first.contains(" PID_1 ??         0:00.00 /Users/windfall/wf/bin/Dropbox"))
        #expect(normalizer.normalize("1:02:03.45 and 12:34.56") == "0:00.00 and 0:00.00")
        // Clock times, dates and versions are not CPU times.
        for text in ["12:34:56", "3:04PM", "Nov 23 12:34", "1.2.3", "v10:00.5", "1:00.001"] {
            #expect(normalizer.normalize(text) == text, "\(text)")
        }
    }

    @Test func runIDsHoldNoDigits() {
        for _ in 0..<20 {
            let id = VMSession.newRunID()
            #expect(id.count == 12 && id.allSatisfy { $0.isLetter && $0.isLowercase })
        }
    }

    @Test func fingerprintDifferencesNameTheirSection() {
        let a = "-- processes\n-- jobs\n-- volumes\nMacintosh HD\n"
        let b = "-- processes\n-- jobs\n-- volumes\nBACKUP\n"
        #expect(VMSession.firstDifference(b, a) == "-- volumes \"BACKUP\" against \"Macintosh HD\"")
    }

    @Test func theCanaryIsFoundNextToTheProgramOrByItsVariable() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wf-canary-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("a/b.xctest/Contents/MacOS"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let canary = folder.appendingPathComponent("a/\(VMCanary.fileName)")
        FileManager.default.createFile(atPath: canary.path, contents: Data(), attributes: [.posixPermissions: 0o755])
        let test = folder.appendingPathComponent("a/b.xctest/Contents/MacOS/b")
        #expect(try VMCanary.locate(environment: [:], executable: test).path == canary.path)
        #expect(try VMCanary.locate(environment: ["WINDFALL_VM_CANARY": canary.path], executable: nil).path == canary.path)
        #expect(throws: VMError.self) { try VMCanary.locate(environment: [:], executable: URL(fileURLWithPath: "/usr/bin/true")) }
    }
}
