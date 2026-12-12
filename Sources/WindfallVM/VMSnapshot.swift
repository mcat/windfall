import Foundation
import WindfallSandbox

/// Reads the snapshot records `wf_snap` prints in the VM into a
/// ``TreeSnapshot``, so the host compares a VM run's files with the same
/// ``TreeDiff`` and effect lines as a sandbox run's.
///
/// Each record is seven NUL-ended fields: path ("." for the root), type,
/// size, mode in octal, SHA-256, note and link target, empty when absent.
/// They follow the rules of ``TreeSnapshot/take(base:relative:exclude:maxEntries:maxHashBytes:)``:
/// no link is followed, a link is hashed by its target text, a file over
/// 64 MiB gets the note "too large to hash" and one that cannot be read
/// "unreadable", a folder that cannot be listed "unlisted", and one 96
/// levels down "too deep". `VMSnapshotTests` runs the script on the host and
/// checks that both give the same snapshot.
public enum VMSnapshot {
    static let fields = 7

    /// The snapshot in `records`; nil when the data is not whole records.
    public static func parse(_ records: Data, truncated: Bool) -> TreeSnapshot? {
        var parts = records.split(separator: 0, omittingEmptySubsequences: false)
        // The last record ends with a NUL, which leaves one empty part.
        if parts.last?.isEmpty == true { parts.removeLast() }
        guard parts.count % fields == 0 else { return nil }
        var entries: [TreeSnapshot.Entry] = []
        var index = parts.startIndex
        while index < parts.endIndex {
            let field = parts[index..<index + fields].map { String(decoding: $0, as: UTF8.self) }
            index += fields
            guard let type = TreeSnapshot.EntryType(rawValue: field[1]), let size = Int64(field[2]),
                  let mode = Int(field[3], radix: 8) else { return nil }
            entries.append(TreeSnapshot.Entry(
                path: field[0], type: type, size: size, mode: String(mode, radix: 8),
                sha256: field[4].isEmpty ? nil : field[4], note: field[5].isEmpty ? nil : field[5],
                linkTarget: type == .symlink ? field[6] : nil))
        }
        return TreeSnapshot(entries: entries.sorted { $0.path < $1.path }, truncated: truncated)
    }
}
