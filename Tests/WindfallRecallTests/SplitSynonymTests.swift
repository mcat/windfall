import Foundation
import Testing
import WindfallKit
@testable import WindfallRecall

/// Roadmap item 13, first half: the split synonym table.
@Suite struct SplitSynonymTests {
    static func stem(_ word: String) -> String { Stemmer.stem(word) }
    static func related(_ word: String) -> Set<String> {
        Set(Synonyms.related(to: stem(word), splitGroups: true))
    }

    @Test func everyStemExpandsIntoOneGroupAtMost() {
        var groups: [String: Int] = [:]
        for stems in Synonyms.splitGroupStems {
            for s in stems { groups[s, default: 0] += 1 }
        }
        let shared = groups.filter { $0.value > 1 }.keys.sorted()
        #expect(shared.isEmpty, "stems still in more than one group: \(shared)")
    }

    @Test func everyAnchorNamesExactlyOneGroup() {
        let raw = Synonyms.groups.flatMap { $0.first == "kill" ? Synonyms.killGroups : [$0] }
            .map { Set($0.flatMap { Tokenizer.words($0) }.map(Stemmer.stem)) }
        for (word, anchor) in Synonyms.senseStems where !anchor.isEmpty {
            let holders = raw.filter { $0.contains(anchor) }.count
            #expect(holders == 1, "anchor of \(word) is in \(holders) groups")
            #expect(raw.contains { $0.contains(anchor) && $0.contains(word) }, "\(word) is not in its anchor's group")
        }
    }

    /// Word pieces with no anchor ("md" from md5) are listed for another reason and are not checked.
    @Test func everySenseIsAWordInMoreThanOneGroup() {
        let raw = Synonyms.groups.map { Set($0.flatMap { Tokenizer.words($0) }.map(Stemmer.stem)) }
        for (word, anchor) in Synonyms.senseStems where !anchor.isEmpty {
            #expect(raw.filter { $0.contains(word) }.count > 1, "\(word) needs no sense: it is in one group")
        }
    }

    @Test func offIsTheOldTable() {
        for stem in Synonyms.expansions.keys {
            #expect(Synonyms.related(to: stem, splitGroups: false) == Synonyms.related(to: stem))
        }
        #expect(Synonyms.related(to: Self.stem("quit")).contains(Self.stem("kill")))
    }

    @Test func quitIsNoLongerKill() {
        #expect(Self.related("quit") == [Self.stem("close"), Self.stem("exit")])
        #expect(!Self.related("force").contains(Self.stem("quit")))
        #expect(Self.related("force").contains(Self.stem("sigkill")))
        let kill = Self.related("kill")
        for word in ["quit", "force", "end", "close"] { #expect(!kill.contains(Self.stem(word)), "kill reaches \(word)") }
        #expect(kill.contains(Self.stem("terminate")))
    }

    /// Each word the research names keeps one sense.
    @Test(arguments: [
        ("end", "last", "kill"), ("top", "first", "htop"), ("remote", "origin", "ssh"),
        ("update", "upgrade", "edit"), ("update", "upgrade", "pull"), ("image", "picture", "docker"),
        ("volume", "unmount", "audio"), ("trash", "recycle", "rm"), ("log", "syslog", "commits"),
        ("modified", "mtime", "edit"), ("move", "mv", "video"),
    ])
    func ambiguousWordKeepsOneSense(_ word: String, _ kept: String, _ dropped: String) {
        let related = Self.related(word)
        #expect(related.contains(Self.stem(kept)), "\(word) should reach \(kept)")
        #expect(!related.contains(Self.stem(dropped)), "\(word) should not reach \(dropped)")
        #expect(!Self.related(dropped).contains(Self.stem(word)), "\(dropped) should not reach \(word)")
    }

    @Test func numbersAndWordPiecesDoNotExpand() {
        for piece in ["3", "4", "256", "mp", "md"] {
            #expect(Synonyms.related(to: piece, splitGroups: true).isEmpty, "\(piece) expands")
        }
        #expect(!Synonyms.related(to: "3").isEmpty, "the old table did expand 3")
    }

    @Test func untouchedGroupsKeepTheirMembers() {
        #expect(Self.related("ping") == Set(Synonyms.related(to: Self.stem("ping"))))
        #expect(Self.related("rebase") == Set(Synonyms.related(to: Self.stem("rebase"))))
    }
}
