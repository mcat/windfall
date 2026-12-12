import Darwin
import Foundation
import WindfallApp
import WindfallKit
import WindfallModel
import WindfallRecall
import WindfallSuites

/// Everything that can change an eval result without a code change, recorded
/// in every run file so two runs can be told apart (research report, 4.2).
struct EvalFingerprint: Codable, Sendable, Hashable {
    var windfallVersion: String
    var gitSHA: String?
    var gitDirty: Bool?
    /// SHA-256 of `git diff HEAD`, so two dirty trees can be told apart. Untracked files are not covered.
    var gitDiffSHA256: String?
    /// SHA-256 over the untracked files under `Sources/` (each path and the
    /// SHA-256 of its contents), so two builds of a tree with new source files
    /// can be told apart. Nil when there are none, or outside a git checkout.
    var untrackedSourcesSHA256: String?
    var osVersion: String
    var osBuild: String
    /// AFM's variant name, or a windfall-lab stand-in's "backend/name".
    var modelVariant: String?
    /// The window the prompt budget came from: AFM's, or the one a stand-in emulates.
    var contextSize: Int?
    /// The windfall-lab stand-in, nil on the system model.
    var localModel: LocalModelIdentity?
    var path: String
    var timeZone: String
    var tzEnvironment: String?
    var locale: String
    var lang: String?
    /// "debug" or "release".
    var buildConfiguration: String
    var executable: String?
    var executableSHA256: String?
    var evalFile: String
    var evalFileSHA256: String?
    /// Every eval file of a run over more than one, with its SHA-256. Nil for one file.
    var evalFiles: [EvalFileHash]?
    /// Cases selected after --split, --slice, --category and --limit.
    var cases: Int
    var casesSHA256: String
    var recipeLibrary: String?
    var recipes: Int
    var recipeLibrarySHA256: String
    /// The tldr import the run retrieved from (roadmap item 18): its size and a
    /// hash of its recipes. Nil, and absent from the run file, when the config
    /// leaves `tldrLibrary` off.
    var tldrRecipes: Int?
    var tldrLibrarySHA256: String?
    var configSHA256: String
    /// Rendering of a fixed sample through the prompt templates with the
    /// default rules. Changes only when template code or text changes.
    var promptTemplatesSHA256: String
    /// The same for the output prompt `wf ?` uses (``EvalFingerprint/outputTemplatesSHA256()``),
    /// when the run has answer cases. Nil, and absent, otherwise.
    var outputTemplatesSHA256: String?
    /// SHA-256 of the response schema (`ResponseCache.schemaSHA256`). With
    /// `exampleChoice` on, the hash covers that schema and every schema with
    /// the example choice the config's example count allows
    /// (`responseSchemaSHA256(_:)`), so such a run never matches one without it.
    var responseSchemaSHA256: String
    var generator: String
    /// "provider/model at host" whenever a remote is wired in (escalation
    /// always or onFailure). Nil when the run cannot reach a remote.
    var remote: String?
    var perturbRuns: Int
    var cacheDirectory: String?
    var arguments: [String]
    /// Tools the linter reported as not installed during the run, sorted.
    /// Installing or removing one changes lint verdicts and retries.
    var missingTools: [String]?
    /// SHA-256 of "name=path" for every command name the run's commands used,
    /// resolved on the linter's search path ("-" when not found). In an
    /// oracle@k run only the greedy proposals count, so it compares with an ordinary run.
    var toolsSHA256: String?
    /// How the run's proposals were decoded when not greedily (the config's
    /// `sampling`). Nil, and absent, for greedy decoding, as in normal use.
    var sampling: SamplingSettings?
    /// The samples of an oracle@k run (`--samples`), seeds included. Nil, and absent, in an ordinary run.
    var samples: EvalConfig.Samples?
    /// True when a retry continues the first attempt's session
    /// (`HarnessFeatures.sessionRetry`). Its prompt and schema templates are
    /// the switch-off ones, so the other hashes cannot tell. Nil, and absent, with the switch off.
    var sessionRetry: Bool? = nil
    /// "record", or "replay:<sha256>" of the recorded replies, when the eval
    /// recorded or replayed the remote path (`EvalConfig.remoteRecord` /
    /// `remoteReplay`). Nil, and absent, in an ordinary run.
    var remoteRecording: String? = nil
}

extension EvalFingerprint {
    struct Inputs {
        var evalFile: URL
        var cases: [EvalCase]
        var store: RecipeStore
        var settings: EvalSettings
        var model: ModelStatus?
        var generator: String
        var remote: String? = nil
        var local: LocalModelIdentity? = nil
        var perturbRuns: Int
        var cacheDirectory: URL?
        var arguments: [String]
        /// Every eval file, for a run over more than one.
        var evalFiles: [URL]? = nil
        /// "record", or "replay:<sha256>", when the remote path is recorded or replayed.
        var remoteRecording: String? = nil
    }

    /// One eval file of a run over several.
    struct EvalFileHash: Codable, Sendable, Hashable {
        var path: String
        var sha256: String?
    }

    static func collect(_ inputs: Inputs, environment: [String: String] = ProcessInfo.processInfo.environment) async -> EvalFingerprint {
        let git = gitState(environment: environment)
        let executable = Bundle.main.executableURL?.resolvingSymlinksInPath()
        let home = environment["HOME"] ?? NSHomeDirectory()
        let tidy = { (path: String) in abbreviatingHome(path, home: home) }
        let tldrOn = inputs.settings.config.features.tldrLibrary || inputs.settings.config.features.strictTldrLibrary
        return EvalFingerprint(
            windfallVersion: Usage.version,
            gitSHA: git.sha, gitDirty: git.dirty, gitDiffSHA256: git.diffSHA256,
            untrackedSourcesSHA256: untrackedSourcesSHA256(environment: environment),
            osVersion: ContextCollector.osVersion(), osBuild: osBuild(),
            modelVariant: inputs.local?.variant ?? inputs.model?.variant,
            contextSize: inputs.local?.contextSize ?? inputs.model?.contextSize,
            localModel: inputs.local,
            path: hashedPath(environment["PATH"] ?? "", home: home),
            timeZone: TimeZone.current.identifier, tzEnvironment: environment["TZ"],
            locale: Locale.current.identifier, lang: environment["LANG"] ?? environment["LC_ALL"],
            buildConfiguration: buildConfiguration,
            executable: executable.map { tidy($0.path) }, executableSHA256: executable.flatMap { EvalHash.sha256(fileAt: $0) },
            evalFile: tidy(inputs.evalFile.path), evalFileSHA256: EvalHash.sha256(fileAt: inputs.evalFile),
            evalFiles: inputs.evalFiles.map { $0.map { EvalFileHash(path: tidy($0.path), sha256: EvalHash.sha256(fileAt: $0)) } },
            cases: inputs.cases.count, casesSHA256: EvalHash.sha256(json: inputs.cases),
            recipeLibrary: RecipeStore.libraryDirectory(environment: environment).map { tidy($0.path) },
            recipes: inputs.store.bundled.count, recipeLibrarySHA256: EvalHash.sha256(json: inputs.store.bundled),
            tldrRecipes: tldrOn ? inputs.store.tldr.count : nil,
            tldrLibrarySHA256: tldrOn ? EvalHash.sha256(json: inputs.store.tldr) : nil,
            configSHA256: inputs.settings.sha256,
            promptTemplatesSHA256: await promptTemplatesSHA256(),
            outputTemplatesSHA256: inputs.cases.contains(where: \.isAnswer) ? await outputTemplatesSHA256() : nil,
            responseSchemaSHA256: responseSchemaSHA256(inputs.settings.config),
            generator: inputs.generator, remote: inputs.remote, perturbRuns: inputs.perturbRuns,
            cacheDirectory: inputs.cacheDirectory.map { tidy($0.path) }, arguments: inputs.arguments.map(tidy),
            sampling: inputs.settings.sampling.greedy ? nil : inputs.settings.sampling,
            samples: inputs.settings.config.samples,
            sessionRetry: inputs.settings.config.features.sessionRetry ? true : nil,
            remoteRecording: inputs.remoteRecording
        )
    }

    /// The fingerprint's schema hash for a config: `ResponseCache.schemaSHA256`,
    /// as always, unless `exampleChoice` is on and the config shows examples.
    /// Then it hashes the usual schema's JSON and `ExampleChoice.schemaJSON(count:)`
    /// for 1 to the example count, one per line.
    static func responseSchemaSHA256(_ config: EvalConfig) -> String {
        guard config.features.exampleChoice, config.examples > 0 else { return ResponseCache.schemaSHA256 }
        let schemas = [OnDeviceGenerator.commandSchemaJSON] + (1...config.examples).map(ExampleChoice.schemaJSON(count:))
        return EvalHash.sha256(schemas.joined(separator: "\n"))
    }

    /// Replaces the home folder with "~" wherever it appears, including inside a
    /// colon-separated PATH, so run files can be committed without the
    /// account name. Paths are informational; nothing compares them byte for byte.
    static func abbreviatingHome(_ text: String, home: String) -> String {
        let trimmed = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard trimmed.count > 1 else { return text }
        return text.split(separator: ":", omittingEmptySubsequences: false).map { entry -> String in
            if entry == trimmed { return "~" }
            if entry.hasPrefix(trimmed + "/") { return "~" + entry.dropFirst(trimmed.count) }
            return String(entry)
        }.joined(separator: ":")
    }

    static var buildConfiguration: String {
        #if DEBUG
        "debug"
        #else
        "release"
        #endif
    }

    /// The OS build, e.g. "27C5040a", from `kern.osversion`.
    static func osBuild() -> String {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else { return "unknown" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// HEAD, whether the tree has changes, and a hash of the tracked diff.
    /// All nil outside a git checkout. `GIT_*` variables are dropped, so a
    /// `GIT_DIR` exported to a hook cannot make this report another repository.
    static func gitState(
        in directory: String = FileManager.default.currentDirectoryPath,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> (sha: String?, dirty: Bool?, diffSHA256: String?) {
        let git = "/usr/bin/git"
        let env = GitEnvironment.withoutRepositoryVariables(environment)
        guard let head = ProcessCapture.run(git, ["-C", directory, "rev-parse", "HEAD"], timeout: 5, environment: env),
              head.status == 0 else {
            return (nil, nil, nil)
        }
        let sha = head.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = ProcessCapture.run(git, ["-C", directory, "status", "--porcelain"], timeout: 10, environment: env)
        let dirty = status.map { !$0.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let diff = ProcessCapture.run(git, ["-C", directory, "diff", "HEAD"], timeout: 10, environment: env)
        return (sha, dirty, diff.map { EvalHash.sha256($0.stdout) })
    }

    /// The hash for `untrackedSourcesSHA256`: every untracked, not ignored
    /// file under `Sources/` of the checkout that holds `directory`, sorted by
    /// path. Nil outside a git checkout or when there is no such file.
    static func untrackedSourcesSHA256(
        in directory: String = FileManager.default.currentDirectoryPath,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        let git = "/usr/bin/git"
        let env = GitEnvironment.withoutRepositoryVariables(environment)
        guard let top = ProcessCapture.run(git, ["-C", directory, "rev-parse", "--show-toplevel"], timeout: 5, environment: env),
              top.status == 0 else { return nil }
        let root = top.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let list = ProcessCapture.run(git, ["-C", root, "ls-files", "--others", "--exclude-standard", "-z", "--", "Sources"],
                                            timeout: 10, environment: env),
              list.status == 0 else { return nil }
        let paths = list.stdout.split(separator: "\0").map(String.init).sorted()
        guard !paths.isEmpty else { return nil }
        let rootURL = URL(fileURLWithPath: root)
        let lines = paths.map { path in
            "\(path)\t\(EvalHash.sha256(fileAt: rootURL.appendingPathComponent(path)) ?? "-")"
        }
        return EvalHash.sha256(lines.joined(separator: "\n"))
    }

    /// Renders a fixed request, context and retry through the command
    /// templates with the default rules, and hashes the text.
    static func promptTemplatesSHA256() async -> String {
        let builder = PromptBuilder(counter: EstimatedTokenCounter(), budget: 1_000_000)
        let context = ShellContext(
            cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS", gitBranch: "main", gitDirty: true,
            dirListing: ["README.md", "src/"], lastCommand: "make", lastExitStatus: 2, stdinExcerpt: "error: x"
        )
        let examples = [Recipe(request: "list files", command: "ls -la", risk: .safe)]
        let first = GenerationRequest(request: "show files", context: context, examples: examples)
        var retry = first
        retry.previousCommand = "ls --all"
        retry.feedback = [ValidationIssue(severity: .error, message: "GNU flag", fixHint: "use -a")]
        var text = ""
        for request in [first, retry] {
            guard let assembled = try? await builder.commandPrompt(for: request) else { continue }
            text += assembled.instructions + "\u{1}" + assembled.prompt + "\u{2}"
        }
        return EvalHash.sha256(text)
    }

    /// Renders fixed questions through the output prompt `wf ?` uses, one for
    /// each of its instructions (a failure, a listing, other output, a
    /// question, an output too long to fit, no output), and hashes the text.
    /// Changes only when the output prompt's code or text changes.
    static func outputTemplatesSHA256() async -> String {
        let builder = PromptBuilder(counter: EstimatedTokenCounter(), budget: 400)
        let context = ShellContext(cwd: "~/project", shell: "/bin/zsh", osVersion: "macOS", gitBranch: "main", gitDirty: true,
                                   dirListing: ["README.md", "src/"])
        let listing = (1...4).map { "-rw-r--r--  1 user  staff  \($0 * 100) Jan  1 12:00 file\($0).txt" }.joined(separator: "\n")
        let long = (1...400).map { "line \($0) of the output" }.joined(separator: "\n") + "\nerror: the last step failed"
        let questions = [
            OutputQuestion(command: "make", status: 2, output: "error: missing separator"),
            OutputQuestion(command: "ls -l", status: 0, output: listing),
            OutputQuestion(command: "echo hi", status: 0, output: "hi"),
            OutputQuestion(command: "ls -l", status: 0, output: listing, question: "which file is biggest?"),
            OutputQuestion(command: "make", status: 2, output: long),
            OutputQuestion(command: "make", status: 2, output: nil),
            OutputQuestion(command: "ls", status: 0, output: "a\nb", brief: true),
        ]
        var text = ""
        for question in questions {
            guard let assembled = try? await builder.outputPrompt(for: question, context: context) else { continue }
            text += assembled.instructions + "\u{1}" + assembled.prompt + "\u{2}"
        }
        return EvalHash.sha256(text)
    }

    /// Fills `missingTools` and `toolsSHA256` from a finished run's attempts.
    mutating func recordTools(_ records: [AttemptRecord], searchPath: [String]) {
        let marker = " is not installed"
        var missing: Set<String> = []
        var names: Set<String> = []
        for record in records {
            for issue in record.lintIssues where issue.severity == "error" && issue.message.hasSuffix(marker) {
                missing.insert(String(issue.message.dropLast(marker.count)))
            }
            guard let command = record.command else { continue }
            for segment in CommandTemplate(command).segments {
                if let name = segment.name.split(separator: " ").first { names.insert(String(name)) }
            }
        }
        missingTools = missing.sorted()
        let fm = FileManager.default
        let lines = names.sorted().map { name -> String in
            let found = searchPath.first { fm.isExecutableFile(atPath: ($0 as NSString).expandingTildeInPath + "/" + name) }
            return "\(name)=\(found.map { $0 + "/" + name } ?? "-")"
        }
        toolsSHA256 = EvalHash.sha256(lines.joined(separator: "\n"))
    }

    /// PATH without entries that change from shell to shell, such as fnm's
    /// per-session folders and temporary folders, so two terminals compare equal.
    static func stablePath(_ path: String) -> String {
        if path.hasPrefix("sha256:") || path == "<removed>" { return path }
        let volatile = ["/fnm_multishells/", "/var/folders/", "/private/var/folders/", "/tmp/", "/private/tmp/"]
        return path.split(separator: ":").map(String.init)
            .filter { entry in !volatile.contains { (entry + "/").contains($0) } }
            .joined(separator: ":")
    }

    /// SHA-256 of the stabilized, home-abbreviated PATH (`"sha256:..."`), so run
    /// files detect PATH drift without recording installed application folders.
    static func hashedPath(_ rawPath: String, home: String) -> String {
        "sha256:" + EvalHash.sha256(stablePath(abbreviatingHome(rawPath, home: home)))
    }

    /// Normalizes a stored `path` field (either `"sha256:..."` or a legacy raw PATH)
    /// for `--compare`, so hashed and unhashed runs from the same PATH match.
    static func pathDigest(_ path: String) -> String {
        if path.hasPrefix("sha256:") || path == "<removed>" { return path }
        return "sha256:" + EvalHash.sha256(stablePath(path))
    }

    /// A few short lines for the text report.
    func text() -> String {
        let sha = gitSHA.map { String($0.prefix(12)) + (gitDirty == true ? " (dirty)" : "") } ?? "no git"
        return [
            "fingerprint: git \(sha), \(osVersion) build \(osBuild), \(buildConfiguration) build",
            "  generator \(generator)" + (remote.map { ", remote \($0)" } ?? "")
                + ", model \(modelVariant ?? "-") context \(contextSize.map(String.init) ?? "-"), TZ \(timeZone), locale \(locale)",
            "  eval \(String(evalFileSHA256?.prefix(12) ?? "-")) (\(cases) cases), recipes \(recipeLibrarySHA256.prefix(12)) (\(recipes)), "
                + "config \(configSHA256.prefix(12)), templates \(promptTemplatesSHA256.prefix(12))"
                + (outputTemplatesSHA256.map { ", output templates \($0.prefix(12))" } ?? ""),
        ].joined(separator: "\n") + (localModel.map { "\n  local model " + $0.summary } ?? "")
            + (tldrLibrarySHA256.map { "\n  tldr recipes \($0.prefix(12)) (\(tldrRecipes ?? 0))" } ?? "")
            + (sampling.map { "\n  sampling " + Self.describe($0) } ?? "")
            + (samples.map { "\n  oracle@k: greedy proposal plus " + $0.summary } ?? "")
            + (sessionRetry == true ? "\n  retries continue the first attempt's session (sessionRetry)" : "")
            + (remoteRecording.map { "\n  remote recording \($0)" } ?? "")
    }

    /// "greedy", or the random sampling's settings.
    static func describe(_ sampling: SamplingSettings?) -> String {
        guard let sampling, !sampling.greedy else { return "greedy" }
        var parts = ["random"]
        if let t = sampling.temperature { parts.append("temperature \(t)") }
        if let k = sampling.topK { parts.append("top-k \(k)") }
        if let p = sampling.topP { parts.append("top-p \(p)") }
        parts.append(sampling.seed.map { "seed \($0)" } ?? "no seed")
        return parts.joined(separator: ", ")
    }
}
