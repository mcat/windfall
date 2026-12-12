import Foundation
import Testing
import WindfallKit
import WindfallRecall
import WindfallRisk
@testable import WindfallCLI

/// Personal history as `HistoryRecorder` writes it, with and without `redactSecrets`.
@Suite struct HistoryRecorderTests {
    // Fake secrets, split so that secret scanners do not flag this file.
    static let githubToken = "ghp_" + "aB3dE5fG7hJ9kL1mN3pQ5rS7tU9vW1xY3z5A"
    static let openAIKey = "sk-" + "proj-Q8x2Lr7Tn4Vw9Yb3Kd6Fh1Jm5Pq0Rs8Uz"
    static let jwt = "eyJhbGciOiJIUzI1NiJ9" + ".eyJzdWIiOiIxMjM0In0.dBjftJeZ4CVPmB92K27uhbUJU1p1r_wW1gFWFOEjXk"

    /// Approved pairs, some with secrets in the request or the command.
    static let pairs: [(request: String, command: String, risk: RiskLevel)] = [
        ("list files newest first", "ls -lt", .safe),
        ("push with my token", "git push https://alice:\(githubToken)@github.com/o/r.git main", .caution),
        ("call the api with key \(openAIKey)", "curl -H 'Authorization: Bearer \(jwt)' https://api.example.com/v1/me", .safe),
        ("connect to the db", "mysql -u root -pS3cretPass! shop", .caution),
        ("show the commit", "git show 3f9a2c1d8e7b6a5f4c3d2e1f0a9b8c7d6e5f4a3b", .safe),
    ]

    static func write(_ recorder: HistoryRecorder) throws {
        let context = ShellContext(cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS 27.2.1")
        for pair in pairs {
            try recorder.record(request: pair.request, command: pair.command, risk: pair.risk, context: context)
        }
    }

    static func temporaryLog() throws -> (HistoryLog, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "windfall-history-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (HistoryLog(fileURL: dir.appending(path: "history.jsonl")), dir)
    }

    /// The bytes the recorder wrote before `redactSecrets` existed.
    static let golden = """
        {"command":"ls -lt","request":"list files newest first","risk":"safe","tags":[]}
        {"command":"git push https://alice:\(githubToken)@github.com/o/r.git main","request":"push with my token","risk":"caution","tags":[]}
        {"command":"curl -H 'Authorization: Bearer \(jwt)' https://api.example.com/v1/me","request":"call the api with key \(openAIKey)","risk":"safe","tags":[]}
        {"command":"mysql -u root -pS3cretPass! shop","request":"connect to the db","risk":"caution","tags":[]}
        {"command":"git show 3f9a2c1d8e7b6a5f4c3d2e1f0a9b8c7d6e5f4a3b","request":"show the commit","risk":"safe","tags":[]}
        """

    @Test func productionFeaturesReachTheRecorder() {
        #expect(HistoryRecorder(log: HistoryLog(fileURL: URL(fileURLWithPath: "/dev/null"))).features == Composition.features)
    }

    @Test func switchOnStoresSecretsAsPlaceholders() throws {
        let (log, dir) = try Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: dir) }
        var recorder = HistoryRecorder(log: log)
        recorder.features.redactSecrets = true
        try Self.write(recorder)
        let stored = log.load(warn: { _ in })
        #expect(stored.map(\.request) == [
            "list files newest first", "push with my token", "call the api with key <redacted-openai-key>",
            "connect to the db", "show the commit",
        ])
        #expect(stored.map(\.command) == [
            "ls -lt",
            "git push https://alice:<redacted-github-token>@github.com/o/r.git main",
            "curl -H 'Authorization: Bearer <redacted-jwt>' https://api.example.com/v1/me",
            "mysql -u root -p<redacted-password> shop",
            "git show 3f9a2c1d8e7b6a5f4c3d2e1f0a9b8c7d6e5f4a3b",
        ])
        #expect(stored.map(\.risk) == Self.pairs.map(\.risk))
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        for secret in [Self.githubToken, Self.openAIKey, Self.jwt, "S3cretPass!"] { #expect(!text.contains(secret)) }
    }

    /// A redacted command that the model copies from history is flagged.
    @Test func aCopiedPlaceholderIsALintWarning() async {
        let issues = await CommandLinter().validate("git push https://alice:<redacted-github-token>@github.com/o/r.git main")
        #expect(issues.contains { $0.severity == .warning && $0.message == "<redacted-github-token> looks like a placeholder" })
    }

    @Test func switchOffWritesWhatItWroteBefore() throws {
        let (log, dir) = try Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Self.write(HistoryRecorder(log: log, features: .baseline))
        let written = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(written == Self.golden + "\n")
    }

    /// Normal use redacts: the recorder's default switches are production's.
    @Test func defaultRecorderRedacts() throws {
        let (log, dir) = try Self.temporaryLog()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Self.write(HistoryRecorder(log: log))
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        for secret in [Self.githubToken, Self.openAIKey, Self.jwt, "S3cretPass!"] { #expect(!text.contains(secret)) }
        #expect(text.contains("<redacted-github-token>"))
    }
}
