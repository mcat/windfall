import Foundation
import Testing
import WindfallKit

@Suite struct WindfallDirectoryTests {
    @Test func honoursHomeFromTheEnvironment() {
        let url = WindfallDirectory.url(environment: ["HOME": "/tmp/fakehome"])
        #expect(url.path == "/tmp/fakehome/.windfall")
    }

    @Test func overrideWins() {
        let url = WindfallDirectory.url(environment: ["HOME": "/tmp/fakehome", "WINDFALL_HOME": "/tmp/wf"])
        #expect(url.path == "/tmp/wf")
    }

    @Test func fallsBackToTheAccountHome() {
        let url = WindfallDirectory.url(environment: [:])
        #expect(url.lastPathComponent == ".windfall")
    }
}
