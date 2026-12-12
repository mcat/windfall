import Foundation
import WindfallKit

/// The tip about `windfall shell` after an answer that had no output to
/// read. Shown at most once a day, so it does not repeat under every answer.
enum ShellTip {
    /// Under 80 columns.
    static let text = "Tip: windfall shell lets wf ? read output (windfall shell --help)"

    /// Hours between two showings.
    static let interval: TimeInterval = 24 * 3600

    /// The file whose modification time is when the tip was last shown.
    static func marker(environment: [String: String]) -> URL {
        WindfallDirectory.url(environment: environment).appendingPathComponent("shell-tip-shown")
    }

    /// True when the tip was not shown in the last `interval`. A marker an
    /// older version left readable by others is tightened on the way.
    static func due(environment: [String: String], now: Date = Date()) -> Bool {
        let url = marker(environment: environment)
        PrivateFiles.tighten(file: url)
        let path = url.path
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attributes[.modificationDate] as? Date else { return true }
        return now.timeIntervalSince(date) >= interval || date > now
    }

    /// Records that the tip was shown now, in an empty file of mode 0600. Best effort.
    static func shown(environment: [String: String]) {
        let url = marker(environment: environment)
        try? PrivateFiles.prepareHome(url.deletingLastPathComponent())
        try? PrivateFiles.write(Data(), to: url)
    }
}
