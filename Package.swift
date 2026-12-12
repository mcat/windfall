// swift-tools-version: 6.2
import PackageDescription

// Module layout. Each library builds on its own so work on one module
// never blocks a build of another:
//
//   WindfallKit      shared value types and protocols (no logic)
//   WindfallRisk     deterministic risk classifier and command linter
//   WindfallRecall   recipe library and BM25 retrieval
//   WindfallModel    on-device generation and Chat Completions escalation
//   WindfallApp      context capture, approval flow, runner, terminal UI
//   WindfallSandbox  deny-default sandbox runner for model-written commands, fixtures, snapshots
//   WindfallSandboxSPI  C shim for sandbox_check, which the runner uses to find a run's processes
//   WindfallVM       throwaway macOS VM clones (Tart) for grading what the sandbox cannot run
//   windfall-vm-canary  a stand-in process the VM tier copies under names such as postgres or node
//   WindfallSuites   model-free eval suites (risk, retrieval, lint), dataset hygiene, sandbox probes
//   WindfallCapture  windfall shell: the pty wrapper and the store of captured output
//   WindfallCLI      argument parsing, commands, the eval harness and optimizer
//   windfall         the executable: a thin main that calls WindfallCLI
//   windfall-optimize  the GEPA driver: a thin main that calls WindfallCLI
//
// Lab only. The windfall product never links these:
//
//   WindfallCoreAI   local stand-in models exported to Core AI (apple/coreai-models)
//   windfall-lab     the same CLI with --model and --emulate for those stand-ins

let package = Package(
    name: "windfall",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "windfall", targets: ["windfall"]),
        .executable(name: "windfall-lab", targets: ["windfall-lab"]),
        .executable(name: "windfall-optimize", targets: ["windfall-optimize"]),
        .executable(name: "windfall-vm-canary", targets: ["windfall-vm-canary"]),
    ],
    dependencies: [
        // Pinned to the commit the stand-in models were exported with. Its
        // CoreAILM product is the CoreAILanguageModels module.
        .package(url: "https://github.com/apple/coreai-models", revision: "c8e00c01800ba6ad324707007f7af358efc980a4"),
    ],
    targets: [
        .target(name: "WindfallKit"),
        .target(name: "WindfallRisk", dependencies: ["WindfallKit"]),
        .target(
            name: "WindfallRecall",
            dependencies: ["WindfallKit"],
            resources: [.copy("Recipes")]
        ),
        .target(name: "WindfallModel", dependencies: ["WindfallKit"]),
        .target(name: "WindfallApp", dependencies: ["WindfallKit", "WindfallRisk"]),
        .target(name: "WindfallSandboxSPI"),
        .target(name: "WindfallSandbox", dependencies: ["WindfallSandboxSPI"]),
        .target(name: "WindfallVM", dependencies: ["WindfallSandbox"]),
        .executableTarget(name: "windfall-vm-canary", path: "Sources/WindfallVMCanary"),
        .target(name: "WindfallSuites", dependencies: ["WindfallKit", "WindfallRisk", "WindfallRecall", "WindfallSandbox"]),
        .target(name: "WindfallCapture", dependencies: ["WindfallKit"]),
        .target(
            name: "WindfallCLI",
            dependencies: [
                "WindfallKit", "WindfallRisk", "WindfallRecall", "WindfallModel", "WindfallApp", "WindfallSuites",
                "WindfallSandbox", "WindfallVM", "WindfallCapture",
            ]
        ),
        .executableTarget(name: "windfall", dependencies: ["WindfallCLI"]),
        .executableTarget(name: "windfall-optimize", dependencies: ["WindfallCLI"]),
        .target(
            name: "WindfallCoreAI",
            dependencies: [
                "WindfallKit", "WindfallModel",
                .product(name: "CoreAILM", package: "coreai-models"),
            ]
        ),
        .executableTarget(name: "windfall-lab", dependencies: ["WindfallCLI", "WindfallCoreAI"]),
        .testTarget(name: "WindfallRiskTests", dependencies: ["WindfallRisk"]),
        .testTarget(name: "WindfallRecallTests", dependencies: ["WindfallRecall"]),
        .testTarget(name: "WindfallModelTests", dependencies: ["WindfallModel"]),
        .testTarget(name: "WindfallAppTests", dependencies: ["WindfallApp"]),
        .testTarget(name: "WindfallCLITests", dependencies: ["WindfallCLI"]),
        .testTarget(name: "WindfallSuitesTests", dependencies: ["WindfallSuites", "WindfallSandbox"]),
        .testTarget(name: "WindfallSandboxTests", dependencies: ["WindfallSandbox"]),
        .testTarget(name: "WindfallVMTests", dependencies: ["WindfallVM", "WindfallSandbox"]),
        .testTarget(name: "WindfallCaptureTests", dependencies: ["WindfallCapture", "WindfallKit"]),
        .testTarget(name: "WindfallCoreAITests", dependencies: ["WindfallCoreAI", "WindfallModel", "WindfallKit"]),
    ]
)
