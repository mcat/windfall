import Foundation

/// SplitMix64. Small, fast and the same on every machine and Swift version,
/// which the standard library's generators do not promise.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }

    /// A value in 0..<bound without modulo bias.
    mutating func below(_ bound: Int) -> Int {
        precondition(bound > 0)
        let limit = UInt64.max - UInt64.max % UInt64(bound)
        var value = next()
        while value >= limit { value = next() }
        return Int(value % UInt64(bound))
    }

    /// Fisher-Yates, written out so the order never depends on the standard library.
    mutating func shuffled<T>(_ items: [T]) -> [T] {
        var out = items
        guard out.count > 1 else { return out }
        for i in stride(from: out.count - 1, to: 0, by: -1) {
            out.swapAt(i, below(i + 1))
        }
        return out
    }
}

/// How one run of `--perturb K` changes the prompt.
///
/// Run 0 is the pinned prompt, unchanged. Runs 1 to K-1 rename the fixture
/// folders shown as cwd, shuffle the listing and shuffle the example order,
/// all derived from the config's seed, the run number and the case id. The
/// same seed gives the same perturbations on every build, so two builds
/// compare run for run.
struct EvalPerturbation: Codable, Sendable, Hashable {
    var run: Int
    var seed: UInt64
    var plainFolder: String
    var repoFolder: String
    var shuffles: Bool

    /// Folder names a perturbed run picks from. Plausible project names only.
    static let plainNames = ["project", "proj-b", "work", "notes", "site", "sandbox", "demo", "scratch"]
    static let repoNames = ["app", "api", "service", "web", "tool", "backend"]

    /// The pinned prompt.
    static func pinned(_ fixture: EvalConfig.Fixture, seed: UInt64 = 0) -> EvalPerturbation {
        EvalPerturbation(run: 0, seed: seed, plainFolder: fixture.plainFolder, repoFolder: fixture.repoFolder, shuffles: false)
    }

    /// The perturbation for a run. Run 0 is `pinned`.
    static func make(run: Int, seed: UInt64, fixture: EvalConfig.Fixture) -> EvalPerturbation {
        guard run > 0 else { return pinned(fixture, seed: seed) }
        var rng = SeededGenerator(seed: seed ^ EvalHash.fnv1a("folders/\(run)"))
        func pick(_ names: [String], avoiding current: String) -> String {
            let choices = names.filter { $0 != current }
            return choices[rng.below(choices.count)]
        }
        return EvalPerturbation(
            run: run, seed: seed,
            plainFolder: pick(plainNames, avoiding: fixture.plainFolder),
            repoFolder: pick(repoNames, avoiding: fixture.repoFolder),
            shuffles: true
        )
    }

    /// The folder name shown for a case's `cwdFixture`.
    func folder(for fixture: String) -> String {
        fixture == "repo" ? repoFolder : plainFolder
    }

    /// The listing in this run's order.
    func listing(_ entries: [String], caseID: String) -> [String] {
        guard shuffles else { return entries }
        var rng = SeededGenerator(seed: seed ^ EvalHash.fnv1a("listing/\(run)/\(caseID)"))
        return rng.shuffled(entries)
    }

    /// Retrieved examples in this run's order.
    func examples<T>(_ items: [T], caseID: String) -> [T] {
        guard shuffles else { return items }
        var rng = SeededGenerator(seed: seed ^ EvalHash.fnv1a("examples/\(run)/\(caseID)"))
        return rng.shuffled(items)
    }
}
