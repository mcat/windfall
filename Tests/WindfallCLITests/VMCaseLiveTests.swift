import Foundation
import Testing
import WindfallVM
@testable import WindfallCLI

/// Grades one dev case in a real clone of the base VM: its first reference
/// passes, a near miss fails, and no clone is left behind. Skipped unless
/// WINDFALL_VM_TESTS=1 (it needs Tart, the base VM and its key).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["WINDFALL_VM_TESTS"] == "1"), .serialized)
struct VMCaseLiveTests {
    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test func processes003IsJudgedInAClone() async throws {
        let cases = try EvalCase.load(Self.root.appendingPathComponent("Evals/dev.jsonl"))
        let testCase = try #require(cases.first { $0.id == "processes-003" })
        let canary = Self.root.appendingPathComponent(".build/debug/\(VMCanary.fileName)")
        let vm = try VMObserver(config: try VMConfig.load(), canary: canary, fingerprintProbes: testCase.vmProbes ?? [])
        let grader = try ExecGrader(cacheDirectory: nil, vm: vm)
        defer { grader.remove() }
        let pass = await grader.grade(testCase.reference, for: testCase)
        #expect(pass.outcome == .pass && pass.tier == "vm", "\(pass.summary)")
        let nearMiss = try #require(testCase.nearMiss?.first)
        let fail = await grader.grade(nearMiss, for: testCase)
        #expect(fail.outcome == .fail, "\(fail.summary)")
        let record = await vm.record()
        #expect(record.clonesStarted == 1 && record.runs >= 6)
        grader.remove()
        #expect(VMRegistry.shared.liveNames.isEmpty)
    }
}
