import Foundation

/// At most two clones at a time (the macOS licence allows two VMs), shared
/// by everything one grading run does in the VM.
///
/// Before it boots a clone the pool counts the VMs that would run: those
/// Tart lists as running, of any process, together with this pool's own
/// clones, which `tart list` may not show yet while they boot. It boots one
/// only while that makes fewer than two, so two runs that ask at once cannot
/// start a third VM. While the licence is short it first gives back a clone
/// of its own that sits idle, then waits for Tart's list to change.
///
/// A run asks for a clone with ``run(fresh:_:)``. A clone that came back
/// restored (``VMRunResult/restored``) goes back to the pool for the next
/// run; any other is deleted. A run that asks for a fresh clone gets one no
/// run has used, and the clone is deleted after it. The first call sweeps
/// clones that killed runs left behind (``VMRegistry/sweepLeftovers(tart:)``).
public actor VMPool {
    public struct Stats: Sendable, Codable, Equatable {
        public var clonesStarted = 0
        public var clonesRetired = 0
        /// Clones deleted because a run did not leave them as they were (a reset check failed).
        public var resetFailures = 0
        public var runs = 0
        public var bootSeconds = 0.0
        public var leftoversSwept = 0
        /// What the clones found when they checked whether they reach the host.
        public var hostReach: Set<VMHostReach> = []
    }

    public let config: VMConfig
    public let canary: URL
    public let maxClones: Int
    /// Read before and after every run on every clone: see ``VMSession``.
    public let fingerprintProbes: [String]
    public private(set) var stats = Stats()

    private var idle: [VMClone] = []
    private var count = 0
    /// Names of this pool's clones, from just before `tart clone` until they are deleted.
    private var names: Set<String> = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var swept = false
    private var closed = false

    /// Seconds a clone may take to get an address.
    let bootSeconds: Int
    /// Seconds between two looks at Tart's list while the licence is short.
    let licencePoll: Double

    public init(config: VMConfig, canary: URL, fingerprintProbes: [String] = [], maxClones: Int = 2, bootSeconds: Int = 120,
                licencePoll: Double = 5) {
        self.config = config
        self.canary = canary
        self.fingerprintProbes = fingerprintProbes
        self.maxClones = max(1, min(2, maxClones))
        self.bootSeconds = bootSeconds
        self.licencePoll = licencePoll
    }

    /// Runs `body` on a clone. `body` returns its value and whether the clone
    /// may run more; a clone that threw is deleted.
    public func run<T: Sendable>(fresh: Bool, _ body: @Sendable (VMClone) async throws -> (value: T, reusable: Bool)) async throws -> T {
        let clone = try await acquire(fresh: fresh)
        do {
            let (value, reusable) = try await body(clone)
            stats.runs += 1
            if !reusable { stats.resetFailures += 1 }
            await release(clone, keep: reusable && !fresh)
            return value
        } catch {
            await release(clone, keep: false)
            throw error
        }
    }

    func acquire(fresh: Bool) async throws -> VMClone {
        if !swept {
            swept = true
            stats.leftoversSwept = await VMRegistry.sweepLeftovers(tart: config.tart).count
        }
        let deadline = Date().addingTimeInterval(600)
        while true {
            guard !closed else { throw VMError("the VM pool was shut down") }
            if let clone = takeIdle(fresh: fresh) { return clone }
            if count < maxClones {
                let listed = await VMRegistry.runningNames(tart: config.tart)
                // The list was read while other runs went on: look again before using it.
                guard !closed else { throw VMError("the VM pool was shut down") }
                if let clone = takeIdle(fresh: fresh) { return clone }
                guard count < maxClones else { continue }
                if Self.licenceAllowsAnother(running: listed, own: names) { return try await startClone() }
                if let clone = idle.popLast() {
                    await retire(clone)
                    continue
                }
                guard Date() < deadline else { throw VMError("two VMs have been running for 10 minutes, so no clone can start") }
                try await Task.sleep(for: .seconds(licencePoll))
                continue
            }
            if fresh, let clone = idle.popLast() {
                await retire(clone)
                continue
            }
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    /// An idle clone that suits the run: any for a shared run, one no run has used for a fresh one.
    private func takeIdle(fresh: Bool) -> VMClone? {
        if !fresh { return idle.popLast() }
        guard let index = idle.firstIndex(where: { $0.runs == 0 }) else { return nil }
        return idle.remove(at: index)
    }

    /// True when one more VM keeps within the licence's two: the VMs Tart
    /// lists as running, and this pool's clones whether listed yet or not.
    /// When Tart cannot list them, only this pool's count limits it.
    static func licenceAllowsAnother(running listed: Set<String>?, own: Set<String>) -> Bool {
        guard let listed else { return true }
        return listed.union(own).count < 2
    }

    /// Boots a new clone; its name counts against the licence from before `tart clone`.
    private func startClone() async throws -> VMClone {
        let name = VMClone.newName()
        names.insert(name)
        count += 1
        do {
            let started = Date()
            let clone = try await VMClone.start(config: config, canary: canary, fingerprintProbes: fingerprintProbes, name: name,
                                                bootSeconds: bootSeconds)
            stats.clonesStarted += 1
            stats.bootSeconds += Date().timeIntervalSince(started)
            stats.hostReach.insert(clone.identity.hostReach)
            return clone
        } catch {
            names.remove(name)
            count -= 1
            wakeOne()
            throw error
        }
    }

    func release(_ clone: VMClone, keep: Bool) async {
        if keep, !closed {
            idle.append(clone)
        } else {
            await retire(clone)
        }
        wakeOne()
    }

    private func retire(_ clone: VMClone) async {
        await clone.destroy()
        count -= 1
        names.remove(clone.name)
        stats.clonesRetired += 1
    }

    private func wakeOne() {
        if !waiting.isEmpty { waiting.removeFirst().resume() }
    }

    /// Deletes every idle clone and refuses new runs.
    public func shutdown() async {
        closed = true
        let clones = idle
        idle = []
        for clone in clones { await retire(clone) }
        while !waiting.isEmpty { wakeOne() }
    }
}
