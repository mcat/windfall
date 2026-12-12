# PCC entitlement spike (roadmap item 20d)

Date: 2026-12-05. macOS 27.2.1 (`26B131`), Xcode 27.2, Swift 6.4.2. Branch `exp/pcc-spike`, target `pcc-spike` (`Sources/PCCSpike/main.swift`).

## Question

`PrivateCloudComputeLanguageModel` is in the macOS 27 FoundationModels framework, but its documentation says developing with PCC needs a managed entitlement. Can a SwiftPM command-line executable use it at all?

## What ran

A SwiftPM executable that links FoundationModels, instantiates `PrivateCloudComputeLanguageModel()`, and reads `isAvailable`, `availability`, `quotaUsage`, `isLimitReached`, `resetDate` and `limitIncreaseSuggestion`. It sends no generation request, so it spends no PCC quota.

```
macOS Version 27.2.1 (Build 26B131)
isAvailable: true
availability: available
quotaStatus: belowLimit(... isApproachingLimit: false)
quotaIsLimitReached: false
quotaResetDate: nil
hasLimitIncreaseSuggestion: false
run_exit=0
```

## Reading

On this Mac, an ordinary SwiftPM executable can instantiate the PCC model and read availability and quota. The managed entitlement is therefore not required for those calls, or this Mac grants it to this binary. The spike does not show whether a generation request succeeds: that needs a separate, owner-approved call, and it spends PCC quota. Direct native @Generable escalation remains unverified until then.

## Next step

One minimal generation call in the same target, with the owner's approval, to distinguish "availability is open" from "generation is allowed". If it succeeds, item 20 can add a native PCC backend behind the per-backend profile work, with the same redaction and no-eval-loop rules as `fm serve`. If it fails with an entitlement error, `fm serve` stays the only PCC route.