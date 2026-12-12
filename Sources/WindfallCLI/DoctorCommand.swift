import Foundation
import WindfallApp
import WindfallCapture
import WindfallKit
import WindfallModel
import WindfallRecall

/// `windfall doctor`: one line per thing windfall depends on.
enum DoctorCommand {
    static func run(options: GlobalOptions, environment: [String: String] = ProcessInfo.processInfo.environment) async -> Int32 {
        var rows: [(String, String)] = []
        let status = OnDeviceGenerator.status()
        switch status {
        case .available(let size, let variant):
            rows.append(("model", "\(variant), ready, context \(size) tokens, prompt budget \(PromptBudget.forContextSize(size))"))
        case .unavailable(let reason): rows.append(("model", "unavailable: \(reason.message)"))
        }

        let warnings = LineSink()
        let library = RecipeStore.libraryDirectory(environment: environment)
        let history = HistoryLog(fileURL: HistoryLog.defaultURL(environment: environment))
        let store = RecipeStore.load(
            libraryDirectory: library,
            history: options.noHistory ? nil : history,
            warn: { warnings.append($0) }
        )
        rows.append(("recipes", "\(store.bundled.count) in \(library?.path ?? "(no library found)")"))

        if FileManager.default.fileExists(atPath: history.fileURL.path) {
            rows.append(("history", "\(store.personal.count) entries in \(history.fileURL.path)"))
        } else {
            rows.append(("history", "\(history.fileURL.path) (created after the first approved run)"))
        }

        rows.append(("shell", shellStatus(environment: environment)))
        rows.append(("outcomes", outcomesStatus(environment: environment)))

        let configURL = ModelConfig.defaultURL(environment: environment)
        let configPath = configURL.path
        var config = ModelConfig()
        if !FileManager.default.fileExists(atPath: configPath) {
            rows.append(("config", "\(configPath) (not found, on-device only)"))
        } else {
            do {
                config = try ModelConfig.load(from: configURL)
                rows.append(("config", "\(configPath) (escalate: \(config.escalate.rawValue))"))
            } catch {
                rows.append(("config", "\(configPath) is invalid: \(error.localizedDescription)"))
            }
        }

        if let remote = config.remote {
            let reach = await reachability(remote)
            rows.append(("remote", "\(remote.providerLabel)/\(remote.model) at \(remote.baseURL): \(reach)"))
            // The same line a run prints when it goes to this remote.
            if let warning = remote.plainHTTPWarning { rows.append(("warning", warning)) }
        } else {
            rows.append(("remote", "not configured"))
        }
        rows.append(("fm", fmStatus()))

        Output.out(render(rows, warnings: warnings.lines))
        return status.isAvailable ? 0 : 1
    }

    /// The report: the version, one padded row per label, then the recipe
    /// warnings. Config values, server errors and recipe warnings can hold
    /// control characters, so they are shown (`TerminalText`), never sent.
    static func render(_ rows: [(String, String)], warnings: [String]) -> String {
        let width = rows.map(\.0.count).max() ?? 0
        var text = "windfall \(Usage.version)\n"
        for (label, value) in rows {
            text += label.padding(toLength: width + 2, withPad: " ", startingAt: 0) + TerminalText.visible(value) + "\n"
        }
        for warning in warnings { text += TerminalText.visible(warning) + "\n" }
        return text
    }

    /// GET {baseURL}/models with a 3 second timeout, with the API key and
    /// headers on the same terms as a run (`RemoteConfig.sendsCredentials(to:)`),
    /// through `RemoteHTTP`, so a redirect is reported, not followed.
    static func reachability(_ remote: RemoteConfig) async -> String {
        if let url = URL(string: remote.baseURL), RemoteConfig.schemeProblem(url) != nil { return "not checked" }
        guard let request = reachabilityRequest(remote, environment: ProcessInfo.processInfo.environment) else { return "invalid baseURL" }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 3
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await RemoteHTTP.data(for: request, session: session)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(code) ? "reachable" : "answered HTTP \(code)"
        } catch {
            return "unreachable (\(error.localizedDescription))"
        }
    }

    /// The request `reachability` sends, or nil when `baseURL` is not an
    /// https or http URL.
    static func reachabilityRequest(_ remote: RemoteConfig, environment: [String: String]) -> URLRequest? {
        var base = remote.baseURL
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/models"), RemoteConfig.usesSupportedScheme(url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 3)
        remote.addCredentials(to: &request, environment: environment)
        return request
    }

    /// Whether `windfall shell` is active in this terminal and how many outputs are kept.
    static func shellStatus(environment: [String: String]) -> String {
        let store = CaptureStore(environment: environment)
        guard let session = store.session, !(environment[CaptureStore.insideKey] ?? "").isEmpty else {
            return "off in this terminal (windfall shell starts it)"
        }
        let count = store.entries(of: session)?.count ?? 0
        return "on (session \(session), \(count) of \(CaptureStore.maxEntries) commands kept)"
    }

    /// Whether the opt-in outcome log is on and how many records it holds.
    static func outcomesStatus(environment: [String: String]) -> String {
        let log = OutcomeLog(environment: environment)
        let contents = log.load()
        let count = contents.records.count
        if let problem = contents.problem {
            return "\(log.isOn ? "on" : "off") (unreadable: \(problem))"
        }
        if log.isOn {
            return "on (\(OutcomesCommand.records(count)) in \(log.fileURL.path))"
        }
        return count == 0 ? "off" : "off (\(OutcomesCommand.records(count)) in \(log.fileURL.path))"
    }

    /// Whether Apple's fm CLI is installed and its licence is agreed.
    static func fmStatus() -> String {
        let path = "/usr/bin/fm"
        guard FileManager.default.isExecutableFile(atPath: path) else { return "not installed" }
        guard let result = ProcessCapture.run(path, ["license", "--status"], timeout: 2) else {
            return "installed, licence status unknown"
        }
        if result.status == 0 {
            return "licence agreed. Run \"fm serve --port 1976\" from Terminal.app to use it as the remote (pcc refuses other apps)."
        }
        return "licence not agreed. Run \"sudo fm license\" once, then \"fm serve --port 1976\"."
    }
}
