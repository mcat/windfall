import Foundation
import Testing
import WindfallKit
@testable import WindfallModel

private func recordedCompletion(_ content: String) -> String {
    let escaped = String(data: try! JSONEncoder().encode(content), encoding: .utf8)!
    return #"{"id":"x","object":"chat.completion","choices":[{"index":0,"message":{"role":"assistant","content":"# + escaped + #"},"finish_reason":"stop"}]}"#
}

private let recordingCtx = ShellContext(cwd: "/tmp/p", shell: "zsh", osVersion: "27.0", dirListing: ["a.txt"])

@Suite struct RemoteRecordingTests {
    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "wf-remote-recording-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test func recordThenReplayMakesNoRequest() async throws {
        let host = StubURLProtocol.register { _, _ in
            StubReply(status: 200, body: recordedCompletion(#"{"command":"lsof -nP -iTCP:3000 -sTCP:LISTEN","explanation":"Shows the listener."}"#))
        }
        let config = RemoteConfig(baseURL: "https://\(host)/v1", model: "pcc")
        let directory = Self.folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let request = GenerationRequest(request: "what is on port 3000", context: recordingCtx)

        var recorder = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: [:])
        recorder.recording = RemoteRecording(directory: directory, mode: .record)
        let first = try await recorder.propose(request)
        #expect(first.command == "lsof -nP -iTCP:3000 -sTCP:LISTEN")
        #expect(StubURLProtocol.requests(for: host).count == 1)
        #expect(RemoteRecording(directory: directory, mode: .replay).contentHash() != nil)

        var replayer = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: [:])
        replayer.recording = RemoteRecording(directory: directory, mode: .replay)
        let second = try await replayer.propose(request)
        #expect(second.command == first.command)
        #expect(second.explanation == first.explanation)
        // The stub is still registered, so a network call would have succeeded
        // and been counted. Replay must not make one.
        #expect(StubURLProtocol.requests(for: host).count == 1)
    }

    @Test func replayMissesWhenTheRequestChanges() async throws {
        let host = StubURLProtocol.register { _, _ in
            StubReply(status: 200, body: recordedCompletion(#"{"command":"pwd","explanation":"Prints the folder."}"#))
        }
        let config = RemoteConfig(baseURL: "https://\(host)/v1")
        let directory = Self.folder()
        defer { try? FileManager.default.removeItem(at: directory) }

        var recorder = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: [:])
        recorder.recording = RemoteRecording(directory: directory, mode: .record)
        _ = try await recorder.propose(GenerationRequest(request: "where am i", context: recordingCtx))

        var replayer = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: [:])
        replayer.recording = RemoteRecording(directory: directory, mode: .replay)
        await #expect(throws: WindfallModelError.self) {
            try await replayer.propose(GenerationRequest(request: "a different request", context: recordingCtx))
        }
        #expect(StubURLProtocol.requests(for: host).count == 1)
    }

    @Test func replayOfAnEmptyFolderIsAnError() async throws {
        let config = RemoteConfig(baseURL: "https://unregistered.test/v1")
        var replayer = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: [:])
        replayer.recording = RemoteRecording(directory: Self.folder(), mode: .replay)
        await #expect(throws: WindfallModelError.self) {
            try await replayer.propose(GenerationRequest(request: "x", context: recordingCtx))
        }
    }

    @Test func recordingKeepsTheFirstReply() async throws {
        let host = StubURLProtocol.register { _, _ in
            StubReply(status: 200, body: recordedCompletion(#"{"command":"pwd","explanation":"First."}"#))
        }
        let config = RemoteConfig(baseURL: "https://\(host)/v1")
        let directory = Self.folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let request = GenerationRequest(request: "where am i", context: recordingCtx)

        var recorder = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: [:])
        recorder.recording = RemoteRecording(directory: directory, mode: .record)
        _ = try await recorder.propose(request)
        _ = try await recorder.propose(request)

        var replayer = RemoteGenerator(config: config, session: StubURLProtocol.makeSession(), environment: [:])
        replayer.recording = RemoteRecording(directory: directory, mode: .replay)
        let replayed = try await replayer.propose(request)
        #expect(replayed.explanation == "First.")
    }
}