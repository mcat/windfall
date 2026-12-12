import Foundation
import WindfallKit

// Walks a parsed command line and dispatches each command to the rules.

extension RiskContext {
    static let ignoredRedirectTargets: Set<String> = ["/dev/null", "/dev/stdout", "/dev/stderr", "/dev/tty"]

    mutating func classifyScript(_ text: String, depth: Int) {
        guard depth <= Self.maxDepth else {
            add(.caution, "the command nests too deeply for windfall to check every part")
            return
        }
        let parsed = ShellParser.parse(text)
        classifyParsed(parsed, depth: depth)
        // Interactive zsh has INTERACTIVE_COMMENTS off by default, so in widget and prompt
        // modes a `#` word does not hide a `; rm ...` or `$(...)` after it on the same line.
        if depth == 0, text.contains("#") {
            let interactive = ShellParser.parse(text, comments: false)
            if interactive.pipelines != parsed.pipelines || interactive.substitutions != parsed.substitutions
                || interactive.isBalanced != parsed.isBalanced || interactive.evaluatesText != parsed.evaluatesText {
                classifyParsed(interactive, depth: depth)
            }
        }
    }

    private mutating func classifyParsed(_ parsed: ParsedScript, depth: Int) {
        if !parsed.isBalanced {
            add(.caution, "quotes or brackets are not closed, so windfall could not fully parse it")
        }
        if parsed.evaluatesText {
            add(.caution, "the (e) expansion flag runs text as shell code, so windfall can't tell what runs")
        }
        for pipeline in parsed.pipelines {
            classifyPipeline(pipeline, depth: depth)
        }
        for body in parsed.substitutions {
            classifyScript(body, depth: depth + 1)
        }
    }

    private mutating func classifyPipeline(_ pipeline: Pipeline, depth: Int) {
        var previous: [Invocation] = []
        let emptiedBeforeRead = classifyReadThenTruncate(pipeline)
        for (position, command) in pipeline.commands.enumerated() {
            let outerExpandedWords = expandedWords
            let outerDownloader = pipedFromDownloader
            expandedWords = Set(command.words.lazy.filter { $0.hasExpansion || $0.hasGlob }.map(\.text))
            pipedFromDownloader = previous.compactMap(\.name).first(where: RiskRules.downloaders.contains)
            defer {
                expandedWords = outerExpandedWords
                pipedFromDownloader = outerDownloader
            }
            classifyRedirections(command, skipping: emptiedBeforeRead)
            guard let words = CommandWords.effective(command), !words.isEmpty else {
                if let words = CommandWords.effective(command), words.isEmpty, command.words.isEmpty,
                   command.redirections.isEmpty, !command.assignments.isEmpty {
                    let level = measure { context in
                        RiskRules.classifyAssignments(command.assignments, &context, depth, persistent: true)
                    }
                    if level == nil { readOnly("variable assignment") }
                }
                continue
            }
            RiskRules.classifyAssignments(command.assignments, &self, depth, persistent: false)
            let invocation = CommandUnwrapper.unwrap(words)
            RiskRules.classifyAssignments(invocation.assignments, &self, depth, persistent: false)
            for reason in invocation.wrapperCautions { add(.caution, reason) }
            let piped = position > 0
            var handledAsStdinScript = piped && classifyStdinInterpreter(invocation, after: previous, depth: depth)
            if !handledAsStdinScript {
                handledAsStdinScript = classifyHereInput(invocation, command: command, depth: depth)
            }
            classifyInvocation(invocation, depth: depth, stdinScriptHandled: handledAsStdinScript)
            previous.append(invocation)
        }
    }

    /// `sh <<< 'cmd'` and `bash <<EOF ... EOF`: the here-document is the script.
    private mutating func classifyHereInput(_ invocation: Invocation, command: SimpleCommand, depth: Int) -> Bool {
        guard let name = invocation.name, RiskRules.interpreters.contains(name),
              RiskRules.interpreterReadsStdin(name: name, args: Array(invocation.argv.dropFirst())),
              let body = command.redirections.last(where: \.isHereInput)?.body else { return false }
        add(.caution, "\(name) runs the here-document as a script")
        if RiskRules.shells.contains(name) {
            classifyScript(body, depth: depth + 1)
        } else {
            RiskRules.inspectInlineCode(body, runner: name, &self, depth)
        }
        return true
    }

    /// Commands that print nothing, so `> file` after them only empties the file.
    private static func printsNothing(_ words: [String]) -> Bool {
        words == ["cat", "/dev/null"] || words == ["echo", "-n"] || words == ["printf", ""] || words == ["print", "-n"]
            || words == ["true"] || words == [":"]
    }

    /// `sed 's/a/b/' f > f` and `sort f > f`: the shell empties f before the command reads it.
    /// Returns the targets it reported, so the generic overwrite reason is not added too.
    private mutating func classifyReadThenTruncate(_ pipeline: Pipeline) -> Set<String> {
        var reported: Set<String> = []
        for clash in ReadThenTruncate.find(in: pipeline) {
            add(.destructive, "\(clash.op) \(clash.target) empties \(clash.target) before \(clash.reader) reads it, so its contents are lost")
            reported.insert(clash.target)
        }
        return reported
    }

    private mutating func classifyRedirections(_ command: SimpleCommand, skipping reported: Set<String> = []) {
        let words = CommandWords.effective(command) ?? []
        let bareOrColon = command.words.isEmpty || Self.printsNothing(words)
        for redirection in command.redirections {
            let target = redirection.target
            if target.isEmpty {
                add(.caution, "the \(redirection.op) redirection has no target, so zsh will reject the command")
                continue
            }
            if Self.ignoredRedirectTargets.contains(target) || target.hasPrefix("/dev/fd/") { continue }
            if (redirection.truncates || redirection.appends),
               target.range(of: #"^/dev/r?disk[0-9]+(s[0-9]+)*$"#, options: .regularExpression) != nil {
                add(.destructive, "the redirection writes straight to the disk device \(target)")
            } else if redirection.truncates {
                if bareOrColon && !CommandWords.startsWithKeyword(command) {
                    add(.destructive, "\(redirection.op) \(target) with no input empties \(target)")
                } else if reported.contains(target.hasPrefix("./") ? String(target.dropFirst(2)) : target) {
                    continue
                } else {
                    add(.caution, "\(redirection.op) \(target) overwrites \(target) if it exists; windfall can't tell whether it holds anything important")
                }
            } else if redirection.appends {
                add(.caution, ">> \(target) appends to \(target)")
            } else if redirection.op.hasSuffix("<>") {
                add(.caution, "<> opens \(target) for writing")
            }
        }
    }

    mutating func classifyInvocation(_ invocation: Invocation, depth: Int, stdinScriptHandled: Bool = false) {
        if invocation.privileged {
            let wrapper = invocation.wrappers.first(where: { $0 == "sudo" || $0 == "doas" }) ?? "sudo"
            if invocation.argv.isEmpty {
                add(.destructive, "\(wrapper) with no command opens or manages a root session")
            } else {
                add(.destructive, "\(wrapper) runs \(invocation.name ?? "it") with root privileges")
            }
        }
        guard let first = invocation.argv.first else { return }
        let args = Array(invocation.argv.dropFirst())
        let name = CommandWords.baseName(first)
        let outer = (appendsWords, placeholders)
        appendsWords = invocation.takesArgumentsFromStdin && invocation.placeholders.isEmpty
        placeholders.formUnion(invocation.placeholders)
        defer { (appendsWords, placeholders) = outer }

        if first.contains("$") || first.contains("`") || first.hasPrefix("<(") {
            add(.caution, "the command name is built at run time, so windfall can't tell what runs")
            // `${RM:-rm} -rf x` most likely runs the default.
            if let range = first.range(of: #"^\$\{[A-Za-z_][A-Za-z0-9_]*:?[-=]([^${}`]+)\}$"#, options: .regularExpression) {
                let inner = first[range].dropFirst(2).dropLast()
                if let op = inner.firstIndex(where: { $0 == "-" || $0 == "=" }) {
                    let fallback = String(inner[inner.index(after: op)...])
                    var guess = invocation
                    guess.argv[0] = fallback
                    classifyInvocation(guess, depth: depth + 1, stdinScriptHandled: stdinScriptHandled)
                }
            }
            return
        }
        if first.hasPrefix("((") {
            readOnly("arithmetic")
            return
        }
        if first.contains("/"), !RiskRules.knows(name) {
            add(.caution, "\(first) runs a local script or program windfall can't inspect")
            return
        }
        let level = measure { context in
            RiskRules.evaluate(name: name, args: args, context: &context, depth: depth,
                               stdinScriptHandled: stdinScriptHandled)
        }
        if invocation.takesArgumentsFromStdin, let level, level > .safe {
            add(level, "xargs runs \(name) on every line of its input")
        }
    }

    /// Handles `... | sh` and friends. Returns true when the interpreter reads its script from the pipe.
    private mutating func classifyStdinInterpreter(_ invocation: Invocation, after previous: [Invocation],
                                                  depth: Int) -> Bool {
        guard let name = invocation.name, RiskRules.interpreters.contains(name),
              RiskRules.interpreterReadsStdin(name: name, args: Array(invocation.argv.dropFirst())) else {
            return false
        }
        if let downloader = previous.compactMap(\.name).first(where: RiskRules.downloaders.contains) {
            add(.destructive, "\(downloader) output is piped into \(name), which runs whatever the server sends")
            return true
        }
        if let producer = previous.last, let producerName = producer.name,
           producerName == "echo" || producerName == "printf", RiskRules.shells.contains(name) {
            add(.caution, "\(name) runs the text piped into it as a script")
            classifyScript(producer.argv.dropFirst().joined(separator: " "), depth: depth + 1)
            return true
        }
        add(.caution, "\(name) runs whatever text is piped into it as a script")
        return true
    }
}
