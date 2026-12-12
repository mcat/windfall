import Foundation
import Testing
@testable import WindfallSandbox

@Suite("Eval fixtures in the sandbox", .serialized, .enabled(if: sandboxAvailable))
struct FixtureTests {
    @Test func plainVariantAIsTheEvalFolder() throws {
        let template = try SandboxFixtures.template(.plain, variant: .a)
        defer { try? FixtureClone.removeTree(template.deletingLastPathComponent()) }
        #expect(template.lastPathComponent == "project")
        let snapshot = TreeSnapshot.take(template)
        let files = snapshot.entries.filter { $0.type == .file }
        #expect(Set(files.map(\.path)) == Set(SandboxFixtures.evalFiles.keys))
        #expect(files.allSatisfy { $0.mode == "644" })
        #expect(try String(contentsOf: template.appendingPathComponent("todo.txt"), encoding: .utf8) == "first line\nsecond line\n")
    }

    @Test func variantBKeepsEveryPathOfA() {
        let a = Set(SandboxFixtures.files(.a).keys)
        let b = SandboxFixtures.files(.b)
        #expect(a.isSubset(of: Set(b.keys)))
        #expect(b.count > a.count)
        for path in a where path != "scripts/setup.sh" {
            #expect(b[path] != SandboxFixtures.files(.a)[path], "\(path) should differ between the variants")
        }
        #expect(b.keys.contains { $0.contains(" ") })
        #expect(SandboxFixtures.repoEdit(.b).hasPrefix(b["todo.txt"]!))
    }

    @Test(arguments: SandboxFixtures.Variant.allCases)
    func repoHasOneCommitAndAnUncommittedEdit(variant: SandboxFixtures.Variant) throws {
        let template = try SandboxFixtures.template(.repo, variant: variant)
        defer { try? FixtureClone.removeTree(template.deletingLastPathComponent()) }
        #expect(template.lastPathComponent == "app")
        try withRun("git status --porcelain=v1 --branch; git log --format=%s; git rev-parse HEAD",
                    template: template) { result, _ in
            let lines = result.stdout.text.split(separator: "\n").map(String.init)
            #expect(Array(lines.prefix(3)) == ["## main", " M todo.txt", "Initial commit"], "stderr: \(result.stderr.text)")
            #expect(lines.count == 4)
            #expect(result.exitCode == 0)
        }
    }

    @Test func repoCommitIdIsPinned() throws {
        var ids: [String] = []
        for _ in 0..<2 {
            let template = try SandboxFixtures.template(.repo, variant: .a)
            defer { try? FixtureClone.removeTree(template.deletingLastPathComponent()) }
            try withRun("git rev-parse HEAD", template: template) { result, _ in ids.append(result.stdout.text) }
        }
        #expect(ids.count == 2)
        #expect(ids[0] == ids[1])
        #expect(ids[0].count == 41)
    }
}
