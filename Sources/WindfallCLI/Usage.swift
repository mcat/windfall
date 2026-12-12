/// Help and version text.
public enum Usage {
    public static let version = "0.1.0"

    public static let text = """
        windfall \(version): turns plain requests into zsh commands with the on-device model.

        In zsh, after eval "$(windfall init zsh)":
          wf request words...                propose a command, then run it in this shell:
                                             cd, export, aliases and functions work, and
                                             the command goes into your history
                                             [enter] run  [e] edit  [p] put in prompt
                                             [c] copy  [n] cancel
          Ctrl-G                             with a request typed: put the command in the
                                             prompt; with a question typed: ask it with wf;
                                             on an empty prompt: fix the last command if
                                             it failed, else explain it
          wf ?                               explain what the last command printed
          wf ? why did it fail               ask about the last output, also as
                                             wf which of these is biggest?
          wf explain COMMAND                 explain a command without running it
          wf forget                          delete every captured output
          windfall shell                     run zsh inside windfall so wf ? and Ctrl-G
                                             can read what commands printed (opt-in;
                                             windfall shell --help gives the .zshrc lines)

        Usage:
          windfall "request words..."        propose a command, ask, then run it in a
                                             child zsh (for scripts and other shells:
                                             cd and export there do not last)
          windfall explain ["command"]       explain a command, or diagnose piped output
                                             (windfall explain --help)
          windfall '?' [question]            answer from piped output or the last one
                                             (quote the ?: only wf turns off patterns)
          windfall shell [status | check | forget | login | help]
                                             start, check or clear the capture shell
          windfall init zsh                  print the zsh integration script
          windfall prewarm                   load the model now so the next request is fast
          windfall doctor                    check the model, recipes, shell, outcomes and remote
          windfall outcomes [on | off | status | show [--last N] | summary | export | forget]
                                             an opt-in log, kept on this Mac, of what
                                             became of each proposal (also: wf outcomes)
          windfall eval [options]            run the eval set (windfall eval --help)
          windfall suite <name> [flags]      model-free suites: risk, retrieval, lint,
                                             contamination, tldr, sandbox, all
                                             (windfall suite help)

        Options:
          --remote, --cloud    use the remote provider from ~/.windfall/config.json
          --no-history         do not read or write personal history, and keep
                               the request out of the outcome log
          --verbose, -v        show retrieved examples and every attempt
          --version            print the version
          --help, -h           print this help

        Environment:
          WINDFALL_HOME        folder for config, history, outcomes and capture
                               (default ~/.windfall)
          WINDFALL_RECIPES_DIR custom bundled recipes folder
          NO_COLOR=1           turn off terminal colors

        zsh settings, set before eval "$(windfall init zsh)":
          WINDFALL_KEY=^G      the widget key
          WINDFALL_HINTS=0     no "Ctrl-G to fix" line after a failed command
          WINDFALL_PREWARM=0   do not load the model when a shell starts
          WINDFALL_BIN=PATH    a windfall binary that is not on PATH
          WINDFALL_NO_SHELL=1  in a new terminal's environment: no windfall shell

        Shell modes (used by the zsh integration; stdout carries only a command):
          --widget -- REQUEST  print the command for the prompt buffer; exit 12,
                               printing nothing, when REQUEST is a question about
                               the last output, for the shell to ask with wf
          --widget --fix       print a fix for the failed last command
          --emit -- REQUEST    show the panel on the terminal, print the approved
                               command; exit 0 run, 10 edit, 11 put in prompt,
                               130 cancelled
          --emit --edited [--unchanged | --proposed ORIGINAL] -- COMMAND
                               check a command edited in the shell, same exits
          --learn COMMAND -- REQUEST
                               save a command that worked to personal history

        Examples:
          wf find files over 100mb in my home folder
          wf go to the newest folder in Downloads      (cd lasts: it runs in your shell)
          wf ? why did it fail                         (right after a command fails)
          npm test 2>&1 | wf ?
          eval "$(windfall init zsh)"

        """

    /// Focused help for `windfall explain --help`.
    public static let explainHelp = """
        windfall explain: explain a command without running it, or diagnose output.

        Usage:
          wf explain COMMAND                 explain what COMMAND does and show its risk
                                             (no quotes needed after wf explain)
          windfall explain "COMMAND"         the same from any shell or script
          wf explain                         explain what the last command printed (same as wf ?)
          make 2>&1 | windfall explain make  diagnose piped output from COMMAND
          windfall explain --brief "COMMAND" two-line summary (used by Ctrl-G)

        Options:
          --remote, --cloud    use the configured remote provider
          --brief              at most two lines
          --verbose, -v        show every attempt
          --help, -h           print this help

        """

    /// Focused help for `windfall eval --help` and `windfall eval help`.
    public static let evalHelp = """
        windfall eval: run the eval set through the agent.

        Commands run only with --grader exec|both, inside the Seatbelt sandbox
        (or throwaway Tart VM clones when --vm is also given).

        Usage:
          windfall eval [options]
          windfall eval --compare BASELINE.json CANDIDATE.json [--allow-subset] [--json]
          windfall eval --regrade RUNFILE.json [--grader regex|exec|both] [--vm]
          windfall eval --grader-check [--file PATH] [--vm]
          windfall eval --case-check --file PATH [--against PATH] [--gates LIST] [--tldr DIR] [--vm]
          windfall eval --oracle-report RUNFILE.json [--json]

        Eval options:
          --file PATH          eval file (default Evals/dev.jsonl; with --split test,
                               Evals/test.jsonl). Give it more than once to run several
                               files together: ids must be unique across them, and the
                               report adds pass rates per file
          --split dev|test     run one split only (cases without a split count as dev)
          --slice NAME         run cases tagged with one slice only; with --compare,
                               compare only those cases
          --category C         run one category only
          --limit N            run at most N cases
          --config FILE        EvalConfig JSON: examples, promptVariant, promptFile,
                               exampleTemplateFile, retryTemplateFile, synonymFile, listing,
                               synonyms, bm25, retry, sampling, escalation, remoteRecord,
                               remoteReplay, remoteProfiles, fixture, perturbSeed, features,
                               samples
          --perturb K          K runs; run 0 is the pinned prompt, the others perturb folder
                               name, listing order and example order from the config's seed
          --samples K          oracle@k: after the greedy run, K more full agent runs of each
                               command case on run 0's context with random sampling, each
                               graded like the greedy proposal; the run file and the report
                               add the oracle@k measures (not with --perturb above 1)
          --temperature T      with --samples: the samples' temperature (default the model's)
          --top-p P            with --samples: sample from the smallest set of tokens whose
                               probability reaches P (default 1, every token)
          --seeds LIST         with --samples: one seed per sample, such as 1-5 or 1,3,7
                               (default 1 to K). The config's samples key does the same
          --oracle-report RUN  recompute the oracle@k measures from a run file made with
                               --samples, without the model
          --cache [DIR]        replay model answers from DIR when nothing that shapes them
                               changed (default .cache next to the eval file, gitignored)
          --trace FILE         also write the per-attempt trace to FILE
          --label NAME         add NAME to the run file name
          --max-p90 SECONDS    exit 3 when live p90 latency is above SECONDS (budget: 3);
                               not with --cache
          --compare A B        compare two run files: pass-rate changes, exact McNemar,
                               changed commands, stable-case regressions; exit 3 on a
                               stable-case regression, a significant drop or missing cases
          --allow-subset       with --compare, accept a candidate with fewer cases
          --json               print the run or comparison as JSON
          --retrieval          score the retrieved examples only, without the model
          --grader G           regex (default), exec or both. exec runs the final command
                               and the case's references in clones of two fixture variants
                               under the sandbox and decides the verdict where it can;
                               both keeps the regex verdict and lists every disagreement
          --regrade RUNFILE    grade the commands stored in a run file again, without the
                               model, and write a new run file next to it (--grader
                               defaults to both)
          --grader-check       check the exec grader on the eval file: each reference
                               repeats, other references match the first, "true" fails,
                               every nearMiss fails and every alsoCorrect passes; exit 3
                               when a check fails
          --case-check         run the per-case gates of the roadmap items 8 and 9
                               pre-registration on the --file cases, without the model:
                               shape, G1 to G8, R1, T1 (traps), F1 (fix), A1 to A3 (answers);
                               exit 3 when a case fails or a gate could not run
          --against PATH       with --case-check: G8 also compares requests with this
                               case file (repeatable)
          --gates G1,G2,G3     with --case-check: run only these gates (shape always runs);
                               G1,G2,G3 needs no execution, for drafting
          --tldr DIR           with --case-check: the tldr checkout whose library-side
                               descriptions G8 reads (default ~/.windfall/tldr/9b9b9f1c)
          --vm                 with --grader exec|both, --regrade, --grader-check or
                               --case-check: also judge the cases marked executeIn "vm" in
                               throwaway clones of the macOS VM in ~/.windfall/vm/config.json
                               (at most two at once); without it they keep their regex verdict

        Every run writes a run file and a trace to runs/ next to the eval file
        (Evals/runs/ by default, gitignored) and prints both paths.

        """

    /// What a bare `wf` or `windfall` prints: the few lines needed to keep going.
    public static let short = """
        wf request words...     propose a command; Enter runs it in this shell
        Ctrl-G                  with a request typed: put the command in the prompt;
                                on an empty prompt: fix or explain the last command
        wf ?                    explain what the last command printed
        wf ? why did it fail    ask about the last output
        wf explain COMMAND      explain a command without running it

        First time in zsh: eval "$(windfall init zsh)"
        windfall --help for everything.

        """

    /// The extra help windfall-lab prints after `text`.
    public static let labText = """

        windfall-lab: the same commands on a local stand-in model exported to Core AI.

        Lab options:
          --model DIR          a Core AI export folder (uv run coreai.llm.export ...);
                               without it windfall-lab uses the system model like windfall
          --emulate MODE       the AFM window to emulate: core3 (4096 tokens, budget
                               2800, the default), core-advanced (8192, budget 6896) or
                               none (the export's own window)
          --reasoning MODE     off (the default: no reasoning, like AFM 3 Core) or model
                               (the chat template's default)

        Lab commands:
          windfall-lab --model DIR tokens TRACE.jsonl
                               count a trace's prompts with the stand-in's tokenizer and
                               compare them with the counts the trace recorded

        Examples:
          windfall-lab --model ~/.windfall/models/qwen3-4b eval --emulate core3
          windfall-lab --model ~/.windfall/models/qwen3-4b "list the 5 largest files here"

        """
}
