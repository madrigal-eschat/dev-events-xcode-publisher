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

    @Test func emptyObjectDecodesToDefaults() throws {
        #expect(try PublisherSettings.decode(from: Data("{}".utf8)) == PublisherSettings())
    }

    @Test func roundTripsThroughJSON() throws {
        var settings = PublisherSettings()
        settings.username = "me"
        settings.clientId = "abc"
        settings.hostLabel = "box"
        settings.homeSubnet = "10.0.0.0/8"
        settings.watchPaths = ["/tmp/a"]
        settings.eventModes[.fileSaved] = .full
        settings.eventModes[.vcsPushed] = .redacted
        let decoded = try PublisherSettings.decode(from: settings.encodedJSON())
        #expect(decoded == settings)
        #expect(!decoded.allEventsOff)
    }

    @Test func encodedJSONHasNoPassword() throws {
        let json = String(decoding: try PublisherSettings().encodedJSON(), as: UTF8.self)
        #expect(!json.contains("password"))
        #expect(json.contains("\"devevents.file.saved\" : \"OFF\""))
    }

    @Test(arguments: [
        (#"{"brokerUrl": 3}"#, "Invalid publisher setting: brokerUrl"),
        (
            #"{"eventModes": {"devevents.keypresses": "FULL"}}"#,
            "Unsupported event type in eventModes: devevents.keypresses"
        ),
        (
            #"{"eventModes": {"devevents.file.saved": "ON"}}"#,
            "Invalid mode for devevents.file.saved; use OFF, REDACTED or FULL"
        ),
        (#"{"brokerUrl": "tcp://u:p@host"}"#, "Broker URL must not contain a username or password"),
        (#"{"topicPrefix": "a/#"}"#, "topicPrefix must be non-empty and contain no MQTT wildcards"),
        (#"{"topicPrefix": ""}"#, "topicPrefix must be non-empty and contain no MQTT wildcards"),
        (#"{"hostLabel": "a/b"}"#, "hostLabel must not contain '/'"),
        (#"{"homeSubnet": "nope"}"#, "homeSubnet must be an IPv4 CIDR such as 192.168.1.0/24"),
        ("[]", "Settings file is not a JSON object"),
        ("not json", "Settings file is not a JSON object"),
    ])
    func rejectsInvalidSettings(json: String, message: String) {
        #expect(throws: SettingsError(message)) { try PublisherSettings.decode(from: Data(json.utf8)) }
    }

    @Test func settingsErrorDescribesItself() {
        #expect(SettingsError("x").description == "x")
    }
}
