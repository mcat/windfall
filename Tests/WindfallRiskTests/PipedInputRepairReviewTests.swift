import Foundation
import Testing
import WindfallKit
@testable import WindfallRisk

/// Regression tests for the review of `stdinRepair` (Evals/experiments/stdin-mechanism.md,
/// "Corrections after review" in stdin-mechanism-results.md). Each group is one
/// finding: before the correction the repair gave a command that lints clean but
/// fails, does something else, or lets the piped input reach code. The names
/// here are made up for the tests.
@Suite("Piped-input repair, review corrections")
struct PipedInputRepairReviewTests {
    static func repaired(_ command: String) -> String? {
        PipedInputRepairer().repair(command)?.command
    }

    // MARK: R1. option values are not operands

    /// Only the file goes; the value of an option that takes one stays.
    @Test(arguments: [
        ("shasum -a 256 ledger.tsv", "shasum -a 256"),
        ("fold -w 40 inbox.txt", "fold -w 40"),
        ("fold -s -w 72 inbox.txt", "fold -s -w 72"),
        ("fmt -w 60 inbox.txt", "fmt -w 60"),
        ("nl -b a inbox.txt", "nl -b a"),
        ("nl -ba -w 3 inbox.txt", "nl -ba -w 3"),
        ("nl -w 3 -s ': ' inbox.txt", "nl -w 3 -s ': '"),
        ("nl -v 0 inbox.txt", "nl -v 0"),
        ("iconv -f ISO-8859-1 -t UTF-8 inbox.txt", "iconv -f ISO-8859-1 -t UTF-8"),
        ("strings -n 8 app.bin", "strings -n 8"),
        ("xxd -l 64 app.bin", "xxd -l 64"),
        ("xxd -c 16 app.bin", "xxd -c 16"),
        ("od -t x1 app.bin", "od -t x1"),
        ("od -N 16 -c app.bin", "od -N 16 -c"),
        ("od -A x -t x1 app.bin", "od -A x -t x1"),
        ("less -p ERROR entries.log", "less -p ERROR"),
        ("sort --parallel 4 inbox.txt", "sort --parallel 4"),
        ("column -s , -t ledger.tsv", "column -s , -t"),
        ("base64 -b 76 app.bin", "base64 -b 76"),
    ])
    func keepsOptionValues(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    /// Words that are options, not files, though they do not start with a dash.
    @Test(arguments: [
        ("tail +2 ledger.tsv", "tail +2"),
        ("fmt 72 inbox.txt", "fmt 72"),
        ("less +G entries.log", "less +G"),
    ])
    func keepsWordsThatAreOptions(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    /// A command that reads its input from an option value, or reads none.
    @Test(arguments: [
        "base64 -i app.bin",
        "base64 -D -i encoded.txt -o decoded.bin",
        "md5 -s hello",
    ])
    func leavesCommandsThatReadAnOptionValue(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    /// An option the repair's table does not list may take a value, so the
    /// command is left alone; so is a utility without a table.
    @Test(arguments: [
        "sort --frobnicate 4 inbox.txt",
        "cat -Z inbox.txt",
        "xxd -cols 8 app.bin",
        "strings -arch arm64 app.bin",
        "zcat2 inbox.gz",
    ])
    func leavesUnknownOptionsAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R2. a second operand is an output file

    @Test(arguments: [
        "uniq -c inbox.txt counts.txt",
        "uniq inbox.txt unique.txt",
        "xxd app.bin dump.hex",
        "xxd -r dump.hex out.bin",
        "python3 -m json.tool roster.json pretty.json",
    ])
    func leavesAnOutputOperandAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    @Test(arguments: [
        ("uniq -c inbox.txt", "uniq -c"),
        ("xxd -r dump.hex", "xxd -r"),
    ])
    func stillRepairsOneOperand(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    /// A file the command also writes, through an option, a redirection or tee.
    @Test(arguments: [
        "sort -o roster.lst roster.lst",
        "sort -u roster.lst -o roster.lst",
        "sort roster.lst > roster.lst",
        "sort -u < roster.lst > roster.lst",
        "cat roster.lst | tee roster.lst",
    ])
    func leavesAFileItAlsoWritesAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R3. paste needs a file operand on macOS

    @Test(arguments: [
        "paste -sd, roster.lst",
        "paste -s -d '+' roster.lst | bc",
        "paste -d, inbox.txt ledger.tsv",
        "paste -sd, < roster.lst",
    ])
    func leavesPasteAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R4. another command of the line reads the piped input

    @Test(arguments: [
        "{ cat < header.txt; cat; }",
        "cat < header.txt; cat",
        "head -n 1 < template.csv && cat",
        "cat header.txt; perl -pe 's/a/b/'",
        "cat header.txt; python3 -c 'import sys; print(sys.stdin.read())'",
        "sort roster.lst | comm -12 - <(sort)",
        "cat header.txt; awk '{ print }'",
        "cat header.txt; shasum -a 256",
        "cat header.txt && grep -c x",
        "cat header.txt; read -r first",
        "sort roster.lst | diff - $(head -n 1)",
    ])
    func leavesAnotherReaderAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    /// A later command that does not read standard input does not stop the repair.
    @Test(arguments: [
        ("cat inbox.txt; echo done", "cat; echo done"),
        ("wc -w inbox.txt && date", "wc -w && date"),
        ("cat inbox.txt; grep -c x ledger.tsv", "cat; grep -c x ledger.tsv"),
        ("cat inbox.txt; sort < ledger.tsv", "cat; sort < ledger.tsv"),
        ("while read -r line; do echo \"$line\"; done < inbox.txt", "while read -r line; do echo \"$line\"; done"),
    ])
    func repairsWithLaterCommandsThatDoNotRead(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: R5. standard input named as the program or pattern file

    @Test(arguments: [
        "awk -f - <<'EOF'\n{ print $1 }\nEOF",
        "sed -f - <<'EOF'\ns/a/b/\nEOF",
        "jq -f /dev/stdin <<< '.name'",
        "grep -f - <<< 'error'",
        "awk -f - < tally.awk",
        "grep -f - < wanted.pat",
        "jq --from-file /dev/stdin < prog.jq",
        "jq --slurpfile seen /dev/stdin roster.json",
    ])
    func leavesAProgramReadFromStandardInputAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R6. here-documents and here-strings stay

    @Test(arguments: [
        "cat <<'EOF' > config.txt\nkey=value\nEOF",
        "sort -u <<'EOF' > words.txt\npear\napple\nEOF",
        "cat - <<< 'header'",
        "sort -g <<< '31 4 17'",
        "sort -g <<END\n31\n4\nEND",
        "while read -r line; do echo \"$line\"; done <<< \"$list\"",
        "sort -f <&3",
    ])
    func leavesHereInputAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R7. sed edits in place

    @Test(arguments: [
        "sed -i '' 's/foo/bar/g' inbox.txt",
        "sed -i.bak 's/foo/bar/' inbox.txt",
        "sed -I '' -e 's/a/b/' inbox.txt",
        "sed -ni 's/a/b/p' inbox.txt",
    ])
    func leavesInPlaceEditsAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R8. awk assignments are not files

    @Test(arguments: [
        ("awk '{print $1, $3}' OFS=, ledger.tsv", "awk '{print $1, $3}' OFS=,"),
        ("awk -F, '$2 > n' n=10 ledger.tsv", "awk -F, '$2 > n' n=10"),
    ])
    func keepsAwkAssignments(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: R9. grep that walks folders

    @Test(arguments: [
        "grep -rn TODO .",
        "grep -r --include='*.swift' TODO Sources",
        "grep -R plums .",
        "grep --recursive plums Sources",
        "grep -d recurse plums .",
        "grep --directories=recurse plums .",
    ])
    func leavesRecursiveGrepAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R10. the piped input would run as code or become arguments

    @Test(arguments: [
        "cat inbox.txt | sh",
        "cat tally.sh | bash",
        "grep -v '^#' inbox.txt | sh",
        "cat inbox.txt | zsh -s",
        "cat inbox.txt | python3",
        "cat inbox.txt | osascript",
        "awk '{print \"rm \" $1}' roster.lst | sh",
        "sort roster.lst | xargs rm",
        "{ cat inbox.txt; } | sh",
        "cat inbox.txt | sudo tee /etc/hosts",
        "cat inbox.txt | env bash",
        "cat inbox.txt | eval \"$(cat)\"",
    ])
    func leavesCodeRunnersAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R11. devices and paths outside the folder

    @Test(arguments: [
        "head -c 16 /dev/urandom | base64",
        "cut -d: -f1 /etc/passwd",
        "cat /dev/null > out.txt",
        "cat ~/inbox.txt",
        "cat ../inbox.txt",
        "cat \"$HOME/inbox.txt\"",
        "sort < /etc/hosts",
    ])
    func leavesPathsOutsideTheFolderAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: R12. more filters that read standard input

    @Test(arguments: [
        ("cksum inbox.txt", "cksum"),
        ("sha256sum inbox.txt", "sha256sum"),
        ("md5sum --tag inbox.txt", "md5sum --tag"),
        ("expand -t 4 inbox.txt", "expand -t 4"),
        ("unexpand -a inbox.txt", "unexpand -a"),
        ("pr -2 inbox.txt", "pr -2"),
        ("pr -h Title -l 20 inbox.txt", "pr -h Title -l 20"),
        ("python3 -m json.tool roster.json", "python3 -m json.tool"),
        ("python3 -m json.tool --indent 2 roster.json", "python3 -m json.tool --indent 2"),
    ])
    func repairsMoreFilters(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    /// Still out of reach: interpreters with code options, a tool not part of
    /// macOS, an option value to replace, and a command after the first.
    @Test(arguments: [
        "perl -ne 'print if /error/' entries.log",
        "rg error entries.log",
        "tar -xzf bundle.tgz",
        "cd logs && grep error entries.log",
        "python3 -m http.server 8000",
        "gzip inbox.txt",
        "gunzip bundle.gz",
    ])
    func stillLeavesTheseAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    @Test(arguments: [
        ("gzip -c inbox.txt", "gzip -c"),
        ("gunzip -c bundle.gz", "gunzip -c"),
        ("zcat bundle.gz", "zcat"),
    ])
    func repairsGzipToStandardOutput(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: second review, S1. long options that take a value

    /// macOS grep's `--binary-files` and `--label`, and wc's `--libxo`, take
    /// the next word as their value, so it is neither the pattern nor a file.
    @Test(arguments: [
        ("grep --binary-files text error entries.log", "grep --binary-files text error"),
        ("grep --label piped -H error entries.log", "grep --label piped -H error"),
        ("wc --libxo json -l inbox.txt", "wc --libxo json -l"),
        ("grep --binary-files=text error entries.log", "grep --binary-files=text error"),
    ])
    func keepsLongOptionValues(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: S2. jq -f is a flag

    /// In jq 1.7, `-f` and `--from-file` take no value: the first operand is
    /// the program file, and it stays wherever the flag is.
    @Test(arguments: [
        ("jq -fr prog.jq roster.json", "jq -fr prog.jq"),
        ("jq -f -c prog.jq roster.json", "jq -f -c prog.jq"),
        ("jq -rf prog.jq roster.json", "jq -rf prog.jq"),
        ("jq --from-file prog.jq -c roster.json", "jq --from-file prog.jq -c"),
    ])
    func keepsJqProgramFile(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    /// The program file is standard input: no repair (R5).
    @Test(arguments: [
        "jq -f - roster.json",
        "jq -rf /dev/stdin roster.json",
        "jq -cf /dev/fd/0 roster.json",
    ])
    func leavesAJqProgramOnStandardInputAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    // MARK: S3. options after an operand

    /// These utilities stop reading options at the first operand, so a later
    /// word that starts with `-` or `+` is an operand, not an option. The
    /// repair leaves such a command alone.
    @Test(arguments: [
        "sed 's/plums/X/' inbox.txt -e 'w out.txt'",
        "awk '{print $1}' inbox.txt -f tally.awk",
        "awk '{print}' inbox.txt -F,",
        "uniq inbox.txt -c",
        "cat inbox.txt -n",
        "head inbox.txt -n 2",
        "tail inbox.txt -n 1",
        "nl inbox.txt -ba",
        "xxd app.bin -l 8",
        "cut inbox.txt -c1-3",
        "fold inbox.txt -w 3",
        "expand inbox.txt -t 2",
        "column inbox.txt -t",
        "od app.bin -c",
        "less entries.log -N",
        "iconv inbox.txt -t ASCII",
        "tail inbox.txt +2",
        "cat inbox.txt --",
    ])
    func leavesOptionsAfterAnOperandAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    /// These read options after operands too, so the repair still applies.
    @Test(arguments: [
        ("sort inbox.txt -r", "sort -r"),
        ("grep error entries.log -c", "grep error -c"),
        ("jq . roster.json -c", "jq . -c"),
        ("gzip inbox.txt -c", "gzip -c"),
        ("strings app.bin -n 8", "strings -n 8"),
    ])
    func repairsUtilitiesThatReadOptionsAnywhere(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: S4. a file the line also writes, under another spelling

    /// The line names the file again in another letter case, through `$PWD/`,
    /// another folder or a glob, or writes it with a later command. A name or
    /// an output that holds an expansion may be any file.
    @Test(arguments: [
        "sort -o inbox.txt $PWD/inbox.txt",
        "sort -o inbox.txt ${PWD}/inbox.txt",
        "sort -u -o INBOX.txt inbox.txt",
        "sort inbox.txt > Inbox.txt",
        "sort ROSTER.lst > roster.lst",
        "sort rost*.lst > roster.lst",
        "sort roster.lst | tee -a ROSTER.lst",
        "cat roster.lst | sort -o roster.lst",
        "cat inbox.txt | sort -o in*.txt",
        "grep -v '^$' inbox.txt > tmp.txt && mv tmp.txt inbox.txt",
        "awk '!seen[$0]++' inbox.txt > tmp.txt && mv tmp.txt inbox.txt",
        "sort -u inbox.txt > tmp.txt; cp tmp.txt inbox.txt",
        "cat roster.lst | dd of=roster.lst",
        "sort -oinbox.txt inbox.txt",
        "sort inbox.txt > ../here/inbox.txt",
        "sort inbox.txt > \"$out\"",
        "sort \"inbox$n.txt\"",
    ])
    func leavesAFileItAlsoWritesUnderAnotherNameAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    /// Outputs with other names do not stop the repair.
    @Test(arguments: [
        ("sort inbox.txt > sorted.txt", "sort > sorted.txt"),
        ("cat *.log > all.txt", "cat > all.txt"),
        ("grep -c error entries.log > count.txt", "grep -c error > count.txt"),
        ("sort -u inbox.txt > t.txt && mv t.txt sorted.txt", "sort -u > t.txt && mv t.txt sorted.txt"),
    ])
    func repairsWithOtherOutputs(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: S5. more commands that run their input

    /// Later commands that run standard input as code, and awk programs or
    /// sed scripts that run commands, write files, or are in a file windfall
    /// cannot read, in the first command or later.
    @Test(arguments: [
        "cat cmds.txt | m4",
        "cat cmds.txt | ed -s",
        "cat cmds.txt | sqlite3",
        "cat cmds.txt | at now",
        "cat cmds.txt | batch",
        "cat cmds.txt | crontab -",
        "cat cmds.txt | vim -",
        "cat cmds.txt | lldb",
        "awk '{system($0)}' cmds.txt",
        "awk '{ print | \"sh\" }' cmds.txt",
        "grep -v '^#' cmds.txt | awk '{system($0)}'",
        "awk -f tally.awk ledger.tsv",
        "sed -f edits.sed inbox.txt",
        "sed 's/a/b/w out.txt' inbox.txt",
        "awk '{print > $1}' inbox.txt",
        "awk '{print $1 > \"out.txt\"}' inbox.txt",
        "awk '{system ($0)}' cmds.txt",
        "awk '{system\t($0)}' cmds.txt",
        "gawk '{\"date\" |& getline d}' cmds.txt",
        "gawk '{f = \"system\"; @f($0)}' cmds.txt",
        "grep -v '^#' cmds.txt | awk '{system ($0)}'",
        "grep -v '^#' cmds.txt | gawk -e '{print}' -e '{system($0)}'",
        "grep -v '^#' cmds.txt | gawk --source='{system($0)}'",
        "grep -v '^#' cmds.txt | awk \"$p\"",
        "grep -v '^#' cmds.txt | sed \"$s\"",
        "grep -v '^#' cmds.txt | sed --fi=edits.sed",
        "grep -v '^#' cmds.txt | sed *",
    ])
    func leavesMoreCodeRunnersAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    /// awk programs and sed scripts that only read and print are still repaired.
    @Test(arguments: [
        ("awk '$2 > 10' ledger.tsv", "awk '$2 > 10'"),
        ("sed -n '/x/p' inbox.txt", "sed -n '/x/p'"),
    ])
    func repairsProgramsThatOnlyPrint(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: S6. later commands that read an answer

    /// rm, cp, mv and ln with `-i` (rm with `-I`) read their answer on
    /// standard input, and `md5 -p` reads it whatever its operands are.
    @Test(arguments: [
        "head -n 1 inbox.txt; rm -i keep.txt",
        "sort -u inbox.txt > t.txt && mv -i t.txt sorted.txt",
        "grep -c error entries.log; md5 -p sums.txt",
        "cat inbox.txt; cp -i a.txt b.txt",
        "cat inbox.txt; ln -si a b",
        "cat inbox.txt; rm -I one two three four",
        "md5 -p inbox.txt",
    ])
    func leavesCommandsThatPromptAlone(_ command: String) {
        #expect(Self.repaired(command) == nil)
    }

    @Test(arguments: [
        ("cat inbox.txt; rm keep.txt", "cat; rm keep.txt"),
        ("md5 -q inbox.txt", "md5 -q"),
    ])
    func repairsWithCommandsThatDoNotPrompt(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: S8. a word that ends in an escaped blank

    /// A cut's blanks never reach into the word before it, so an escaped
    /// blank at the end of that word stays with it, and nothing crashes.
    @Test(arguments: [
        ("cat a\\  inbox.txt", "cat"),
        ("cat \\\t inbox.txt", "cat"),
        ("cat a\\  < inbox.txt", "cat"),
        ("cat a\\\t\tinbox.txt", "cat"),
        ("grep x a\\  inbox.txt", "grep x"),
        ("head -n 3 a\\  inbox.txt", "head -n 3"),
        ("wc -l a\\  b\\  inbox.txt", "wc -l"),
        ("cat \\  inbox.txt", "cat"),
        ("cat a\\  inbox.txt | sort", "cat | sort"),
        ("grep -e a\\  inbox.txt", "grep -e a\\ "),
        ("cat a\\  inbox.txt\n", "cat\n"),
        ("cat a\\ b inbox.txt", "cat"),
    ])
    func keepsEscapedBlanksWithTheirWord(_ command: String, _ expected: String) {
        #expect(Self.repaired(command) == expected)
    }

    // MARK: every repaired command reads standard input

    /// The repaired command, read with the repair's own table, has no file
    /// operand and nothing else on its standard input.
    @Test(arguments: [
        "shasum -a 256 ledger.tsv",
        "nl -w 3 -s ': ' inbox.txt",
        "awk -F, '$2 > n' n=10 ledger.tsv",
        "sort -t , -k 2 ledger.tsv < inbox.txt",
    ])
    func theRepairedCommandReadsStandardInput(_ command: String) throws {
        let repaired = try #require(Self.repaired(command))
        let first = try #require(ShellParser.parse(repaired).pipelines.first?.commands.first)
        let reader = try #require(PipedInputRepairer.Reader(first))
        #expect(reader.files.isEmpty)
        #expect(!first.redirections.contains(where: PipedInputRule.replacesStandardInput))
    }
}
