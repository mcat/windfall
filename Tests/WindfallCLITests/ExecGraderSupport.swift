import Foundation
import WindfallKit
@testable import WindfallCLI

/// Helpers for tests that run the exec grader.
///
/// Every command these tests run is harmless even without the sandbox: it
/// reads or writes only inside the fixture clone it runs in (the working
/// folder) or the fake home (`~`), and touches no process, setting or host.
enum GraderTestSupport {
    static let sandboxAvailable = FileManager.default.isExecutableFile(atPath: "/usr/bin/sandbox-exec")

    static func testCase(_ id: String = "t-1", fixture: String = "plain", reference: String?,
                         _ edit: (inout EvalCase) -> Void = { _ in }) -> EvalCase {
        var c = EvalCase(id: id, category: "files", request: "request \(id)", cwdFixture: fixture,
                         acceptAny: ["."], rejectAll: [], expectedRisk: .safe)
        c.reference = reference
        edit(&c)
        return c
    }

    /// Runs `body` with a fresh grader and removes its fixtures afterwards.
    static func withGrader<T>(cache: URL? = nil, _ body: (ExecGrader) async throws -> T) async throws -> T {
        let grader = try ExecGrader(cacheDirectory: cache)
        defer { grader.remove() }
        return try await body(grader)
    }

    /// A fresh folder under the temporary folder, removed by the caller.
    static func scratchFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("windfall-grader-test-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
