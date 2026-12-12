import Foundation

/// Where the grading VM lives and how to reach it, from
/// `~/.windfall/vm/config.json`, which the owner writes when making the base VM.
///
/// The base VM is never started, changed or deleted here: every session
/// works on a throwaway clone of it (``VMClone``).
public struct VMConfig: Sendable, Equatable, Codable {
    /// The Tart VM every clone is made from.
    public var base: String
    /// The account in the VM. It has no password-less sudo, so nothing here uses sudo.
    public var user: String
    /// The private key that logs in as `user`.
    public var identityFile: String
    /// A known_hosts file holding the base's host key under `hostKeyAlias`; clones share the key.
    public var knownHostsFile: String
    public var hostKeyAlias: String
    public var macOSBuild: String?
    public var macOSVersion: String?
    /// The tart executable.
    public var tart: String
    /// True when every clone must be cut off from the host (``VMHostReach``):
    /// a clone that reaches the host's services is deleted and the run
    /// fails. Set it once the base VM has the packet filter; without it the
    /// grader warns and records the reach in the run file.
    public var requireHostIsolation: Bool?

    public static let defaultPath = "~/.windfall/vm/config.json"
    public static let defaultTart = "/opt/homebrew/bin/tart"

    public init(base: String, user: String, identityFile: String, knownHostsFile: String, hostKeyAlias: String,
                macOSBuild: String? = nil, macOSVersion: String? = nil, tart: String = VMConfig.defaultTart,
                requireHostIsolation: Bool? = nil) {
        self.base = base
        self.user = user
        self.identityFile = identityFile
        self.knownHostsFile = knownHostsFile
        self.hostKeyAlias = hostKeyAlias
        self.macOSBuild = macOSBuild
        self.macOSVersion = macOSVersion
        self.tart = tart
        self.requireHostIsolation = requireHostIsolation
    }

    enum CodingKeys: String, CodingKey {
        case base, user, identityFile, knownHostsFile, hostKeyAlias, macOSBuild, macOSVersion, tart, requireHostIsolation
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        base = try container.decode(String.self, forKey: .base)
        user = try container.decode(String.self, forKey: .user)
        identityFile = Self.expand(try container.decode(String.self, forKey: .identityFile))
        knownHostsFile = Self.expand(try container.decode(String.self, forKey: .knownHostsFile))
        hostKeyAlias = try container.decode(String.self, forKey: .hostKeyAlias)
        macOSBuild = try container.decodeIfPresent(String.self, forKey: .macOSBuild)
        macOSVersion = try container.decodeIfPresent(String.self, forKey: .macOSVersion)
        tart = Self.expand(try container.decodeIfPresent(String.self, forKey: .tart) ?? Self.defaultTart)
        requireHostIsolation = try container.decodeIfPresent(Bool.self, forKey: .requireHostIsolation)
    }

    /// Reads the config file. The error says what to do when it is missing.
    public static func load(path: String = VMConfig.defaultPath) throws -> VMConfig {
        let url = URL(fileURLWithPath: expand(path))
        guard let data = try? Data(contentsOf: url) else {
            throw VMError("no VM config at \(path): set up the base VM first (see \"VM tier\" in docs/eval.md)")
        }
        let config: VMConfig
        do {
            config = try JSONDecoder().decode(VMConfig.self, from: data)
        } catch {
            throw VMError("cannot read \(path): \(error.localizedDescription)")
        }
        try config.validate()
        return config
    }

    /// Why this config cannot be used, thrown as an error.
    public func validate() throws {
        if base.hasPrefix(VMClone.namePrefix) {
            throw VMError("the base VM \(base) has the clone prefix \(VMClone.namePrefix), so a sweep could delete it")
        }
        for (name, path) in [("identityFile", identityFile), ("knownHostsFile", knownHostsFile)]
        where !FileManager.default.isReadableFile(atPath: path) {
            throw VMError("\(name) \(path) cannot be read")
        }
        guard FileManager.default.isExecutableFile(atPath: tart) else {
            throw VMError("tart is not at \(tart); install it (brew install cirruslabs/cli/tart) or set \"tart\" in the VM config")
        }
    }

    /// `path` with a leading `~` expanded.
    static func expand(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}

/// An error of the VM tier, with a message for the person running the grader.
public struct VMError: Error, Equatable, CustomStringConvertible, LocalizedError {
    public var description: String
    public init(_ description: String) { self.description = description }
    public var errorDescription: String? { description }
}
