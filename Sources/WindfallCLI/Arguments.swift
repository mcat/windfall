import Foundation

/// What the user asked windfall to do.
public enum CLICommand: Sendable, Equatable {
    /// Turn a request into a command. `widget` prints only the command on stdout.
    case propose(request: String, widget: Bool)
    /// Explain a command, or diagnose piped output when `text` is nil.
    case explain(text: String?)
    /// Print the shell integration script for a shell.
    case initShell(String)
    /// Check the model, library, config and remote.
    case doctor
    /// Run the eval set through the agent.
    case eval(EvalOptions)
    /// Run a model-free suite. Arguments are passed through unparsed to WindfallSuites.
    case suite(arguments: [String])
    /// The opt-in outcome log: `on`, `off`, `status`, `show`, `summary`,
    /// `export`, `forget` and the shell's `record`. Passed through to `OutcomesCommand`.
    case outcomes(arguments: [String])
    /// The shell-flow modes behind the zsh `wf` function and the Ctrl-G widget:
    /// `--emit`, `--fix`, `--learn` and `prewarm`. See `FlowCommand`.
    case flow(FlowCommand)
    case help
    case helpTopic(HelpTopic)
    case version
}

/// Focused `--help` pages for subcommands with options or modes of their own.
public enum HelpTopic: String, Sendable, Equatable {
    case eval
    case explain
}

/// Flags that apply to every command.
public struct GlobalOptions: Sendable, Equatable {
    /// Send generation to the configured remote provider.
    public var forceRemote = false
    /// Neither read nor write personal history.
    public var noHistory = false
    /// Show retrieved examples and every attempt on stderr.
    public var verbose = false
    /// Short output, for `explain --brief` from the Ctrl-G widget.
    public var brief = false

    public init(forceRemote: Bool = false, noHistory: Bool = false, verbose: Bool = false, brief: Bool = false) {
        self.forceRemote = forceRemote
        self.noHistory = noHistory
        self.verbose = verbose
        self.brief = brief
    }
}

/// Options for `windfall eval`.
public struct EvalOptions: Sendable, Equatable {
    /// The eval file. Nil picks one, see `EvalSelection.resolveFile`.
    public var file: String?
    public var limit: Int?
    public var category: String?
    public var json = false
    /// Score only the retrieved examples, without the model. A diagnostic for retrieval.
    public var retrievalOnly = false
    /// Keep only cases of this split ("dev" or "test"). Cases without a split count as dev.
    public var split: String?
    /// Keep only cases tagged with this slice.
    public var slice: String?
    /// An EvalConfig JSON file.
    public var config: String?
    /// Also write the per-attempt trace here.
    public var trace: String?
    /// Response cache folder. An empty string means the default, `.cache` next to the eval file.
    public var cache: String?
    /// Exit 3 when live p90 latency is above this many seconds.
    public var maxP90: Double?
    /// Number of runs; runs after the first perturb the prompt.
    public var perturb = 1
    /// Two run files to compare instead of running the eval.
    public var compare: [String]?
    /// Added to the run file name.
    public var label: String?
    /// Let `--compare` pass when the candidate covers only part of the baseline.
    public var allowSubset = false
    /// Which grader decides the verdict. Nil means regex, or both for `--regrade`.
    public var grader: GraderChoice?
    /// A run file whose stored commands to grade again, without the model.
    public var regrade: String?
    /// Validate the exec grader on the eval file's references instead of running the eval.
    public var graderCheck = false
    /// Judge VM cases (`executeIn: "vm"`) in throwaway clones of the macOS VM.
    public var vm = false
    /// Eval files after the first `--file`: `--file` may be given more than once.
    public var moreFiles: [String] = []
    /// Run the pre-registered per-case gates of roadmap items 8 and 9 on the eval file(s).
    public var caseCheck = false
    /// With `--case-check`: other case files whose requests G8 compares against.
    public var against: [String] = []
    /// With `--case-check`: run only these gates (G1, G2, ...), such as the fast G1,G2,G3.
    public var gates: [String]?
    /// With `--case-check`: the tldr checkout whose library-side descriptions G8 reads.
    public var tldr: String?
    /// `--samples K`: K sampled proposals per command case besides the greedy
    /// one, for oracle@k (roadmap item 22). Nil in an ordinary run.
    public var samples: Int?
    /// `--temperature`, `--top-p` and `--seeds`: the samples' settings.
    public var sampleTemperature: Double?
    public var sampleTopP: Double?
    public var sampleSeeds: [UInt64]?
    /// A run file made with `--samples` whose oracle@k measures to recompute, without the model.
    public var oracleReport: String?

    /// The samples the flags ask for, as a config section. Nil without `--samples`.
    public var samplesRequested: EvalConfig.Samples? {
        samples.map { EvalConfig.Samples(count: $0, temperature: sampleTemperature, topP: sampleTopP, seeds: sampleSeeds) }
    }

    /// Every `--file`, in order.
    public var files: [String] { (file.map { [$0] } ?? []) + moreFiles }

    public init(file: String? = nil, limit: Int? = nil, category: String? = nil, json: Bool = false, retrievalOnly: Bool = false) {
        self.file = file
        self.limit = limit
        self.category = category
        self.json = json
        self.retrievalOnly = retrievalOnly
    }
}

/// A parsed command line.
public struct ParsedArguments: Sendable, Equatable {
    public var command: CLICommand
    public var options: GlobalOptions
}

/// A command line windfall cannot make sense of.
public struct ArgumentError: Error, Equatable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Hand-rolled parser. Flags may appear anywhere before `--`; everything after
/// `--` is request text. The first word picks a subcommand only when it is not
/// behind `--`, so `windfall -- explain this` is a request.
public enum ArgumentParser {
    static let subcommands: Set<String> = ["explain", "init", "doctor", "eval", "prewarm"]
    /// The words after `outcomes` that make it the outcome log's command, the
    /// same list `_windfall_wf_direct` in shell/windfall.zsh holds.
    static let outcomesWords: Set<String> = ["on", "off", "status", "show", "summary", "export", "forget", "record", "help"]
    /// Flags that take the next word, and how many words.
    static let valueFlags: [String: Int] = [
        "--limit": 1, "--category": 1, "--file": 1, "--split": 1, "--slice": 1, "--config": 1, "--trace": 1,
        "--label": 1, "--max-p90": 1, "--perturb": 1, "--compare": 2, "--grader": 1, "--regrade": 1,
        "--against": 1, "--gates": 1, "--tldr": 1,
        "--samples": 1, "--temperature": 1, "--top-p": 1, "--seeds": 1, "--oracle-report": 1,
        "--learn": 1, "--proposed": 1,
    ]

    /// Index of the first word that is neither a flag nor a flag's value, or
    /// nil when there is none before `--`.
    static func firstFreeWord(_ arguments: [String]) -> Int? {
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--" { return nil }
            guard arg.hasPrefix("-"), arg.count > 1 else { return index }
            index += 1 + (valueFlags[arg] ?? 0)
        }
        return nil
    }

    /// Seeds such as "1-5", "1,2,3" or "1-3,7", in order. Nil when the text is not a list of seeds.
    static func seeds(_ text: String) -> [UInt64]? {
        var out: [UInt64] = []
        for part in text.split(separator: ",", omittingEmptySubsequences: false) {
            let item = part.trimmingCharacters(in: .whitespaces)
            let bounds = item.split(separator: "-", omittingEmptySubsequences: false)
            switch bounds.count {
            case 1:
                guard let seed = UInt64(item) else { return nil }
                out.append(seed)
            case 2:
                guard let low = UInt64(bounds[0]), let high = UInt64(bounds[1]), low <= high, high - low < 1000 else { return nil }
                out += Array(low...high)
            default:
                return nil
            }
        }
        return out.isEmpty ? nil : out
    }

    public static func parse(_ arguments: [String]) throws -> ParsedArguments {
        // `suite` owns its flags, so hand them over before global parsing rejects them.
        if arguments.first == "suite" {
            return ParsedArguments(command: .suite(arguments: Array(arguments.dropFirst())), options: GlobalOptions())
        }
        // A flag in front of `suite` would turn the suite's words into a request for the model.
        if let index = firstFreeWord(arguments), arguments[index] == "suite" {
            let flags = arguments[..<index].joined(separator: " ")
            throw ArgumentError("put suite first, with its own flags after the suite name: windfall suite <name> [flags] (got \(flags) before suite)")
        }
        // The outcome log's words are its own, and none of them is a request.
        if arguments.first == "outcomes" {
            return ParsedArguments(command: .outcomes(arguments: Array(arguments.dropFirst())), options: GlobalOptions())
        }
        // Behind flags, `outcomes` alone or with one of its own words is the log
        // put in the wrong place; with other words it is a request, as `wf
        // outcomes of the last build` is (`_windfall_wf_direct` sends it with --emit).
        if let index = firstFreeWord(arguments), arguments[index] == "outcomes",
           index + 1 == arguments.count || outcomesWords.contains(arguments[index + 1]) || arguments[index + 1].hasPrefix("-") {
            let flags = arguments[..<index].joined(separator: " ")
            throw ArgumentError("put outcomes first: windfall outcomes [on | off | status | show | summary | export | forget] (got \(flags) before outcomes)")
        }
        // Valid `windfall shell ...` calls ran in `UnderstandingRoute`; anything
        // left here with `shell` and one of its subwords or a flag is a usage error,
        // while `wf shell scripts in this folder` stays a request for the model.
        if arguments.first == "shell", arguments.count > 1,
           ShellCommand.subwords.contains(arguments[1]) || arguments[1].hasPrefix("-") {
            _ = try ShellCommand.parse(Array(arguments.dropFirst()))
        }
        if let index = firstFreeWord(arguments), index > 0, arguments[index] == "shell",
           index + 1 == arguments.count || ShellCommand.subwords.contains(arguments[index + 1]) || arguments[index + 1].hasPrefix("-") {
            let flags = arguments[..<index].joined(separator: " ")
            throw ArgumentError("put shell first: \(ShellCommand.usage) (got \(flags) before shell)")
        }
        var options = GlobalOptions()
        var eval = EvalOptions()
        var widget = false
        var flow = FlowFlags()
        var help = false
        var version = false
        var words: [String] = []
        var afterDashes = false
        var firstWordWasFree = true

        var index = 0
        func value(for flag: String) throws -> String {
            index += 1
            guard index < arguments.count else { throw ArgumentError("\(flag) needs a value") }
            return arguments[index]
        }

        while index < arguments.count {
            let arg = arguments[index]
            if afterDashes {
                words.append(arg)
            } else if arg == "--" {
                afterDashes = true
                if words.isEmpty { firstWordWasFree = false }
            } else if firstWordWasFree, words.first == "explain", words.count > 1 {
                words.append(arg)
            } else if arg.hasPrefix("-") && arg.count > 1 {
                switch arg {
                case "--widget": widget = true
                case "--emit": flow.emit = true
                case "--edited": flow.edited = true
                case "--unchanged": flow.unchanged = true
                case "--proposed": flow.proposed = try value(for: arg)
                case "--fix": flow.fix = true
                case "--learn": flow.learn = try value(for: arg)
                case "--brief": options.brief = true
                case "--remote", "--cloud": options.forceRemote = true
                case "--no-history": options.noHistory = true
                case "--verbose", "-v": options.verbose = true
                case "--version": version = true
                case "--help", "-h": help = true
                case "--json": eval.json = true
                case "--retrieval": eval.retrievalOnly = true
                case "--limit":
                    let text = try value(for: arg)
                    guard let n = Int(text), n > 0 else { throw ArgumentError("--limit needs a positive number, got \(text)") }
                    eval.limit = n
                case "--category": eval.category = try value(for: arg)
                case "--file":
                    let path = try value(for: arg)
                    if eval.file == nil { eval.file = path } else { eval.moreFiles.append(path) }
                case "--split":
                    let text = try value(for: arg)
                    guard ["dev", "test"].contains(text) else { throw ArgumentError("--split takes dev or test, got \(text)") }
                    eval.split = text
                case "--slice": eval.slice = try value(for: arg)
                case "--config": eval.config = try value(for: arg)
                case "--trace": eval.trace = try value(for: arg)
                case "--label": eval.label = try value(for: arg)
                case "--cache":
                    // The folder is optional: take the next word unless it is a flag or a subcommand.
                    if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("-"), !subcommands.contains(arguments[index + 1]) {
                        eval.cache = try value(for: arg)
                    } else {
                        eval.cache = ""
                    }
                case "--max-p90":
                    let text = try value(for: arg)
                    guard let seconds = Double(text), seconds > 0 else { throw ArgumentError("--max-p90 needs a positive number of seconds, got \(text)") }
                    eval.maxP90 = seconds
                case "--perturb":
                    let text = try value(for: arg)
                    guard let n = Int(text), (1...20).contains(n) else { throw ArgumentError("--perturb needs a number from 1 to 20, got \(text)") }
                    eval.perturb = n
                case "--compare":
                    let first = try value(for: arg)
                    let second = try value(for: arg)
                    eval.compare = [first, second]
                case "--allow-subset": eval.allowSubset = true
                case "--grader":
                    let text = try value(for: arg)
                    guard let choice = GraderChoice(rawValue: text) else { throw ArgumentError("--grader takes regex, exec or both, got \(text)") }
                    eval.grader = choice
                case "--regrade": eval.regrade = try value(for: arg)
                case "--grader-check": eval.graderCheck = true
                case "--vm": eval.vm = true
                case "--case-check": eval.caseCheck = true
                case "--against": eval.against.append(try value(for: arg))
                case "--gates":
                    let text = try value(for: arg)
                    let names = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
                        .map { $0 == "SHAPE" ? "shape" : $0 }
                    guard !names.isEmpty else { throw ArgumentError("--gates needs a list such as G1,G2,G3") }
                    eval.gates = names
                case "--tldr": eval.tldr = try value(for: arg)
                case "--samples":
                    let text = try value(for: arg)
                    guard let n = Int(text), (1...20).contains(n) else { throw ArgumentError("--samples needs a number from 1 to 20, got \(text)") }
                    eval.samples = n
                case "--temperature":
                    let text = try value(for: arg)
                    guard let t = Double(text), t >= 0, t.isFinite else { throw ArgumentError("--temperature needs a number of 0 or more, got \(text)") }
                    eval.sampleTemperature = t
                case "--top-p":
                    let text = try value(for: arg)
                    guard let p = Double(text), p > 0, p <= 1 else { throw ArgumentError("--top-p needs a number above 0 and at most 1, got \(text)") }
                    eval.sampleTopP = p
                case "--seeds":
                    let text = try value(for: arg)
                    guard let list = seeds(text) else { throw ArgumentError("--seeds takes seeds such as 1-5 or 1,2,3, got \(text)") }
                    eval.sampleSeeds = list
                case "--oracle-report": eval.oracleReport = try value(for: arg)
                case _ where LabArguments.flags.contains(arg):
                    throw ArgumentError("\(arg) works only in windfall-lab, the build with local stand-in models")
                default:
                    throw ArgumentError("unknown option \(arg). Quote the request or put it after --")
                }
            } else {
                words.append(arg)
            }
            index += 1
        }

        if !widget, firstWordWasFree, words.first == "eval", help || words == ["eval", "help"] {
            return ParsedArguments(command: .helpTopic(.eval), options: options)
        }
        if !widget, firstWordWasFree, words == ["explain"], help {
            return ParsedArguments(command: .helpTopic(.explain), options: options)
        }
        if help { return ParsedArguments(command: .help, options: options) }
        if eval.cache != nil, eval.maxP90 != nil {
            throw ArgumentError("--max-p90 cannot be judged on cached answers, so it does not combine with --cache")
        }
        let modes = [eval.compare != nil ? "--compare" : nil, eval.regrade != nil ? "--regrade" : nil,
                     eval.graderCheck ? "--grader-check" : nil, eval.retrievalOnly ? "--retrieval" : nil,
                     eval.caseCheck ? "--case-check" : nil, eval.oracleReport != nil ? "--oracle-report" : nil].compactMap { $0 }
        if modes.count > 1 { throw ArgumentError("\(modes.joined(separator: " and ")) do not combine") }
        if eval.samples == nil, eval.sampleTemperature != nil || eval.sampleTopP != nil || eval.sampleSeeds != nil {
            throw ArgumentError("--temperature, --top-p and --seeds set the samples' settings, so they go with --samples")
        }
        if let count = eval.samples {
            if let mode = modes.first { throw ArgumentError("--samples does not combine with \(mode)") }
            if eval.perturb > 1 { throw ArgumentError("--samples runs on run 0's context, so it does not combine with --perturb above 1") }
            if let seeds = eval.sampleSeeds, seeds.count != count {
                throw ArgumentError("--seeds needs one seed per sample: --samples \(count), got \(seeds.count) seeds")
            }
            if let seeds = eval.sampleSeeds, Set(seeds).count != seeds.count { throw ArgumentError("--seeds must all differ") }
        }
        if eval.grader != nil, let mode = modes.first, mode != "--regrade" {
            throw ArgumentError("--grader does not combine with \(mode)")
        }
        if eval.vm {
            let execGrading = eval.grader == .exec || eval.grader == .both
            let regrading = eval.regrade != nil && eval.grader != .regex
            guard execGrading || regrading || eval.graderCheck || eval.caseCheck else {
                throw ArgumentError("--vm needs execution grading: --grader exec or both, --regrade, --grader-check or --case-check")
            }
        }
        if !eval.caseCheck, !eval.against.isEmpty || eval.gates != nil || eval.tldr != nil {
            throw ArgumentError("--against, --gates and --tldr go with --case-check")
        }
        if eval.caseCheck, eval.file == nil { throw ArgumentError("--case-check needs --file") }
        if version { return ParsedArguments(command: .version, options: options) }
        if let command = try flow.command(words: words, widget: widget) {
            return ParsedArguments(command: .flow(command), options: options)
        }

        if !widget, firstWordWasFree, let first = words.first, subcommands.contains(first) {
            let rest = Array(words.dropFirst())
            switch first {
            case "explain":
                let text = rest.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                return ParsedArguments(command: .explain(text: text.isEmpty ? nil : text), options: options)
            case "init":
                guard let shell = rest.first, rest.count == 1 else { throw ArgumentError("usage: windfall init zsh") }
                guard shell == "zsh" else { throw ArgumentError("only zsh is supported, got \(shell)") }
                return ParsedArguments(command: .initShell(shell), options: options)
            case "doctor":
                guard rest.isEmpty else { throw ArgumentError("doctor takes no arguments") }
                return ParsedArguments(command: .doctor, options: options)
            case "prewarm":
                guard rest.isEmpty else { throw ArgumentError("prewarm takes no arguments") }
                return ParsedArguments(command: .flow(.prewarm), options: options)
            default:
                guard rest.isEmpty else { throw ArgumentError("eval takes only flags, got \(rest.joined(separator: " "))") }
                return ParsedArguments(command: .eval(eval), options: options)
            }
        }

        let request = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else {
            // Help only for a bare `windfall`. An empty argument such as `wf "$var"` is an error.
            if !widget, words.isEmpty { return ParsedArguments(command: .help, options: options) }
            throw ArgumentError("type a request first")
        }
        return ParsedArguments(command: .propose(request: request, widget: widget), options: options)
    }
}
