import Foundation
import WindfallKit

// Roadmap item 16, switch `flagTable`: an option that the utility's man page
// does not list is a lint error, and its hint names documented options close
// to it. A command gets checked only when a reliable table exists for the
// binary that would run; everything else is left alone.

enum FlagTableRule {
    /// The end of every message this rule writes. The lint suite names the rule by it.
    static let messageSuffix = "according to its man page"

    /// zsh builtins that are not in `CommandResolver.builtins`. A builtin runs
    /// instead of the binary of the same name, so its man page does not apply.
    static let moreBuiltins: Set<String> = [
        "log", "echotc", "echoti", "private", "zformat", "zregexparse", "compadd", "compcall", "compctl",
        "compdescribe", "compfiles", "compgroups", "compquote", "comptags", "comptry", "compvalues", "compset",
        "comparguments", "end", "nocorrect",
    ]

    /// Later words of these git subcommands, after the named operand, belong to another command.
    static let gitHandOff: [String: Set<String>] = ["submodule": ["foreach"], "bisect": ["run"]]

    /// Issues for one command after wrappers such as `sudo` and `xargs` are removed.
    /// - Parameters:
    ///   - argv: the command word and its arguments.
    ///   - searchPath: where the command word is looked up, as the PATH check does.
    ///   - alreadyReported: issues other rules raised on the same command. An
    ///     option one of them names (`du --max-depth`) is not reported twice.
    static func check(_ argv: [String], searchPath: [String], alreadyReported: [ValidationIssue] = [],
                      store: FlagTableStore = .shared) -> [ValidationIssue] {
        guard let word = argv.first, !word.isEmpty else { return [] }
        if !word.contains("/"), CommandResolver.builtins.contains(word) || moreBuiltins.contains(word) { return [] }
        if word.contains(where: { "$`*?[{(=".contains($0) }) { return [] }
        guard let binary = ManPageLocator.binary(for: word, searchPath: searchPath) else { return [] }
        let args = Array(argv.dropFirst())
        var found: [(UnknownFlag, FlagTable)] = []
        if binary == "/usr/bin/git" {
            found = gitUnknowns(args, store: store)
        } else {
            let name = (binary as NSString).lastPathComponent
            guard let page = ManPageLocator.systemPage(for: binary),
                  let table = store.table(page: page, utility: name) else { return [] }
            found = FlagScanner.scan(args, table: table).unknown.map { ($0, table) }
        }
        var seen: Set<String> = []
        var issues: [ValidationIssue] = []
        for (unknown, table) in found where seen.insert(unknown.flag).inserted {
            if alreadyReported.contains(where: { mentions($0, unknown.flag) }) { continue }
            issues.append(issue(unknown, table: table))
        }
        return issues
    }

    /// The error for one unknown option.
    static func issue(_ unknown: UnknownFlag, table: FlagTable) -> ValidationIssue {
        let within = unknown.word == unknown.flag || unknown.word.hasPrefix(unknown.flag + "=") ? "" : " (in \(unknown.word))"
        return ValidationIssue(severity: .error,
                               message: "\(table.utility) has no \(unknown.flag) option\(within), \(messageSuffix)",
                               fixHint: FlagHints.hint(for: unknown, table: table))
    }

    /// Unknown options of git itself (before the subcommand) and of its subcommand.
    static func gitUnknowns(_ args: [String], store: FlagTableStore) -> [(UnknownFlag, FlagTable)] {
        guard let manFolder = ManPageLocator.gitManFolder(),
              var top = store.table(page: manFolder + "/git.1", utility: "git", git: true) else { return [] }
        top.permutes = false
        let global = FlagScanner.scan(args, table: top)
        var found = global.unknown.map { ($0, top) }
        guard let subIndex = global.operandIndices.first else { return found }
        let subcommand = args[subIndex]
        guard subcommand.first?.isLetter == true, subcommand.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }),
              let table = store.gitTable(subcommand: subcommand, manFolder: manFolder) else { return found }
        let handOff = gitHandOff[subcommand] ?? []
        let rest = Array(args[(subIndex + 1)...])
        found += FlagScanner.scan(rest, table: table, stop: { handOff.contains($0) }).unknown.map { ($0, table) }
        return found
    }

    /// True when the issue's text names `flag` as a whole option.
    static func mentions(_ issue: ValidationIssue, _ flag: String) -> Bool {
        let text = issue.message + " " + (issue.fixHint ?? "")
        var start = text.startIndex
        while let range = text.range(of: flag, range: start..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? " " : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? " " : text[range.upperBound]
            if !before.isLetter, before != "-", !after.isLetter, !after.isNumber, after != "-" { return true }
            start = range.upperBound
        }
        return false
    }
}
