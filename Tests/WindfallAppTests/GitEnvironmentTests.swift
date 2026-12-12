import Foundation
import Testing
@testable import WindfallApp

/// Git exports GIT_DIR and friends to hooks. With them set, `git -C dir`
/// acts on another repository, so helper processes must drop them.
@Suite struct GitEnvironmentTests {
    @Test func dropsRepositoryVariables() {
        let env = ["GIT_DIR": "/x/.git", "GIT_WORK_TREE": "/x", "GIT_INDEX_FILE": "/x/i", "PATH": "/usr/bin", "HOME": "/h"]
        #expect(GitEnvironment.withoutRepositoryVariables(env) == ["PATH": "/usr/bin", "HOME": "/h"])
        let isolated = GitEnvironment.isolated(env)
        #expect(isolated["GIT_DIR"] == nil)
        #expect(isolated["GIT_CONFIG_NOSYSTEM"] == "1")
        #expect(isolated["GIT_CONFIG_GLOBAL"] == "/dev/null")
        #expect(isolated["PATH"] == "/usr/bin")
    }

    @Test func probeIgnoresAForeignGitDir() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "gitenv-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: root) }
        let other = root.appending(path: "other", directoryHint: .isDirectory)
        let plain = root.appending(path: "plain", directoryHint: .isDirectory)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try fm.createDirectory(at: plain, withIntermediateDirectories: true)
        let clean = GitEnvironment.isolated()
        for step in [["init", "-q", "-b", "trunk"], ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "--allow-empty", "-m", "one"]] {
            #expect(ProcessCapture.run("/usr/bin/git", ["-C", other.path] + step, timeout: 10, environment: clean)?.status == 0)
        }
        var leaky = ProcessInfo.processInfo.environment
        leaky["GIT_DIR"] = other.appending(path: ".git").path
        // With the leak, git reports the other repository for a folder that is not one.
        let leaked = ContextCollector.probeGit(plain.path, environment: leaky, headTimeout: 10, statusTimeout: 10)
        #expect(leaked?.state.branch == "trunk")
        let scrubbed = ContextCollector.probeGit(plain.path, environment: GitEnvironment.isolated(leaky), headTimeout: 10, statusTimeout: 10)
        #expect(scrubbed == nil)
    }
}
