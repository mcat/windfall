# AFM 3 Core Advanced: research synthesis for windfall

Prepared 2026-11-20. This uses only the merged sweep and the verification results. Four of the five research sweeps (official sources, hardware, developer reports, local SDK) failed on network errors; the technical-specs sweep and all eleven verifier checks completed. The device table and model description were re-checked by hand against Apple's detection doc and ML research post. A claim that the models were built with Google's Gemini was removed: the cited Apple post does not say so. Where a verified verdict disagrees with a sweep claim, the verified verdict wins. No new research was done for this write-up.

**Confidence tags**
- [primary] confirmed by a primary source. That means Apple docs, Newsroom, ML Research, Apple-authored papers or Apple staff forum replies.
- [primary, local] observed directly on this M1 Max (64 GB, macOS 27.2.1).
- [secondary] reported by a secondary source, such as press, developer repos, blogs or recaps.
- [inferred] a conclusion that no source states directly.
- [unknown] no source in the material answers it.
- "(not re-verified)" means the claim came from the sweep and no verifier checked it.

Numbers in brackets refer to the source list at the end.

## Short answers

1. **What it is.** AFM 3 Core Advanced is Apple's 20B-parameter sparse on-device language model, announced 2026-06-08. It uses 1B to 4B active parameters at a time. [primary] [1][2]
2. **How it differs from Core.** AFM 3 Core is a 3B dense model. Core Advanced documents an 8K context, against 4K to 8K for Core. It also drives system speech features. [primary] [1][2] Apple has published no text-quality comparison between the two. [primary] [1]
3. **Which hardware gets it.** On OS 27.0 or later: M3 or later Macs, M4 or later iPads, iPhone Air, iPhone 17 Pro and Pro Max, iPhone 18 Pro and Pro Max, iPhone Duo, and Vision Pro (M5). Most Apple pages also require at least 12 GB of unified memory for Macs and iPads. The developer docs table does not. [primary] [2][9][10][11]
4. **Can an app choose it.** No. Each device has one SystemLanguageModel, and an app gets whichever variant the system installed. `SystemLanguageModel.variant` is get-only. [primary] [2][4]
5. **What it means for windfall.** This M1 Max stays on AFM 3 Core. 64 GB of memory does not change that, because the gate is the chip generation. [primary] [2] [primary, local] windfall should read the variant, contextSize and capabilities at runtime. `windfall doctor` should report those values rather than guess them from the hardware. [inferred]

## What Core Advanced is

- Apple announced five third-generation models on 2026-06-08: AFM 3 Core, AFM 3 Core Advanced, AFM 3 Cloud, ADM 3 Cloud (Image) and AFM 3 Cloud Pro. [primary] [1]
- Core Advanced has 20B total parameters in a sparse design. Apple says 1B to 4B are active at a time, depending on the request. [primary] [1][2]
- Apple also says each use case has a predetermined active-parameter budget. The reading that the use case sets the size and the prompt picks which experts is an inference. [primary] [1] [inferred]
- It is built on Instruction-Following Pruning (IFP).
  - The full weights sit in NAND flash, not DRAM.
  - A small dense block picks a fixed set of experts during the prompt pass. It reselects them from time to time during generation.
  - There is no per-token routing.
  - Shared experts are always active. Routed experts are loaded into DRAM only when needed.
  - [primary] [1][16]
- The IFP research paper reports that a 3B-active IFP model beat a 3B dense model by 5 to 8 points on math and coding. These are research results, not AFM 3 measurements. [primary] [17] (not re-verified)
- An Apple paper on a "stepped MoE" describes one model that can serve at 1, 2, 3 or 4B active parameters. The paper does not name Core Advanced. [primary] [19] The link to Core Advanced is an inference. [inferred]
- Apple calls the model natively multimodal. It powers expressive voices (text to speech) and more accurate dictation (speech to text). [primary] [1][16]
- Apple has not published bit widths. It says only that quantization-aware training compressed the models substantially. [primary] [1] For comparison, the 2025 on-device model used 2-bit QAT. [primary] [18]

## How Core Advanced differs from Core

| Item | AFM 3 Core | AFM 3 Core Advanced |
|---|---|---|
| Parameters | 3B dense [primary] [1][2] | 20B sparse, 1B to 4B active [primary] [1][2] |
| Documented context | 4K to 8K [primary] [2] | 8K [primary] [2] |
| Measured contextSize | 4096 on this M1 Max, on an M2 Mac and on iPhone 15 Pro [primary, local] [secondary] [28][23] | 8192 on release builds [secondary] [23][24][25] |
| Image input via the API | Yes [primary] [2][7] | Yes [primary] [2] |
| Tool calling, guided generation | Yes, seen locally [primary] [14] [primary, local] | Documented for SystemLanguageModel in general [primary] [14]. Not tested per variant in the material [unknown] |
| API reasoning mode | Not supported. The call throws locally [primary] [3] [primary, local] | Doc table says not supported, but the table does not separate variants [primary] [3]. Untested on device [unknown] |
| Speech in or out | Not documented | Exists at model level for system features only. No API [primary] [1][20] |
| Apple quality data | Preferred on 45.6% of prompts vs 23.3% for the 2025 model [primary] [1] | Voice (MOS) and dictation only. No text results [primary] [1] |
| Base asset | instruct_3b.base.generic, 1,336,197,120 bytes on disk here [primary, local] | instruct_3b.base, variant generic_sparse, model.od 4,948,197,376 bytes [secondary] [24] |

## Which hardware gets it

- The Apple Newsroom footnote of 2026-06-08 describes Apple's top on-device model and the features it enables. It lists iPhone Air, iPhone 17 Pro, iPhone 17 Pro Max, iPad (M4) or later with at least 12 GB of unified memory, Mac (M3) or later with at least 12 GB, and Vision Pro (M5). [primary] [9]
- The footnote does not use the name "Core Advanced". The ML Research page gives Core Advanced the same "most powerful on-device model" description, so the match is a strong inference. [inferred] [1][9]
- Later Apple pages keep the 12 GB condition and add iPhone 18 Pro, iPhone 18 Pro Max and iPhone Duo. These are the Newsroom post of 2026-09-14, the expressive-voices footnote on apple.com/os/macos, and support article 121115 (published 2026-11-05). [primary] [10][11]
- The developer article lists "Mac models with M3 or later" and "iPad models with M4 or later" with no memory condition. [primary] [2]
  - Its general row ("Mac models with M1 or later, MacBook Neo (A18 Pro)") is Core only.
  - The more specific M3+ row shows "macOS 26" under Core and "macOS 27" under Core Advanced. A note below the table explains this: those Macs ran Core on 26.x and run Core Advanced from 27.0. [primary] [2]
  - The article sends readers to support 121115 for current requirements. That page keeps the 12 GB condition. [primary] [2][11]
- The two sources disagree for 8 GB configurations that exist today, such as the MacBook Air 13-inch M3 and the iPad Pro 11-inch M4 with 256 or 512 GB of storage. [primary] [43] No source reports which variant those devices return at runtime. [unknown]
- The ML Research page's 2026-09-09 update is about opting in to help improve Siri. It does not change the hardware list. [primary] [1]
- The M1 Max is in the Core-only row. Memory size does not move a Mac into the Core Advanced tier. [primary] [2] [primary, local] An M4 Mac with 24 GB reports Core Advanced, which fits a rule based on the chip first. [secondary] [23]
- Apple Intelligence uses up to 14 GB of storage on this device tier and up to 8 GB on others. [primary] [11] That the 14 GB tier is the Core Advanced tier is an inference. [inferred]

## Can an app choose it

- No. Every device has one SystemLanguageModel, and the app runs with whichever model is present. [primary] [2]
- Devices that support both variants run Core on 26.0 to 26.3 and Core Advanced on 27.0 or later. Apple says the system downloads Core Advanced "when possible". [primary] [2]
- Apple does not define "when possible". The doc names language, region and storage as factors. It also says SystemLanguageModel reports modelNotReady while a model downloads. [primary] [2] It does not say what `variant` reports during that download. [unknown]
- In the API, `SystemLanguageModel.Variant` has two static values with a `displayName`: `core3` ("AFM 3 Core") and `coreAdvanced3` ("AFM 3 Core Advanced"). It is available on iOS, iPadOS, macOS, visionOS and Mac Catalyst 27.0 and later, and `variant` is get-only. [primary] [4][5] The macOS 27.2 SDK interface contains only these two variants. [primary, local]
- Third-party apps do receive `coreAdvanced3` on release builds. Independent reports cover an M3 Max with 48 GB (27.0.1), an M4 with 24 GB (27.0.1), a MacBook Air M4 with 24 GB (27.0) and an M3 Pro with 18 GB (27.0). Others did not name their hardware. [secondary] [23][24][25][26][27][29]
- No release-build report shows an app getting `coreAdvanced3` on an iPhone or iPad.
  - An Apple staff forum reply (August 2026) says iPhone Air and iPhone 17 Pro run Core Advanced in iOS 27.0. [primary] [21]
  - A developer saw `coreAdvanced3` on an iPhone 17 Pro Max during the beta. [secondary] [21]
- A June WWDC Q&A recap said the beta's Core Advanced was used for voice features. Later release-build reports show apps receiving it, so the recap is out of date rather than wrong. [secondary] [34]

## Context size

- On Core Advanced, contextSize is 8192 tokens, shared by input and output. [primary] [2][6] [secondary] [23]
  - Apple's doc gives Core Advanced 8K and Core 4K to 8K. It also says the window can vary within the same variant and version. [primary] [2]
  - contextSize counts prompts plus responses in one session. It has been back-deployed since 26.4. [primary] [6]
  - A code comment in WWDC26 session 319 gives 4096 on 26.0, 8192 on 27.0 for newer devices, and 32768 for PCC. The spoken narration of the same session says 4K. [primary] [8]
  - Release-build readings:
    - An Apple M4 (Mac16,12) with 24 GB on macOS 27.0.1 (26A434) read `coreAdvanced3` and 8,192. [secondary] [23]
    - A macOS 27.2 machine on Core Advanced threw `contextSizeExceeded(contextSize: 8192, tokenCount: 8326)`. [secondary] (TypeWhisper PR #1890, URL not in material)
    - An M5 Max on 27.0.1 read 8192 and accepted 8,128 tokens in a bisection test. [secondary] [30]
- On AFM 3 Core, contextSize is 4096 on this M1 Max (macOS 27.2.1), on an M2 (27.0.1) and on an iPhone 15 Pro (iOS 27.0.1). [primary, local] [secondary] [28][23][42] On the M2, Apple's fm CLI rejected a 4039-token prompt and accepted a 3988-token one. [secondary] [28]
- Core is not fixed at 4096. An iPhone 16 Pro Max, which is a Core-only device, went from 4096 to 8192 on iOS 27.2.1. [secondary] [29] So a reading of 8192 does not prove the device has Core Advanced. [inferred]
- These 4K figures describe the on-device model in general, or Core: the PCC article table, an Apple engineer's forum reply and the WWDC Q&A recap. They do not describe Core Advanced. [primary] [3][22] [secondary] [34]
- contextSize can read 0 for up to about 80 seconds during a cold start. [secondary] [28]
- PCC has a 32K (32768) context. [primary] [3][8]

## Capabilities through the API

**Reasoning**
- Apple's PCC comparison table marks reasoning as not supported for SystemLanguageModel. PCC offers light, moderate and deep levels. [primary] [3][7][8]
- On this M1 Max (Core, 27.2.1), `capabilities` does not contain `.reasoning`. Calling with `reasoningLevel: .light` throws "The selected model does not support reasoning." [primary, local] [41]
- Nobody has tested reasoning on Core Advanced. The doc table does not separate the variants, and its 4K context figure is wrong for Core Advanced. [unknown] That Core Advanced also lacks the reasoning mode is a strong inference. [inferred]
- The Batch lists reasoning as a Core Advanced feature. [secondary] [33] That reads as a description of general model ability, not the API mode. Apple's ML post credits complex reasoning only to Cloud Pro. [primary] [1]

**Images**
- In OS 27 the on-device model accepts images: UIImage, NSImage, CGImage, CIImage, CVPixelBuffer and file URLs. Images can be any size or aspect ratio, and larger images cost more tokens. [primary] [7] (not re-verified)
- Apple says all AFM models understand text and images. [primary] [2]

**Tool calling and guided generation**
- Apple documents four capabilities: vision, guidedGeneration, reasoning and toolCalling. [primary] [14]
- One tool-calling suite on an M2 (Core, macOS 27.0.1) scored 360/360 with guided generation and 231/360 with free text. On macOS 26.1 it scored 241/360 and 183/360. [secondary] [28] (not re-verified)
- Apple's ML post credits "agentic tool use" to Cloud Pro, not Core Advanced. Tool calling is a framework feature of SystemLanguageModel. [primary] [1][14]

**Skills**
- "Skills" is a model-agnostic API in Apple's open-source Foundation Models utilities package. It is not a Core Advanced feature. [primary] [7]

**Speech**
- The Foundation Models API has no audio or speech types. [primary] [14] The macOS 27.2 SDK interface has no matches for audio, speech, voice or dictation. [primary, local]
- Apple staff said in July 2026 that no new API had been released for this model. [primary] [20]
- Whether AVSpeechSynthesizer or the Speech framework use Core Advanced is not known. [unknown]

**Languages**
- The on-device model supports the Apple Intelligence languages. That is 16 entries covering 15 languages: English, Danish, Dutch, French, German, Italian, Norwegian, Portuguese, Spanish, Swedish, Turkish, Vietnamese, Chinese (simplified and traditional), Japanese and Korean. [primary] [11][12][13]
- Other languages throw `unsupportedLanguageOrLocale`. [primary] [13]
- The Batch's "25 languages" matches the locale groups Apple used for family-wide evaluations (1 + 8 + 6 + 10). It is not a Core Advanced API capability. [secondary] [33] [inferred] [1]
- On this M1 Max, `supportedLanguages` returns 24 locale entries that cover those 15 language codes. `supportsLocale` is false for ar, hi, ru, fi, he, id, ms, pl, th and uk. [primary, local]
- Core Advanced's own language list has not been checked on a device. [unknown]

## Quality and performance evidence

**From Apple**
- AFM 3 Core was preferred on 45.6% of prompts, against 23.3% for the 2025 on-device model. It won over 61% of decisive image-understanding judgments. [primary] [1]
- For Core Advanced, Apple published only voice and dictation results.
  - Text-to-speech MOS rose from 3.87 to 4.15 (general) and from 3.82 to 4.24 (conversational), both at the 1B activation size.
  - Dictation won 44.7% of side-by-side comparisons, against 17.6% for the baseline.
  - It published no text results. [primary] [1][16]
- Apple promised a technical report "later this summer". As of 2026-11-20 it was not on Apple ML Research or arXiv. [primary] [1][15] This is a negative finding as of that date.
- Apple has published no standard benchmarks for AFM 3. [primary] [1] [secondary] [33]
- Apple does not say which active-parameter budget generic Foundation Models API requests get. [unknown] [1]
  - One developer's logs on an M3 Max show the public API using an adapter named `fm_api_generic_3b`, with about 636 MiB of resident model pages.
  - That hints at roughly 3B active parameters. Nobody has confirmed it. [secondary] (julien.org blog, 2026-10-25, URL not in material) [24]

**Independent results**
These are all secondary, small and app-specific.
- Julien Simon, M3 Max with 48 GB, macOS 27.0.1, Core Advanced: GSM8K 78/100 and MMLU 134/200 (67%). [secondary] [25]
- fm-smishing-bench, M4 with 24 GB, Core Advanced: 95.2% on 227 adversarial Spanish SMS messages. Core on an iPhone 15 Pro scored 93.8%. The difference is not significant (p = 0.51). [secondary] [23]
- Model_Ranking #355, macOS 27.0.1, Core Advanced, hardware not named.
  - It scored 154/173, against 139/173 on macOS 26.5. The 26.5 run used AFM 2.1 Core, a different model.
  - The 173-prompt set was used for tuning, so only the next result is a clean held-out test: 426/511 (83.4%). [secondary] [27]
- Sumibi, MacBook Air M4 with 24 GB, macOS 27.0: Japanese kana-kanji conversion had a character error rate of about 93% and 0/200 exact matches. It was the worst model they measured. [secondary] [26]
- Taken together, the evidence is thin and mixed. Nothing shows that Core Advanced is clearly better than Core on app text tasks. [inferred]

**Speed and memory**
- Apple has published no figures for tokens/s, time to first token, DRAM footprint, energy or thermals. [primary] [1] [secondary] [32]
- RunAIHome's figure of about 30 tok/s is unattributed. It names the iPhone 15 Pro, which cannot run Core Advanced. [secondary] [35] It matches Apple's 2024 figure for the first-generation 3B model, so it was probably reused. [inferred]
- On an M4 with 24 GB, fm-smishing-bench measured Core Advanced per-request latency at about 300 ms (p50) and 345 ms (p95), for short classification outputs. This is not time to first token or tokens/s. [secondary] [23]
- Loci reports about 60 tok/s and 1.2 s to first word on iPhone 17 Pro. It did not record the variant, and it estimates one token per 4 characters. [secondary] (askloci.ai, URL not in material)
- Apple's Instruments template measures time to first token, response duration and model loading. [primary] ("Analyzing the runtime performance" doc, URL not in material)
- Core Advanced streams its weights from flash. Latency on first use, or when experts are reselected, may therefore differ from Core. Nobody has measured it. [inferred] [1][32]

## On-disk assets

- On this M1 Max, the AFM 3 Core base asset is `com.apple.fm.language.instruct_3b.base.generic`, AssetVersion 14.1000.81307.13.205102, 1,336,197,120 bytes on disk. It runs with the adapter `instruct_3b.fm_api_generic.generic`. [primary, local] [41]
- No `generic_sparse`, `fm_api_generic_3b`, `shared_experts` or IFP asset is present here. [primary, local] [41]
- The Mac also holds instruct_300m, instruct_85m, instruct_9m and a code model, `com.apple.fm.code.generate_small_v2`. The code model is 2,479,026,176 bytes unarchived and 1,979,711,488 bytes to download. [primary, local] [41]
- Another M1 Max (32 GB, 27.0.1) shows instruct_3b at 1.56 GB plus a 0.94 GB image encoder, and Apple Intelligence at 13.98 GB in the Storage settings. [secondary] [36] The 1.34 GB and 1.56 GB figures probably measure different things. [inferred]
- On an M3 Max running Core Advanced (27.0.1), the model loads `instruct_3b.base` with variant `generic_sparse`. It also loads the `fm_api_generic_3b` and `shared_experts_cost_placeholder_3b` assets, and its model.od file is 4,948,197,376 bytes. [secondary] [24]
- A separate report gives AssetVersion 16.1000.81614.13.205143 with an `H16G_IFP` suffix. It is unconfirmed. [secondary] [24]
- The family name `instruct_3b` is shared by both models. The suffix tells them apart: `.generic` for Core, `.generic_sparse` for Core Advanced. [inferred] [24][41]
- Apple has published no asset name or download size for Core Advanced. [unknown]

## Related models that are not Core Advanced

**Private Cloud Compute (AFM Cloud)**
- `PrivateCloudComputeLanguageModel` has a 32K context and three reasoning levels. It has a per-user daily quota that is higher with iCloud+, and `quotaUsage.isLimitReached` is the final availability check. [primary] [2][3][7]
- It needs the managed entitlement `com.apple.developer.private-cloud-compute`. Without it, the app hits a fatal error on the first prompt even though availability reports `.available`. [primary] [2][3][7] (not re-verified)
- Developers with fewer than 2 million first-time downloads pay no cloud API costs. PCC also reaches watchOS 27, and it has no variants. [primary] [2][7] (not re-verified)
- The material does not say whether a command-line tool like windfall can carry that entitlement. [unknown]

**Xcode predictive completion**
- Xcode's completion model is most likely `generate_small_v2`, separate from Foundation Models. [inferred] [37][40][41] Secondary reports citing an Apple DTS statement say apps cannot call it. [secondary] [40]
- Xcode 27's coding assistant has no built-in local LLM option. An Apple engineer pointed users to third-party tools over ACP instead. [primary] [38] (not re-verified)

## What this means for windfall

1. Nothing changes on this Mac. The M1 Max runs AFM 3 Core with 4096 tokens and no API reasoning. It has text and image input, tool calling and guided generation. There is no supported way to move it to Core Advanced. [primary] [2] [primary, local]
2. Users on M3 or later Macs with at least 12 GB will most likely get Core Advanced and 8192 tokens through the same `SystemLanguageModel.default` call. windfall needs no code change to use it. [primary] [2][11] [secondary] [23]
3. Size the prompt budget from `contextSize` at runtime. Do not hardcode 4096 or 8192. Treat 0 as "not ready yet". [primary] [2][6] [secondary] [28]
4. Never pass `reasoningLevel` to the on-device model unless `capabilities` contains `.reasoning`. On Core the call throws. [primary, local]
5. Do not plan around speech or a 25-language claim. Check `supportsLocale` for the user's locale. [primary] [13][20]
6. Do not promise better answers on Core Advanced. For app text work, the only documented gain is the larger context window. [inferred] [1][23][25][26]
7. Prefer guided generation for tool calls. One suite on Core scored 360/360 guided and 231/360 free text. [secondary] [28]
8. For long context or reasoning, PCC is the documented path. It brings an entitlement and a daily quota. Guard every PCC prompt with an entitlement check. [primary] [3] [unknown]
9. Measure speed directly, because Apple publishes no baseline. [primary] [1]

### Suggested checks for `windfall doctor`

- **Variant:** print `SystemLanguageModel.default.variant.displayName`. Treat it as the authority. [primary] [2][5]
- **Availability:** print the availability and, if the model is unavailable, the reason. For example, modelNotReady means a download is in progress. [primary] [2]
- **Context:** print `contextSize`. If it reads 0, say the model is still initializing, then retry or ask the user to rerun. [secondary] [28]
- **Capabilities:** print the vision, guidedGeneration, toolCalling and reasoning flags. [primary] [14]
- **Language:** print whether the current locale passes `supportsLocale`. [primary] [13]
- **Hardware expectation (advisory only):** print the chip, unified memory and OS version, and an expected variant. [primary] [2][9][11] [inferred]
  - M1 or M2 Mac: expect Core.
  - M3 or later with 12 GB or more, on 27.0 or later: expect Core Advanced.
  - M3 or later with less than 12 GB: unclear, because Apple's pages disagree.
  - If the actual variant differs from the expectation, show a note, not a failure.
- **Expected output on this Mac:** AFM 3 Core, 4096 tokens, reasoning false. Add a note that Core Advanced needs an M3 or later Mac, and that the amount of memory does not change this. [primary, local] [2]
- **PCC (optional):** report whether the binary has the PCC entitlement, plus PCC availability and `quotaUsage.isLimitReached`. Never send a PCC prompt without the entitlement. [primary] [3]
- **Assets (optional, verbose only):** show the `instruct_3b.base` suffix from AutoAssetDescriptors. This path is private and undocumented, so it should never drive behavior. [secondary] [24] [primary, local]
- **Speed probe (opt-in flag):** time the first token and tokens/s on a fixed short prompt. Show raw numbers only, since there is no Apple baseline. [inferred]

## Open questions

- Which variant do 8 GB M3 Macs and 8 GB M4 iPads report at runtime? [unknown]
- What does `variant` report while Core Advanced downloads? Does the device show core3, or only modelNotReady? [unknown]
- What does Apple mean by "when possible" beyond language, region and storage? [unknown]
- Which active-parameter budget do Foundation Models API requests get on Core Advanced? [unknown]
- Does Core Advanced support the API reasoning mode? Checking `capabilities.contains(.reasoning)` on an M3 or later Mac would settle it. [unknown]
- Which languages does Core Advanced return from `supportedLanguages`? [unknown]
- What are Core Advanced's tokens/s, time to first token, DRAM use, energy and thermals? [unknown]
- When will the AFM 3 technical report appear, with bit widths, tokenizer, vocabulary and standard benchmarks? [unknown]
- What is Core Advanced's official asset name and total download size? [unknown]
- Is there release-build evidence of `coreAdvanced3` on an iPhone or iPad? [unknown]
- Can a command-line tool be granted the managed PCC entitlement? [unknown]
- Why did Core's context go to 8192 on an iPhone 16 Pro Max (iOS 27.2.1) while this M1 Max on macOS 27.2.1 stays at 4096? Could a later update raise it on this Mac? [unknown]
- Does reading `contextSize` or `variant` load the model, and what does it cost? This matters for how cheap the default doctor run can be. [unknown]

## Sources

1. Apple ML Research, Introducing the third generation of Apple Foundation Models (2026-06-08, updated 2026-09-09): https://machinelearning.apple.com/research/introducing-third-generation-of-apple-foundation-models
2. Apple developer docs, Detecting available Apple Foundation Models: https://developer.apple.com/documentation/foundationmodels/detecting-available-apple-foundation-models
3. Apple developer docs, Adding server-side intelligence with Private Cloud Compute: https://developer.apple.com/documentation/foundationmodels/adding-server-side-intelligence-with-private-cloud-compute
4. SystemLanguageModel reference: https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel
5. SystemLanguageModel.Variant reference: https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel/variant-swift.struct
6. contextSize reference: https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel/contextsize
7. WWDC26 session 241: https://developer.apple.com/videos/play/wwdc2026/241/
8. WWDC26 session 319: https://developer.apple.com/videos/play/wwdc2026/319/
9. Apple Newsroom, June 2026 (Siri AI): https://www.apple.com/newsroom/2026/06/apple-introduces-siri-ai-a-profoundly-more-capable-and-personal-assistant/
10. Apple Newsroom, September 2026: https://www.apple.com/newsroom/2026/09/siri-ai-a-profoundly-more-capable-and-personal-assistant-is-here/
11. Apple Support 121115 (2026-11-05): https://support.apple.com/en-us/121115
12. Apple Newsroom, June 2026 (Apple Intelligence): https://www.apple.com/newsroom/2026/06/apple-intelligence-brings-powerful-ai-capabilities-into-everyday-experiences/
13. Supporting languages and locales with Foundation Models: https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models
14. LanguageModelCapabilities.Capability: https://developer.apple.com/documentation/foundationmodels/languagemodelcapabilities/capability
15. Apple ML Research highlights: https://machinelearning.apple.com/highlights
16. arXiv 2607.23811 (Apple, Siri expressive voices on AFM 3 Core Advanced): https://arxiv.org/abs/2607.23811
17. arXiv 2501.02086 (IFP): https://arxiv.org/abs/2501.02086
18. arXiv 2507.13575 (2025 Apple foundation model report): https://arxiv.org/abs/2507.13575
19. arXiv 2610.07348 (Apple, stepped MoE): https://arxiv.org/abs/2610.07348
20. Apple Developer Forums thread 834149 (no speech API): https://developer.apple.com/forums/thread/834149
21. Apple Developer Forums thread 843063 (iPhone 17 Pro Max, Core Advanced): https://developer.apple.com/forums/thread/843063
22. Apple Developer Forums thread 833642 (4K context reply): https://developer.apple.com/forums/thread/833642
23. dromerosm/fm-smishing-bench: https://github.com/dromerosm/fm-smishing-bench
24. juliensimon/apple-fm-mac REPORT.md and issue #1: https://github.com/juliensimon/apple-fm-mac/blob/main/REPORT.md
25. Julien Simon, The AI Realist (2026-10-25): https://www.airealist.ai/p/exploring-apple-on-device-model
26. kiyoka/Sumibi PR #181: https://github.com/kiyoka/Sumibi/pull/181
27. umutcanapaydin/Model_Ranking issue #355: https://github.com/umutcanapaydin/Model_Ranking/issues/355
28. apfel issues #509 and #192: https://github.com/Arthur-Ficial/apfel/issues/509 and https://github.com/Arthur-Ficial/apfel/issues/192
29. Gunnarguy/OpenIntelligence (LIMITATIONS.md): https://github.com/Gunnarguy/OpenIntelligence
30. Shreetej/macos27-fm: https://github.com/Shreetej/macos27-fm
31. jonikanerva/rss issue #337: https://github.com/jonikanerva/rss/issues/337
32. VentureBeat (2026-06-09): https://venturebeat.com/technology/on-device-ai-agents-hit-a-hard-memory-limit-apples-new-architecture-routes-around-it
33. The Batch (2026-06-26): https://www.deeplearning.ai/the-batch/large-model-ai-for-apple-devices
34. WWDC26 Q&A recap (2026-06-12): https://antongubarenko.substack.com/p/wwdc26-coding-intelligence-machine
35. RunAIHome (2026-06-17): https://runaihome.com/blog/wwdc-2026-apple-ai-home-lab-verdict-2026/
36. mintstorage (2026-10-05): https://mintstorage.app/build-journey/apple-intelligence-storage-macos-27/
37. Apple Developer Forums thread 847014 (Xcode completion crash): https://developer.apple.com/forums/thread/847014
38. Apple Developer Forums thread 834172 (no local LLM in Xcode assistant): https://developer.apple.com/forums/thread/834172
39. Xcode 27.2 release notes: https://developer.apple.com/documentation/xcode-release-notes/xcode-27_2-release-notes
40. zaikei.co.jp (2026-06-10): https://zaikei.co.jp/article/20260610/856506.html
41. Local readings on this M1 Max: /System/Library/AssetsV2/persisted/AutoAssetDescriptors, and the verifier's probe at a temporary probe script (not kept)
42. pszypowicz/afm-summarize issue #1: https://github.com/pszypowicz/afm-summarize/issues/1
43. Apple tech specs for 8 GB configurations: https://support.apple.com/en-us/118551 and https://support.apple.com/en-us/119892

Cited without a URL in the material: TypeWhisper PR #1890, Loci (askloci.ai), the julien.org blog post of 2026-10-25, and Apple's "Analyzing the runtime performance" Foundation Models doc.
