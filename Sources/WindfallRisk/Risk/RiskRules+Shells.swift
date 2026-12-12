import Foundation
import WindfallKit

// Rules for shells, interpreters, eval and source. Inline scripts are
// checked recursively so `sh -c 'rm -rf x'` is as risky as `rm -rf x`.

extension RiskRules {
    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "fish", "csh", "tcsh"]
    static let interpreters: Set<String> = shells.union(["python", "python3", "python2", "perl", "ruby", "node", "php"])

    /// True when an interpreter invoked with `args` reads its program from stdin.
    static func interpreterReadsStdin(name: String, args: [String]) -> Bool {
        if shells.contains(name) {
            let start = firstNonOption(args, from: 0, valueLetters: ["o"])
            let flags = args[..<start].filter { $0.hasPrefix("-") && !$0.hasPrefix("--") }
            if flags.contains(where: { $0.contains("c") }) { return false }
            if flags.contains(where: { $0.contains("s") }) { return true }
            return start >= args.count || args[start] == "-"
        }
        let inlineFlags: Set<String> = ["-c", "-e", "-m", "-E", "-r", "--eval", "-p", "--print"]
        if args.contains(where: inlineFlags.contains) { return false }
        let script = args.first(where: { !$0.hasPrefix("-") })
        return script == nil || script == "-"
    }

    static func evaluateShellRule(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int,
                                  _ stdinScriptHandled: Bool) -> Bool {
        if shells.contains(name) {
            shell(name, args, &ctx, depth, stdinScriptHandled)
            return true
        }
        if interpreters.contains(name) {
            interpreter(name, args, &ctx, depth, stdinScriptHandled)
            return true
        }
        switch name {
        case "eval":
            let text = args.joined(separator: " ")
            flagDownloadedScript(text, runner: "eval", &ctx)
            ctx.classifyScript(text, depth: depth + 1)
        case "source", ".":
            let file = args.first ?? ""
            if file.hasPrefix("<(") {
                flagDownloadedScript(file, runner: name, &ctx)
            }
            ctx.add(.caution, "\(name) runs \(file.isEmpty ? "a script" : file) in the current shell")
        default:
            return false
        }
        return true
    }

    private static func shell(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int,
                              _ stdinScriptHandled: Bool) {
        let start = firstNonOption(args, from: 0, valueLetters: ["o"])
        let flags = args[..<start].filter { $0.hasPrefix("-") && !$0.hasPrefix("--") }
        if flags.contains(where: { $0.contains("c") }) {
            guard start < args.count else {
                ctx.add(.caution, "\(name) -c was given no command")
                return
            }
            let script = args[start]
            flagDownloadedScript(script, runner: "\(name) -c", &ctx)
            ctx.classifyScript(script, depth: depth + 1)
            return
        }
        if stdinScriptHandled { return }
        if flags.contains(where: { $0.contains("n") }) {
            ctx.readOnly("\(name) -n")
        } else if start < args.count, args[start] != "-" {
            let script = args[start]
            if script.hasPrefix("<(") {
                flagDownloadedScript(script, runner: name, &ctx)
            }
            ctx.add(.caution, "\(name) runs \(script), a script windfall can't inspect")
        } else {
            ctx.add(.caution, "\(name) starts a new shell")
        }
    }

    private static func interpreter(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int,
                                    _ stdinScriptHandled: Bool) {
        if args == ["--version"] || args == ["-V"] || args == ["-v"] || args == ["--help"] {
            ctx.readOnly("\(name) --version")
            return
        }
        if stdinScriptHandled { return }
        if let script = args.first(where: { $0.hasPrefix("<(") }) {
            flagDownloadedScript(script, runner: name, &ctx)
        }
        if let index = args.firstIndex(where: { ["-c", "-e", "-E", "--eval"].contains($0) }) {
            ctx.add(.caution, "\(name) runs inline code windfall can't check")
            if index + 1 < args.count { inspectInlineCode(args[index + 1], runner: name, &ctx, depth) }
        } else if args.contains("-m") {
            ctx.add(.caution, "\(name) -m runs a module, which can do anything")
        } else if let script = args.first(where: { !$0.hasPrefix("-") }) {
            ctx.add(.caution, "\(name) runs \(script), a script windfall can't inspect")
        } else {
            ctx.add(.caution, "\(name) starts an interactive interpreter")
        }
    }

    /// Calls in Python, Perl, Ruby and Node code that delete or truncate files.
    static let deletionCalls: [String] = [
        #"shutil\.rmtree"#, #"os\.(remove|unlink|rmdir|removedirs)\b"#, #"\.(unlink|rmdir|truncate)\("#,
        #"\b(unlink|rmtree|remove_tree|rmdir|rm_rf|rmSync|unlinkSync|rmdirSync)\b"#, #"FileUtils\.(rm|remove)"#,
        #"File\.delete"#, #"fs\.(rm|unlink|rmdir)"#,
    ]

    /// Looks inside inline interpreter code: deletions are destructive, and string
    /// literals passed to system calls are checked as shell commands.
    static func inspectInlineCode(_ code: String, runner: String, _ ctx: inout RiskContext, _ depth: Int) {
        if let pattern = deletionCalls.first(where: { code.range(of: $0, options: .regularExpression) != nil }),
           let range = code.range(of: pattern, options: .regularExpression) {
            ctx.add(.destructive, "the \(runner) code deletes or truncates files with \(code[range].trimmingCharacters(in: CharacterSet(charactersIn: ".(")))")
        }
        let literal = #"(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)')"#
        let pattern = #"(?:os\.system|os\.popen|subprocess\.\w+|system|exec|execSync|spawnSync|`)\s*\(?\s*\[?\s*"# + literal
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        for match in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
            for group in 1...2 {
                if let range = Range(match.range(at: group), in: code) {
                    ctx.classifyScript(String(code[range]), depth: depth + 1)
                }
            }
        }
    }

    /// Adds a destructive finding when `text` runs the output of a downloader,
    /// e.g. `sh -c "$(curl -fsSL URL)"` or `bash <(curl URL)`.
    static func flagDownloadedScript(_ text: String, runner: String, _ ctx: inout RiskContext) {
        guard text.contains("$(") || text.contains("`") || text.contains("<(") else { return }
        let scripts = ShellParser.parseDeep(text).dropFirst()
        for script in scripts {
            for pipeline in script.pipelines {
                for command in pipeline.commands {
                    guard let words = CommandWords.effective(command), !words.isEmpty,
                          let name = CommandUnwrapper.unwrap(words).name else { continue }
                    if downloaders.contains(name) {
                        ctx.add(.destructive, "\(runner) runs a script downloaded by \(name), so whatever the server sends will run")
                        return
                    }
                }
            }
        }
    }
}
