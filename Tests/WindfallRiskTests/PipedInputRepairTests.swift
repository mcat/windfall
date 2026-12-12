import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// Check N4 of Evals/experiments/stdin-mechanism.md for `stdinRepair`: what
/// the repair leaves out of a command that should read piped input, and every
/// form `PipedInputRule` exempts staying as it was. That a repair with a lint
/// error is not used is the agent's part (`AgentPipedInputTests` and
/// `StdinMechanismN1Tests`). The names here are made up for the tests.
@Suite("Piped-input repair")
struct PipedInputRepairTests {
    static func repaired(_ command: String) -> String? {
        PipedInputRepairer().repair(command)?.command
    }

    // MARK: what it leaves out

    @Test(arguments: [
        ("grep -c error entries.log", "grep -c error"),
        ("grep -e error -i entries.log ledger.tsv", "grep -e error -i"),
        ("sort -t , -k 2 ledger.tsv", "sort -t , -k 2"),
        ("sort -g 31 4 17", "sort -g"),                          // operands that are not files
        ("cut -d ' ' -f 3 'my list.txt'", "cut -d ' ' -f 3"),   // a quoted name
        ("awk -F, '{ print $2 }' ledger.tsv", "awk -F, '{ print $2 }'"),
        ("jq -r .id roster.lst", "jq -r .id"),
        ("sed -n 2p inbox.txt", "sed -n 2p"),
        ("head -n 2 *.log", "head -n 2"),                        // a glob
        ("wc -w ./inbox.txt $PWD/ledger.tsv", "wc -w"),
        ("cat inbox.txt | sort | uniq -c", "cat | sort | uniq -c"),
        ("env LC_ALL=C sort inbox.txt", "env LC_ALL=C sort"),
        ("LC_ALL=C sort -u inbox.txt", "LC_ALL=C sort -u"),
        ("if grep -q plums inbox.txt; then echo yes; fi", "if grep -q plums; then echo yes; fi"),
        ("uniq -d inbox.txt && echo done", "uniq -d && echo done"),
    ])
    func leavesOutInputOperands(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    @Test(arguments: [
        ("sort -f < inbox.txt", "sort -f"),
        ("sort -f <inbox.txt | head", "sort -f | head"),
        ("< inbox.txt sort -f", "sort -f"),
        ("sort -f 0< inbox.txt", "sort -f"),
        ("sort -f <> inbox.txt", "sort -f"),
        ("sort -f<inbox.txt", "sort -f"),
        ("tr -d '\\r' < inbox.txt", "tr -d '\\r'"),                // tr always reads standard input
        ("sort -g ledger.tsv < inbox.txt > out.txt", "sort -g > out.txt"),
        ("while read -r line; do echo \"$line\"; done < inbox.txt", "while read -r line; do echo \"$line\"; done"),
    ])
    func leavesOutInputRedirections(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    /// Here-documents and here-strings hold text the command was given, so
    /// they stay, and the command is not repaired (review correction R6).
    @Test func leavesHereDocumentsAndHereStrings() {
        #expect(Self.repaired("sort -g <<END\n31\n4\nEND") == nil)
        #expect(Self.repaired("sort -g <<END | head -n 1\n31\n4\nEND\necho done") == nil)
        #expect(Self.repaired("sort -g <<-'END'\n\t31\n\tEND\n") == nil)
        #expect(Self.repaired("sort -g <<< '31 4 17'") == nil)
    }

    @Test func recordsWhatItLeftOut() throws {
        let repair = try #require(PipedInputRepairer().repair("grep -c error 'my list.txt' entries.log < inbox.txt"))
        #expect(repair.original == "grep -c error 'my list.txt' entries.log < inbox.txt")
        #expect(repair.command == "grep -c error")
        #expect(repair.removed == ["'my list.txt'", "entries.log", "< inbox.txt"])
    }

    // MARK: what it leaves alone

    /// Every form `PipedInputRule` exempts: standard input by name, option
    /// values (`grep -f`, `sort -o`), tee's and patch's operands, output
    /// redirections, an interpreter's script, xargs. None has anything to leave out.
    @Test(arguments: [
        "sort -",
        "cat - inbox.txt",
        "cat inbox.txt /dev/stdin",
        "diff /dev/fd/0 inbox.txt",
        "grep -f wanted.pat",
        "grep -F -f wanted.pat",
        "sort -o out.txt",
        "tee out.txt",
        "tee -a ledger.tsv inbox.txt",
        "sort > out.txt",
        "sort -u >> ledger.tsv 2> errors.txt",
        "patch inbox.txt",
        "patch -p1 inbox.txt",
        "python3 tally.py",
        "sh tally.sh",
        "perl tally.pl",
        "awk -f tally.awk",
        "xargs grep plums",
        "xargs -n 1 wc -w",
        "paste -sd, -",
        "nl -ba",
    ])
    func leavesExemptFormsUnchanged(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    /// With an input file added, only that file goes: the exempt word stays.
    @Test(arguments: [
        ("grep -f wanted.pat inbox.txt", "grep -f wanted.pat"),
        ("sort -o out.txt inbox.txt", "sort -o out.txt"),
        ("sort inbox.txt > out.txt", "sort > out.txt"),
        ("tee out.txt < inbox.txt", "tee out.txt"),
    ])
    func keepsTheExemptWord(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    /// Commands whose operands are not input read in place of standard input,
    /// and the commands after the first, are never changed.
    @Test(arguments: [
        "ls -l inbox.txt",
        "find . -name '*.log'",
        "du -sh inbox.txt | sort -h",
        "echo 31 4 17 | sort -g",
        "printf '%s\\n' plums apricot | sort",
        "cp inbox.txt backup.txt",
        "python3 tally.py ledger.tsv",
        "sort | grep plums inbox.txt",
        "sort; cat inbox.txt",
        "{ cat inbox.txt; cat; }",
        "for f in *.log; do wc -w \"$f\"; done",
    ])
    func leavesOtherCommandsUnchanged(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    /// When the edit cannot be shown to change only those words, the command stays.
    @Test(arguments: [
        "sort 'inbox.txt",                 // unbalanced quote
        "sort $(cat roster.lst)",          // leaving out the word would drop a command substitution
        "sort \"$(ls *.log)\"",
    ])
    func declinesEditsItCannotCheck(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    /// The repaired command parses to the original's commands without those words.
    @Test(arguments: [
        "grep -c error entries.log | sort -f < inbox.txt",
        "sort -g 31 4 17 && echo \"$(date)\"",
        "cat inbox.txt ledger.tsv; echo done > out.txt",
    ])
    func changesNothingElse(_ command: String) throws {
        let repaired = try #require(Self.repaired(command))
        let before = ShellParser.parse(command)
        let after = ShellParser.parse(repaired)
        #expect(after.substitutions == before.substitutions)
        #expect(after.pipelines.count == before.pipelines.count)
        #expect(Array(after.pipelines.dropFirst()) == Array(before.pipelines.dropFirst()))
        #expect(Array(after.pipelines[0].commands.dropFirst()) == Array(before.pipelines[0].commands.dropFirst()))
        let first = try #require(after.pipelines.first?.commands.first)
        #expect(PipedInputRule.readsStandardInput(first))
    }
}
