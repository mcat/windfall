import Foundation
import Testing
@testable import WindfallCLI

@Suite struct ShellScriptTests {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func embeddedScriptMatchesTheFile() throws {
        let file = try String(contentsOf: Self.repoRoot.appending(path: "shell/windfall.zsh"), encoding: .utf8)
        #expect(ShellScript.zsh == file, "regenerate Sources/WindfallCLI/ShellScript.swift from shell/windfall.zsh")
    }

    @Test func scriptCallsTheWidgetMode() {
        #expect(ShellScript.zsh.contains("--widget --"))
        #expect(ShellScript.zsh.hasSuffix("\n"))
    }
}
