import Darwin
import Foundation
import Synchronization

/// The clones this process has made and not yet deleted, so a signal
/// handler or a `defer` can delete them, and the sweep that deletes clones
/// a killed run left behind.
///
/// A clone's name is `wf-grade-<pid>-<six letters>`, with the pid of the
/// process that made it. Nothing here touches a VM whose name is not exactly
/// of that form (``VMClone/isCloneName(_:)``), so the base VM, any other VM
/// of the owner and clones others named with the prefix by hand
/// (`wf-grade-review-...`) are never stopped or deleted.
public final class VMRegistry: Sendable {
    public static let shared = VMRegistry()

    private let live = Mutex<[String: String]>([:])

    public init() {}

    func add(_ name: String, tart: String) {
        live.withLock { $0[name] = tart }
    }

    func remove(_ name: String) {
        live.withLock { $0[name] = nil }
    }

    /// Clones made by this process that still exist.
    public var liveNames: [String] {
        live.withLock { $0.keys.sorted() }
    }

    /// Stops and deletes every clone this process still holds, blocking.
    /// Safe from a signal trap's queue and from `defer`.
    public func cleanupAllSync() {
        let clones = live.withLock { current in
            let copy = current
            current = [:]
            return copy
        }
        for (name, tart) in clones.sorted(by: { $0.key < $1.key }) {
            Self.destroySync(name, tart: tart)
        }
    }

    /// `tart stop` then `tart delete`, for a clone name only.
    static func destroySync(_ name: String, tart: String) {
        guard VMClone.isCloneName(name) else { return }
        let environment = VMCommandLines.tartEnvironment()
        _ = try? HostProcess.runBlocking(tart, VMCommandLines.stop(name: name), environment: environment, timeout: 30)
        _ = try? HostProcess.runBlocking(tart, VMCommandLines.delete(name: name), environment: environment, timeout: 60)
    }

    /// The pid in a clone name, or nil when it is not one.
    static func ownerPID(of name: String) -> Int32? {
        guard VMClone.isCloneName(name) else { return nil }
        let rest = name.dropFirst(VMClone.namePrefix.count)
        guard let first = rest.split(separator: "-").first else { return nil }
        return Int32(first)
    }

    /// True while a process with this pid exists.
    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Which clones in a `tart list --format json` listing are leftovers:
    /// their names are exactly of the grader's form and the process named in
    /// them is gone. This process's own clones are never leftovers, and a
    /// name of any other form is someone else's, so it never is either.
    static func leftovers(inListing data: Data, ownPID: Int32 = getpid(), isAlive: (Int32) -> Bool = VMRegistry.isAlive) -> [String] {
        struct Row: Decodable {
            var Name: String
        }
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [] }
        return rows.map(\.Name).filter { name in
            guard let owner = ownerPID(of: name) else { return false }
            return owner != ownPID && !isAlive(owner)
        }.sorted()
    }

    /// Stops and deletes clones left by runs that were killed; returns their names.
    @discardableResult
    public static func sweepLeftovers(tart: String) async -> [String] {
        guard let listing = try? await HostProcess.run(tart, VMCommandLines.list, environment: VMCommandLines.tartEnvironment(),
                                                       timeout: 30),
              listing.status == 0 else { return [] }
        let names = leftovers(inListing: listing.stdout)
        for name in names {
            destroySync(name, tart: tart)
        }
        return names
    }

    /// The names of the VMs of any kind Tart reports as running, or nil when it cannot list them.
    static func runningNames(tart: String) async -> Set<String>? {
        guard let listing = try? await HostProcess.run(tart, VMCommandLines.list, environment: VMCommandLines.tartEnvironment(),
                                                       timeout: 30),
              listing.status == 0 else { return nil }
        return running(inListing: listing.stdout)
    }

    /// The running VMs of a `tart list --format json` listing.
    static func running(inListing data: Data) -> Set<String>? {
        struct Row: Decodable {
            var Name: String
            var Running: Bool?
            var State: String?
        }
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { return nil }
        return Set(rows.filter { $0.Running == true || $0.State == "running" }.map(\.Name))
    }
}
