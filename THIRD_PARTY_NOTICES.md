# Third-party notices

windfall is licensed under the Apache License 2.0 ([LICENSE](LICENSE)). This file names the work of others that the repository adapts, credits or builds against, with the licence of each, as checked on 2026-11-23.

## tldr-pages recipes

`Sources/WindfallRecall/Recipes/tldr/common.json` and `Sources/WindfallRecall/Recipes/tldr/osx.json` are adapted from [tldr-pages](https://github.com/tldr-pages/tldr), commit `9b9b9f1c854096634999ca0dd163d284c4e7ccdc`, pages in `pages/osx` and `pages/common`.

tldr-pages is made by the tldr-pages team and contributors and is licensed under the [Creative Commons Attribution 4.0 International licence](https://creativecommons.org/licenses/by/4.0/) (CC BY 4.0). The two recipe files are shared under CC BY 4.0 as well, not under Apache-2.0. The copyright line of tldr-pages and the list of changes made to its pages are in [ATTRIBUTION.md](Sources/WindfallRecall/Recipes/tldr/ATTRIBUTION.md), next to the files.

`make install` copies these files with the rest of the recipe bundle. windfall loads them only when the `tldrLibrary` switch is on, and it is off by default (`Sources/WindfallKit/HarnessFeatures.swift`).

The pages under `tools/tldr/fixtures` and `tools/tldr/fixtures-review` are written for the tests of the import script and are not copied from tldr-pages.

## Sandbox allowlists

The mach service and sysctl allowlists in `Sources/WindfallSandbox/SandboxAllowlists.swift` start from the seatbelt base policy of [OpenAI Codex](https://github.com/openai/codex), the file `codex-rs/sandboxing/src/seatbelt_base_policy.sbpl`. windfall keeps only the entries that `zsh -f` and the BSD tools were seen to need on macOS 27.

Codex is licensed under the Apache License 2.0. Its NOTICE file reads "OpenAI Codex, Copyright 2025 OpenAI".

The Codex policy file says it was inspired by Chromium's macOS sandbox policy, `sandbox/policy/mac/common.sb` and `sandbox/policy/mac/renderer.sb` in the [Chromium source](https://source.chromium.org/chromium/chromium/src/+/main:sandbox/policy/mac/). Chromium is licensed under the BSD 3-Clause licence, Copyright 2015 The Chromium Authors.

The Codex licence was read from GitHub's licence API for `openai/codex`, the Chromium licence from the same API for the `chromium/chromium` mirror and from that mirror's LICENSE file, and the lineage from the comment at the top of the Codex policy file.

## Swift package dependencies

Only the `windfall-lab` product uses third-party packages. Its `WindfallCoreAI` target depends on [apple/coreai-models](https://github.com/apple/coreai-models), which brings in the rest of the table. The `windfall` and `windfall-vm-canary` products link none of them (`Package.swift`).

The repository vendors no package source. SwiftPM fetches each package at the revision pinned in `Package.resolved`. `make build` compiles only `windfall` and `windfall-vm-canary`; a plain `swift build` or `swift test` compiles the lab packages too, C++ included.

| Package | Pinned | Licence | Notice in the package | Pulled in by |
|---|---|---|---|---|
| [apple/coreai-models](https://github.com/apple/coreai-models) | revision `c8e00c0` | BSD-3-Clause | Copyright 2026 Apple Inc. | windfall-lab |
| [huggingface/swift-transformers](https://github.com/huggingface/swift-transformers) | 1.4.0 | Apache-2.0 | none beyond the licence | coreai-models |
| [huggingface/swift-jinja](https://github.com/huggingface/swift-jinja) | 2.5.2 | Apache-2.0 | none beyond the licence | coreai-models, swift-transformers |
| [huggingface/swift-huggingface](https://github.com/huggingface/swift-huggingface) | 1.0.1 | Apache-2.0 | none beyond the licence | swift-transformers |
| [mattt/EventSource](https://github.com/mattt/EventSource) | 1.6.0 | MIT | Copyright 2025 Mattt | swift-huggingface |
| [apple/swift-collections](https://github.com/apple/swift-collections) | 1.7.6 | Apache-2.0 with the Runtime Library Exception | none beyond the licence | swift-transformers, swift-jinja |
| [apple/swift-crypto](https://github.com/apple/swift-crypto) | 4.5.2 | Apache-2.0 | NOTICE.txt: The SwiftCrypto Project, Copyright 2019; it also credits Google's wycheproof test vectors and files from SwiftNIO, both Apache-2.0 | swift-transformers, swift-huggingface |
| [apple/swift-asn1](https://github.com/apple/swift-asn1) | 1.7.4 | Apache-2.0 | NOTICE.txt: The SwiftASN1 Project, Copyright 2022; it also credits scripts from SwiftNIO and Swift OpenAPI Generator, both Apache-2.0 | swift-crypto |
| [mlc-ai/xgrammar](https://github.com/mlc-ai/xgrammar) | 0.2.2 | Apache-2.0 | NOTICE: XGrammar, Copyright (c) 2024 by XGrammar Contributors | coreai-models |
| [ibireme/yyjson](https://github.com/ibireme/yyjson) | 0.13.0 | MIT | Copyright (c) 2020 YaoYuan | swift-transformers |

Each licence was read from the package's own licence file in `.build/checkouts`, and each checkout was at the revision that `Package.resolved` pins. The "Pulled in by" column comes from the `Package.swift` of each package.

Two packages carry code from others that a macOS build compiles or reads:

- xgrammar compiles against headers in its `3rdparty` folder: [DLPack](https://github.com/dmlc/dlpack) (Apache-2.0, Copyright (c) 2017 by Contributors) and [picojson](https://github.com/kazuho/picojson) (BSD-2-Clause, Copyright 2009-2010 Cybozu Labs, Inc. and 2011-2014 Kazuho Oku). Its `Package.swift` leaves cpptrace and googletest out of the build.
- swift-crypto vendors BoringSSL, but its `Package.swift` builds BoringSSL for its `Crypto` module only on Linux, Android, Windows, WASI, OpenBSD and FreeBSD, so a macOS build of windfall-lab does not compile it.

The manifests of these packages also declare swift-argument-parser, hummingbird, swift-xet, Replay, async-http-client and swift-nio. `Package.resolved` pins none of them, so SwiftPM does not fetch them for this package.

A vulnerability in one of these packages belongs with its upstream project. [SECURITY.md](SECURITY.md) has the scope of windfall's own reports.
