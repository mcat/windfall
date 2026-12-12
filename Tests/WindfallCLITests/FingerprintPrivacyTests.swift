import Testing
@testable import WindfallCLI

/// Run files are committed as baselines, so the fingerprint must not carry the account name.
@Suite struct FingerprintPrivacyTests {
    @Test("Home folder becomes ~", arguments: [
        ("/Users/ann/IdeaProjects/windfall/Evals/dev.jsonl", "~/IdeaProjects/windfall/Evals/dev.jsonl"),
        ("/Users/ann", "~"),
        ("/Users/ann/.local/bin:/usr/bin:/Users/ann/go/bin", "~/.local/bin:/usr/bin:~/go/bin"),
        ("/Users/anna/bin:/bin", "/Users/anna/bin:/bin"),  // a different user whose name starts the same
        ("/opt/homebrew/bin", "/opt/homebrew/bin"),
        ("", ""),
    ])
    func abbreviates(input: String, expected: String) {
        #expect(EvalFingerprint.abbreviatingHome(input, home: "/Users/ann") == expected)
        #expect(EvalFingerprint.abbreviatingHome(input, home: "/Users/ann/") == expected)
    }

    @Test func modelArgumentIsAbbreviated() {
        // windfall-lab records --model /Users/<name>/.windfall/models/... among the arguments.
        let arguments = ["windfall-lab", "--model", "/Users/ann/.windfall/models/qwen3-4b", "eval"]
        #expect(arguments.map { EvalFingerprint.abbreviatingHome($0, home: "/Users/ann") }
                == ["windfall-lab", "--model", "~/.windfall/models/qwen3-4b", "eval"])
    }

    @Test func rootHomeIsLeftAlone() {
        #expect(EvalFingerprint.abbreviatingHome("/usr/bin:/bin", home: "/") == "/usr/bin:/bin")
    }

    @Test func pathIsStoredAsHashAndMatchesEquivalentRawPath() {
        let raw = "/Users/ann/.local/bin:/opt/homebrew/bin:/var/folders/ab/cd/T/x:/usr/bin"
        let hashed = EvalFingerprint.hashedPath(raw, home: "/Users/ann")
        #expect(hashed.hasPrefix("sha256:"))
        #expect(!hashed.contains("ann") && !hashed.contains("homebrew"))
        let legacyAbbreviated = "~/.local/bin:/opt/homebrew/bin:/usr/bin"
        #expect(EvalFingerprint.pathDigest(hashed) == EvalFingerprint.pathDigest(legacyAbbreviated))
        #expect(EvalFingerprint.pathDigest(hashed) != EvalFingerprint.pathDigest("/usr/bin:/bin"))
    }
}
