import Foundation
import Testing

@testable import DevEventsCore

struct PublisherTests {
    static func environment(
        transport: FakeTransport, addresses: [String] = ["192.168.1.2"], password: String? = "pw",
        endpoints: Locked<[BrokerEndpoint]>? = nil
    ) -> PublishEnvironment {
        PublishEnvironment(
            hostname: "jeff.local", home: "/Users/j", localAddresses: { addresses }, password: { password },
            now: { Date(timeIntervalSince1970: 1_782_730_800) }, makeID: { "fixed-id" },
            makeTransport: { endpoint in
                endpoints?.withLock { $0.append(endpoint) }
                return transport
            })
    }

    static func settings(_ mode: EventMode = .full) -> PublisherSettings {
        var settings = PublisherSettings()
        settings.clientId = "cid"
        settings.eventModes[.fileSaved] = mode
        return settings
    }

    @Test func buildsMessageWithSubjectAndTopic() throws {
        let publisher = EventPublisher(
            settings: Self.settings(), environment: Self.environment(transport: FakeTransport()), clientIdSuffix: "")
        let message = try #require(
            publisher.message(for: .fileSaved(filePath: "a.swift"), projectRoot: "/Users/j/app"))
        #expect(message.topic == "dev-events/jeff")
        let json = String(decoding: message.payload, as: UTF8.self)
        #expect(json.contains(#""subject":"~/app""#))
        #expect(json.contains(#""source":"editor/jeff/xcode/xcode""#))
        #expect(json.contains(#""id":"fixed-id""#))
        #expect(json.contains(#""file_path":"a.swift""#))
    }

    @Test func includeProjectOffDropsSubject() throws {
        var settings = Self.settings()
        settings.includeProject = false
        settings.includeHost = false
        settings.hostLabel = "anon"
        let publisher = EventPublisher(
            settings: settings, environment: Self.environment(transport: FakeTransport()), clientIdSuffix: "")
        let message = try #require(publisher.message(for: .fileSaved(filePath: "a"), projectRoot: "/Users/j/app"))
        #expect(message.topic == "dev-events")
        let json = String(decoding: message.payload, as: UTF8.self)
        #expect(!json.contains("subject"))
        #expect(json.contains("editor/anon/xcode/xcode"))
    }

    @Test func offModeIsNotPublished() async {
        let transport = FakeTransport()
        let publisher = EventPublisher(
            settings: Self.settings(.off), environment: Self.environment(transport: transport), clientIdSuffix: "")
        #expect(await publisher.publish(.fileSaved(filePath: "a"), projectRoot: nil) == .disabled)
        #expect(transport.sent.isEmpty)
    }

    @Test func offHomeNetworkIsNotPublished() async {
        var settings = Self.settings()
        settings.homeSubnet = "10.0.0.0/8"
        let transport = FakeTransport()
        let publisher = EventPublisher(
            settings: settings, environment: Self.environment(transport: transport), clientIdSuffix: "")
        #expect(await publisher.publish(.fileSaved(filePath: "a"), projectRoot: nil) == .offHomeNetwork)
        #expect(transport.sent.isEmpty)
    }

    @Test func publishesWithCredentialsAndSuffixedClientId() async throws {
        var settings = Self.settings()
        settings.username = "user"
        settings.brokerUrl = "mqtts://broker.example:8884"
        let transport = FakeTransport()
        let endpoints = Locked<[BrokerEndpoint]>([])
        let publisher = EventPublisher(
            settings: settings, environment: Self.environment(transport: transport, endpoints: endpoints),
            clientIdSuffix: "-7")
        #expect(await publisher.publish(.fileSaved(filePath: "a"), projectRoot: nil) == .sent(topic: "dev-events/jeff"))
        let expected = try MQTTPacket.connect(clientId: "cid-7", username: "user", password: "pw", keepAlive: 30)
        #expect(transport.sent.first == expected)
        #expect(endpoints.withLock { $0 } == [try BrokerEndpoint(url: "mqtts://broker.example:8884")])
    }

    @Test func passwordIsNotSentWithoutUsername() async throws {
        let transport = FakeTransport()
        let publisher = EventPublisher(
            settings: Self.settings(), environment: Self.environment(transport: transport), clientIdSuffix: "")
        _ = await publisher.publish(.fileSaved(filePath: "a"), projectRoot: nil)
        let expected = try MQTTPacket.connect(clientId: "cid", username: nil, password: nil, keepAlive: 30)
        #expect(transport.sent.first == expected)
    }

    @Test func reportsBrokerFailuresByCode() async {
        let publisher = EventPublisher(
            settings: Self.settings(),
            environment: Self.environment(transport: FakeTransport(connack: Data([0x20, 0x02, 0x00, 0x04]))),
            clientIdSuffix: "")
        #expect(
            await publisher.publish(.fileSaved(filePath: "a"), projectRoot: nil) == .failed(code: "broker_auth_failed"))
    }

    @Test func reportsInvalidBrokerURL() async {
        var settings = Self.settings()
        settings.brokerUrl = "http://nope"
        let publisher = EventPublisher(
            settings: settings, environment: Self.environment(transport: FakeTransport()), clientIdSuffix: "")
        #expect(
            await publisher.publish(.fileSaved(filePath: "a"), projectRoot: nil) == .failed(code: "invalid_broker_url"))
    }

    @Test func defaultEnvironmentClockAndIDs() {
        let environment = PublishEnvironment(
            hostname: "h", home: "/", localAddresses: { [] }, password: { nil },
            makeTransport: { _ in FakeTransport() })
        #expect(abs(environment.now().timeIntervalSinceNow) < 5)
        let id = environment.makeID()
        #expect(id.count == 36)
        #expect(id == id.lowercased())
    }
}
