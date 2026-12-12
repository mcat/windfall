# Local stand-in models

`windfall-lab` is a second binary for working on windfall's agent code when AFM is not the model you want to test, or not one your Mac can run. It has every windfall command and flag, plus `--model DIR`, which sends generation to an open model exported with Apple's [coreai-models](https://github.com/apple/coreai-models) instead of the system model. The `windfall` binary does not link Core AI and behaves as before; without `--model`, `windfall-lab` uses the system model too.

| AFM model | Window | Stand-in | Status |
|---|---|---|---|
| AFM 3 Core, 3B dense | 4096 | Qwen3-4B, SmolLM3-3B | 3B-class dense models |
| AFM 3 Core Advanced, 20B sparse with 1 to 4B active | 8192 | gpt-oss-20b (21B, 3.6B active) | not exported: the export needs more free disk than the calibration Mac had |
| none | | Qwen3-0.6B | a smoke-test model for the integration test, not a stand-in |

## Export a model

The exporter runs from a clone of coreai-models, in an environment uv makes inside the clone. windfall's `Package.swift` pins the Swift package to commit `c8e00c0`, so check out the same commit:

```sh
git clone https://github.com/apple/coreai-models && cd coreai-models
git checkout c8e00c01800ba6ad324707007f7af358efc980a4
uv run coreai.model.registry --list-models                     # names and presets
uv run coreai.llm.export qwen3-4b --max-context-length 8192 \
    --output-dir ~/.windfall/models --output-name qwen3-4b
```

Use the registry's short name (`qwen3-4b`, `smollm3-3b`) so its compression preset applies. The window you export is the most the stand-in can hold: 4096 is enough for `--emulate core3`, 8192 also allows `core-advanced`. The export folder holds `metadata.json`, the `.aimodel` bundle and the tokenizer, so it needs no network at run time. The exporter downloads the Hugging Face weights to `~/.cache/huggingface/hub/models--<org>--<name>` first; delete that folder once the export works. The first load of a model by each executable (`windfall-lab`, the test runner, `llm-runner`) adds a copy of about the export's size under `~/Library/Caches/coreai-cache/<OS build>/<executable>/`. That first load took about 10 s for Qwen3-0.6B and takes longer for larger models; later loads take under 2 s.

windfall-lab checks an export before it loads it:

- **Its own tokenizer.** The folder must have `tokenizer/tokenizer.json`, and `metadata.json` must say `embedded_tokenizer: true`. Without them Core AI would download the tokenizer and chat template from Hugging Face at run time, and no run file would record which ones it got.
- **Whole weights.** Each `.aimodel/main.mlirb` must match the SHA-256 in its `main.hash`. Core AI names its compiled copy after that hash and does not read the weights again, so a damaged or half-copied file would otherwise load and run the real model under another identity. The check takes about a second per 2 GB; a file that passed is remembered by path, size and modification time in `~/Library/Caches/windfall/verified-weights/`.
- **A closed system turn.** windfall-lab renders the chat template for a test system and user message and warns when the template does not end the system turn the way it ends the user turn. Links are fine: a file in the export that is a symbolic link counts as the file it points to.

SmolLM3's template, as exported, writes `<|im_end|>` after the system message only when tools are passed, and windfall passes none, so windfall's instructions run straight into the user turn. Close the turn in every case after exporting it:

```sh
python3 - ~/.windfall/models/smollm3-3b/tokenizer/chat_template.jinja <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
old = '    {{- "\\n\\n" -}}\n    {{- "<|im_end|>\\n" -}}\n  {%- endif -%}\n'
new = '    {{- "\\n\\n" -}}\n  {%- endif -%}\n  {{- "<|im_end|>\\n" -}}\n'
assert text.count(old) == 1, "template already fixed or changed upstream"
open(path, "w").write(text.replace(old, new))
PY
```

## Run it

```sh
make lab                                         # swift build -c release --product windfall-lab
lab="$(swift build -c release --show-bin-path)/windfall-lab"
"$lab" --model ~/.windfall/models/qwen3-4b eval --perturb 3 --label qwen3-4b-core3
"$lab" --model ~/.windfall/models/qwen3-4b eval --emulate core-advanced --slice measure
"$lab" --model ~/.windfall/models/qwen3-4b eval --cache   # replay, keyed on the stand-in too
"$lab" --model ~/.windfall/models/qwen3-4b "find files over 100mb in my home folder"
"$lab" --model ~/.windfall/models/qwen3-4b explain "tar -xzf site.tgz"
"$lab" --model ~/.windfall/models/qwen3-4b tokens Evals/runs/<AFM run>.trace.jsonl
```

`--emulate` picks the window the stand-in pretends to have. It sets the prompt budget through the same `PromptBudget` rule windfall uses for AFM:

| `--emulate` | Window | Prompt budget | Stands in for |
|---|---|---|---|
| `core3` (default) | 4096 | 2800 | AFM 3 Core |
| `core-advanced` | 8192 | 6896 | AFM 3 Core Advanced |
| `none` | the export's own | window minus 1296 | no AFM model |

windfall-lab refuses a mode whose window is larger than the export's. `--reasoning off` (the default) or `model` sets reasoning, see below. `tokens` counts the prompts of a trace with the stand-in's tokenizer and prints them beside the counts the trace recorded.

## How close a stand-in is to AFM

- **Same code.** Everything but generation is unchanged: retrieval and the examples, the prompt templates, lint and retry, and scoring. In the calibration runs windfall built byte for byte the same instructions and prompt for a stand-in as for AFM, for all 96 dev cases in all three perturbed runs and under four ablations. What the model then reads differs: each model's chat template wraps those two texts in its own turn markers, and SmolLM3's also adds a header with its knowledge cutoff, today's date and its reasoning mode.
- **Same decoding.** Greedy, with the same `GenerationOptions` and 300-token response cap. Core AI keeps only the temperature from the options. With a temperature a stand-in samples from every token with no seed, so `topK`, `topP` and `seed` do nothing and its answers do not repeat; without one it decodes greedily. windfall-lab warns about such a `sampling` config, and `--cache` does not store its answers.
- **No reasoning.** AFM 3 Core has none. For a model that has a reasoning mode, as Qwen3 does, every call sends `ContextOptions(reasoningLevel: .custom("none"))`, which Core AI turns into `enable_thinking=false` in the chat template. `--reasoning model` leaves the template's default instead. Guided calls cannot reason either way, because the grammar forces JSON from the first token, but the template differs. Plain-text calls such as `explain` can spend the whole response cap thinking: Qwen3-0.6B then returns nothing.
- **No schema in the prompt.** AFM sees the response schema and its guide text ("One zsh command line for macOS..."). A Core AI model sees neither: a grammar built from the schema only constrains its output, in the schema's field order.
- **Its own tokenizer.** The budget counts tokens with the export's tokenizer. On the 96 dev prompts of an AFM run, AFM's count was 1.01 times Qwen3's plus 64 tokens (313 to 419 tokens against 250 to 354), so the tokenizers agree on the text and AFM adds a fixed overhead. A stand-in therefore fits about 64 more tokens of context before trimming starts. No dev prompt comes near the 2800 budget, so on dev nothing is trimmed on either side.
- **The window fails like AFM's.** Before every call windfall-lab counts the prompt as the Core AI executor will send it, through the chat template, and a call whose prompt plus response cap does not fit the emulated window fails with `contextSizeExceeded`, AFM's error. The check also guards against a Core AI fault: a prompt over the export's own window ends the process with no error to catch.

A stand-in run's file says what ran. The generator is `coreai/<export folder>@<mode>`, for example `coreai/qwen3-4b@core3`; the model variant is `coreai/<export folder>`; the context size is the emulated window; and a `localModel` block records the folder name, a hash of the export's small files (metadata, tokenizer, chat template and config) plus the names and sizes of its weight files, the Hugging Face id, the compression, the mode, both windows, the reasoning setting, a hash of the chat template rendered for a fixed test message (`templateProbeSHA256`), and the versions of the packages that render the template and sample (`runtime`, kept in step with `Package.resolved` by a test). The rendered template covers what the files cannot: SmolLM3's template prints today's date, so its hash, and with it the cache key, changes every day. `--compare` lists each of these as a fingerprint difference. The `--cache` key covers the whole block, so two stand-ins, one stand-in in two modes, or one stand-in on two days with a dated template never share an entry, and none shares one with AFM. Keys for the system model did not change.

On Qwen3-0.6B with `--emulate core3`, the first 10 dev cases pass 6 of 10 (AFM 3 Core: 7) at a p50 of 0.39 s per case.

## Calibration against AFM 3 Core

[docs/research/local-standins.md](research/local-standins.md) compares Qwen3-4B and SmolLM3-3B with AFM 3 Core on dev, with `--perturb 3` and four ablations on each model. The data is in `Evals/calibration/`. In short:

- Both stand-ins score higher than Core (pass@1 mean 81.7 and 73.7 against 68.0) and agree with it per case only fairly to moderately (Cohen's kappa 0.31 and 0.51 on run 0). They disagree with Core on largely the same cases, mostly Core's knowledge errors that both get right.
- Whether a stand-in moves with Core when the agent changes is beyond what 96 cases and three runs can show: the per-case test only finds differences of 6 to 12 passes, and Core's own largest effects are 7 and 4. The one near-significant result points the wrong way: six examples cost Core 3.7 passes and gain SmolLM3 3.3, and `--compare` fails that change on Core and passes it on SmolLM3.
- Use a stand-in for plumbing (prompts, budget, window, run files, cache, compare), smoke runs and failure triage, after checking the stand-in's command. Decide any change to what the model sees on real AFM 3 Core, which has no quota and is as fast.
