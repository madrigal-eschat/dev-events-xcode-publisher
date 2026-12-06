import DevEventsXcode
import Foundation

let arguments = CommandLine.arguments
let cli = CLI(dependencies: .live(arguments: arguments, environment: ProcessInfo.processInfo.environment))
exit(await cli.run(Array(arguments.dropFirst())))
