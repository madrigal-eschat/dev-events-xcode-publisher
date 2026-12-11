import AppKit
import DevEventsCore
import DevEventsXcode
import Foundation

extension CLI.Dependencies {
    /// The real Mac: Keychain, Network.framework, FSEvents and NSWorkspace.
    static func live(arguments: [String], environment: [String: String]) -> CLI.Dependencies {
        let home = NSHomeDirectory()
        let paths = SupportPaths(home: home, xdgConfigHome: environment["XDG_CONFIG_HOME"])
        let executable = URL(fileURLWithPath: arguments.first ?? "devevents-xcode").standardizedFileURL
            .resolvingSymlinksInPath().path
        let reader = XCResultReader(derivedData: paths.derivedData)
        let standardError: @Sendable (String) -> Void = { message in
            FileHandle.standardError.write(Data((message + "\n").utf8))
        }
        return CLI.Dependencies(
            paths: paths, executable: executable, environment: environment, hostname: LocalSystem.hostname,
            processID: getpid(), passwords: KeychainPasswordStore(),
            readStandardInput: { String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) },
            standardOutput: { print($0) }, standardError: standardError,
            localAddresses: LocalSystem.ipv4Addresses,
            makeTransport: { MQTTNIOTransport(endpoint: $0) }, now: { Date() },
            makeID: { UUID().uuidString.lowercased() },
            readTestSummary: { reader.summary(projectRoot: $0, startedAt: $1) },
            listDirectory: LocalSystem.listDirectory,
            runWatcher: { settings, publisher in
                let watcher = Watcher(
                    settings: settings, publisher: publisher, home: home,
                    focus: FocusObserver(),
                    isXcodeFrontmost: { FocusObserver.isXcodeFrontmost() }, log: standardError)
                if !watcher.start() {
                    standardError("devevents-xcode: could not watch \(settings.watchPaths.count) folder(s)")
                }
                standardError("devevents-xcode: watching \(watcher.watchedRootCount) project folder(s)")
                await MainActor.run { CFRunLoopRun() }
                return 0
            })
    }
}
