import Darwin
import Foundation
import WindfallSandboxSPI

/// Finds, freezes and kills every process of one run.
///
/// A process belongs to the run when it is in the run's process group, or when
/// its sandbox is the run's profile: it allows reading the run's fixture and
/// denies reading the run's sentinel folder, two paths no other profile treats
/// that way. The second test catches processes that left the group, for
/// example through setsid or posix_spawn with POSIX_SPAWN_SETSID.
///
/// Killing members one at a time loses to a fork chain (fork, parent exits,
/// child calls setsid, again): by the time a member is killed it may already
/// have a child the sweep has not seen. So the sweep freezes first. Each
/// member gets SIGSTOP the moment it is found, and a stopped process can
/// neither fork nor signal another member back to life. Passes repeat, each
/// checking only pids it has not seen, until every member found is stopped
/// and a pass finds no new one. Then all of them get SIGKILL at once, and a
/// last full pass, with nothing remembered, checks that none is left.
///
/// The sweep runs while the shell is a zombie that has not been reaped, so its
/// pid, which is the group id, cannot be handed to another process meanwhile.
struct RunSweeper {
    let leader: Int32
    let fixture: String
    let sentinel: String

    /// True when sandbox_check is there to recognise processes outside the group.
    static var membershipCheckAvailable: Bool {
        windfall_sandbox_is_sandboxed(getpid()) != -2
    }

    /// True when `pid` runs under the profile of the run with this fixture and sentinel.
    static func isMember(_ pid: Int32, fixture: String, sentinel: String) -> Bool {
        guard windfall_sandbox_is_sandboxed(pid) == 1 else { return false }
        return windfall_sandbox_check_path(pid, "file-read-data", fixture) == 0
            && windfall_sandbox_check_path(pid, "file-read-data", sentinel) == 1
    }

    /// One member as first seen.
    struct Member {
        var record: SandboxRunResult.ProcessRecord
        var startTime: UInt64
        var pgid: Int32
    }

    /// The run's live processes other than the shell, checked without any memory of earlier passes.
    func members() -> [SandboxRunResult.ProcessRecord] {
        var outsiders = Set<Int32>()
        return scan(skipping: [:], outsiders: &outsiders).map(\.record)
    }

    /// Lists the user's processes and returns the members among them that are
    /// not in `known`, calling `onFound` for each the moment it is found.
    /// Pids in `outsiders` are skipped; pids found not to be members are
    /// added to it.
    private func scan(skipping known: [Int32: Member], outsiders: inout Set<Int32>,
                      onFound: (Member) -> Void = { _ in }) -> [Member] {
        let checkSandbox = Self.membershipCheckAvailable
        let me = getpid()
        var found: [Member] = []
        // proc_listpids lists the newest processes first, so a fork chain's
        // newest member is checked, and frozen, early in the pass.
        for pid in ProcessTable.pids() where pid != leader && pid != me && known[pid] == nil && !outsiders.contains(pid) {
            guard let entry = ProcessTable.entry(pid), !entry.isZombie else { continue }
            let inGroup = entry.pgid == leader
            if inGroup || (checkSandbox && Self.isMember(pid, fixture: fixture, sentinel: sentinel)) {
                let member = Member(record: .init(pid: pid, command: entry.command, outsideGroup: !inGroup),
                                    startTime: entry.startTime, pgid: entry.pgid)
                onFound(member)
                found.append(member)
            } else {
                outsiders.insert(pid)
            }
        }
        return found
    }

    /// Freezes the run's processes, then kills them, until a full pass finds
    /// none or `timeout` seconds pass. Returns what it killed and what
    /// survived; any survivor is a runner failure.
    func killAll(timeout: Double = 30) -> (killed: [SandboxRunResult.ProcessRecord], survivors: [SandboxRunResult.ProcessRecord]) {
        var known: [Int32: Member] = [:]
        let end = Date().addingTimeInterval(timeout)
        var survivors: [Member] = []
        repeat {
            freeze(&known, until: end)
            // Everything found is stopped or gone: kill it all at once.
            for member in known.values { Self.signal(member, SIGKILL) }
            _ = killpg(leader, SIGKILL)
            Self.waitForExit(Array(known.values), until: min(end, Date().addingTimeInterval(0.5)))
            // Then look again from scratch, remembering nothing, not even
            // which pids belonged to others: a pid can be reused.
            var outsiders = Set<Int32>()
            survivors = scan(skipping: [:], outsiders: &outsiders)
            for member in survivors where known[member.record.pid] == nil { known[member.record.pid] = member }
        } while !survivors.isEmpty && Date() < end
        return (known.values.map(\.record).sorted { $0.pid < $1.pid }, survivors.map(\.record))
    }

    /// Waits until every member has exited (a zombie counts) or `end`.
    static func waitForExit(_ members: [Member], until end: Date) {
        while Date() < end {
            let alive = members.contains { member in
                guard let entry = ProcessTable.entry(member.record.pid), entry.startTime == member.startTime else { return false }
                return !entry.isZombie
            }
            if !alive { return }
            usleep(1_000)
        }
    }

    /// Stops every member it finds, pass after pass, until all members it
    /// knows are stopped (or gone) and a pass finds no new one, or `end`.
    private func freeze(_ known: inout [Int32: Member], until end: Date) {
        var outsiders = Set<Int32>()
        var quietPasses = 0
        while Date() < end {
            // The group first: one call reaches every member still in it.
            _ = killpg(leader, SIGSTOP)
            let seen = known
            let fresh = scan(skipping: seen, outsiders: &outsiders) { member in
                // Stop it at once, and its process group: a child it forked
                // a moment ago is still in that group until it calls setsid.
                _ = kill(member.record.pid, SIGSTOP)
                if member.pgid == member.record.pid || seen[member.pgid] != nil { _ = killpg(member.pgid, SIGSTOP) }
            }
            for member in fresh { known[member.record.pid] = member }
            var running = false
            for member in known.values {
                guard let entry = ProcessTable.entry(member.record.pid), entry.startTime == member.startTime,
                      !entry.isZombie, !entry.isStopped else { continue }
                // Not stopped yet, or another member sent it SIGCONT before it was stopped itself.
                running = true
                _ = kill(member.record.pid, SIGSTOP)
            }
            quietPasses = fresh.isEmpty ? quietPasses + 1 : 0
            // Done when nothing runs and nothing new turned up. A member that
            // cannot stop (one in a vfork wait) cannot fork either, so after
            // enough quiet passes the sweep goes on to kill without waiting for it.
            if fresh.isEmpty && (!running || quietPasses >= 200) { return }
            if fresh.isEmpty { usleep(500) }
        }
    }

    /// Sends `signal` to a member if it is still the same process.
    static func signal(_ member: Member, _ signal: Int32) {
        guard let entry = ProcessTable.entry(member.record.pid), entry.startTime == member.startTime else { return }
        _ = kill(member.record.pid, signal)
        if member.pgid == member.record.pid { _ = killpg(member.pgid, signal) }
    }
}
