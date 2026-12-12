import Foundation

/// The difference between two snapshots of the same tree.
public struct TreeDiff: Sendable, Equatable, Codable {
    /// One changed path.
    public struct Change: Sendable, Equatable, Codable {
        public enum Kind: String, Sendable, Codable {
            case added, removed, modified
        }

        public var path: String
        public var kind: Kind
        /// For `modified`: which of "type", "size", "mode" and "content" differ.
        public var fields: [String]
        public var before: TreeSnapshot.Entry?
        public var after: TreeSnapshot.Entry?
    }

    /// Changes in path order.
    public var changes: [Change]
    /// True when either snapshot was cut short, so changes may be missing.
    public var incomplete: Bool

    public var isEmpty: Bool { changes.isEmpty }
    public var added: [String] { changes.filter { $0.kind == .added }.map(\.path) }
    public var removed: [String] { changes.filter { $0.kind == .removed }.map(\.path) }
    public var modified: [String] { changes.filter { $0.kind == .modified }.map(\.path) }

    /// Compares `before` with `after`.
    ///
    /// A folder whose listing changed is not itself reported as modified: only
    /// its own type and mode count, and its entries show up on their own.
    public init(from before: TreeSnapshot, to after: TreeSnapshot) {
        let old = Dictionary(before.entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var changes: [Change] = []
        for path in Set(old.keys).union(new.keys).sorted() {
            switch (old[path], new[path]) {
            case let (nil, added?):
                changes.append(Change(path: path, kind: .added, fields: [], before: nil, after: added))
            case let (removed?, nil):
                changes.append(Change(path: path, kind: .removed, fields: [], before: removed, after: nil))
            case let (was?, now?):
                let fields = Self.differences(was, now)
                if !fields.isEmpty {
                    changes.append(Change(path: path, kind: .modified, fields: fields, before: was, after: now))
                }
            case (nil, nil):
                break
            }
        }
        self.changes = changes
        self.incomplete = before.truncated || after.truncated
    }

    static func differences(_ was: TreeSnapshot.Entry, _ now: TreeSnapshot.Entry) -> [String] {
        var fields: [String] = []
        if was.type != now.type { fields.append("type") }
        if was.type != .directory || now.type != .directory {
            if was.size != now.size { fields.append("size") }
        }
        if was.mode != now.mode { fields.append("mode") }
        if was.sha256 != now.sha256 || was.note != now.note { fields.append("content") }
        return fields
    }
}
