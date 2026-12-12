import Foundation
import Testing
import WindfallKit
import WindfallRecall
@testable import WindfallSuites

/// `tools/tldr/import_tldr.py` on the made-up pages in `tools/tldr/fixtures`,
/// run with the system Python in isolated mode as the import runs it.
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/python3")))
struct TldrImportScriptTests {
    static let python = "/usr/bin/python3"
    static let script = Repo.url("tools/tldr/import_tldr.py")
    static let fixture = Repo.url("tools/tldr/fixtures")
    static let commit = "0123456789abcdef0123456789abcdef01234567"

    /// Runs the converter and returns its exit status and the work folder.
    /// - Parameter seedSide: the exclusion flags; the conversion tests read
    ///   every fixture page, so the default turns the seed-side exclusion off.
    static func convert(source: URL, commit: String? = Self.commit,
                        seedSide: [String] = ["--no-seed-exclusion"]) throws -> (status: Int32, work: URL) {
        let work = try makeTemporaryFolder()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-I", script.path, "--source", source.path, "--work", work.path]
            + (commit.map { ["--commit", $0] } ?? []) + seedSide
        process.currentDirectoryURL = Repo.root
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return (process.terminationStatus, work)
    }

    static func candidates(in work: URL) throws -> [TldrCandidate] {
        try JSONLines.load(TldrCandidate.self, from: work.appendingPathComponent("candidates.jsonl"))
    }

    @Test func convertsTheFixturePages() throws {
        let (status, work) = try Self.convert(source: Self.fixture)
        defer { try? FileManager.default.removeItem(at: work) }
        #expect(status == 0)
        let found = try Self.candidates(in: work)
        #expect(found.map(\.command) == [
            "caffeinate -u -t 3600",
            "du -sh src/*",
            // tldr's "any extension" and placeholder bundle identifier get concrete stand-ins.
            "open *.txt",
            "open -b com.apple.Safari",
            "open notes.txt",
            "cp notes.txt todo.txt src",
            "curl --head https://github.com",
            "echo 'Fix typo in README'",
            "fc -l",
            #"git commit --message "Fix typo in README""#,
            #"grep "TODO" notes.txt"#,
            "ls -a",
            "ls -1 src",
        ])
        #expect(found.map(\.source) == [
            "osx/caffeinate.md:8", "osx/du.md:8", "osx/open.md:7", "osx/open.md:11", "osx/open.md:15",
            "common/cp.md:7", "common/curl.md:7", "common/echo.md:7", "common/fc.md:7",
            "common/git-commit.md:7", "common/grep.md:7", "common/ls.md:7", "common/ls.md:11",
        ])
        // Mnemonic brackets go, and a placeholder named in the description gets the command's value.
        #expect(found[0].request == "keep the Mac awake for one hour")
        #expect(found[12].request == "list the files in src, one per line")
        #expect(found.allSatisfy { $0.tags == [String($0.page.split(separator: "/")[1].dropLast(3))] })

        let report = try JSONSerialization.jsonObject(with: Data(contentsOf: work.appendingPathComponent("convert-report.json")))
            as? [String: Any]
        let counts = report?["counts"] as? [String: Int]
        #expect(counts?["examples"] == 24)
        // java and jps, both the Java stub.
        #expect(counts?["dropped: needs a tool macOS ships only as a stub"] == 2)
        #expect(counts?["pages skipped: an osx page has the same name"] == 1)
        #expect(counts?["dropped: needs sudo"] == 1)
        // cp -i, git commit with no message, man ls and fc with no -l.
        #expect(counts?["dropped: needs interactive input"] == 4)
        #expect(counts?["dropped: placeholder with no concrete value"] == 2)
        #expect(counts?["dropped: starts a daemon"] == 1)
        // scanhost's example runs perl, not scanhost.
        #expect(counts?["dropped: does not run the page's tool"] == 1)
        #expect(counts?["candidates"] == 13)
        #expect(report?["commit"] as? String == Self.commit)
        // The licence and copyright paragraphs, as plain text for ATTRIBUTION.md.
        #expect(report?["licence"] as? String == "Fixture only. Pages in this folder stand in for content under the "
            + "Creative Commons Attribution 4.0 International License (https://creativecommons.org/licenses/by/4.0/) (CC BY 4.0).")
        #expect(report?["copyright"] as? String == "Copyright 2026 the made-up fixture authors and nobody else (https://example.org/people).")
    }

    /// The cases the review of the items 16 to 18 experiment found in the
    /// first import, on made-up pages (`tools/tldr/fixtures-review`): before
    /// the fix they gave `unzip archive.zip.zip -d notes.txt`, `afplay ... notes.txt`,
    /// `sips --out src`, `qlmanage ... src` without -o, `nettop`, `ping server.local` and `yes`.
    @Test func fillsValuesThatFitTheToolAndDropsCommandsThatNeverEnd() throws {
        let (status, work) = try Self.convert(source: Repo.url("tools/tldr/fixtures-review"))
        defer { try? FileManager.default.removeItem(at: work) }
        #expect(status == 0)
        #expect(try Self.candidates(in: work).map(\.command) == [
            "afplay -v 0.5 song.mp3",
            "nettop -l 3",
            "nettop -h",
            "ping -c 4 server.local",
            "qlmanage *.jpg -t -s 300 -o src",
            "sips --resampleWidth 800 photo.jpg",
            "unzip -l archive.zip",
            "unzip archive.zip -d out",
        ])
        let report = try JSONSerialization.jsonObject(with: Data(contentsOf: work.appendingPathComponent("convert-report.json")))
            as? [String: Any]
        let counts = report?["counts"] as? [String: Int]
        #expect(counts?["dropped: needs interactive input"] == 1)  // nettop with no samples
        #expect(counts?["dropped: never ends"] == 2)  // yes, and ping with no count
        #expect(counts?["dropped: no input or a wrong page example"] == 2)  // sips --out alone, qlmanage without -o
        #expect(counts?["dropped: placeholder with no concrete value"] == 1)  // yes | {{command}}
    }

    @Test func everyFixtureCandidatePassesTheRealLinter() async throws {
        let (_, work) = try Self.convert(source: Self.fixture)
        defer { try? FileManager.default.removeItem(at: work) }
        let found = try Self.candidates(in: work)
        let (kept, result) = await TldrImport.filter(found, curated: [], files: [], known: KnownFailures(), threshold: 0.6)
        #expect(result.drops.isEmpty, "\(result.drops)")
        #expect(kept.count == found.count)
        #expect(kept.allSatisfy { $0.risk != .destructive })
    }

    /// By default the import leaves out every page on the seed side of the
    /// roadmap items 8 and 9 split, read from `tools/tldr/seed-side.txt`.
    @Test func leavesOutSeedSidePagesByDefault() throws {
        let (status, work) = try Self.convert(source: Self.fixture, seedSide: [])
        defer { try? FileManager.default.removeItem(at: work) }
        #expect(status == 0)
        let found = try Self.candidates(in: work)
        let pages = Set(found.map { String($0.page.split(separator: "/")[1].dropLast(3)) })
        #expect(!pages.isEmpty)
        #expect(pages.allSatisfy { !TldrSeedSplit.isSeedSide($0) })
        // osx/du, osx/open, common/fc, git-commit, grep, java and jps are on the seed side; common/du goes for osx/du first.
        let report = try JSONSerialization.jsonObject(with: Data(contentsOf: work.appendingPathComponent("convert-report.json")))
            as? [String: Any]
        let counts = report?["counts"] as? [String: Int]
        #expect(counts?["pages skipped: seed side of items 8 and 9"] == 7)
        #expect((report?["seedSide"] as? [String: Any])?["pages"] as? Int == 2503)
    }

    @Test func takesAnotherSeedSideList() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = folder.appendingPathComponent("seed.txt")
        try "# a made-up list\nls\n".write(to: list, atomically: true, encoding: .utf8)
        let (status, work) = try Self.convert(source: Self.fixture, seedSide: ["--seed-side", list.path])
        defer { try? FileManager.default.removeItem(at: work) }
        #expect(status == 0)
        let commands = try Self.candidates(in: work).map(\.command)
        #expect(!commands.contains("ls -a") && !commands.contains("ls -1 src"))
        #expect(commands.contains("du -sh src/*"))
        let missing = try Self.convert(source: Self.fixture, seedSide: ["--seed-side", folder.appendingPathComponent("none.txt").path])
        defer { try? FileManager.default.removeItem(at: missing.work) }
        #expect(missing.status != 0)
    }

    /// The committed list is the split of the pinned tldr commit, made by
    /// `seed_split.py`; Swift's split agrees with every name on it.
    @Test func committedListMatchesTheSplit() throws {
        let text = try String(contentsOf: Repo.url("tools/tldr/seed-side.txt"), encoding: .utf8)
        #expect(text.contains("# commit " + TldrSeedSplit.commit))
        let names = text.split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        #expect(names.count == 2503)
        #expect(names.allSatisfy(TldrSeedSplit.isSeedSide))
        #expect(names == names.sorted())
        // Names off the list are on the library side, by the same rule.
        for name in ["ls", "cp", "curl", "caffeinate", "tar"] where !names.contains(name) {
            #expect(!TldrSeedSplit.isSeedSide(name))
        }
    }

    @Test func seedSplitScriptChecksAndShards() throws {
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = folder.appendingPathComponent("seed.txt")
        let shards = folder.appendingPathComponent("shards")
        let run = { (arguments: [String]) throws -> Int32 in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: Self.python)
            process.arguments = ["-I", Repo.url("tools/tldr/seed_split.py").path, "--source", Self.fixture.path,
                                 "--commit", Self.commit, "--out", list.path] + arguments
            process.currentDirectoryURL = Repo.root
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        #expect(try run(["--shards", "2", "--shard-dir", shards.path]) == 0)
        let names = try String(contentsOf: list, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }.map(String.init)
        // The real list has no exampled, a made-up page; by the rule it is on the seed side too.
        #expect(names == ["du", "exampled", "fc", "git-commit", "grep", "java", "jps", "open"])
        let sharded = try (1...2).flatMap { index in
            try String(contentsOf: shards.appendingPathComponent("shard-\(index).txt"), encoding: .utf8).split(separator: "\n").map(String.init)
        }
        // Every seed-side page file, osx and common, in exactly one shard, as an absolute path.
        #expect(sharded.count == 9 && Set(sharded).count == 9 && sharded.allSatisfy { $0.hasPrefix("/") })
        #expect(sharded.contains { $0.hasSuffix("osx/du.md") } && sharded.contains { $0.hasSuffix("common/du.md") })
        #expect(try run(["--check"]) == 0)
        try "x\n".write(to: list, atomically: true, encoding: .utf8)
        #expect(try run(["--check"]) != 0)
    }

    @Test func refusesASourceWithoutTheLicenceOrCommit() throws {
        let copy = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: Self.fixture.appendingPathComponent("pages"), to: copy.appendingPathComponent("pages"))
        let noLicence = try Self.convert(source: copy)
        defer { try? FileManager.default.removeItem(at: noLicence.work) }
        #expect(noLicence.status != 0)

        try FileManager.default.copyItem(at: Self.fixture.appendingPathComponent("LICENSE.md"), to: copy.appendingPathComponent("LICENSE.md"))
        let noCommit = try Self.convert(source: copy, commit: nil)
        defer { try? FileManager.default.removeItem(at: noCommit.work) }
        #expect(noCommit.status != 0)
    }

    @Test func readsTheCommitFromGitWithoutRunningGit() throws {
        let copy = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: copy) }
        for name in ["pages", "LICENSE.md"] {
            try FileManager.default.copyItem(at: Self.fixture.appendingPathComponent(name), to: copy.appendingPathComponent(name))
        }
        let refs = copy.appendingPathComponent(".git/refs/heads")
        try FileManager.default.createDirectory(at: refs, withIntermediateDirectories: true)
        try Data("ref: refs/heads/main\n".utf8).write(to: copy.appendingPathComponent(".git/HEAD"))
        try Data("fedcba9876543210fedcba9876543210fedcba98\n".utf8).write(to: refs.appendingPathComponent("main"))
        let (status, work) = try Self.convert(source: copy, commit: nil)
        defer { try? FileManager.default.removeItem(at: work) }
        #expect(status == 0)
        let report = try JSONSerialization.jsonObject(with: Data(contentsOf: work.appendingPathComponent("convert-report.json")))
            as? [String: Any]
        #expect(report?["commit"] as? String == "fedcba9876543210fedcba9876543210fedcba98")
    }
}
