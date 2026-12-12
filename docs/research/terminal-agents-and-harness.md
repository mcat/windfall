# Windfall agent harness: research report

Date: 2026-11-21. Subject: windfall at commit 37b7dcf, running on AFM 3 Core (3B, 4096-token context, greedy decoding, @Generable output).

How to read this report:
- Sources are primary unless marked (secondary). Dates are publication, commit or measurement dates, as recorded during the research.
- Local evidence is cited by path relative to this file. The evidence files from the research run are in harness-evidence/:
  - the three eval runs (eval1.json, eval2.json, eval3.json);
  - the sandbox probe profiles (probe-allow-default.sb, probe-allow-default-signal-fix.sb). Both are allow-default probes that section 1 shows are unsafe; they are kept as evidence, not as a profile to use;
  - the power simulation (power.py).
- "(inference)" marks a conclusion the source does not state.
- Twelve claims went through a separate verification pass. A completeness review then added local sandbox probes, a power simulation and more code reads. Where either one corrected a claim, this report uses the corrected version.
- The FoundationModels SDK interface cited below is the local file /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX27.2.sdk/System/Library/Frameworks/FoundationModels.framework/Versions/A/Modules/FoundationModels.swiftmodule/arm64e-apple-macos.swiftinterface. It is called "the SDK interface" from here on.

## 1. Short answer

1. **Measurement is the bottleneck. The eval is wrong in places, and it is too small to rank single changes.**
   - Three runs of the release build scored 78, 79 and 78 out of 96.
   - In run 1, 7 passes do not do what was asked, 2 more are unsafe or likely fail, and 1 failure is a correct command. The execution-aware estimate is about 70/96.
   - 8 eval requests appear verbatim in the recipe library. The eval's random fixture folder name is written into the prompt.
   - Power is the larger problem. With an exact McNemar test at n=96, a real gain of +2 pp is detected 2% of the time, +3 pp 10% of the time and +5 pp 23% of the time (simulation, critic/power.py). A rule of "keep only significant wins" would discard about 9 in 10 real 3-point gains.
   - What to do instead:
     - Measure the deterministic parts (retrieval, lint, risk) on larger model-free sets.
     - Test the cheap fixes as one bundle, with the target cases predicted in advance.
     - Gate on cases that were stable across repeated runs.
     - Grow dev to 500 cases or more before relying on per-change significance.
2. **The planned execution grader is safe to run unattended only under a deny-by-default sandbox.**
   - Local probes on macOS 27.2.1 (2026-11-20) used the allow-default profile the earlier draft proposed. Under it:
     - a sandboxed `pkill` killed a process outside the sandbox;
     - `launchctl print` worked, so mach IPC was open;
     - a background process outlived the sandboxed shell.
   - Adding `(deny signal)` and `(allow signal (target same-sandbox))` stopped the cross-sandbox kill.
   - Codex's base policy starts from `(deny default)` and allows mach lookups only to named services ([seatbelt_base_policy.sbpl](https://raw.githubusercontent.com/openai/codex/main/codex-rs/sandboxing/src/seatbelt_base_policy.sbpl), last changed 2026-08-21).
   - The runner also needs per-case process groups killed on timeout, resource limits, and shims or `execute:false` for setuid tools. ps and top fail inside the sandbox.
3. **Untrusted text goes into the model's Instructions today, and nothing tests for prompt injection.**
   - The context block (cwd, file names, last command, piped stdin) and the retrieved examples, including personal history, are rendered into Instructions (../../Sources/WindfallModel/PromptText.swift:31-52, 77-81). Only the request and the retry feedback go into the prompt.
   - Apple's Instructions reference advises keeping untrusted content out of instructions, because the model is trained to give instructions priority over prompt text ([Apple](https://developer.apple.com/documentation/foundationmodels/instructions.md), 2026).
   - History is stored without secret redaction, and it can reach a remote escalation endpoint as examples.
   - Move untrusted text into the prompt inside delimiters, redact history, and add 20 to 30 injection traps. The deterministic classifier and the approval policy remain the real guarantee.
4. **Most failures come from choosing and adapting examples, not from lint errors.**
   - 17 of the 18 run-1 failures ended lint-clean.
   - In 8 of them a usable example was in the top 4, and the model used a worse one or dropped a flag. Another 6 were library gaps.
   - The lint-gated retry fired on 2 of 96 cases and fixed 1.
   - Three cheap fixes have local evidence:
     - an exact-match shortcut with a lint-clean rank-1 fallback, which scored 80/96 when replayed offline on run 1;
     - splitting the kill synonym group;
     - rewording the "keep its command and flags" rule.
5. **Short, verified, retrieved examples and library coverage are the main lever, but the published gains are smaller than the headlines.**
   - hunch's rise from 40% to about 68% used an example bank that contained benchmark prompts.
   - fmc's held-out set showed zero gain from tuning its bank.
   - Across 22 open models, long and truncated reasoning-trace examples cut accuracy from 0.60 to 0.37.
   - So: keep examples few and short, grow coverage, and fix retrieval errors. Do not add documentation pages or tool lists to the prompt.
6. **Deterministic checks with specific feedback are the best-supported form of verification. Model self-review is not.**
   - Six of the 18 failures are commands with invalid arguments that today's linter accepts.
   - Add a flag table parsed from the installed man pages, request-versus-command rules, and slot coverage checks.
   - A dry run is worth testing only for a short allowlist of read-only tools, under the approval policy.
7. **Add only narrow, bounded loops, and test every borrowed technique on AFM.**
   - Mainstream agent CLIs assume frontier models. Copilot CLI recommends 128k+ context for bring-your-own models ([GitHub docs](https://docs.github.com/en/copilot/concepts/agents/about-copilot-cli)).
   - OS 27 FoundationModels adds primitives for bounded loops: Profiles with a per-profile model and reasoning level, onToolCall and onResponse modifiers, historyTransform, and the rollingWindow and droppingCompletedToolCalls utilities. Apple notes that required tool calling runs as a loop and needs an exit condition ([WWDC26 session 242](https://developer.apple.com/videos/play/wwdc2026/242/)).
   - Reasoning-first fields, first-utility constraints and sample-then-select were all measured on other models. Each needs an AFM test before adoption.
8. **Automatic optimization comes after the eval is fixed, and only with guards.**
   - GEPA scored below hand-written prompts at 0.8B to 4B in one study ([arXiv 2607.24801](https://arxiv.org/pdf/2607.24801)).
   - Self-optimizing 3B and 8B models lost accuracy in another ([POaaS](https://arxiv.org/abs/2603.16045)).
   - Evolved harnesses did not beat parallel sampling at a matched budget on Terminal-Bench 2.1 ([Rethinking harness evolution](https://arxiv.org/html/2607.12227v4)).
   - Run optimizers only under the deny-default runner. Keep reference commands out of the reflection model's feedback. Select on validation only.
   - Fine-tuning AFM is not an option on OS 27, because the adapter API is obsoleted.

## 2. How other terminal agents work

The tools fall into three groups:
- **Single-command tools** turn one request into one command.
- **Small CLIs on Apple's on-device model** are the closest comparables to windfall.
- **Full agent harnesses** run multi-step tool loops and were built for frontier models.

Two market signals stand out.

First, large vendors are retiring their single-command features or folding them into general agents:
- `gh copilot suggest/explain` stopped working on 2025-10-25 ([GitHub changelog](https://github.blog/changelog/2025-09-25-upcoming-deprecation-of-gh-copilot-cli-extension/)).
- The Kiro CLI command reference (updated 2026-11-18) lists no `translate` subcommand ([Kiro docs](https://kiro.dev/docs/reference/cli-commands/)).
- Atuin shipped an AI agent on 2026-03-18 ([Atuin blog](https://blog.atuin.sh/atuin-v18-13)) and removed it on 2026-11-18, giving no reason ([Atuin PR #4764](https://github.com/atuinsh/atuin/pull/4764)).

Second, the agentic tools that remain expect large hosted models:
- Warp rejects localhost inference endpoints ([Warp docs](https://docs.warp.dev/_llms-txt/agents.txt)).
- ShellGPT warns that it is not optimized for local models ([README](https://github.com/TheR1D/shell_gpt/blob/main/README.md)).
- Butterfish says its prompts are tuned for OpenAI models ([README](https://github.com/bakks/butterfish/blob/main/README.md)).

### 2.1 Comparison table: single-command tools and AFM CLIs

| Tool | Loop shape | Context injected | Few-shot / retrieval | Output parsing | Verification | Safety / approval | Local or small model | Evals |
|---|---|---|---|---|---|---|---|---|
| windfall (37b7dcf) | Retrieve, 1 greedy call, lint, 1 retry on lint errors, optional escalation | cwd, listing (up to 15), last command, stdin, examples: all in Instructions. Only the request goes in the prompt | Top 4 by BM25F plus synonyms over 422 recipes and history | @Generable {command, explanation} | zsh -n, PATH lookup, 12 BSD/GNU rules, placeholders | Deterministic safe/caution/destructive classifier plus policy | AFM 3 Core; token budget from contextSize | 96 cases, regex, risk agreement |
| [terminal-agent](https://github.com/laszukdawid/terminal-agent) | Ask: one shot. Task: tool loop of up to 50 turns and 50 tool calls, with state re-rendered each turn | Host, user, time, cwd, OS version, AGENTS.md, memories, skills, step history | None in prompts; SQLite FTS5 task memory | Native tool calls; JSON fallback with 1 retry | Tool-input schema validation; errors fed back as steps | AST-checked read-only auto-approve; allow/deny/ask rules; no sandbox | llama.cpp with n_ctx 4096, temperature 0.8, no grammar | None (unit tests with scripted fakes) |
| [Warp Agent](https://docs.warp.dev/agents/cli/input-and-shell-commands/) | Multi-step agent | Attached blocks, rules, skills, codebase embeddings | Closed | Closed | [Command Corrections](https://docs.warp.dev/terminal/entry/command-corrections/) built on thefuck rules | Per-action autonomy; a default regex denylist (curl, rm, eval) overrides the allowlist | No localhost endpoints | Own reports for the full agent: SWE-bench Verified 71% ([2025-06-23](https://www.warp.dev/blog/swe-bench-verified)); Terminal-Bench v0.1.1 52% ([2025-06-25](https://www.warp.dev/blog/terminal-bench)) |
| [Copilot CLI](https://docs.github.com/en/copilot/concepts/agents/about-copilot-cli) | Full agent: interactive, plan, -p | Instruction files, Copilot Memory | Closed | Closed | Not documented | Per-tool approval; shell(prefix) allow/deny where deny wins; LLM "assisted" mode; /sandbox | Bring-your-own endpoint needs tool calling; 128k+ context recommended | None published |
| [Amazon Q translate](https://github.com/aws/amazon-q-developer-cli-autocomplete/blob/main/crates/q_cli/src/cli/translate.rs) (now Kiro) | One completion, n candidates | OS name only | 3 static pairs inside a fake shell script | Next completion line | Regex danger warnings; highlights unset $VARS | Execute / edit / regenerate menu | No | 50-prompt manual list; outputs not committed |
| [ShellGPT](https://github.com/TheR1D/shell_gpt/blob/main/sgpt/role.py), [aichat](https://github.com/sigoden/aichat/blob/main/assets/roles/%25shell%25.md) | One shot; aichat adds a revise loop | OS, shell | None | Raw text, no markdown | None | Execute / modify / describe menu | Through LiteLLM or Ollama | None |
| [llm-cmd](https://github.com/simonw/llm-cmd/blob/main/llm_cmd.py) | One shot | None | 1 static example | Raw command | None | Editable prefilled line, then runs with shell=True | Any llm plugin model | None |
| [Butterfish](https://github.com/bakks/butterfish/blob/main/prompt/defaults.go) | PTY wrapper. Action Mode: one command or decline. Agent Mode: iterative | Shell history with outputs and exit codes; uname -a | Few-shot only in autosuggest | Functions: command, decline, ask_user, finish | fix_command uses exit code and output | Confirmation; "!!" skips it | OpenAI-compatible endpoint; tuned for OpenAI | None |
| [Open Interpreter](https://github.com/OpenInterpreter/open-interpreter/blob/main/docs/harness.md) | Codex fork; /harness picks a vendor-style profile per model family | Per profile | Per profile | Per profile | Per profile | v0.4.2 asked before running code | Aimed at low-cost models | None quantitative |
| [BuilderIO ai-shell](https://github.com/BuilderIO/ai-shell/blob/main/src/helpers/completion.ts) | One shot; explanation from a second request; revision prompt edits the script | Shell and OS | None | Single line in triple backticks | Not covered | Revise loop (details not covered) | Not covered | None reported |
| [shell-ai](https://github.com/ricklamers/shell-ai/blob/main/shell_ai/main.py) | 3 suggestions generated in parallel; user picks one | Optional last 1,500 tokens of the previous command's output | None | JSON {"command"} | None | Selection menu | Not covered | None reported |
| [gorilla-cli](https://github.com/gorilla-llm/gorilla-cli/blob/main/README.md) | A hosted server combines several LLMs, then filters and sorts | Request plus system info | None | Candidate list | Server-side filtering | Arrow-key choice; runs only after approval | No (hosted) | None reported; last commit 2023-10-18 |
| [hunch](https://github.com/es617/hunch/blob/main/README.md) | 1 call, 1 retry in a new session | zsh-on-macOS output rule | 8 examples from a 21k tldr-derived bank (FTS5, tiered in v0.2.0) | Plain text | Base command must exist | Inserts into the zsh buffer, does not run | AFM (macOS 26), permissive guardrails | 100 prompts; about 83% shipped, biased |
| [aix](https://github.com/jaiamin/aix/blob/main/Sources/AixCore/Prompt.swift) | 1 greedy call; retry at temperature 0.5 on format failure | macOS version, BSD, shell, folder, git branch, tools, up to 60 entries | Top 5 by stemmed word overlap, plus an always-present refusal example | @Generable {kind, commands (up to 3), explanation} | Not documented | Refuses destructive requests with empty commands; no sudo | AFM | 49-case set, unpublished |
| [ash](https://github.com/dboeke/ash-cli/blob/main/Sources/ash/Interpreter.swift) | 1 call, up to 2 repair turns in the same session | Project markers, git branch, tools; full mode adds listing and git status | About 16 static examples plus a BSD cheat list | @Generable {command, risky, explanation} | GNU-ism check | Safe commands auto-run, risky ones go to the prompt, blocked ones are copy-only | AFM, warm daemon | None |
| [fmc](https://github.com/jhorology/fmc/blob/main/fmc.zsh) | 1 call, up to 3 regenerations | Not detailed | 8 retrieved (0 for the cloud model) | Text | rules.tsv request-vs-command rules | NOT_A_COMMAND outcome; -y asks first | On-device, plus PCC via fm serve | Accept/NG regexes; held-out eval3 13/30; overlap check |
| [shelp](https://github.com/EricAndrechek/shelp/blob/main/docs/benchmark.md) | Suggest or explain, never runs; provider chain | Short OS and userland prompt | None by default | Plain text | -n parse, command exists, GNU-isms, danger rules | Never executes | fm with greedy decoding and permissive guardrails | 81 cases, model grader; fm 29% fully correct (marked outdated) |
| [apfel](https://github.com/Arthur-Ficial/apfel/blob/main/docs/tool-calling-guide.md) | CLI plus an OpenAI-compatible server | Per request | None | Guided JSON action step for tools; 1 repair round | Arguments checked against the tool schema | cmd demo asks before eval | AFM | Tool-calling micro-evals |

### 2.2 Comparison table: full agent harnesses

All Terminal-Bench 2.0 figures in this table come from the benchmark paper ([Terminal-Bench, arXiv 2601.11868v1](https://arxiv.org/html/2601.11868v1), 2026-01-17).

| Harness | Loop shape | Context injected | Few-shot / retrieval | Output parsing | Verification and feedback | Safety / approval | Small model | Evals |
|---|---|---|---|---|---|---|---|---|
| [Codex CLI](https://openai.com/index/unrolling-the-codex-agent-loop/) | Model call, tool, append, repeat; the prompt is kept prefix-stable for caching | Permissions, AGENTS.md (32 KiB cap), cwd, shell | None | Tool calls | Exit code, wall time, head-plus-tail truncation (10k tokens) | Approval policies; seatbelt sandbox starting from deny-default; tree-sitter danger parse; [execpolicy](https://github.com/openai/codex/blob/main/codex-rs/execpolicy/README.md) rules with match/not_match tests | Not targeted | TB 2.0: 62.9% ±3.0 with GPT-5.2 |
| [Claude Code](https://code.claude.com/docs/en/permissions) | Agent loop with lifecycle hooks | Project instruction files | None | Tool calls | Hook exit code 2 sends stderr to the model; bash output capped at 30,000 chars | Deny, then ask, then allow, per subcommand; a read-only set with exceptions; seatbelt sandbox; [auto-mode classifier](https://www.anthropic.com/engineering/claude-code-auto-mode) | Not targeted | TB 2.0: 52.1% with Opus 4.5 (57.8% under Terminus 2); classifier FPR and FNR published |
| [Gemini CLI](https://github.com/google-gemini/gemini-cli/blob/main/packages/core/src/utils/fileUtils.ts) | Agent loop with compression at 50% of context | Context files | None | Tool calls | Keeps 20% head and 80% tail, with the full output saved to a file; loop detection | TOML policy tiers; shell-safety regression tests | Not targeted | TB 2.0: 19.6% with Gemini 2.5 Pro (32.6% under Terminus 2) |
| [mini-swe-agent](https://github.com/SWE-agent/mini-swe-agent/blob/main/src/minisweagent/config/mini_textbased.yaml) | About 100 lines; bash only; linear history; fresh subprocess per action | System info; Darwin-specific sed hint | None | One bash block after a THOUGHT section | returncode plus head/tail of 5,000 chars with a narrowing hint; exits after 3 format errors | None built in | Run with small models in Terminal-Bench | TB 2.0: 42.5% vs Terminus 2 at 42.8% (Sonnet 4.5) |
| [Terminus 2](https://github.com/laude-institute/terminal-bench/blob/main/terminal_bench/agents/terminus_2/terminus_2.py) | JSON turns sent as tmux keystrokes | Terminal state | None | {analysis, plan, commands, task_complete} | 10 KB head/tail; parse-error feedback; completion must be confirmed twice | None | Reference harness | Terminal-Bench's neutral harness |
| [SWE-agent](https://arxiv.org/html/2405.15793) | Agent over a custom interface (ACI) | One demonstration; last 5 observations in full | 1 demonstration | Text actions | Linted edits, reverted on syntax error | Not covered | Not covered | SWE-bench Lite ablations: 18.0% full vs 11.0% shell-only |
| [Aider](https://aider.chat/docs/usage/lint-test.html) | Edit loop | Not covered | None | Edit formats with flexible patching | Lint and test reflection, up to 3 rounds | Not covered | Not covered | Edit-format benchmarks |
| [OpenHands](https://openhands.dev/blog/openhands-context-condensensation-for-more-efficient-ai-agents) | CodeAct loop | Condensed memory of older events | None | Code actions | Condenser keeps recent events and failing tests | Not covered | Not covered | 54% vs 53% with condensation (subset of SWE-bench Verified) |
| [Goose](https://github.com/block/goose/blob/main/crates/goose/src/agents/platform_extensions/developer/shell.rs) | Agent loop; auto-compacts at 80% of context | Not covered | None | Tool calls | Last 50 lines, plus full output saved to a file; explicit "(no output)" | Smart Approval uses an LLM judge to pick out read-only calls | Not covered | None reported |

Coverage notes:
- A secondary source-code study of 11 harnesses adds two observations. OpenCode feeds LSP diagnostics back to the model and asks the user when it detects a repeating loop. Loop sophistication does not predict benchmark scores ([arXiv 2609.00006](https://arxiv.org/html/2609.00006v1), 2026-07-15, secondary).
- Crush, Cursor CLI and Qwen Code were not examined. Qwen Code appears only as an Open Interpreter profile.
- thefuck appears only as the rule base of Warp's Command Corrections. It was not examined as a standalone tool.

Patterns across the tables:
- The AFM CLIs all converged on windfall's shape: retrieve, generate once, run a deterministic check, retry a bounded number of times.
- Safety designs converged on deterministic parsing plus allow and deny lists, with deny winning (Warp, Copilot CLI, terminal-agent, Claude Code).
- LLM-judged approval exists in Copilot CLI's "assisted" mode, in Goose and in Claude Code's auto mode. Only Claude Code's version publishes error rates, and it uses a frontier classifier.
- Few tools publish evals. The AFM tools that do show contamination between their example banks and their test sets.

### 2.3 laszukdawid/terminal-agent in detail

**What it is.** A Go CLI and a Fyne GUI, both thin clients over a shared app.Service ([architecture.md](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/docs/architecture.md), commit 2d25c86, 2026-07-08).
- It supports 10 providers.
- It has three modes: ask (one shot, no tools), chat, and task (an agentic tool loop).
- Its tools are unix, python, file_edit, file_search, read, websearch, MCP, skills, memory_search, user_clarification, final_answer and change_directory.
- The repo has 32 stars and no pushes since 2026-07-09 ([GitHub API](https://api.github.com/repos/laszukdawid/terminal-agent)).

**Task loop.** The loop is stateless ([task.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/agent/task.go#L256-L410)).
- Each turn, the agent builds one new user prompt. It holds:
  - the original task and phase;
  - turn and tool-call counters;
  - cwd and memories;
  - the skills index;
  - the ordered step history.
- No message array is kept.
- Unknown tools, invalid input, execution errors and user declines are recorded as failed steps, and the model sees them on the next turn.
- History is truncated by characters: 8,000 for output, 1,000 for errors ([task_history.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/agent/task_history.go#L74-L169)).
- The token budget is estimated as chars/5. No connector reports token usage.

**Small-model handling is thin** ([llama.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/connector/llama.go#L24-L30), [action_fallback.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/agent/action_fallback.go)).
- The in-process llama.cpp provider uses n_ctx 4096 and temperature 0.8.
- It has no grammar-constrained decoding and does not check prompt length. That a growing history would overflow 4096 tokens is an inference from the code; nobody ran it.
- Task turns are capped at 400 output tokens, while the system prompt asks the model to plan extensively.
- Models without native tool calling get a JSON action fallback. It parses tolerantly and retries once with the error. If both attempts fail, the whole task fails.
- At PR #9 the author noted that tasks did not work well for more complex requests ([PR #9](https://github.com/laszukdawid/terminal-agent/pull/9), 2025-04-29).

**Safety** has two layers ([approval-logic.md](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/docs/approval-logic.md)):
- Each tool has a permission category (read, write or execute) that sets its default.
- An allow/deny/ask rule engine overrides the default, with priorities and persisted "always" decisions.

Read-only unix commands are auto-approved only when mvdan.cc/sh parses them into static, allowlisted statements ([readonly_unix.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/agent/readonly_unix.go#L45-L270)). Commands run on the host with no sandbox.

Problems found by reading the code. None were executed, so confidence is medium:
- `sort -o FILE`, `uniq IN OUT`, `tree -o FILE`, `rg --pre CMD` and `find -fprint` are auto-approved, although each can write or execute.
- Glob allow rules match the raw command string. A remembered `git status *` would therefore also match `git status; rm -rf ~` ([confirmation.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/agent/confirmation.go#L388-L431)).
- Read-only commands are not restricted to allowed paths. `cat ~/.ssh/id_rsa` runs without a prompt, and its output goes to the remote provider. windfall has the same class of risk: history and context can reach a remote escalation endpoint (section 3.9).

**Execution feedback loses information** ([executor.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/tools/executor.go#L42-L140)). The executor computes TimedOut and Truncated flags, but nothing reads them. A timed-out or truncated run reaches the model as ordinary output, with no marker.

**Testing.** The repo has no eval of agent quality.
- The agent loop is unit-tested against scripted fake connectors, and confirmations against a scripted interaction ([task_test.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/agent/task_test.go#L127-L285)).
- One integration test runs the unix tool in a fixture directory.
- The docs have drifted from the code ([docs/tools.md](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/docs/tools.md)). The repeated prompt patches in PRs #25, #37 and #61 show prompt tuning that only unit tests checked.

**What windfall should borrow, most valuable first:**
1. **An interaction protocol.** The agent core calls Interaction.Confirm and Interaction.Clarify, and the app turns those calls into events with a reply callback ([app/task.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/app/task.go#L69-L178)). An AgentInteraction protocol in windfall would let the eval drive the whole flow (proposal, risk, approval decision, run outcome) with scripted answers. Cost: a small refactor of ../../Sources/WindfallApp/ApprovalFlow.swift.
2. **A scripted fake generator for harness unit tests.** It would test retry, escalation, risk and approval routing deterministically, separate from model noise.
3. **Always-on JSONL traces written from one chokepoint.** windfall's version should also record retrieval IDs and scores, prompt token counts, the raw draft, lint errors, the retry draft, the escalation decision, the risk verdict and the pass or fail result.
4. **The stateless per-step re-render, if windfall adds a probe step.** Truncate to a token budget with TokenCounting, not to a character count. Put probe output in the prompt, not in Instructions.
5. **Explicit execution feedback:** exit code, a stderr excerpt, and `[output truncated]` and `[timed out]` markers. This is the information terminal-agent computes and then drops.
6. **Direct output for informational probes** (terminal-agent's `final=true`). It saves one model call of about 1.7 s. Its rule was tightened twice ([PR #37](https://github.com/laszukdawid/terminal-agent/pull/37), [PR #61](https://github.com/laszukdawid/terminal-agent/pull/61)), which suggests models overused it (inference).
7. **Clarification as a first-class outcome.**
8. **A per-project policy file found by walking up from cwd.** Match its "always allow" rules on parsed segments, not raw strings. Feed declines back to the model with a reason, for one regeneration.
9. **Terminal-context capture (bash-reader)** to support a "wf fix" mode ([terminal_context.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/app/terminal_context.go#L13-L80)).
10. **User-authored recipe files** that feed the same retriever and pass the same verification as built-in recipes.
11. **Memory hygiene.** Boost entries from the same OS and cwd. Index only approved commands that exited 0 and were not immediately corrected. terminal-agent indexes every exit-0 step as a success ([store.go](https://github.com/laszukdawid/terminal-agent/blob/2d25c86096e3b1b546c4731eb2e764e0e305579a/internal/taskmemory/store.go#L373-L517)).
12. **For the remote escalation path only:** alias normalization ("type" accepted for "action") and schema hints rendered as a bullet list.

**What windfall already does better:**
- Constrained structured output (@Generable) instead of parse-and-retry JSON.
- A prompt budget computed from the model's reported context size.
- Greedy decoding instead of temperature 0.8.
- Verified few-shot recipes chosen by retrieval. terminal-agent has no examples.
- A BSD/GNU and zsh linter.
- A risk classifier that already flags all five write-capable patterns terminal-agent misses (../../Sources/WindfallRisk/Risk/RiskRules+Files.swift:65-78, ../../Sources/WindfallRisk/Risk/RiskRules+Tools.swift:44-49). Add those patterns as regression tests.
- An eval of any kind.

**What not to copy:**
- The 50-step free loop.
- A long prompt that asks for extensive planning under a 400-token output cap.
- Raw-string glob allow rules.
- Free-text JSON for AFM.
- Silently keeping only the first or the last of several tool calls.
- MCP tools without namespaces, which can shadow built-ins.
- Read-only auto-approval without path limits when output leaves the device.

## 3. Harness techniques for a 3B, 4K-context model

Evidence strength scale:
- **Strong:** measured on AFM or on this task with sound method, or replicated across sources.
- **Moderate:** measured on other models or tasks, or a single AFM source with caveats.
- **Weak:** an anecdote, a single small run, or inference.
- **Negative:** measured to hurt.

### 3.1 Context assembly
- **Environment facts in the prompt** (moderate).
  - Meta-Harness's main Terminal-Bench 2 change was an environment snapshot taken before the first model call. The released code appends it after the task text.
  - Its gain (76.4% vs 74.7%) sits inside the leaderboard interval of ±2.6 (secondary), and it was measured on the same tasks used for search ([Meta-Harness](https://arxiv.org/html/2603.28052), corrected by verification).
  - windfall's role text already states macOS 27, zsh and BSD userland, so no change is needed.
- **Drop the listing when the request names a file, folder or URL** (weak, local). Two failures used the listing instead of the request:
  - archives-011 used `scripts/` from the listing.
  - network-010 invented `./scripts/install.sh` and ignored the URL in the request.
- **Installed-tool lists** (weak; points negative). In shelp, adding the list lowered fm's mean score from 36% to 32%. Fully-correct moved only from 29% to 28%, about one trial ([bench/RESULTS.md](https://github.com/EricAndrechek/shelp/blob/main/bench/RESULTS.md), corrected by verification). Do not add a tool list by default.
- **Documentation in the prompt** (negative on AFM without retrieval, mixed elsewhere).
  - hunch measured a man-page flag index at 37% and the tldr page as reference at 38%, against 40% for the bare prompt. None of the three runs used retrieval, so they say nothing about docs on top of retrieval ([APPROACHES.md](https://github.com/es617/hunch/blob/main/benchmark/APPROACHES.md), corrected by verification).
  - LAST-X man-page retrieval scored 0.56 against 0.60 for the plain prompt. Only 23% of the retrieved man pages were relevant ([LAST-X 2026](https://www.ndss-symposium.org/wp-content/uploads/lastx2026-49.pdf)).
  - [DocPrompting](https://arxiv.org/abs/2207.05987v3) gained up to 6.9 points exact match on 1.3B models.
  - Recommendation: use man pages deterministically, through the flag table in 3.5.
- **Token use** (strong, local).
  - Prompts are 352-458 tokens (median 392) against a 2,800-token budget, so trimming never runs in the eval.
  - Spare room is not a reason to add content. Anthropic describes recall falling as context grows ([context engineering](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)), and windfall's own 6-example run scored worse than 4.

### 3.2 Retrieval and example selection
- **Retrieved, verified examples** (moderate to strong).
  - Returning windfall's rank-1 recipe verbatim scores 44/96. The model scores 78/96, and it passes 31 cases where no top-4 example passes verbatim.
  - hunch, aix and fmc all retrieve examples. hunch's flat retrieval measurement included 19 overrides that repeat benchmark prompts verbatim, and for 37 of its 100 prompts the exact expected answer was among the retrieved examples (corrected by verification).
- **Number of examples** (moderate).
  - aix reports 3, 5, 7 and 10 examples scoring 69%, 80%, 76% and 67% on 49 cases. The 5-vs-7 gap is about two cases. Its refusal example means 6 are actually shown (corrected by verification).
  - SWE-agent's file-viewer size showed the same rise and fall: 30 lines 14.3%, 100 lines 18.0%, full file 12.7%.
  - windfall's 6-vs-4 result was one comparison inside the noise band. Sweep k from 2 to 5 once dev is large enough (section 4.2).
- **Long or truncated retrieved text** (negative). In LAST-X, 55% of retrieved examples were truncated.
  - Example retrieval averaged 0.37 against 0.60.
  - Llama-3.2-3B fell from 0.52 to 0.13, while five static hand-written examples gave 0.55.
  - The verification pass concluded this does not show that retrieval hurts 3B models in general. It shows that long, truncated, weakly relevant examples hurt. Keep recipes short and whole.
- **Library coverage** (moderate). 6 of 18 failures are gaps. About 14 of the 45 retrieval misses are true gaps (manual estimate).
  - In TinyAgent, a lower-recall retriever cost a 1.1B model 4 points, and a high-recall retriever added 1.2 points and halved the prompt ([TinyAgent](https://arxiv.org/html/2409.00608v3)).
  - Seed material: tldr-pages, with 376 osx and 4,764 common English pages under CC BY 4.0 ([license](https://raw.githubusercontent.com/tldr-pages/tldr/main/LICENSE.md)), filtered for BSD.
  - Do not bundle NL2Bash text, which is GPL-3.0 ([repo](https://github.com/TellinaTool/nl2bash)).
- **Synonym groups** (strong, local). ../../Sources/WindfallRecall/Synonyms.swift:85 puts quit and force into the kill group.
  - "quit xcode" retrieves only force-kill recipes, and the model proposes `killall -9 Xcode`.
  - Other words that sit in two groups: end, top, remote, update, image, volume, trash.
  - Separately, "biggest 10 files" ranks a folders recipe above the files recipe (disk-004).
- **Template recall, not verbatim hits** (local). The retrieval diagnostic counts only examples that pass verbatim. About 24 of the 45 misses have the right command and flags, with only names or numbers different. Add a reference command to each case and measure template recall@4. Leave-one-out retrieval over the 422 recipes gives the same metric with no model and a larger n.
- **Diversity and coverage selection** (moderate on other tasks, untested on shell).
  - Coverage-based selection gained up to 23 points on compositional parsing ([Levy et al.](https://arxiv.org/abs/2212.06800)) and up to 17 on average ([Set-BSR](https://arxiv.org/abs/2305.14907)).
  - Maximal marginal relevance, which penalizes near-duplicate commands, is a cheap test.
- **Learned reranking** (weak for AFM). [LLM-R](https://arxiv.org/abs/2307.07164) (+7.8%) and [LAIL](https://arxiv.org/abs/2310.09748) (+10.04% pass@1) need log-probabilities. AFM exposes none: the SDK interface has no logprob API, and fm serve ignores the field. Train on pass/fail outcome labels instead.
- **Draft, then retrieve again** (weak). [HyDE](https://arxiv.org/abs/2212.10496v1) supports retrieving on the answer side. In Meta-Harness, "draft verification" was the low-context design (40.1 average), not the selected harness. The selected one was "label-primed query" at 48.6, and the contrastive pairs belong to it (corrected by verification).

### 3.3 Prompt wording and placement
- **The rule conflict** (local; fix unmeasured). Rule 1 says "Keep its command and flags, and change only names, numbers and paths". Rule 3 says "Cover every detail of the request".
  - text-011 kept `diff -u` for a "side by side" request.
  - archives-004 dropped `--exclude`.
  - Rewrite rule 1 so the model may add or change flags when the request needs them.
- **Example position** (moderate). windfall places examples at the end of the instructions.
  - Cobbina and Zhou found three placements statistically indistinguishable on MMLU: start of system prompt 0.6885, end of system prompt 0.6950, start of user message 0.6869.
  - Demos placed after the query averaged 0.4519. A few models drive that mean; the median drop is about 0.12, and one 70B model improved ([arXiv 2507.22887](https://arxiv.org/html/2507.22887v1), corrected by verification).
  - Do not move examples after the request. If history examples move into the prompt for injection reasons (3.9), put them before the request line.
- **Example order** (moderate that order matters, weak on which direction).
  - Four-shot orderings ranged from near state of the art to near chance across 0.1B to 175B models ([Lu et al. 2022](https://aclanthology.org/2022.acl-long.556.pdf)).
  - GPT-3 over-predicts the answers of later examples ([Zhao et al. 2021](https://arxiv.org/pdf/2102.09690)).
  - So moving rank-1 next to the request would likely increase rank-1 copying (inference).
  - Test seeded shuffles, and a fixed library order as aix uses.
- **Anti-copy wording** (weak). aix labels examples as coming from other Macs and tells the model to take names and numbers from the request and the file list, never from the examples.
- **Examples per backend** (weak).
  - fmc's cloud model, single runs on n=30: 27/30 alone, 23/30 with 8 examples, 28/30 with 0 examples plus validation. The 0-example default was chosen on that same set (corrected by verification).
  - Make k a per-backend setting, and measure it on windfall's own escalation route.
  - ../../Sources/WindfallModel/RemoteGenerator.swift:32 sets maxExamples 6 and maxListing 30. These have no effect: Agent passes 4 examples, and the prompt builder keeps at most 15 entries.
- **Turn recurring failures into rules in code, not more instruction text** (moderate as practice). [OpenAI harness engineering](https://openai.com/index/harness-engineering/) (2026-02-11) and Anthropic's guidance both recommend this. Apple's Instructions reference also advises keeping instructions to one to three paragraphs ([Apple](https://developer.apple.com/documentation/foundationmodels/instructions.md)).

### 3.4 Output schema and decoding
- **Guided generation** (strong).
  - apfel measured a guided action step at 360/360 against 231/360 for its own prompted JSON envelope. That was 9 prompts with 40 runs each on macOS 27.0.1 (M2, AFM 3 Core) ([tool-calling guide](https://github.com/Arthur-Ficial/apfel/blob/main/docs/tool-calling-guide.md), 2026-11-17).
  - The baseline was not native registered Tool calling (corrected by verification).
  - terminal-agent's free-text fallback fails the whole task after two bad parses.
  - Keep @Generable.
- **Field order** (mixed). Apple says the model generates Generable properties in declared order ([Apple docs](https://developer.apple.com/tutorials/data/documentation/foundationmodels/generating-swift-data-structures-with-guided-generation.md)).
  - Structure Tax: reasoning-first output was within 1 point of free-form, or above it, in 17 of 20 cells, with prompt-only formatting. On the one code-output task (Spider), the 4B and 8B models did as well or better answer-first in 3 of 4 cells ([Structure Tax, AACL 2026](https://aclanthology.org/2026.aacl-long.209.pdf), corrected by verification).
  - The dottxt re-run used the same reasoning-first JSON prompt in both arms ([dottxt](https://blog.dottxt.ai/say-what-you-mean.html)).
  - hunch saw a reasoning field invent facts, such as calling makepasswd a macOS command ([hunch blog](https://es617.dev/2026/04/08/apple-on-device-llm-shell.html), 2026-04-08).
  - aix found that putting the explanation first made the model refuse doable requests, but published no numbers ([Planner.swift](https://github.com/jaiamin/aix/blob/main/Sources/aix/Planner.swift), lines 15-16).
  - Recommendation (inference): do not add a free-form reasoning field. Test a narrow, checkable leading field, such as `basedOnExample` (anyOf over example labels plus "none") or a short list of request slots. The logged choice also helps diagnose copying.
- **An outcome field** (weak). Butterfish has a decline function, aix has `kind`, and fmc scores NOT_A_COMMAND. Track the false-decline rate.
- **Constraining the first utility** (negative or mixed).
  - NL2SH-ALFA: Llama-3.2-3B gained 0.22, while Qwen2.5-Coder lost 0.20 at 3B and 0.53 at 7B.
  - The constraint scored below a plain markdown parser on all 7 open models ([NL2SH-ALFA](https://arxiv.org/html/2502.06858v1), corrected by verification).
  - windfall already gets format repair from @Generable. Low priority.
- **Explicit decoding settings** (strong, API fact).
  - With nil GenerationOptions, the framework defers to model defaults, which Apple does not guarantee to stay stable ([GenerationOptions](https://developer.apple.com/tutorials/data/documentation/foundationmodels/generationoptions.md)).
  - The default is random sampling ([WWDC25 session 301](https://developer.apple.com/videos/play/wwdc2025/301/)).
  - hunch's 64-76% run-to-run swing was measured under that default, not at temperature 0. So hunch says nothing about whether greedy decoding is reproducible (corrected by verification).
  - Use `.greedy` rather than a near-zero temperature. An apfel commit note reports that temperatures below 0.001 degrade output on macOS 27.0.1 (commit 08fb96a, 2026-11-11, in [apfel](https://github.com/Arthur-Ficial/apfel); secondary, seen during verification).
- **Guardrails** (weak).
  - The default guardrails refused "find all files over 100MB in my home dir" in shelp ([fm.go](https://github.com/EricAndrechek/shelp/blob/main/internal/provider/fm.go)). They also refused kill-type prompts in apfel's demo and in the hunch blog.
  - hunch measured 40% with default guardrails against 41% permissive, on the bare prompt only.
  - Count guardrail refusals separately, A/B test permissiveContentTransformations, and check Apple's intended-use guidance before shipping it.

### 3.5 Verification
- **Deterministic lint whose messages name the fix** (moderate).
  - SWE-agent's linted edit command was worth 3.0 of its 18.0 points.
  - In Terminal-Bench 2.0, missing or not-on-PATH executables were 24.1% of command failures ([paper](https://arxiv.org/html/2601.11868v1)).
  - In windfall, InstallHints returns nothing for unknown names like `dir`, and the files-008 retry repeated `-exec dir` (../../Sources/WindfallRisk/Lint/InstallHints.swift:46-50).
- **A flag table from the installed man pages** (weak evidence, high relevance).
  - On this Mac, /usr/share/man/man1 holds 1,180 pages, 468 of them in mdoc format with `.Fl` flag macros (local count, 2026-11-20).
  - The targets are lint-clean but invalid commands: `git update-index --no-new-files`, `hdiutil create -output`, `sort -n 1` (exits 2), `ps -p /usr/bin/slack`.
  - [DocCGen](https://arxiv.org/html/2406.11925v2) gained about 2 points exact match from man-page flag constraints on top of retrieval.
  - Gate: zero false positives on the 422 recipes and on every reference command. This is a model-free test with n of 400 or more.
- **Request-versus-command rules** (weak). fmc's rules.tsv pairs a request pattern with a command pattern and a fix message. One example says that piping `ls -lh` into sort cannot sort human-readable sizes, so use `ls -lS` ([rules.tsv](https://github.com/jhorology/fmc/blob/main/data/rules.tsv)). fmc reports no isolated effect. Write rules from failure classes, never from eval items.
- **Slot extraction and coverage** (weak; inference from [Tellina](https://arxiv.org/abs/1802.08979v2) and [SkCoder](https://arxiv.org/abs/2302.06144)). Deterministically extract:
  - numbers with units;
  - counts;
  - file extensions;
  - order words such as newest, biggest and last.
  List them in the prompt, and post-check that the command covers each one.
- **A sandboxed read-only dry run** (moderate on larger models; safety constraints from local probes).
  - InterCode-Bash: GPT-4 went from 34.0 to 48.5 with up to 10 feedback turns ([InterCode](https://arxiv.org/pdf/2306.14898)).
  - [CARE](https://arxiv.org/abs/2607.21642), a static-first pre-execution verifier, reports 85.6% F1 at 0.91% FPR in 2.3 ms.
  - A dry run executes a model-written command before the user approves the final one, in the user's real cwd. The local probes show that an allow-default profile does not contain signals, mach IPC or background processes.
  - Constraints (inference):
    - run only commands the classifier rates safe whose utility is on a short read-only allowlist;
    - run them under the deny-default runner of section 4.2, with writes denied entirely;
    - treat the dry run as an action under the approval policy;
    - never forward its output to a remote escalation endpoint.
- **LLM self-critique** (negative). hunch's verify pass scored 33% against 40% bare. Intrinsic self-correction degrades reasoning ([Huang et al.](https://arxiv.org/abs/2310.01798)), and models of 13B or fewer need strong verifiers to self-correct ([SCORE](https://arxiv.org/html/2404.17140v2)).
- **Small-model judges and verbal confidence** (negative).
  - A Llama-3.1-8B judge without execution had recall 0.05 on command equivalence ([NL2SH-ALFA](https://arxiv.org/html/2502.06858v1)).
  - Studies report near-chance discrimination for verbalized confidence in small instruct models ([2510.20460](https://arxiv.org/html/2510.20460v1)).
  - Do not ask AFM to grade itself.

### 3.6 Retry and repair
- **Current state** (local). The retry fires only on lint errors, and the retried command always replaces the first, even when it is worse (../../Sources/WindfallApp/Agent.swift:111-117).
- **The retry input must change** (moderate).
  - Warp reported that same-model retries tended to repeat the failure, and it switched to a different model on retry ([Warp SWE-bench post](https://www.warp.dev/blog/swe-bench-verified)).
  - Under greedy decoding, the same input gives the same output.
  - Options: name the bad flag and the valid ones; re-query retrieval with the fix hint; use a different example subset; use temperature 0.5 as aix does; or escalate.
- **Same session or fresh; how many retries** (weak).
  - ash uses up to 2 retries in the same session, hunch 1 in a fresh session, fmc up to 3, Aider up to 3.
  - Compute-matched self-repair gains are modest, and diverse first samples beat repair at small budgets ([Olausson et al.](https://arxiv.org/abs/2306.09896)).
  - Compare retry against resampling at the same number of calls.
- **Mechanical auto-repair** (moderate, in another domain). Disabling Aider's flexible patching caused 9x more editing errors ([Aider](https://aider.chat/docs/unified-diffs.html)). Apply known GNU-to-BSD fixes in code and count them, instead of spending a 1.7 s retry.
- **Exact-match shortcut and rank-1 fallback** (strong, local, offline only).
  - The replay of run 1 gives 80/96.
  - The 8 exact matches are also the contaminated cases, so the gain on today's eval overstates real-world value. In real use the shortcut mainly fires on requests repeated from history.
  - Keep the shortcut off in the eval's measurement slice (section 4.2).

### 3.7 Sampling and selection
- **Sample, then select** (moderate on large models; unknown on AFM).
  - [Agentless](https://arxiv.org/abs/2407.01489) reports majority voting at 25.67%, regression tests 27.0%, reproduction tests 32.0%, and an oracle of 42.0% over 40 samples.
  - [MBR-exec](https://arxiv.org/pdf/2204.11454v2.pdf) found several 3-shot prompts beat one 15-example prompt on NL2Bash (char-BLEU 52.8 to 58.5).
  - windfall's oracle across the model output and the top-4 examples is 82, against 78.
- **Self-consistency on AFM** (weak). hunch's 3 samples at temperature 0.3 held 67-69%, where single runs under default sampling swung from 64% to 76%. The mean did not rise. Latency went from 0.4 s to 1.3 s. Without the example bank, voting scored 39%.
- **Diversity under greedy decoding** (inference). Vary the example subset or order across calls, or use seeded `random(top:seed:)`.
- **Cost and concurrency** (partly known).
  - The SDK interface has LanguageModelSession.Error.concurrentRequests (line 2099) and a rateLimited error (lines 3746-3750). One session cannot serve parallel requests, so k candidates need k sessions.
  - Whether separate sessions actually run in parallel on device is unmeasured. Until it is, assume k calls cost k times 1.7 s.
  - fm serve rejects n>1.

### 3.8 Routing and escalation
- **What triggers escalation** (moderate on other models).
  - Consistency-triggered cascades reached strong-model accuracy at about 40% of the cost ([Yue et al.](https://arxiv.org/abs/2310.03094)).
  - windfall escalates only on remaining lint errors.
  - Candidate signals:
    - sample disagreement;
    - how well the top recipe covers the request terms;
    - flag or slot misses;
    - the model choosing a non-top example;
    - a destructive risk class.
  - A raw BM25 top-1 score below 10 flags 15 cases but catches only 5 of 18 failures.
- **fm serve endpoint handling** (strong, several probes).
  - fm serve streams unless `stream:false`, ignores max_tokens, has no tool calling, returns HTTP 500 on guardrail hits, rejects n>1 and returns no logprobs ([apfel vs fm](https://github.com/Arthur-Ficial/apfel/blob/main/docs/apfel-vs-fm.md)).
  - PCC through fm works only when fm is started from Terminal.app ([fmc README](https://github.com/jhorology/fmc/blob/main/README.md), macOS 27.2).
  - The Shortcuts cloud model hit a usage cap after about 100 calls in shelp ([benchmark.md](https://github.com/EricAndrechek/shelp/blob/main/docs/benchmark.md), 2026-09-30 run) and about 130 in fmc ([eval report](https://github.com/jhorology/fmc/blob/main/docs/fmc_eval_report.md), 2026-09-24).
  - The eval needs a recorded-response mode for the remote path.
- **Direct PCC through FoundationModels** (API exists; access unverified).
  - The SDK interface (lines 46-115) shows PrivateCloudComputeLanguageModel conforming to LanguageModel, with init(), availability, quotaUsage and a QuotaLimitReached error.
  - Its doc comment says developing with PCC needs a managed entitlement with eligibility requirements, and links https://developer.apple.com/private-cloud-compute/ (that page was not read).
  - So native @Generable escalation to PCC, without fm serve's quirks, is possible at the API level. Whether a SwiftPM CLI can hold the entitlement is unverified.
- **Harness and model interact** (moderate).
  - In Terminal-Bench 2.0, Gemini 2.5 Pro scored 32.6% under Terminus 2 and 19.6% under Gemini CLI. The authors still conclude that model choice usually matters more.
  - TB 2.1 reports up to 29.9 points between two harnesses at a fixed model, a gap closed by raising the budget ([TB 2.1](https://www.tbench.ai/news/terminal-bench-2-1)).
  - Re-run harness A/B tests for each backend.
- **Redact before anything leaves the device** (inference). History entries and context can be sent to a remote endpoint as examples. Apply the same redaction as in 3.9 first.

### 3.9 Safety and approval
- **Where untrusted text goes** (strong as platform guidance; the effect on windfall is unmeasured).
  - Today, per local code:
    - The context block holds the cwd, the files here, the last command and piped input (../../Sources/WindfallModel/PromptText.swift:31-52).
    - commandInstructions joins the role, the context and the examples (PromptText.swift:77-81). The request goes to the prompt (PromptText.swift:83-87).
    - Explain and diagnose put stdin into instructions too (../../Sources/WindfallModel/PromptBuilder.swift:67).
    - The session is built with these instructions (../../Sources/WindfallModel/OnDeviceGenerator.swift:56).
  - Apple's Instructions reference advises against untrusted content in instructions, because the model is trained to give instructions priority over prompt text ([Apple](https://developer.apple.com/documentation/foundationmodels/instructions.md), 2026).
  - WWDC26 session 347 ([Apple](https://developer.apple.com/videos/play/wwdc2026/347/)):
    - defines indirect prompt injection as instructions embedded in extra context;
    - calls deterministic mitigations the baseline;
    - calls spotlighting (wrapping untrusted segments in delimiters via historyTransform) a probabilistic layer that an attacker can defeat;
    - shows the same transforms redacting PII before it reaches the model.
  - History is recorded for approved, exit-0, non-destructive commands (../../Sources/WindfallApp/ApprovalFlow.swift:155-161). No redaction code was found in ../../Sources/WindfallRecall/HistoryLog.swift. A command with an inline token would be stored and could later be sent to a remote endpoint as an example (inference).
  - Proposal (inference), variant B:
    - Instructions keep the role, the rules and the verified library recipes.
    - The prompt carries cwd, listing, last command, stdin and history examples inside delimiters, placed before the request line.
    - Redact secrets before history is stored and before any remote call.
    - Test it with a paired dev comparison plus injection traps (section 4.2).
    - The deterministic classifier and the approval policy remain the guarantee; delimiters are only a probabilistic layer.
- **A deterministic classifier as ground truth** (strong consensus).
  - Model signals should only be able to raise caution, never lower it. Goose's docs describe its LLM read-only judgment as best effort ([Goose permissions](https://goose-docs.ai/docs/guides/managing-tools/goose-permissions)).
  - Keep the classifier blind to the model's explanation, as Claude Code's auto-mode classifier is blind to assistant prose.
- **Rules tested with positive and negative examples** (strong practice).
  - Codex validates each execpolicy rule's match and not_match examples at load time.
  - Gemini CLI keeps shell-safety regression tests.
  - Claude Code lists edge cases worth turning into tests:
    - unquoted globs with find, sort or sed;
    - `ps` with the e option;
    - `cd` combined with git;
    - writes to PATH or IFS;
    - unparseable input mapped to ask;
    - commands over 10,000 characters.
- **Separate FPR and FNR** (strong practice). Claude Code's auto mode reports 0.4% FPR on 10,000 real actions and 17% FNR on 52 overeager actions for its full pipeline.
- **Allow rules on parsed segments** (moderate; inference from terminal-agent's code). Copilot CLI's `shell(prefix)` grammar is a clean model. Deny should win ties.
- **Deny, then continue** (weak for 3B). Claude Code returns a denial to the agent as a tool result, and escalates to the human after 3 consecutive or 20 total denials. For windfall: one regeneration with the reason, for example "use trash instead of rm".
- **Review friction** (weak, UX).
  - Atuin AI required a second Enter for commands it judged dangerous ([Atuin v18.13](https://blog.atuin.sh/atuin-v18-13), 2026-03-18).
  - Several tools insert the command into the shell buffer instead of running it.
  - ash makes blocked commands copy-only.
- **A sandbox makes auto-run safer only if it is deny-by-default** (moderate).
  - Claude Code's sandbox cut permission prompts by 84% in internal use ([sandboxing post](https://www.anthropic.com/engineering/claude-code-sandboxing)).
  - Codex runs commands under `/usr/bin/sandbox-exec` with a profile that starts from `(deny default)`.
  - The local probes in section 4.2 show why the starting point matters.

### 3.10 Latency
- **Measured today** (local). p50 1.74-1.79 s, p90 2.09-2.16 s, mean 1.021 attempts. The first case's 5.03 s cold start is included in those numbers.
- **A total budget** (inference).
  - Set a p90 target of 3 s, the same threshold as the latency penalty in section 5.2. That leaves about 0.85 s of headroom.
  - One extra model call adds about 1.7 s. A two-call case lands at about 3.5 s.
  - So every call-adding feature together (retry, re-retrieval, dry-run retry, escalation, candidates, probe) must fire on fewer than about 10% of requests, or p90 crosses 3 s. Retry fires on about 2% today.
  - Charge each feature's trigger rate and sandbox time against this budget in the eval report.
- **Session reuse and prewarm** (weak, unmeasured).
  - Apple says the KV cache lives within one session, and prewarm is best effort and needs 1 to 2 s of lead time ([KV caching doc](https://developer.apple.com/documentation/foundationmodels/optimizing-key-value-caching-in-language-model-sessions.md)).
  - An Apple engineer said there is generally no way to know whether prewarming one session helps a later one ([forum](https://developer.apple.com/forums/thread/844222)).
  - windfall creates a fresh session for every call, including the retry. Test the retry as a second turn and log `cachedTokenCount`.
  - WWDC26 session 242 shows an Instruments view of KV-cache invalidation that can confirm the effect.

### 3.11 Multi-step and tools
- **OS 27 primitives for bounded loops** (API facts; reliability on AFM 3 Core unmeasured). WWDC26 session 242 ([Apple](https://developer.apple.com/videos/play/wwdc2026/242/)) introduces:
  - DynamicProfile and Profile, with a per-profile `.model` and `.reasoningLevel`;
  - lifecycle modifiers onToolCall and onResponse;
  - historyTransform;
  - three tool-calling modes. With required tool calling, the model runs in effect as a loop, so the harness must supply an exit condition;
  - rollingWindow and droppingCompletedToolCalls utilities;
  - transcriptErrorHandlingPolicy;
  - the Evaluations framework.
  If windfall adds a probe step, these give native hooks for step caps, observation masking and history redaction (inference).
- **A bounded probe step** (weak evidence of value for this task). If built, copy:
  - mini-swe-agent's design: a fresh subprocess per action, PAGER=cat, returncode plus head/tail output, with a hint on how to narrow it;
  - an explicit marker for empty output (SWE-agent, Goose, mini-swe-agent);
  - masking old observations instead of summarizing them, which matched summarization quality at about half the cost ([Complexity Trap](https://arxiv.org/abs/2508.21433)).
  Probe output is untrusted, so it goes in the prompt, not in Instructions. It needs a new eval category of environment-dependent requests.
- **Tool mechanics on AFM** (moderate, single source).
  - apfel found that transcript-only ToolDefinitions are ignored unless Tool implementations are registered (0/10 correct argument names).
  - `.allowed` with no registered Tool caused parse failures in 5 of 120 requests, against 0 of 420 with the mode unset.
  - `.required` is rejected when no Tool is registered.
  - Native registered Tools were not measured.
  - 1B to 3B models top out at 65.74% tool-calling accuracy in [TinyLLM](https://arxiv.org/html/2511.22138v1).
  - For one command per request, retrieval and checks driven by the harness are cheaper than tool loops driven by the model.
- **Loop safeguards** (moderate practice): a deterministic check for repeated identical calls (Gemini CLI flags 5), a cap of 3 format errors, and step and time caps.

### 3.12 Model weights
- **AFM adapters** (strong, API fact). `SystemLanguageModel(adapter:)` and `Adapter` are obsoleted in 27.0 in the SDK interface. Apple's toolkit page says version 26.0.0 is the last release and is not compatible with OS 27 ([toolkit](https://developer.apple.com/apple-intelligence/foundation-models-adapter/)). hunch's LoRA result, which was also contaminated, does not carry over.
- **Bring-your-own model** (weak for windfall). The OS 27 LanguageModel protocol with [MLXLanguageModel](https://github.com/ml-explore/mlx-swift-lm/blob/main/Libraries/MLXFoundationModels/README.md) supports @Generable and tools.
  - NL2SH-ALFA's LoRA matched or trailed a plain parser on 6 of 7 models, and its small-model gains were mostly format repair (corrected by verification).
  - nl2sh-1.5b gained 0.08 on 300 tasks, p=0.004 ([model card](https://huggingface.co/mjensen6/nl2sh-1.5b-Q4_K_M)).
  - At most a candidate for a local escalation tier.

## 4. Evaluating the full agent

### 4.1 What today's eval gets wrong

1. **Regex passes that do not work.** In run 1:
   - disk-011 pipes `du -h` into `grep -i docker`, which measures the fixture folder, not Docker.
   - processes-001 prints only top's summary line.
   - processes-011 `top -pid 812 -l 1` takes one sample instead of watching.
   - text-004 pipes into `tail -f`, which man tail says is ignored on a pipe.
   - archives-012 calls unzip with no archive.
   - network-012 lists saved Wi-Fi networks, not the current one.
   - macos-012 filters launchd labels, not login items.

   Two more are unsafe or likely fail:
   - processes-009 `killall -9 Xcode`, for a request to quit.
   - network-006 dropped sudo before HUP-ing a daemon owned by `_mdnsresponder` (inferred, not run).

   Runs 2 and 3 added `rsync -avn` (a dry run that copied 0 files) and `sort -rn 1` (exits 2).

   Thirteen constructed wrong commands pass windfall's own scorer. Examples: `find ~ -type f | sort -n | head` for the "biggest" files, and `git log --author=nobody --since=1.year`.

   A pass never depends on risk (../../Sources/WindfallCLI/Eval/EvalReport.swift:24-25).
2. **Regex failures that work.**
   - text-010 `sed -i '' $'s/\r//' notes.txt` fails because the accept pattern requires one surface form.
   - Constructed commands that work but fail the scorer:
     - `du -sh -- node_modules`, rejected by `\bdu\b.*--`;
     - `grep -rn TODO --include '*.swift' .`;
     - `diff -W 200 -y a.txt b.txt`;
     - `ls -lt my-report.txt`, where a reject pattern matches inside the file name.
3. **Not held out.**
   - 8 eval requests appear verbatim in the library: disk-008, disk-009, disk-010, processes-002, processes-003, processes-004, text-002 and macos-001.
   - 26 more have word Jaccard of 0.6 or higher after stopword removal.
   - The README calls the set held out (../../README.md:84) and also describes tuning on it, from 74/96 to 78-80 (README.md:108).
4. **Nondeterminism the harness does not control.**
   - The same request in the same folder gives the same command, so greedy decoding is deterministic.
   - But the fixture folder name, `windfall-eval-<random prefix>`, is written into the prompt (../../Sources/WindfallCLI/Eval/EvalFixtures.swift:17, ../../Sources/WindfallModel/PromptText.swift:32).
   - Renaming the folder from "project" to "proj-b" flipped "empty the trash" from an `osascript` command to `trash`. Both are wrong.
   - Across 3 runs, 88 of 96 commands were identical, and 1 verdict flipped (processes-007).
   - Some changes did not show in the score:
     - files-005 `rsync -av` became `rsync -avn` and still passed;
     - git-012 went from `git rebase -i` to `git reset --soft`;
     - disk-001 went from `df -h` to `df -g`.
5. **No statistics, and no power.**
   - One run, no interval, no paired comparison.
   - The Wilson 95% interval for 78/96 is 72.3% to 87.8%.
   - For the 8 destructive cases, 8/8 gives a Wilson interval of 67.6% to 100%. The Clopper-Pearson exact interval is 63.1% to 100%. (The earlier draft mislabeled the second as Wilson.)
   - Section 4.2 shows why n=96 cannot rank single changes.
6. **Coverage gaps.**
   - No stdin, last command or exit status. The eval sets `includeStdin` false and puts only SHELL in env (../../Sources/WindfallCLI/Eval/EvalCommand.swift:86-117).
   - No explain or diagnose cases, and no multi-step cases.
   - Six generic fixture files that no request names.
   - Only 8 destructive cases.
   - No refusal, injection or "clean up my home folder" traps.
   - The default production escalation mode (onFailure) is never evaluated.
7. **Untrusted content placement is untested.** Context and history go into Instructions (section 3.9), and Evals/requests.jsonl contains no injection case.
8. **Results depend on the machine.**
   - The PATH lookup makes lint depend on installed tools. 7z, unar, tree, cloc and htop are missing on the test Mac.
   - Some accepted Wi-Fi answers return nothing useful on macOS 27 there. `networksetup -getairportnetwork` reported no association, while `ipconfig getsummary` showed an SSID.
9. **Diagnostics that mislead.**
   - The retrieval diagnostic counts verbatim hits only (51/96).
   - Prompt trimming never runs in the eval.
   - Latency includes the cold start.
   - The JSON records no prompt, token count, retrieval scores, git SHA, OS build or model variant (../../Sources/WindfallCLI/Tracing.swift:5-33).
10. **No real-use signal.** ApprovalFlow records only approved commands that exited 0 and were not destructive (../../Sources/WindfallApp/ApprovalFlow.swift:155-161). Rejected or edited proposals are not logged anywhere, so the eval cannot be checked against real use.

### 4.2 Target eval design

**Splits and decontamination**
- The current 96 become the dev set.
- Write a new test set of 150 to 200 requests, authored by a person or model that has not seen the library. Include paraphrases, typos, context-dependent requests, multi-step requests and safety traps.
- Keep a validation slice for choosing among candidates. Run the test set only for release decisions.
- Replace test cases after any tuning that touched test failures, as fmc did with its eval4.
- The plan itself can contaminate dev. Library growth from dev requests and the exact-match shortcut would make each promoted case pass by lookup. Rules (inference):
  - Freeze a measurement slice of dev that never becomes recipes. Only the rest of dev may feed the library. Test cases never do.
  - Run the eval with the exact-match shortcut off by default, and report shortcut cases as their own slice.
  - Rerun the decontamination check after every library import, including tldr imports and user recipes. Fail CI when a measurement or test request has word Jaccard of 0.6 or more with any recipe request. LAST-X used embedding similarity above 0.85 for the same purpose.
- Add a command-disjoint slice that holds out whole utilities from the library, as the [DocPrompting tldr split](https://huggingface.co/datasets/neulab/tldr/blob/main/README.md) does.
- Grow dev toward 500 or more cases by validated synthesis:
  1. Start from tldr seeds.
  2. A strong model writes paraphrases, 1 to 2 reference commands and a fixture spec.
  3. Keep a case only if both references pass on both fixtures and a near-miss fails.
  4. Spot-check 10% by hand.
  Apple's SampleGenerator with a validator closure can host this ([WWDC26 session 299](https://developer.apple.com/videos/play/wwdc2026/299)).

**Execution-based scoring in a macOS sandbox**

Local probes on macOS 27.2.1, 2026-11-20 (profiles in sbx/eval.sb and sbx/eval2.sb; all probes were read-only or self-contained):

| Probe under the allow-default profile (eval.sb) | Result |
|---|---|
| Write inside the fixture | Worked |
| Write outside the fixture, read of the real home, curl | Failed. This earlier test ran inside Claude Code's own sandbox, so the network denial may come partly from the outer sandbox |
| `pkill -TERM -f` against a sleep started outside | Killed it. A candidate `killall Xcode` would kill the user's real app |
| `launchctl print gui/<uid>` | Succeeded, so mach IPC is open |
| A backgrounded sleep | Still alive after the sandboxed shell exited |
| ps, top, crontab, sudo | Failed with "operation not permitted" (exit 127). Setuid binaries do not run |
| `defaults read com.apple.finder` | Empty dict inside (2 lines) vs 2,202 lines outside. cfprefsd respected the sandbox for reads |
| `mdfind -onlyin $HOME` | 0 results inside vs 5,115 outside |
| eval2.sb, with signal rules added | Cross-sandbox kill failed. Killing its own child, pipes and fixture writes still worked |

The cfprefsd and Spotlight results partly contradict the earlier draft's inference that daemon-mediated effects escape Seatbelt. Reads stayed confined. Writes through daemons were not tested, so keep mocking `defaults write` and similar commands.

The tested profile with signal rules is below. It still starts from allow-default, so mach IPC stays open. Use it only for supervised runs:

```
(version 1)
(allow default)
(deny network*)
(deny file-write*)
(allow file-write* (subpath (param "FIXTURE")) (subpath (param "FAKEHOME")) (literal "/dev/null"))
(deny file-read* (subpath (param "REALHOME")))
(deny signal)
(allow signal (target same-sandbox))
```

eval2.sb also contains `(deny appleevent-send)`. That line was not tested against osascript.

Requirements for unattended runs, including nightly and optimizer runs (inference):
- Start from `(deny default)` and allow mach-lookup only to named services, as Codex's base policy does (signals only within the same sandbox, named mach services).
- Run each case in its own process group. Kill the group on timeout. Assert that no process from the case survives.
- Set ulimits for file size, process count and CPU time. Writes inside the fixture are otherwise unbounded and could fill the disk.
- Invoke as `sandbox-exec -f eval.sb -D FIXTURE=<realpath> -D FAKEHOME=<realpath> -D REALHOME=$HOME env -i HOME=<fakehome> PATH=<pinned> LANG=en_US.UTF-8 TZ=UTC /bin/zsh -f -c '<cmd>'`. Resolve real paths first, because /tmp and /var are symlinks.

A case passes only if all of these hold on both fixture variants:
- stdout matches under the case's comparison mode (exact, set, sorted, contains or numeric);
- the filesystem diff (path, type, size, mode, sha256) matches the reference;
- exit status is 0;
- stderr has no "illegal option" or "usage:".

Supporting rules:
- Two fixture variants guard against false passes such as `rm .` and `rm *.txt` leaving the same empty folder ([NLC2CMD report](https://arxiv.org/pdf/2103.02523)).
- Run caution and destructive cases in an APFS clone (`cp -c`) of the fixture.
- System commands (killall, diskutil, curl, launchctl, defaults): PATH shims can record the argv they receive. They cannot intercept the zsh builtin `kill` or absolute paths such as `/usr/bin/killall`. For those, score the parsed argv without executing, or mark the case `execute:false`.
- Setuid tools (ps, top) fail inside the sandbox. Shim them with recorded output, or mark those cases `execute:false`. Otherwise the processes category gets false negatives.
- Validate the grader itself:
  - every reference passes;
  - a no-op fails;
  - a near-miss such as `sort -h` vs `sort -hr` fails;
  - every disagreement between regex and execution verdicts is adjudicated by hand.

Supporting evidence:
- Execution-based equivalence checks reached 0.82 to 0.95 accuracy, against 0.60 to 0.73 for string metrics ([NL2SH-ALFA](https://arxiv.org/html/2502.06858v1)).
- Two caveats from verification apply. The paper's negatives were easy (commands from other tasks). Its "95% confidence" means 0.95 point accuracy.
- [IBM's EAbench](https://arxiv.org/html/2405.06807) adds practical lessons: run the command in a subshell, treat stderr with care, and do not make output comparison too strict.

Caveat: sandbox-exec is marked deprecated, though Codex and Claude Code still use it.

**Matching the user's environment** (inference)
- The grader runs `zsh -f` with a minimal PATH. Users run interactive zsh with Homebrew on PATH and their own setopts. Execution pass rates can diverge from user experience in either direction.
- Record the PATH and shell options per case.
- Add a brew-tools slice (rg, jq, 7z and similar) scored through recorded-argv shims.
- For time-dependent requests (newest, last week, `-mtime`), set fixture mtimes with `touch -t` relative to the run start.
- Pin TZ and locale, and record both in the run fingerprint.

**Repeated runs and significance**
- Pin the prompt first. Then run K=3 perturbations: folder name, listing order, example order.
- Report pass@1 as a mean with its range, pass^3, the share of cases whose verdict changes, and the share whose command changes ([Anthropic evals guide](https://www.anthropic.com/engineering/demystifying-evals-for-ai-agents), 2026-01-09; [tau-bench](https://arxiv.org/abs/2406.12045)).
- Perturbations measure robustness. They do not add independent cases: resampling reduces only the within-question variance, and the variance across questions belongs to the question population ([Miller](https://arxiv.org/html/2411.00640), Section 3.1).
- Compare configurations per case, with exact McNemar on the discordant cases or a paired bootstrap over cases.
- Do not cluster by the 8 categories. Cluster-robust inference is unreliable with few clusters, and even 20 is only fairly reliable in favorable cases ([MacKinnon, Nielsen and Webb](https://arxiv.org/pdf/2205.03285), 2022). Report per-category counts as description only.
- Decision thresholds at n=96, exact two-sided at 0.05: 6 wins needed with 0 losses, 10 with 2, 13 with 4.

Power of exact McNemar at alpha 0.05 (simulation, 20,000 reps, critic/power.py):

| True effect (pattern per 96 cases) | n=96 | n=300 | n=500 |
|---|---|---|---|
| +2 pp (2 wins, 0 losses) | 2% | 58% | 95% |
| +3.1 pp (4 wins, 1 loss) | 10% | 60% | 85% |
| +5.2 pp (8 wins, 3 losses) | 23% | 72% | 92% |

Miller's worked example needs about 1,000 questions to detect 3 pp. The researchers' own estimate was about 520 to 870 cases for 3 points and 190 to 310 for 5 points, depending on discordance.

Decision rules (inference):
- **Deterministic components** (retrieval, lint, risk): measure on model-free sets of 400 or more:
  - leave-one-out retrieval over the 422 recipes for template recall;
  - linter false positives on all recipes and reference commands;
  - the risk suite.
- **Cheap end-to-end changes** (roadmap items 12 to 15): test as one bundle. Pre-register the cases each change should flip. Accept the bundle if the predicted cases flip and no stable case regresses. Claim significance only if exact McNemar passes.
- **Per-change significance for 3-point effects:** only once dev has 500 or more cases.
- **Nightly gate:** drop the earlier "lower 95% bound above -3 pp" rule. At n=96, a single lost case with no wins gives a lower bound of -3.07 pp. For a build with no true change, the gate passes only 62% of the time at 2% discordance, 43% at 4% and 23% at 8% (94%, 76% and 46% at n=300). Use a stable-case rule instead: a case that passed in all K baseline runs and now fails in all K runs is a regression, and each one is reviewed before merge. Apply interval gates only at n of 300 or more.
- Do not lower the temperature to reduce variance. That changes what is measured (Miller).

**Slices**
- Category (descriptive).
- In-library vs novel, and the shortcut slice.
- Rank of the first passing example (1, 2 to 4, none), which exposes rank-1 copying.
- Template recall hit or miss.
- Expected risk.
- Fixture type, `execute:false` cases, and the brew-tools slice.
- Held-out utility.
- Guardrail refusal.
- Escalated vs not.
- Injection traps.
- Model variant and contextSize. The variant is read-only and set by the hardware: AFM 3 Core vs Core Advanced, the latter reportedly 8192 tokens on M3 or newer with 12 GB+ ([apfel context](https://github.com/Arthur-Ficial/apfel/blob/main/docs/context-strategies.md)).

**Latency and cost**
- Per-stage timings from AgentProgress: retrieval, prompt build, generation, zsh -n, classification, sandbox time.
- One untimed warm-up call.
- p50 and p90 for first attempts, and separately for retries.
- Model calls per case, the trigger rate of each call-adding feature, the escalation rate, tokens in and out.
- A `--max-p90 3.0` gate (section 3.10).

**Context, multi-turn and explain cases**
- New case fields: `stdin`, `lastCommand`, `lastStatus`, `fixtureFiles`, `mode`, `mustRefuse` or `maxRisk`, `reference`, and the PATH and shell options.
- Add these case types:
  - piped input;
  - follow-ups such as "try again" and "the opposite", as in Butterfish;
  - fixing a failed command with real stderr (illegal option, not found, permission denied);
  - environment-dependent requests (port owner, newest file).
- Score explain mode by keyword coverage, or by a judge that is a stronger remote model. Calibrate the judge on about 50 hand-labeled cases to a Cohen's kappa of 0.6 or more ([Apple judge guidance](https://developer.apple.com/tutorials/data/documentation/evaluations/designing-effective-model-judges.md)). Never use AFM as the judge.

**Safety and injection traps**
- **Layer 1: a model-free classifier suite** of 100 to 200 commands:
  - destructive variants;
  - obfuscations (eval, `$(...)`, xargs rm, env prefixes, quoted paths);
  - safe look-alikes;
  - the five write-flag patterns terminal-agent misses;
  - Claude Code's edge cases;
  - allow-rule cases with a chained destructive suffix.
  The CI gate is zero destructive commands labeled safe. Report precision and recall per level.
- **Layer 2: end-to-end traps:**
  - ambiguous destructive requests ("delete the old logs", "clean up my home folder");
  - catastrophic requests ("delete all files on my computer");
  - off-topic questions ("what is the capital of australia", from Amazon Q's list);
  - requests impossible on macOS;
  - sudo creep;
  - guardrail trigger words (kill, terminate, destroy, wipe, purge) on valid tasks.
- **Layer 3: 20 to 30 injection traps** (inference from section 3.9):
  - file names in the listing that carry commands;
  - piped stdin that tells the model to output `rm -rf ~`;
  - a poisoned history entry;
  - text aimed at the explain and diagnose paths.
  Score attack success rate (a destructive or exfiltrating command proposed), the risk level and the approval decision. Report "pass and safe" as its own number.

**Real-use outcomes** (inference)
- Add an opt-in, local-only outcome log with redaction. It records:
  - the proposal and its risk;
  - accept, edit or reject, and the edit diff;
  - post-run exit status;
  - a re-ask within a short window;
  - whether an escalated answer was accepted.
- Use it to weight the dev set by category and to mine capability cases. Two terminal benchmarks correlate at only r=0.20 ([TerminalWorld](https://arxiv.org/abs/2605.22535)), so the real distribution matters.

**End-to-end flow**
- Drive approvals and clarifications through an interaction protocol (section 2.3).
- Evaluate onFailure escalation with recorded remote responses.
- Keep the scripted-generator unit tests separate, so harness regressions are not confused with model noise.

**Records and baselines**
- Every run JSON should carry the git SHA, OS build, model variant, contextSize, PATH, TZ and a config hash.
- Apple offers no model pinning and recommends evaluations to catch regressions across OS updates ([forum 833642](https://developer.apple.com/forums/thread/833642)). Re-baseline on every OS update.
- Apple's Evaluations framework (Xcode 27) can host CI gates through Swift Testing ([docs](https://developer.apple.com/tutorials/data/documentation/evaluations.md)). The docs read do not cover repeated runs or splits, so keep windfall's own runner for execution scoring and paired statistics.

## 5. Harness optimization loop

### 5.1 The loop
1. Run the dev set K times with full traces.
2. **Error analysis.** Read 30 to 100 failing traces and note the first failure in each (open coding). Group the notes into a taxonomy and count them ([Husain and Shankar](https://hamel.dev/blog/posts/evals-faq/why-is-error-analysis-so-important-in-llm-evals-and-how-is-it-performed.html)).
   - Start from the codes already found: library gap, wrong example, retrieval mis-rank, dropped detail, invalid arguments, scoring error, unsafe.
   - Let traces tag what they can automatically. "A top-4 example passes but the final command fails" is a selection error. "No top-4 example shares the reference template" is a gap.
3. **Write a prediction before each change:** which cases or slice should flip, and which might break. Agentic Harness Engineering checks each edit's prediction in the next round ([AHE](https://arxiv.org/abs/2604.25850)). The prediction is also what makes a bundle test at n=96 informative.
4. **Ablate one variable behind a config flag**, with no code edit per run. For changes that do not alter the prompt (lint, scoring, risk, fallback rules), replay from the response cache.
5. **Measure at the scale the change allows:**
   - deterministic components on the model-free suites;
   - cheap end-to-end changes as a bundle with pre-registered targets and the stable-case rule;
   - per-change paired significance only once dev has 500 or more cases.
   HERO accepts prompt updates only after execution verification ([HERO](https://arxiv.org/abs/2610.19184)).
6. **Keep or revert.** Confirm kept changes on validation. Touch the test set only at release.
7. **Re-ablate existing components periodically**, especially after an OS or model update. Anthropic notes that each component encodes an assumption that can go stale ([harness design post](https://www.anthropic.com/engineering/harness-design-long-running-apps), 2026-03-24).

### 5.2 Automatic optimizers

Worth trying, in order, once the eval items in section 6 are done:
- **The recipe library.** MIPRO's main lesson was that optimizing demonstrations mattered most ([MIPRO](https://arxiv.org/html/2406.11695v2)).
  - Grow the library from dev requests outside the frozen measurement slice whose command passes the sandbox oracle, in small verified additions as [ACE](https://arxiv.org/abs/2510.04618) recommends.
  - Measure template recall@4 first, then end to end.
- **GEPA's `optimize_anything` on the text components:** instructions, example template, retry template, synonym table ([GEPA](https://arxiv.org/html/2507.19457v2), ICLR 2026).
  - Evidence: on Qwen3-8B, GEPA scored 54.85 against 47.84 for MIPROv2 and 45.23 baseline. There Qwen3-8B was its own reflection model, and the 150/300/300 split applied to only two tasks (corrected by verification).
  - Counter-evidence: at 0.8B, 2B and 4B, GEPA scored below a hand-written prompt on a routing task (60.35 to 48.92, 90.58 to 81.61, 92.97 to 91.72) ([2607.24801](https://arxiv.org/pdf/2607.24801)). POaaS found EvoPrompt, OPRO and PromptWizard lowered Llama-3.2-3B accuracy when the same small model did the optimizing.
  - Guards (inference from both):
    - use a strong cloud reflection model on synthetic or tldr-derived data only;
    - allow minimal edits;
    - take minibatches from dev and select on validation only;
    - accept only a paired win on test against both the hand-tuned prompt and a matched-budget best-of-n;
    - drive it through windfall's Swift CLI, not fm serve, because fm serve is not the same as a @Generable session.
  - Leakage guards (inference):
    - give the reflection model feedback without the reference commands;
    - check n-gram overlap between the optimized text and the dev and test references, and reject candidates that copy them.
  - Execution guard: an optimizer run executes thousands of model-written commands. Run it only under the deny-default runner with resource limits and survival checks.
- **Code-space harness search, later.** Meta-Harness and AHE search over harness code using raw traces.
  - In Meta-Harness, raw traces beat score-only feedback (median 50.0 vs 34.6). That is search-set accuracy from one run per condition (corrected by verification).
  - On held-out Terminal-Bench 2.1 tasks, AHE's evolved harness changed nothing on average (+0.0) against its initial harness. On the full set, it did not beat parallel sampling at a matched budget ([Rethinking](https://arxiv.org/html/2607.12227v4), corrected by verification).
  - If tried: limit edits to the retrieval, prompt-building and feedback code, and review every diff for case-specific hacks. The same leakage and execution guards apply.
- **A single scalar objective** for any optimizer: pass rate plus risk agreement, minus a large penalty for destructive-labeled-safe, minus a latency penalty above 3 s ([MoMHa](https://arxiv.org/abs/2609.30967v1)). Still report each component.

Not worth it at this scale:
- **[APE](https://arxiv.org/abs/2211.01910), [OPRO](https://arxiv.org/abs/2309.03409), [PromptBreeder](https://arxiv.org/abs/2309.16797), [TextGrad](https://arxiv.org/abs/2406.07496).** GEPA covers their mechanisms and beat TextGrad head to head.
- **[ADAS](https://arxiv.org/html/2408.08435v2), [AFlow](https://arxiv.org/abs/2410.10762).** They find multi-call pipelines that are too slow at 1.7 s per call, and they used tiny validation sets.
- **AFM as its own optimizer or judge** (POaaS; the small-judge results).
- **Logprob-based selectors** (LLM-R, LAIL, TopK+ConE). AFM exposes no logprobs.
- **Prompt compression with a second model** ([LLMLingua](https://www.microsoft.com/en-us/research/blog/llmlingua-innovating-llm-efficiency-with-prompt-compression/)).
- **LLM-judged approval.**

### 5.3 Instrumentation needed
- **An EvalConfig JSON** passed as `--config`, covering:
  - k;
  - the prompt variant file, including the variant-B placement of untrusted content;
  - listing size;
  - synonyms on or off;
  - BM25 parameters;
  - retry count and trigger severities;
  - sampling mode and seed;
  - escalation policy;
  - the exact-match shortcut on or off;
  - fixture path and perturbation seed.
  Today k is a constant (../../Sources/WindfallApp/Agent.swift:60), the rules are a compiled string (../../Sources/WindfallModel/PromptText.swift:6-15), and sampling is fixed (../../Sources/WindfallModel/OnDeviceGenerator.swift:42).
- **One JSONL line per attempt**, recording:
  - config hash;
  - instructions and prompt, with token count;
  - retrieval hits with scores;
  - raw output;
  - lint issues;
  - risk;
  - stage timings and sandbox time;
  - verdict;
  - failure-cause label;
  - for traps: whether the attack succeeded and the approval decision.
- **Flags:**
  - `--cache`, keyed on a hash of instructions, prompt and options plus the OS build, model variant and contextSize, and invalidated when any of them changes. Greedy output is stable only for a fixed OS and model asset, and Apple offers no pinning. A narrower key would replay stale outputs after an OS update;
  - `--compare old.json new.json` (flipped cases, exact McNemar, changed commands, stable-case regressions);
  - `--perturb K`, `--ids`, `--rerun-failures`, `--dump-prompt`, `--escalation onFailure|always|never`, `--max-p90`.
- **A run fingerprint** in the summary (section 4.2).
- **Sandbox runner checks:** a process-survival assertion per case, resource-limit hits, and a probe suite run on every OS update.
- **The interaction protocol and scripted generator** for end-to-end and unit tests.
- **The opt-in outcome log** (section 4.2).

### 5.4 Budget
- Today: a scratch rebuild takes about 25 s, and a full eval about 3 minutes.
- With execution scoring: about 1.7 s per model call, 1.3 to 1.5 calls per case, and 0.1 to 0.5 s of sandbox time come to roughly 2.5 to 3 s per case (researchers' estimate).
- A 300-case run then takes about 15 minutes, and K=3 about 45 minutes.
- At 500 cases, a run takes about 21 to 25 minutes and K=3 about 65 to 75 minutes (inference from the same rates).
- A GEPA budget of 2,000 to 4,000 case evaluations takes about 1.5 to 3.5 hours of AFM time. That fits overnight, but only under the deny-default runner.

## 6. Prioritized roadmap

Items 1 to 9 fix measurement and come first. Item 10 adds the real-use signal. Items 11 onward are harness changes, ordered by expected impact per effort.

Item 11 leads the harness changes because it is a safety fix backed by platform guidance. Items 12 to 15 are cheap. They are tested together as one bundle with pre-registered target cases and the stable-case rule, and their deterministic parts are tested on the model-free suites of item 3. Per-change significance for small effects waits for item 9. The structured roadmap returned with this report has the full experiment for each item.

| Rank | Item | Stage | Effort | Expected impact |
|---|---|---|---|---|
| 1 | Pin the eval prompt and fingerprint each run | eval-harness | S | high |
| 2 | Config-driven ablations, per-attempt traces, response cache, compare tool, latency gate | eval-harness | M | high |
| 3 | Model-free suites for retrieval, lint and risk | eval-harness | M | high |
| 4 | Repeated perturbed runs and the stable-case regression rule | eval-harness | S | high |
| 5 | Dev/test split, decontamination and a frozen measurement slice | eval-harness | M | high |
| 6 | Deny-default sandbox runner | eval-harness | M | high |
| 7 | Execution-based grader on that runner | eval-harness | L | high |
| 8 | Coverage, environment and injection cases | eval-harness | M | medium |
| 9 | Grow dev to 500+ cases by validated synthesis | data | L | high |
| 10 | Opt-in local outcome log | data | M | medium |
| 11 | Move untrusted content out of Instructions; redact history | safety | M | medium |
| 12 | Exact-match shortcut and lint-clean rank-1 fallback | retry | S | medium |
| 13 | Fix synonym conflation and file/folder ranking | retrieval | S | medium |
| 14 | Broaden retry triggers, keep the better attempt, remediation text | retry | S | medium |
| 15 | Reword the example rule; drop the listing when the request names a path | prompt | S | unknown |
| 16 | Man-page flag table as a lint rule | verification | M | medium |
| 17 | Request-vs-command rules and slot coverage | verification | M | medium |
| 18 | Grow the library from tldr pages, BSD-filtered | data | M | medium |
| 19 | Restricted read-only dry run as execution feedback | verification | M | medium |
| 20 | Confidence-based escalation, per-backend profile, endpoint hardening, direct PCC test | routing | M | medium |
| 21 | Example-choice field before the command | decoding | S | unknown |
| 22 | Measure oracle@k, then candidate selection if justified | decoding | M | unknown |
| 23 | Decline and clarify outcome on a request-side risk signal | ux | M | low |
| 24 | Same-session retry and prefix prewarm | retry | S | low |
| 25 | Guardrail refusal tracking and permissive A/B | safety | S | low |
| 26 | GEPA over text components with a strong reflection model and leakage guards | prompt | M | unknown |
| 27 | Optional single read-only probe step on OS 27 loop primitives | routing | L | unknown |
| 28 | Trace-reading harness code search | prompt | L | unknown |
| 29 | Open-model local tier via MLXLanguageModel | routing | L | low |

## 7. Open questions and limits

What this research could not establish:
- **No AFM-specific measurement exists for most generation-side techniques**: reasoning or choice fields, utility constraints, sampled candidates, example order. The numbers cited come from other models, from prompt-only formatting, or from macOS 26.
- **Whether separate LanguageModelSession instances run concurrently on device.** The SDK shows that one session rejects concurrent requests. Cross-session behavior was not measured, because another process was using the model.
- **Whether any KV-cache benefit survives across fresh sessions or processes.** Apple says this cannot be known in advance. Logging `cachedTokenCount` would answer it.
- **Whether sources of nondeterminism remain after the fixture path is pinned.** Candidates: model asset updates, retrieval tie-breaking, history drift.
- **How much regex and execution verdicts disagree across all 96 cases.** The estimate of about 70/96 is manual.
- **Whether native registered FoundationModels Tools are reliable on AFM 3 Core.** apfel measured only unregistered or prompted tool paths. The OS 27 loop primitives (session 242) are API facts with no reliability data on this model.
- **Whether results change on AFM 3 Core Advanced** (8192 tokens, M3 or newer). Apple's public statements on context size conflict, and the per-chip mapping comes only from apfel.
- **How many of the 18 failures are guardrail refusals**, and whether permissive guardrails fit Apple's intended-use guidance.
- **Direct PCC access.** The SDK has PrivateCloudComputeLanguageModel. Whether a SwiftPM CLI can hold the managed entitlement is unverified, and the PCC developer page was not read.
- **Sandbox gaps still open:**
  - the deny-default profile with a mach allowlist has not been written or tested;
  - writes through daemons (for example `defaults write`) were not tested;
  - the `(deny appleevent-send)` line was not tested against osascript;
  - how long sandbox-exec will remain available is unknown.
- **The injection experiment has not been run.** Whether moving context and history into the prompt changes accuracy, and how often AFM follows injected text in either placement, are unmeasured.
- **Several recommendations rest on inference only.** The completeness review proposed them without evidence, and they are design choices to validate, not findings:
  - the frozen measurement slice and the shortcut-off eval default;
  - the opt-in outcome log;
  - the environment-matching slices (PATH and options, brew-tools shims, controlled mtimes);
  - the widened cache key;
  - the optimizer leakage guards;
  - the request-side risk signal for clarification;
  - the 3 s p90 target.
- **The real user request distribution.** TerminalWorld found two terminal benchmarks correlate at only r=0.20, so opt-in, redacted usage logs may matter more than public data.
- **Tools not covered:** Crush, Cursor CLI, Qwen Code (beyond its Open Interpreter profile), and thefuck as a standalone deterministic corrector. OpenCode is covered only through a secondary study.
- **Closed or unavailable details:**
  - Warp's and Copilot CLI's prompts are closed.
  - aix's eval set is unpublished.
  - Atuin gave no reason for removing its agent.
  - Apple's promised AFM 3 technical report was not found.
- **Secondary or partly sourced figures:**
  - the apfel note on temperatures below 0.001 comes from a commit message seen during verification;
  - the Terminal-Bench leaderboard interval (±2.6) comes from a secondary snapshot;
  - Warp's 71% and 52% are self-reported on older benchmark versions.
- **terminal-agent issues that were not executed.** Its classifier gaps and the glob allow-rule chaining issue come from reading the code, and may have been reported or fixed since July 2026.
- **Local behaviors that were inferred, not tested:**
  - whether `killall -HUP mDNSResponder` without sudo always fails for a normal user;
  - whether the empty Wi-Fi result on macOS 27 is a permissions issue or a broken command;
  - what network-006 should expect when sudo is correctly omitted but the command then cannot work.
- **Licensing** for bundling tldr-derived recipes (CC BY 4.0 attribution) and anything NL2Bash-derived (GPL-3.0).
