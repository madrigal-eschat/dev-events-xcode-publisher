import DevEventsCore
import Foundation
import Testing

@testable import DevEventsXcode

final class CLIHarness: @unchecked Sendable {
    let home: TemporaryDirectory
    let transport = RecordingTransport()
    let passwords: MemoryPasswordStore
    let stdout = Locked<[String]>([])
    let stderr = Locked<[String]>([])
    let watcherCalls = Locked<[PublisherSettings]>([])
    var environment: [String: String] = [:]
    var stdin: String?
    var summary: TestSummary?
    var clock = Date(timeIntervalSince1970: 1_782_730_800)

    init(passwordFailure: Error? = nil) throws {
        home = try TemporaryDirectory()
        passwords = MemoryPasswordStore(failure: passwordFailure)
    }

    var paths: SupportPaths { SupportPaths(home: home.path, xdgConfigHome: environment["XDG_CONFIG_HOME"]) }

    func configure(_ edit: (inout PublisherSettings) -> Void) throws {
        var settings = PublisherSettings()
        settings.clientId = "cid"
        edit(&settings)
        try home.write(".config/dev-events/xcode-publisher.yaml", "")
        try settings.encodedYAML().write(to: URL(fileURLWithPath: paths.configFile))
    }

    func run(_ arguments: String...) async -> Int32 {
        let stdin = stdin
        let summary = summary
        let clock = clock
        let dependencies = CLI.Dependencies(
            paths: paths, executable: "/usr/local/bin/devevents-xcode", environment: environment,
            hostname: "jeff.local", processID: 42, passwords: passwords, readStandardInput: { stdin },
            standardOutput: { [stdout] line in stdout.withLock { $0.append(line) } },
            standardError: { [stderr] line in stderr.withLock { $0.append(line) } },
            localAddresses: { ["127.0.0.1"] }, makeTransport: { [transport] _ in transport }, now: { clock },
            makeID: { "0123456789abcdef" }, readTestSummary: { _, _ in summary },
            listDirectory: LocalSystem.listDirectory,
            runWatcher: { [watcherCalls] settings, publisher in
                watcherCalls.withLock { $0.append(settings) }
                return publisher.clientIdSuffix == "-42" ? 0 : 1
            })
        return await CLI(dependencies: dependencies).run(arguments)
    }
}

struct CLITests {
    @Test func versionAndHelp() async throws {
        let cli = try CLIHarness()
        #expect(await cli.run("version") == 0)
        #expect(await cli.run("--help") == 0)
        #expect(cli.stdout.current == [devEventsXcodeVersion, CLI.usage])
        #expect(await cli.run() == 64)
        #expect(await cli.run("nope") == 64)
        #expect(cli.stderr.current.count == 2)
    }

    @Test func missingConfigNamesThePathButBehaviorExitsZero() async throws {
        let cli = try CLIHarness()
        let message =
            "devevents-xcode: No settings file at \(cli.home.path)/.config/dev-events/xcode-publisher.yaml;"
            + " create it with: devevents-xcode config init"
        #expect(await cli.run("behavior", "build-started") == 0)
        #expect(cli.transport.connects.current.isEmpty)
        #expect(await cli.run("watch") == 78)
        #expect(await cli.run("config", "show") == 78)
        #expect(cli.watcherCalls.current.isEmpty)
        #expect(cli.stderr.current == [message, message, message])
    }

    @Test func legacyJSONIsMigratedOnceAndKept() async throws {
        let cli = try CLIHarness()
        var settings = PublisherSettings()
        settings.clientId = "legacy"
        settings.hostLabel = "box"
        settings.eventModes[.taskStarted] = .full
        let legacyJSON = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        let legacy = "Library/Application Support/dev-events-xcode/config.json"
        try cli.home.write(legacy, legacyJSON)
        #expect(await cli.run("behavior", "build-started") == 0)
        #expect(
            cli.stderr.current == [
                "devevents-xcode: copied settings from \(cli.paths.legacyConfigFile) to \(cli.paths.configFile)",
                "devevents-xcode: devevents.task.started sent to dev-events/box",
            ])
        #expect(cli.home.read(legacy) == legacyJSON)
        let migrated = try #require(FileManager.default.contents(atPath: cli.paths.configFile))
        #expect(try PublisherSettings.decode(from: migrated) == settings)
        // The YAML file now wins, so later changes to the JSON file are ignored.
        try cli.home.write(legacy, "not json")
        #expect(await cli.run("behavior", "build-started") == 0)
        #expect(cli.stderr.current.last == "devevents-xcode: devevents.task.started sent to dev-events/box")
    }

    @Test func configInitMigratesLegacyJSON() async throws {
        let cli = try CLIHarness()
        try cli.home.write("Library/Application Support/dev-events-xcode/config.json", #"{"username":"me"}"#)
        #expect(await cli.run("config", "init") == 0)
        #expect(cli.stdout.current.isEmpty)
        #expect(cli.stderr.current.first?.hasPrefix("devevents-xcode: copied settings from") == true)
        let migrated = try #require(FileManager.default.contents(atPath: cli.paths.configFile))
        let settings = try PublisherSettings.decode(from: migrated)
        #expect(settings.username == "me")
        #expect(settings.clientId.isEmpty)
    }

    @Test func invalidLegacyJSONIsReportedAndNotMigrated() async throws {
        let cli = try CLIHarness()
        try cli.home.write("Library/Application Support/dev-events-xcode/config.json", "[]")
        #expect(await cli.run("behavior", "build-started") == 0)
        #expect(await cli.run("config", "init") == 78)
        #expect(
            cli.stderr.current
                == Array(repeating: "devevents-xcode: Legacy settings file is not a JSON object", count: 2)
        )
        #expect(!FileManager.default.fileExists(atPath: cli.paths.configFile))
    }

    @Test func failedMigrationStillUsesLegacySettings() async throws {
        let cli = try CLIHarness()
        try cli.home.write(".config", "a file, not a folder")
        try cli.home.write(
            "Library/Application Support/dev-events-xcode/config.json",
            #"{"eventModes":{"devevents.task.started":"FULL"}}"#)
        #expect(await cli.run("behavior", "build-started") == 0)
        #expect(cli.stderr.current.first == "devevents-xcode: could not write \(cli.paths.configFile)")
        #expect(cli.stderr.current.last == "devevents-xcode: devevents.task.started sent to dev-events/jeff")
        #expect(await cli.run("config", "init") == 73)
    }

    @Test func configHonoursXDGConfigHome() async throws {
        let cli = try CLIHarness()
        cli.environment = ["XDG_CONFIG_HOME": "\(cli.home.path)/xdg"]
        #expect(await cli.run("config", "init") == 0)
        #expect(await cli.run("config", "path") == 0)
        #expect(cli.stdout.current.last == "\(cli.home.path)/xdg/dev-events/xcode-publisher.yaml")
        #expect(
            cli.home.read("xdg/dev-events/xcode-publisher.yaml")?.contains("clientId: devevents-xcode-01234567") == true
        )
        #expect(!FileManager.default.fileExists(atPath: "\(cli.home.path)/.config"))
    }

    @Test func behaviorPublishesBuildWithDuration() async throws {
        let cli = try CLIHarness()
        try cli.configure {
            $0.eventModes[.taskStarted] = .full
            $0.eventModes[.taskSucceeded] = .full
        }
        cli.environment = ["XcodeWorkspacePath": "\(cli.home.path)/app/App.xcworkspace"]
        #expect(await cli.run("behavior", "build-started") == 0)
        cli.clock += 2
        #expect(await cli.run("behavior", "build-succeeded") == 0)
        let json = cli.transport.publishedJSON
        #expect(json.count == 2)
        #expect(json[0].contains(#""data":{"name":"Build"}"#))
        #expect(json[1].contains(#""data":{"duration_ms":2000,"name":"Build"}"#))
        #expect(json[1].contains(#""subject":"~/app""#))
        #expect(cli.stderr.current.last == "devevents-xcode: devevents.task.succeeded sent to dev-events/jeff")
    }

    @Test func behaviorUsesTestSummary() async throws {
        let cli = try CLIHarness()
        try cli.configure { $0.eventModes[.testFailed] = .full }
        cli.summary = TestSummary(counts: TestCounts(passed: 5, failed: 1, skipped: 0), durationMs: 900)
        #expect(await cli.run("behavior", "test-failed") == 0)
        #expect(
            cli.transport.publishedJSON.first?.contains(
                #""data":{"duration_ms":900,"failed":1,"passed":5,"skipped":0}"#) == true)
    }

    @Test func behaviorRejectsUnknownKinds() async throws {
        let cli = try CLIHarness()
        #expect(await cli.run("behavior", "deploy") == 64)
        #expect(await cli.run("behavior") == 64)
    }

    @Test func invalidConfigIsReportedButBehaviorExitsZero() async throws {
        let cli = try CLIHarness()
        try cli.home.write(".config/dev-events/xcode-publisher.yaml", "brokerUrl: http://x")
        #expect(await cli.run("behavior", "test-started") == 0)
        #expect(cli.stderr.current == ["devevents-xcode: brokerUrl scheme must be tcp, mqtt, ssl or mqtts"])
        #expect(await cli.run("watch") == 78)
        #expect(await cli.run("config", "show") == 78)
    }

    @Test func breakpointPublishesProjectRelativeFile() async throws {
        let cli = try CLIHarness()
        try cli.configure { $0.eventModes[.breakpointHit] = .full }
        try cli.home.write("app/Package.swift", "")
        try cli.home.write("app/Sources/main.swift", "")
        #expect(await cli.run("breakpoint", "--file", "\(cli.home.path)/app/Sources/main.swift", "--line", "12") == 0)
        let json = cli.transport.publishedJSON.first ?? ""
        #expect(json.contains(#""data":{"file_path":"Sources/main.swift","line":12}"#))
        #expect(json.contains(#""subject":"~/app""#))
        #expect(await cli.run("breakpoint") == 0)
        #expect(cli.transport.publishedJSON.last?.contains(#""data":{}"#) == true)
    }

    @Test func breakpointRejectsBadArguments() async throws {
        let cli = try CLIHarness()
        #expect(await cli.run("breakpoint", "--line", "0") == 64)
        #expect(await cli.run("breakpoint", "--line", "x") == 64)
        #expect(await cli.run("breakpoint", "--file") == 64)
        #expect(await cli.run("breakpoint", "--column", "3") == 64)
    }

    @Test func watchRunsWatcherAndWarnsWhenAllOff() async throws {
        let cli = try CLIHarness()
        try cli.configure { _ in }
        #expect(await cli.run("watch") == 0)
        #expect(cli.watcherCalls.current.count == 1)
        #expect(cli.stderr.current.first?.contains("every event is OFF") == true)
        try cli.configure { $0.eventModes[.vcsPushed] = .redacted }
        #expect(await cli.run("watch") == 0)
        #expect(cli.stderr.current.count == 1)
    }

    @Test func configCommands() async throws {
        let cli = try CLIHarness()
        #expect(await cli.run("config", "path") == 0)
        #expect(await cli.run("config", "init") == 0)
        #expect(await cli.run("config", "init") == 0)
        cli.passwords.value.withLock { $0 = "secret" }
        #expect(await cli.run("config", "show") == 0)
        #expect(await cli.run("config") == 64)
        let output = cli.stdout.current
        #expect(output[0] == cli.paths.configFile)
        #expect(output[1] == "Wrote default settings to \(cli.paths.configFile)")
        #expect(output[2] == "Settings already exist at \(cli.paths.configFile)")
        #expect(output[3].contains("clientId: devevents-xcode-01234567\n"))
        #expect(!output[3].contains("secret"))
        #expect(output[4] == "Broker password: stored in Keychain")
        cli.passwords.value.withLock { $0 = nil }
        #expect(await cli.run("config", "show") == 0)
        #expect(cli.stdout.current.last == "Broker password: not set")
    }

    @Test func configInitReportsWriteFailure() async throws {
        let cli = try CLIHarness()
        try cli.home.write("Library/Application Support", "a file, not a folder")
        try cli.home.write(".config", "a file, not a folder")
        #expect(await cli.run("config", "init") == 73)
        #expect(cli.stderr.current.first?.hasPrefix("devevents-xcode: could not write") == true)
        #expect(await cli.run("install-behaviors") == 73)
        #expect(await cli.run("install-lldb") == 73)
    }

    @Test func passwordCommands() async throws {
        let cli = try CLIHarness()
        cli.stdin = "hunter2\nignored"
        #expect(await cli.run("password", "set") == 0)
        #expect(cli.passwords.read() == "hunter2")
        #expect(await cli.run("password", "clear") == 0)
        #expect(cli.passwords.read() == nil)
        cli.stdin = "\n"
        #expect(await cli.run("password", "set") == 65)
        cli.stdin = nil
        #expect(await cli.run("password", "set") == 65)
        #expect(await cli.run("password") == 64)
        #expect(!cli.stdout.current.joined().contains("hunter2"))
    }

    @Test func passwordStoreFailure() async throws {
        let cli = try CLIHarness(passwordFailure: KeychainPasswordStore.Failure(status: -1))
        cli.stdin = "pw"
        #expect(await cli.run("password", "set") == 74)
        #expect(await cli.run("password", "clear") == 74)
        #expect(cli.stderr.current == ["devevents-xcode: Keychain error -1", "devevents-xcode: Keychain error -1"])
    }

    @Test func passwordIsUsedForAuthenticatedBrokers() async throws {
        let cli = try CLIHarness()
        try cli.configure {
            $0.username = "u"
            $0.eventModes[.testStarted] = .full
        }
        cli.passwords.value.withLock { $0 = "pw" }
        #expect(await cli.run("behavior", "test-started") == 0)
        #expect(
            cli.transport.connects.current == [MQTTConnectOptions(clientId: "cid-42", username: "u", password: "pw")])
    }

    @Test func emptyClientIdFallsBack() async throws {
        let cli = try CLIHarness()
        try cli.configure {
            $0.clientId = ""
            $0.eventModes[.testStarted] = .full
        }
        #expect(await cli.run("behavior", "test-started") == 0)
        #expect(
            cli.transport.connects.current == [
                MQTTConnectOptions(clientId: "devevents-xcode-42", username: nil, password: nil)
            ])
    }

    @Test func installCommandsWriteFiles() async throws {
        let cli = try CLIHarness()
        #expect(await cli.run("install-behaviors") == 0)
        for kind in BehaviorKind.allCases {
            let path = "\(cli.paths.behaviorsDirectory)/\(kind.rawValue).sh"
            #expect(FileManager.default.isExecutableFile(atPath: path))
        }
        #expect(
            cli.stdout.current.last?.contains("Building > Starts: \(cli.paths.behaviorsDirectory)/build-started.sh")
                == true)
        #expect(await cli.run("install-lldb") == 0)
        #expect(FileManager.default.fileExists(atPath: cli.paths.lldbScript))
        #expect(cli.stdout.current.last?.contains("target stop-hook add -P devevents_lldb.BreakpointHook") == true)
        #expect(await cli.run("install-launch-agent") == 0)
        #expect(FileManager.default.fileExists(atPath: cli.paths.launchAgentPlist))
        #expect(cli.stdout.current.last?.contains("launchctl bootstrap gui/$(id -u)") == true)
    }

    @Test func installLaunchAgentReportsWriteFailure() async throws {
        let cli = try CLIHarness()
        try cli.home.write("Library/LaunchAgents", "file")
        #expect(await cli.run("install-launch-agent") == 73)
    }

    @Test func outcomesAreDescribedWithoutPayloads() {
        #expect(CLI.describe(.sent(topic: "t")) == "sent to t")
        #expect(CLI.describe(.disabled) == "skipped (mode OFF)")
        #expect(CLI.describe(.offHomeNetwork) == "skipped (not on home network)")
        #expect(CLI.describe(.failed(code: "timed_out")) == "failed (timed_out)")
    }
}
