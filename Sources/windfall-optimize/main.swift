import Foundation
import WindfallCLI

exit(await WindfallOptimize.main(Array(CommandLine.arguments.dropFirst())))