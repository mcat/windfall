import Foundation
import WindfallKit
import WindfallRecall

/// A windfall home of one test's own: `.windfall` in a new temporary folder,
/// removed when the test ends. A test that runs a command which reads or
/// writes the windfall home passes `environment`, so it never touches the
/// home the test run's own environment names (`make test` checks that).
final class TemporaryHome {
    let root: URL
    var home: URL { root.appending(path: ".windfall", directoryHint: .isDirectory) }
    /// The test process's environment with HOME and WINDFALL_HOME moved here.
    let environment: [String: String]

    /// - Parameter outcomeLog: turn the outcome log on, as `windfall outcomes on` does.
    init(outcomeLog: Bool = false) throws {
        root = FileManager.default.temporaryDirectory.appending(path: "wf-home-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = root.path
        environment[WindfallDirectory.overrideEnvironmentKey] = root.appending(path: ".windfall", directoryHint: .isDirectory).path
        environment.removeValue(forKey: OutcomeLog.idEnvironmentKey)
        self.environment = environment
        if outcomeLog { try OutcomeLog(home: home).turnOn() }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// The same environment with the zsh integration's outcome id set.
    func environment(outcomeID: String) -> [String: String] {
        var environment = environment
        environment[OutcomeLog.idEnvironmentKey] = outcomeID
        return environment
    }

    var outcomeLog: OutcomeLog { OutcomeLog(home: home) }
    var outcomeRecords: [OutcomeRecord] { outcomeLog.load().records }
    var historyURL: URL { HistoryLog.defaultURL(environment: environment) }
    var hasHistory: Bool { FileManager.default.fileExists(atPath: historyURL.path) }
}
