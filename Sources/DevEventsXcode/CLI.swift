import DevEventsCore
import Foundation

/// Somewhere to keep the broker password. `KeychainPasswordStore` is the
/// real one.
public protocol PasswordStore: Sendable {
    func read() -> String?
    func save(_ password: String) throws
    func delete() throws
}

extension KeychainPasswordStore: PasswordStore {}

/// The `devevents-xcode` command line. All side effects go through
/// `Dependencies`, so every command is testable.
public struct CLI: Sendable {
    public struct Dependencies: Sendable {
        public var paths: SupportPaths
        public var executable: String
        public var environment: [String: String]
        public var hostname: String
        public var processID: Int32
        public var passwords: any PasswordStore
        public var readStandardInput: @Sendable () -> String?
        public var standardOutput: @Sendable (String) -> Void
        public var standardError: @Sendable (String) -> Void
        public var localAddresses: @Sendable () -> [String]
        public var makeTransport: @Sendable (BrokerEndpoint) -> any MQTTTransport
        public var now: @Sendable () -> Date
        public var makeID: @Sendable () -> String
        public var readTestSummary: @Sendable (_ projectRoot: String?, _ startedAt: Date?) -> TestSummary?
        public var listDirectory: @Sendable (String) -> [String]?
        public var runWatcher: @Sendable (PublisherSettings, EventPublisher) async -> Int32

        public init(
            paths: SupportPaths, executable: String, environment: [String: String], hostname: String,
            processID: Int32, passwords: any PasswordStore, readStandardInput: @escaping @Sendable () -> String?,
            standardOutput: @escaping @Sendable (String) -> Void, standardError: @escaping @Sendable (String) -> Void,
            localAddresses: @escaping @Sendable () -> [String],
            makeTransport: @escaping @Sendable (BrokerEndpoint) -> any MQTTTransport,
            now: @escaping @Sendable () -> Date, makeID: @escaping @Sendable () -> String,
            readTestSummary: @escaping @Sendable (_ projectRoot: String?, _ startedAt: Date?) -> TestSummary?,
            listDirectory: @escaping @Sendable (String) -> [String]?,
            runWatcher: @escaping @Sendable (PublisherSettings, EventPublisher) async -> Int32
        ) {
            self.paths = paths
            self.executable = executable
            self.environment = environment
            self.hostname = hostname
            self.processID = processID
            self.passwords = passwords
            self.readStandardInput = readStandardInput
            self.standardOutput = standardOutput
            self.standardError = standardError
            self.localAddresses = localAddresses
            self.makeTransport = makeTransport
            self.now = now
            self.makeID = makeID
            self.readTestSummary = readTestSummary
            self.listDirectory = listDirectory
            self.runWatcher = runWatcher
        }
    }

    public static let usage = """
        Usage: devevents-xcode <command>

        Publishing (called by Xcode Behaviors, LLDB and launchd):
          behavior <build-started|build-succeeded|build-failed|test-started|test-succeeded|test-failed>
          breakpoint [--file <path>] [--line <n>]
          watch

        Setup:
          config init|path|show
          password set        Reads the broker password from standard input.
          password clear
          install-behaviors
          install-lldb
          install-launch-agent
          version

        Settings: $XDG_CONFIG_HOME/dev-events/xcode-publisher.yaml
        (~/.config/dev-events/xcode-publisher.yaml when XDG_CONFIG_HOME is unset).
        """

    let dependencies: Dependencies

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
    }

    /// Runs one command and returns the exit status. Publishing commands
    /// exit 0 even when the broker is unreachable, so Xcode never shows a
    /// failing Behavior.
    public func run(_ arguments: [String]) async -> Int32 {
        switch arguments.first {
        case "behavior": return await behavior(Array(arguments.dropFirst()))
        case "breakpoint": return await breakpoint(Array(arguments.dropFirst()))
        case "watch": return await watch()
        case "config": return config(Array(arguments.dropFirst()))
        case "password": return password(Array(arguments.dropFirst()))
        case "install-behaviors": return installBehaviors()
        case "install-lldb": return installLLDB()
        case "install-launch-agent": return installLaunchAgent()
        case "version", "--version":
            dependencies.standardOutput(devEventsXcodeVersion)
            return 0
        case "help", "--help", "-h":
            dependencies.standardOutput(Self.usage)
            return 0
        default:
            dependencies.standardError(Self.usage)
            return 64
        }
    }

    // MARK: Settings

    func makePublisher(_ settings: PublisherSettings) -> EventPublisher {
        var settings = settings
        if settings.clientId.isEmpty { settings.clientId = "devevents-xcode" }
        let passwords = dependencies.passwords
        let environment = PublishEnvironment(
            hostname: dependencies.hostname, home: dependencies.paths.home,
            localAddresses: dependencies.localAddresses, password: { passwords.read() }, now: dependencies.now,
            makeID: dependencies.makeID, makeTransport: dependencies.makeTransport)
        return EventPublisher(
            settings: settings, environment: environment, clientIdSuffix: "-\(dependencies.processID)")
    }

    func publish(_ event: DevEvent, projectRoot: String?) async -> Int32 {
        let settings: PublisherSettings
        do {
            settings = try loadSettings()
        } catch {
            dependencies.standardError("devevents-xcode: \(error)")
            return 0
        }
        let outcome = await makePublisher(settings).publish(event, projectRoot: projectRoot)
        dependencies.standardError("devevents-xcode: \(event.type.rawValue) \(Self.describe(outcome))")
        return 0
    }

    static func describe(_ outcome: PublishOutcome) -> String {
        switch outcome {
        case .sent(let topic): "sent to \(topic)"
        case .disabled: "skipped (mode OFF)"
        case .offHomeNetwork: "skipped (not on home network)"
        case .failed(let code): "failed (\(code))"
        }
    }

    // MARK: Publishing commands

    func behavior(_ arguments: [String]) async -> Int32 {
        guard arguments.count == 1, let kind = BehaviorKind(rawValue: arguments[0]) else {
            dependencies.standardError(Self.usage)
            return 64
        }
        let handler = BehaviorHandler(
            store: FileStartTimeStore(directory: dependencies.paths.stateDirectory),
            readTestCounts: dependencies.readTestSummary)
        let (event, root) = handler.handle(kind, environment: dependencies.environment, now: dependencies.now())
        return await publish(event, projectRoot: root)
    }

    func breakpoint(_ arguments: [String]) async -> Int32 {
        var file: String?
        var line: Int?
        var remaining = arguments[...]
        while let flag = remaining.popFirst() {
            guard let value = remaining.popFirst() else {
                dependencies.standardError(Self.usage)
                return 64
            }
            switch flag {
            case "--file": file = value
            case "--line":
                guard let number = Int(value), number > 0 else {
                    dependencies.standardError(Self.usage)
                    return 64
                }
                line = number
            default:
                dependencies.standardError(Self.usage)
                return 64
            }
        }
        let root = file.flatMap { ProjectLocator.root(containing: $0, listDirectory: dependencies.listDirectory) }
        let relative = file.map { projectRelativePath($0, root: root, home: dependencies.paths.home) }
        return await publish(.breakpointHit(filePath: relative, line: line), projectRoot: root)
    }

    func watch() async -> Int32 {
        do {
            let settings = try loadSettings()
            if settings.allEventsOff {
                dependencies.standardError("devevents-xcode: every event is OFF; edit \(dependencies.paths.configFile)")
            }
            return await dependencies.runWatcher(settings, makePublisher(settings))
        } catch {
            dependencies.standardError("devevents-xcode: \(error)")
            return 78
        }
    }

    // MARK: Setup commands

    func config(_ arguments: [String]) -> Int32 {
        let path = dependencies.paths.configFile
        switch arguments {
        case ["path"]:
            dependencies.standardOutput(path)
            return 0
        case ["init"]:
            if FileManager.default.fileExists(atPath: path) {
                dependencies.standardOutput("Settings already exist at \(path)")
                return 0
            }
            do {
                if let migrated = try migrateLegacySettings() { return migrated.status }
            } catch {
                dependencies.standardError("devevents-xcode: \(error)")
                return 78
            }
            var settings = PublisherSettings()
            settings.clientId = "devevents-xcode-\(dependencies.makeID().prefix(8))"
            return write(settings.encodedYAMLOrEmpty, to: path, done: "Wrote default settings to \(path)")
        case ["show"]:
            do {
                let settings = try loadSettings()
                dependencies.standardOutput(String(decoding: settings.encodedYAMLOrEmpty, as: UTF8.self))
                let stored = dependencies.passwords.read() != nil
                dependencies.standardOutput("Broker password: \(stored ? "stored in Keychain" : "not set")")
                return 0
            } catch {
                dependencies.standardError("devevents-xcode: \(error)")
                return 78
            }
        default:
            dependencies.standardError(Self.usage)
            return 64
        }
    }

    func password(_ arguments: [String]) -> Int32 {
        do {
            switch arguments {
            case ["set"]:
                let line = dependencies.readStandardInput()?.split(separator: "\n").first.map(String.init) ?? ""
                guard !line.isEmpty else {
                    dependencies.standardError("devevents-xcode: no password on standard input")
                    return 65
                }
                try dependencies.passwords.save(line)
                dependencies.standardOutput("Broker password stored in Keychain")
            case ["clear"]:
                try dependencies.passwords.delete()
                dependencies.standardOutput("Broker password removed from Keychain")
            default:
                dependencies.standardError(Self.usage)
                return 64
            }
            return 0
        } catch {
            dependencies.standardError("devevents-xcode: \(error)")
            return 74
        }
    }

    func installBehaviors() -> Int32 {
        let directory = dependencies.paths.behaviorsDirectory
        var lines = ["In Xcode, open Settings > Behaviors. For each entry, tick Run, choose Script, and pick:"]
        for kind in BehaviorKind.allCases {
            let path = "\(directory)/\(Installers.behaviorScriptName(kind))"
            let status = write(
                Data(Installers.behaviorScript(kind, executable: dependencies.executable).utf8), to: path,
                done: nil, permissions: 0o755)
            if status != 0 { return status }
            lines.append("  \(kind.xcodeBehaviorName): \(path)")
        }
        dependencies.standardOutput(lines.joined(separator: "\n"))
        return 0
    }

    func installLLDB() -> Int32 {
        let path = dependencies.paths.lldbScript
        let status = write(Data(Installers.lldbScript(executable: dependencies.executable).utf8), to: path, done: nil)
        if status != 0 { return status }
        dependencies.standardOutput(
            """
            Wrote \(path)
            Add these lines to ~/.lldbinit-Xcode (or ~/.lldbinit if you have no Xcode-specific file):

            \(Installers.lldbInitLines(scriptPath: path))
            """)
        return 0
    }

    func installLaunchAgent() -> Int32 {
        let path = dependencies.paths.launchAgentPlist
        let plist = Installers.launchAgentPlist(
            executable: dependencies.executable, logFile: dependencies.paths.logFile)
        let status = write(plist, to: path, done: nil)
        if status != 0 { return status }
        dependencies.standardOutput(
            """
            Wrote \(path)
            Start it with: launchctl bootstrap gui/$(id -u) \(Installers.shellQuoted(path))
            Stop it with:  launchctl bootout gui/$(id -u)/\(SupportPaths.launchAgentLabel)
            """)
        return 0
    }

    func write(_ data: Data, to path: String, done: String?, permissions: Int = 0o644) -> Int32 {
        let manager = FileManager.default
        do {
            try manager.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            try manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
        } catch {
            dependencies.standardError("devevents-xcode: could not write \(path)")
            return 73
        }
        if let done { dependencies.standardOutput(done) }
        return 0
    }
}

extension PublisherSettings {
    /// Settings YAML for writing; encoding plain values cannot fail.
    var encodedYAMLOrEmpty: Data { (try? encodedYAML()) ?? Data() }
}

// MARK: Settings file

extension CLI {
    /// Settings from the config file. When only the legacy JSON file
    /// exists, its settings are copied to the config file first.
    func loadSettings() throws -> PublisherSettings {
        let path = dependencies.paths.configFile
        if let data = FileManager.default.contents(atPath: path) {
            return try PublisherSettings.decode(from: data)
        }
        if let migrated = try migrateLegacySettings() {
            return migrated.settings
        }
        throw SettingsError("No settings file at \(path); create it with: devevents-xcode config init")
    }

    /// Copies the legacy JSON settings to the YAML config file, leaving the
    /// JSON file in place. Returns nil when there is no legacy file. A failed
    /// write is reported in `status`; the settings are still usable.
    func migrateLegacySettings() throws -> (settings: PublisherSettings, status: Int32)? {
        let paths = dependencies.paths
        guard let data = FileManager.default.contents(atPath: paths.legacyConfigFile) else { return nil }
        let settings = try PublisherSettings.decodeLegacyJSON(from: data)
        let status = write(settings.encodedYAMLOrEmpty, to: paths.configFile, done: nil)
        if status == 0 {
            dependencies.standardError(
                "devevents-xcode: copied settings from \(paths.legacyConfigFile) to \(paths.configFile)")
        }
        return (settings, status)
    }
}
