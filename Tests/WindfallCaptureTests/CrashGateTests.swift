import Foundation
import Testing
@testable import WindfallCapture

/// The gate between the capture writer and the crash handler. Each test uses
/// its own gate, so the shared one the writer uses is never touched.
@Suite struct CrashGateTests {
    @Test func writesAreAllowedUntilDying() {
        let gate = CrashGate()
        #expect(gate.beginWrite())
        gate.endWrite()
        gate.enterDying()
        #expect(gate.isDying)
        #expect(!gate.beginWrite(), "no write may start once the process is dying")
    }

    /// The handler waits for a write that is already running, so the files it
    /// deletes are not written again right after.
    @Test func dyingWaitsForAWriteInProgress() async {
        let gate = CrashGate()
        #expect(gate.beginWrite())
        let writer = Task.detached {
            try? await Task.sleep(for: .milliseconds(50))
            gate.endWrite()
        }
        let start = ContinuousClock.now
        gate.enterDying()
        let waited = ContinuousClock.now - start
        #expect(waited >= .milliseconds(40), "the handler returned before the write ended (\(waited))")
        #expect(waited < .milliseconds(CrashGate.maxWaitMilliseconds + 100))
        await writer.value
    }

    /// A write that never ends (the crash happened inside it) delays the
    /// handler by the bounded wait only.
    @Test func theWaitIsBounded() {
        let gate = CrashGate()
        #expect(gate.beginWrite())
        let start = ContinuousClock.now
        gate.enterDying()
        let waited = ContinuousClock.now - start
        #expect(waited < .milliseconds(CrashGate.maxWaitMilliseconds + 150))
    }
}
