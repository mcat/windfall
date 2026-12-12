import Foundation

/// Whether a clone can open connections to the host itself.
///
/// On Tart's host-only network (`--net-host`) the host answers at its
/// address on that network (192.168.128.1), so every host service that
/// listens on all interfaces is reachable from a command under test: a local
/// LLM server, a database, file sharing. Only a packet filter inside the VM
/// can close that without root on the host (see vm.md, "The network").
///
/// The `init` step of every clone finds out with one TCP connect from the
/// clone to the discard port of the host's address: refused at once, or
/// accepted, means the host answers (`open`); a timeout means something in
/// the clone drops the packets (`closed`).
public struct VMHostReach: Sendable, Hashable, Codable, CustomStringConvertible {
    public enum State: String, Sendable, Hashable, Codable {
        case open, closed, unknown
    }

    public var state: State
    /// The host's address as the clone sees it (its DHCP server); empty when unknown.
    public var host: String

    public init(state: State, host: String) {
        self.state = state
        self.host = host
    }

    /// Reads the `host-reach` section of the init step: "open ADDRESS",
    /// "closed ADDRESS" or "unknown [ADDRESS]".
    public init(parsing text: String) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let state = words.first.flatMap(State.init(rawValue:)) ?? .unknown
        let host = words.count > 1 && VMCommandLines.isAddress(words[1]) ? words[1] : ""
        self.init(state: state, host: host)
    }

    public var description: String {
        let at = host.isEmpty ? "the host" : host
        switch state {
        case .open: return "reaches the host's services at \(at)"
        case .closed: return "cannot reach the host at \(at)"
        case .unknown: return "may reach the host's services (the check found no answer it knows)"
        }
    }

    /// Throws when isolation is required and the clone is not known to be cut off from the host.
    public func check(required: Bool) throws {
        guard required, state != .closed else { return }
        throw VMError("the clone \(description), and the VM config sets requireHostIsolation; "
                      + "add the packet filter to the base VM (vm.md, \"Closing the host\") or unset requireHostIsolation")
    }
}
