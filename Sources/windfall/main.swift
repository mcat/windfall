import Foundation
import WindfallCLI

exit(await WindfallCLI.main(Array(CommandLine.arguments.dropFirst())))
