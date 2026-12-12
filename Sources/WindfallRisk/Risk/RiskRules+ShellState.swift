import WindfallKit

// Rules for builtins that change the user's shell for later commands: aliases,
// variables, options, traps and key bindings. In widget mode the command runs
// in the user's interactive shell, so these changes persist after it returns.

extension RiskRules {
    static let shellStateNames: Set<String> = [
        "alias", "unalias", "export", "unset", "unfunction", "local", "typeset", "declare", "readonly", "integer",
        "float", "setopt", "unsetopt", "set", "bindkey", "trap", "emulate", "watch",
    ]

    /// Variables that decide which program a later command runs.
    static func variableRunsPrograms(_ name: String) -> Bool {
        let exact: Set<String> = [
            "PATH", "path", "PAGER", "MANPAGER", "GIT_PAGER", "GIT_EXTERNAL_DIFF", "GIT_SSH", "GIT_SSH_COMMAND",
            "GIT_EDITOR", "GIT_SEQUENCE_EDITOR", "GIT_ASKPASS", "SSH_ASKPASS", "EDITOR", "VISUAL", "LESSOPEN",
            "LESSCLOSE", "BROWSER", "BASH_ENV", "ENV", "ZDOTDIR", "LD_PRELOAD", "GIT_EXEC_PATH", "BAT_PAGER",
            "PERL5OPT", "NODE_OPTIONS", "RUBYOPT", "IFS", "FPATH", "fpath", "PROMPT_COMMAND", "precmd_functions",
            "preexec_functions", "HISTFILE", "SUDO_ASKPASS",
        ]
        return exact.contains(name) || name.hasPrefix("DYLD_") || name.hasPrefix("GIT_CONFIG")
    }

    /// Variables whose value is itself a command line.
    static func variableHoldsCommand(_ name: String) -> Bool {
        ["PAGER", "MANPAGER", "GIT_PAGER", "GIT_EXTERNAL_DIFF", "GIT_SSH_COMMAND", "GIT_EDITOR", "GIT_SEQUENCE_EDITOR",
         "EDITOR", "VISUAL", "LESSOPEN", "LESSCLOSE", "BAT_PAGER", "PROMPT_COMMAND"].contains(name)
    }

    /// Checks `NAME=value` words, whether they prefix a command, stand alone or follow export.
    static func classifyAssignments(_ assignments: [String], _ ctx: inout RiskContext, _ depth: Int, persistent: Bool) {
        for assignment in assignments {
            guard let eq = assignment.firstIndex(of: "=") else { continue }
            var name = String(assignment[..<eq])
            if name.hasSuffix("+") { name.removeLast() }
            let value = String(assignment[assignment.index(after: eq)...])
            guard variableRunsPrograms(name) else { continue }
            if persistent {
                ctx.add(.caution, "setting \(name) changes which programs later commands run")
            } else {
                ctx.add(.caution, "\(name)=... changes which program the command runs")
            }
            if variableHoldsCommand(name), !value.isEmpty {
                ctx.classifyScript(value, depth: depth + 1)
            }
        }
    }

    static func evaluateShellStateRule(_ name: String, _ args: [String], _ ctx: inout RiskContext, _ depth: Int) -> Bool {
        guard shellStateNames.contains(name) else { return false }
        let operands = args.filter { !$0.hasPrefix("-") && !$0.hasPrefix("+") }
        switch name {
        case "alias":
            let definitions = operands.filter { $0.contains("=") }
            if definitions.isEmpty {
                ctx.readOnly("alias")
                return true
            }
            for definition in definitions {
                let eq = definition.firstIndex(of: "=")!
                let alias = definition[..<eq]
                let value = String(definition[definition.index(after: eq)...])
                let global = args.contains(where: { $0.hasPrefix("-") && $0.contains("g") })
                ctx.add(.caution, global
                    ? "alias -g \(alias) replaces \(alias) anywhere in later command lines"
                    : "alias \(alias) changes what later \(alias) commands run")
                ctx.classifyScript(value, depth: depth + 1)
            }
        case "export", "local", "typeset", "declare", "readonly", "integer", "float":
            if operands.isEmpty {
                ctx.readOnly(name)
                return true
            }
            ctx.add(.caution, "\(name) sets variables that later commands use")
            classifyAssignments(operands.filter { ShellParser.isAssignment($0) }, &ctx, depth, persistent: true)
        case "unset", "unfunction", "unalias":
            ctx.add(.caution, "\(name) removes \(list(operands)) from the shell")
        case "setopt", "unsetopt", "set":
            if args.isEmpty || (name == "set" && args == ["-o"]) {
                ctx.readOnly(name)
            } else {
                ctx.add(.caution, "\(name) changes shell options for later commands")
            }
        case "bindkey":
            let listing = args.isEmpty || args == ["-L"] || args == ["-l"] || (args.count == 1 && !args[0].hasPrefix("-"))
            if listing {
                ctx.readOnly("bindkey")
            } else {
                ctx.add(.caution, "bindkey changes what keys do in the shell")
            }
        case "trap":
            if args.isEmpty || args.first == "-l" || args.first == "-p" {
                ctx.readOnly("trap")
                return true
            }
            let action = args.first == "--" ? (args.dropFirst().first ?? "") : args[0]
            ctx.add(.caution, "trap runs a command later, when the shell gets a signal or exits")
            if !action.isEmpty, action != "-" { ctx.classifyScript(action, depth: depth + 1) }
        case "emulate":
            if let index = args.firstIndex(of: "-c") {
                let script = index + 1 < args.count ? args[index + 1] : ""
                ctx.classifyScript(script, depth: depth + 1)
            } else if args.isEmpty {
                ctx.readOnly("emulate")
            } else {
                ctx.add(.caution, "emulate changes shell options for later commands")
            }
        case "watch":
            let start = firstNonOption(args, from: 0, valueLetters: Set("nq"), valueLongs: ["--interval"])
            let rest = Array(args[start...])
            guard !rest.isEmpty else {
                ctx.add(.caution, "watch was given no command")
                return true
            }
            ctx.add(.caution, "watch runs \(rest[0]) again and again until you stop it")
            ctx.classifyScript(rest.joined(separator: " "), depth: depth + 1)
        default:
            return false
        }
        return true
    }
}
