import Foundation
import Testing

@testable import DevEventsCore

struct SettingsTests {
    @Test func defaultsMatchSiblings() {
        let settings = PublisherSettings()
        #expect(settings.brokerUrl == "tcp://localhost:1883")
        #expect(settings.topicPrefix == "dev-events")
        #expect(settings.includeHost)
        #expect(settings.includeProject)
        #expect(settings.requireXcodeFrontmost)
        #expect(settings.homeSubnet.isEmpty)
        #expect(settings.allEventsOff)
        #expect(EventType.allCases.allSatisfy { settings.mode(for: $0) == .off })
    }

    @Test func emptyMappingDecodesToDefaults() throws {
        #expect(try PublisherSettings.decode(from: Data("{}".utf8)) == PublisherSettings())
    }

    static func customised() -> PublisherSettings {
        var settings = PublisherSettings()
        settings.username = "me"
        settings.clientId = "abc"
        settings.hostLabel = "box"
        settings.homeSubnet = "10.0.0.0/8"
        settings.watchPaths = ["/tmp/a"]
        settings.eventModes[.fileSaved] = .full
        settings.eventModes[.vcsPushed] = .redacted
        return settings
    }

    @Test func roundTripsThroughYAML() throws {
        let settings = Self.customised()
        let decoded = try PublisherSettings.decode(from: settings.encodedYAML())
        #expect(decoded == settings)
        #expect(!decoded.allEventsOff)
    }

    @Test func decodesLegacyJSON() throws {
        let settings = Self.customised()
        let encoder = JSONEncoder()
        #expect(try PublisherSettings.decodeLegacyJSON(from: encoder.encode(settings)) == settings)
        #expect(throws: SettingsError("Legacy settings file is not a JSON object")) {
            try PublisherSettings.decodeLegacyJSON(from: Data("[]".utf8))
        }
        #expect(throws: SettingsError("Invalid publisher setting: brokerUrl")) {
            try PublisherSettings.decodeLegacyJSON(from: Data(#"{"brokerUrl": 3}"#.utf8))
        }
    }

    @Test func encodedYAMLIsReadableAndHasNoPassword() throws {
        let yaml = String(decoding: try PublisherSettings().encodedYAML(), as: UTF8.self)
        #expect(!yaml.contains("password"))
        #expect(yaml.hasPrefix("brokerUrl: tcp://localhost:1883\n"))
        #expect(yaml.contains("  devevents.file.saved: 'OFF'\n"))
    }

    @Test func readsHandWrittenYAML() throws {
        let yaml = """
            # comments are allowed
            brokerUrl: mqtts://broker.example:8883
            includeHost: false
            watchPaths:
              - ~/src/app
            eventModes:
              devevents.task.started: FULL
              devevents.test.failed: REDACTED
              devevents.file.saved: OFF
            """
        let settings = try PublisherSettings.decode(from: Data(yaml.utf8))
        #expect(settings.brokerUrl == "mqtts://broker.example:8883")
        #expect(!settings.includeHost)
        #expect(settings.watchPaths == ["~/src/app"])
        #expect(settings.mode(for: .taskStarted) == .full)
        #expect(settings.mode(for: .testFailed) == .redacted)
        #expect(settings.mode(for: .fileSaved) == .off)
    }

    @Test(arguments: [
        ("includeHost: maybe", "Invalid publisher setting: includeHost"),
        ("watchPaths: nope", "Invalid publisher setting: watchPaths"),
        ("eventModes:\n  devevents.keypresses: FULL", "Unsupported event type in eventModes: devevents.keypresses"),
        (
            "eventModes:\n  devevents.file.saved: 'ON'",
            "Invalid mode for devevents.file.saved; use OFF, REDACTED or FULL"
        ),
        ("brokerUrl: tcp://u:p@host", "Broker URL must not contain a username or password"),
        ("topicPrefix: a/#", "topicPrefix must be non-empty and contain no MQTT wildcards"),
        ("topicPrefix: ''", "topicPrefix must be non-empty and contain no MQTT wildcards"),
        ("hostLabel: a/b", "hostLabel must not contain '/'"),
        ("homeSubnet: nope", "homeSubnet must be an IPv4 CIDR such as 192.168.1.0/24"),
        ("- a list", "Settings file is not a YAML mapping"),
        ("just text", "Settings file is not a YAML mapping"),
        ("", "Settings file is not a YAML mapping"),
        ("key: [unclosed", "Settings file is not a YAML mapping"),
    ])
    func rejectsInvalidSettings(yaml: String, message: String) {
        #expect(throws: SettingsError(message)) { try PublisherSettings.decode(from: Data(yaml.utf8)) }
    }

    @Test func settingsErrorDescribesItself() {
        #expect(SettingsError("x").description == "x")
    }
}
