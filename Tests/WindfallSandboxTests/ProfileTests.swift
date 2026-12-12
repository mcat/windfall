import Foundation
import Testing
@testable import WindfallSandbox

@Suite("Sandbox profile")
struct ProfileTests {
    let text = SandboxProfile().text

    /// The rule lines, without comments and blank lines.
    var rules: [String] {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix(";") }
    }

    @Test func startsFromDenyDefault() {
        #expect(rules.first == "(version 1)")
        #expect(rules.dropFirst().first == "(deny default)")
        #expect(!text.contains("(allow default)"))
    }

    @Test func allowsNoNetworkAndNoOtherSignals() {
        #expect(!text.contains("(allow network"))
        #expect(!text.contains("(allow appleevent"))
        #expect(!text.contains("(allow iokit"))
        #expect(!text.contains("(allow pseudo-tty"))
        #expect(!text.contains("(allow mach-register"))
        #expect(!text.contains("(allow mach-bootstrap"))
        let signalRules = rules.filter { $0.contains("signal") }
        #expect(signalRules == ["(allow signal (target same-sandbox))"])
        #expect(rules.contains("(allow process-info* (target same-sandbox))"))
        // Without an explicit deny first, (deny default) leaves other processes listable.
        let processInfo = rules.filter { $0.contains("process-info") }
        #expect(processInfo == ["(deny process-info*)", "(allow process-info* (target same-sandbox))"])
        #expect(rules.contains("(deny iokit-get-properties)"))
    }

    @Test func hidesTheVolumesUnderSystemAndWhichPathsExist() throws {
        let deny = try #require(rules.firstIndex(of: "(deny file-read* file-test-existence (subpath \"/System/Volumes\"))"))
        let systemRead = try #require(rules.firstIndex { $0.hasPrefix("(subpath \"/System\")") })
        let cryptexes = try #require(rules.firstIndex(of: "(allow file-read* file-test-existence (subpath \"/System/Volumes/Preboot/Cryptexes\"))"))
        // Later rules win: the deny comes after /System and before the cryptexes.
        #expect(systemRead < deny && deny < cryptexes)
        let existence = try #require(rules.firstIndex { $0.hasPrefix("(deny file-test-existence") })
        #expect(existence == 2, "right after (deny default), so every allow wins over it")
        for folder in ["/Users", "/Applications", "/Volumes", "/Library"] {
            #expect(rules[existence].contains("(subpath \"\(folder)\")"))
        }
    }

    @Test func machLookupsAreOnlyTheNamedServices() {
        let lookups = rules.filter { $0.contains("mach-lookup") && $0.hasPrefix("(allow") }
        #expect(lookups.count == SandboxAllowlists.machServices.count)
        for service in SandboxAllowlists.machServices {
            #expect(lookups.contains("(allow mach-lookup (global-name \"\(service.name)\"))"))
            #expect(!service.reason.isEmpty)
        }
        #expect(!text.contains("global-name-prefix"))
        #expect(!text.contains("xpc-service-name"))
    }

    @Test func writesOnlyInTheFixtureFakeHomeAndNullDevices() {
        let writeRules = rules.filter { $0.contains("file-write") && $0.hasPrefix("(allow") }
        #expect(writeRules.count == 3)
        #expect(writeRules.contains("(allow file-write-data (literal \"/dev/null\") (literal \"/dev/zero\"))"))
        #expect(writeRules.contains(
            "(allow file-read-data file-read-metadata file-test-existence file-write-data (subpath \"/dev/fd\")"
                + " (literal \"/dev/stdin\") (literal \"/dev/stdout\") (literal \"/dev/stderr\"))"))
        #expect(writeRules.contains(
            "(allow file-read* file-write* file-test-existence (subpath (param \"FIXTURE\")) (subpath (param \"FAKEHOME\")))"))
        #expect(rules.filter { $0.contains("/dev/tty") } == ["(deny file-read* file-write* file-ioctl (literal \"/dev/tty\"))"])
    }

    @Test func realHomeDenialIsTheLastRule() {
        #expect(rules.last == "(deny file-read* file-write* file-test-existence (subpath (param \"REALHOME\")))")
    }

    @Test func execIsLimitedToSystemFoldersAndDeveloperTools() {
        #expect(text.contains("(subpath \"/usr/bin\")"))
        #expect(text.contains("(subpath (param \"DEVELOPER_ROOT\"))"))
        #expect(rules.contains("(deny process-exec (literal \"/bin/launchctl\"))"))
        #expect(!text.contains("SYS_setsid"))
        #expect(SandboxProfile(denySessionChanges: true).text.contains("(deny syscall-unix (syscall-number SYS_setsid SYS_setpgid))"))
        #expect(!text.contains("(allow process-exec (subpath (param \"FIXTURE\")))"))
        #expect(SandboxProfile(allowExecInFixture: true).text.contains("(allow process-exec (subpath (param \"FIXTURE\")))"))
    }

    @Test func sysctlReadsAreNamed() {
        #expect(!rules.contains("(allow sysctl-read)"))
        #expect(!text.contains("kern.procargs"))
        #expect(!text.contains("\"kern.proc."))
        #expect(text.contains("(sysctl-name \"hw.ncpu\")"))
    }

    @Test func xcodeRootAddsTheLicenseFile() {
        #expect(!text.contains("com.apple.dt.Xcode.plist"))
        #expect(SandboxProfile(xcodeDeveloperRoot: true).text.contains("com.apple.dt.Xcode.plist"))
    }

    @Test func bindingsBecomeDefineArguments() {
        let bindings = SandboxProfile.Bindings(fixture: "/f", fakeHome: "/h", realHome: "/r", developerRoot: "/d")
        #expect(bindings.arguments == ["-D", "FIXTURE=/f", "-D", "FAKEHOME=/h", "-D", "REALHOME=/r", "-D", "DEVELOPER_ROOT=/d"])
        let withRoot = SandboxProfile.Bindings(fixture: "/f", fakeHome: "/h", realHome: "/r", developerRoot: "/d", readOnlyRoot: "/w")
        #expect(withRoot.arguments.suffix(2) == ["-D", "READONLY_ROOT=/w"])
        for parameter in SandboxProfile.Parameter.allCases where parameter != .readOnlyRoot {
            #expect(text.contains("(param \"\(parameter.rawValue)\")"))
        }
    }

    @Test func readOnlyProfileDeniesWritesAndReadsItsRoot() {
        let profile = SandboxProfile(readOnly: true, readOnlyRoot: "/Users/me/project")
        let rules = profile.text.split(separator: "\n").map(String.init)
        #expect(rules.contains("(allow file-read* file-test-existence (subpath (param \"FIXTURE\")) (subpath (param \"FAKEHOME\")))"))
        #expect(!profile.text.contains("(allow file-read* file-write* file-test-existence (subpath (param \"FIXTURE\")))"))
        #expect(rules.contains("(allow file-read* file-test-existence (subpath (param \"READONLY_ROOT\")))"))
        #expect(rules.last == "(allow file-read-metadata file-test-existence (path-ancestors (param \"READONLY_ROOT\")))")
        // The default profile is unchanged: the real-home deny stays last.
        #expect(SandboxProfile().text.split(separator: "\n").last == "(deny file-read* file-write* file-test-existence (subpath (param \"REALHOME\")))")
    }

    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: SandboxRunner.sandboxExec)))
    func sandboxExecAcceptsTheProfile() throws {
        let workspace = try SandboxWorkspace()
        defer { workspace.remove() }
        let profiles: [(SandboxProfile, String?)] = [
            (SandboxProfile(), nil),
            (SandboxProfile(allowExecInFixture: true, xcodeDeveloperRoot: true, denySessionChanges: true), nil),
            (SandboxProfile(readOnly: true, readOnlyRoot: "/private/tmp"), "/private/tmp"),
        ]
        for (profile, readOnlyRoot) in profiles {
            try profile.text.write(to: workspace.profileFile, atomically: true, encoding: .utf8)
            let bindings = SandboxProfile.Bindings(fixture: workspace.fixture.path, fakeHome: workspace.home.path,
                                                   realHome: SandboxPaths.userHome(), developerRoot: "/Library/Developer/CommandLineTools",
                                                  readOnlyRoot: readOnlyRoot)
            let result = HelperProcess.run(SandboxRunner.sandboxExec, ["-f", workspace.profileFile.path] + bindings.arguments + ["/usr/bin/true"],
                                           environment: [:], timeout: 10)
            #expect(result?.status == 0, "sandbox-exec said: \(result?.stderr ?? "nothing")")
        }
    }

    @Test func realPathsResolveSymbolicLinks() {
        #expect(SandboxPaths.realPath("/tmp") == "/private/tmp")
        #expect(SandboxPaths.realPath("/var") == "/private/var")
        #expect(SandboxPaths.realPath("/no/such/path/\(UUID().uuidString)") == nil)
        #expect(SandboxPaths.isInside("/a/b", "/a"))
        #expect(SandboxPaths.isInside("/a", "/a/"))
        #expect(!SandboxPaths.isInside("/ab", "/a"))
        #expect(SandboxPaths.isInside("/anything", "/"))
    }
}
