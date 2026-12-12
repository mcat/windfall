import Foundation
import WindfallKit

/// Checks a proposed command before it is shown or run.
///
/// It reports zsh syntax errors, commands that are not installed, GNU-only
/// options that fail on macOS, and leftover placeholders such as `<file>`.
/// With `features.flagTable` on (roadmap item 16) it also reports options that
/// the utility's man page does not list (`FlagTableRule`). With
/// `features.stdinLint` on, `validate(_:context:)` also reports a command
/// that reads a file from the listing when the request has piped input
/// (`PipedInputRule`); `validate(_:)` has no context and never does.
/// Problems that make the command fail are errors; placeholders are warnings.
public struct CommandLinter: CommandValidating {
    /// Directories searched when checking that commands exist.
    public var searchPath: [String]
    /// Upper bound for the `zsh -n` syntax check.
    public var syntaxTimeout: Duration
    /// Turn off to skip the `zsh -n` subprocess, e.g. in tests that only need the static rules.
    public var checksSyntax: Bool
    /// Turn off to skip the PATH lookup.
    public var checksExistence: Bool
    /// Harness changes under evaluation that live in the linter (roadmap item 16: `flagTable`; `stdinLint`).
    public var features = HarnessFeatures.baseline

    /// - Parameters:
    ///   - searchPath: directories to search; nil uses `PATH` plus /opt/homebrew/bin and /usr/local/bin.
    ///   - syntaxTimeout: how long to wait for `zsh -n` before giving up on the syntax check.
    public init(searchPath: [String]? = nil, syntaxTimeout: Duration = .seconds(2),
                checksSyntax: Bool = true, checksExistence: Bool = true) {
        self.searchPath = searchPath ?? CommandResolver.fromEnvironment().searchPath
        self.syntaxTimeout = syntaxTimeout
        self.checksSyntax = checksSyntax
        self.checksExistence = checksExistence
    }

    /// Returns every issue found, errors first, without duplicates.
    public func validate(_ command: String) async -> [ValidationIssue] {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return [ValidationIssue(severity: .error, message: "the command is empty", fixHint: "propose a command")]
        }
        var issues: [ValidationIssue] = []
        if checksSyntax, let message = await ZshSyntaxChecker.check(command, timeout: syntaxTimeout) {
            issues.append(ValidationIssue(severity: .error, message: "zsh can't parse this: \(message)",
                                          fixHint: "fix the shell syntax: check quotes, brackets and operators"))
        }
        issues += staticIssues(command)
        var unique: [ValidationIssue] = []
        for issue in issues where !unique.contains(issue) { unique.append(issue) }
        return unique.filter { $0.severity == .error } + unique.filter { $0.severity == .warning }
    }

    /// `validate(_:)`, plus `PipedInputRule` when `features.stdinLint` is on
    /// and the request has piped input. Without both, the result is exactly
    /// `validate(_:)`'s.
    public func validate(_ command: String, context: ShellContext) async -> [ValidationIssue] {
        let issues = await validate(command)
        guard features.stdinLint, context.hasPipedInput else { return issues }
        let extra = PipedInputRule.check(command, listing: context.dirListing, cwd: context.cwd).filter { !issues.contains($0) }
        guard !extra.isEmpty else { return issues }
        let all = issues + extra
        return all.filter { $0.severity == .error } + all.filter { $0.severity == .warning }
    }

    /// The checks that need no subprocess: existence, BSD compatibility, stray
    /// characters and placeholders.
    func staticIssues(_ command: String) -> [ValidationIssue] {
        let resolver = CommandResolver(searchPath: searchPath)
        let scripts = ShellParser.parseDeep(command)
        let functions = scripts.reduce(into: Set<String>()) { $0.formUnion($1.functionNames) }
            .union(Self.autoloadedNames(scripts))
        var issues: [ValidationIssue] = []
        for script in scripts {
            for pipeline in script.pipelines {
                for clash in ReadThenTruncate.find(in: pipeline) {
                    issues.append(ValidationIssue(
                        severity: .error,
                        message: "\(clash.op) \(clash.target) empties \(clash.target) before \(clash.reader) reads it",
                        fixHint: clash.reader == "sed"
                            ? "edit the file in place with sed -i '' instead of redirecting to it"
                            : "write to a temporary file, then mv it over \(clash.target)"))
                }
                for command in pipeline.commands {
                    guard let words = CommandWords.effective(command), !words.isEmpty else { continue }
                    if features.flagTable, CommandUnwrapper.wrapperNames.contains(CommandWords.baseName(words[0])),
                       !functions.contains(words[0]) {
                        // The wrapper's own options, such as xargs -d; the scan stops at the command it runs.
                        issues += FlagTableRule.check(words, searchPath: searchPath)
                    }
                    for check in Self.commandsToCheck(words) {
                        if checksExistence {
                            let lookup = check.viaXcrun ? DeveloperTools.resolver(fallback: resolver) : resolver
                            issues += existenceIssues(check.argv, resolver: lookup, functions: functions)
                        }
                        // With the flag table on, a GNU tool that comes first on PATH
                        // (Homebrew's gnubin) is held to neither the flag table nor the BSD rules.
                        let bsd = features.flagTable && !BSDCompatibilityRules.applies(to: check.argv, searchPath: searchPath)
                            ? [] : BSDCompatibilityRules.check(check.argv)
                        issues += bsd
                        if features.flagTable, !check.viaXcrun, !functions.contains(check.argv.first ?? "") {
                            issues += FlagTableRule.check(check.argv, searchPath: searchPath, alreadyReported: bsd)
                        }
                    }
                }
            }
        }
        issues += CharacterRules.check(command)
        issues += PlaceholderRules.check(command)
        return issues
    }

    /// Function names loaded with `autoload [-Uz] NAME`, such as zmv. They exist only as
    /// shell functions, so the PATH lookup must not flag them.
    static func autoloadedNames(_ scripts: [ParsedScript]) -> Set<String> {
        var names: Set<String> = []
        for script in scripts {
            for pipeline in script.pipelines {
                for command in pipeline.commands {
                    guard let words = CommandWords.effective(command), words.first == "autoload" else { continue }
                    names.formUnion(words.dropFirst().filter { !$0.hasPrefix("-") && !$0.hasPrefix("+") })
                }
            }
        }
        return names
    }

    /// The unwrapped command plus any command that find -exec runs.
    /// `viaXcrun` is true when xcrun runs the command, so it is looked up in
    /// the developer folders rather than on PATH.
    static func commandsToCheck(_ words: [String]) -> [(argv: [String], viaXcrun: Bool)] {
        let invocation = CommandUnwrapper.unwrap(words)
        var out: [(argv: [String], viaXcrun: Bool)] = []
        if !invocation.argv.isEmpty { out.append((invocation.argv, invocation.wrappers.contains("xcrun"))) }
        if invocation.name == "find" {
            var index = 0
            let args = invocation.argv
            while index < args.count {
                let word = args[index]
                index += 1
                guard ["-exec", "-execdir", "-ok", "-okdir"].contains(word) else { continue }
                var inner: [String] = []
                while index < args.count, args[index] != ";", args[index] != "+" {
                    inner.append(args[index])
                    index += 1
                }
                if !inner.isEmpty { out += commandsToCheck(inner) }
            }
        }
        return out
    }

    private func existenceIssues(_ argv: [String], resolver: CommandResolver, functions: Set<String>) -> [ValidationIssue] {
        guard let word = argv.first else { return [] }
        if word.contains("$") || word.contains("`") || word.hasPrefix("((") || word.hasPrefix("<(")
            || word.contains("*") || word.hasPrefix("~") || functions.contains(word) {
            return []
        }
        if resolver.resolves(word) { return [] }
        if word.contains("/") {
            return [ValidationIssue(severity: .warning, message: "\(word) does not exist or is not executable",
                                    fixHint: "check the path, or run it with sh \(word)")]
        }
        return [ValidationIssue(severity: .error, message: "\(word) is not installed",
                                fixHint: InstallHints.hint(for: word))]
    }
}
