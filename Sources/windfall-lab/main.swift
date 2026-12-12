import Foundation
import WindfallCLI
import WindfallCoreAI

exit(await WindfallCLI.labMain(Array(CommandLine.arguments.dropFirst())) { folder, emulation, reasoning in
    try await CoreAIStandIn.load(folder: folder, emulation: emulation, reasoning: reasoning)
})
