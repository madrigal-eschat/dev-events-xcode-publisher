import DevEventsCore
import Foundation
import MQTTNIO
import NIOCore
import NIOTransportServices
import Testing

@testable import DevEventsXcode

/// Publishes through the real client to a throwaway loopback Mosquitto.
/// Runs only when `MQTT_INTEGRATION_URL` is set; see
/// `scripts/integration-test.sh`, which also sets `MQTT_AUTH_INTEGRATION_URL`
/// to a listener that rejects every login.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MQTT_INTEGRATION_URL"] != nil))
struct IntegrationTests {
    let url = ProcessInfo.processInfo.environment["MQTT_INTEGRATION_URL"] ?? ""
    let authUrl = ProcessInfo.processInfo.environment["MQTT_AUTH_INTEGRATION_URL"] ?? ""

    func publisher(url: String, username: String = "", password: String? = nil) -> EventPublisher {
        var settings = PublisherSettings()
        settings.brokerUrl = url
        settings.clientId = "it-pub"
        settings.username = username
        settings.topicPrefix = "dev-events-it"
        settings.eventModes[.fileSaved] = .full
        let environment = PublishEnvironment(
            hostname: "itest.local", home: "/Users/it", localAddresses: { [] }, password: { password },
            makeTransport: { MQTTNIOTransport(endpoint: $0, timeout: 5) })
        return EventPublisher(settings: settings, environment: environment, clientIdSuffix: "-1")
    }

    @Test func publishesEnvelopeToMosquitto() async throws {
        let endpoint = try BrokerEndpoint(url: url)
        let group = NIOTSEventLoopGroup(loopCount: 1)
        let subscriber = MQTTClient(
            host: endpoint.host, port: Int(endpoint.port), identifier: "it-sub", eventLoopGroupProvider: .shared(group),
            configuration: .init(version: .v3_1_1, timeout: .seconds(5)))
        let inbox = Locked<[MQTTPublishInfo]>([])
        subscriber.addPublishListener(named: "it") { result in
            if case .success(let info) = result { inbox.withLock { $0.append(info) } }
        }
        try await subscriber.connect()
        _ = try await subscriber.subscribe(to: [MQTTSubscribeInfo(topicFilter: "dev-events-it/#", qos: .atMostOnce)])

        let outcome = await publisher(url: url).publish(
            .fileSaved(filePath: "Sources/a.swift"), projectRoot: "/Users/it/app")
        #expect(outcome == .sent(topic: "dev-events-it/itest"))

        _ = await eventually(timeout: 10) { !inbox.current.isEmpty }
        let received = inbox.current.first
        try await subscriber.shutdown()
        try await group.shutdownGracefully()
        let info = try #require(received)
        #expect(info.topicName == "dev-events-it/itest")
        let payload = Data(info.payload.readableBytesView)
        let event = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(event["specversion"] as? String == "1.0")
        #expect(event["type"] as? String == "devevents.file.saved")
        #expect(event["source"] as? String == "editor/itest/xcode/xcode")
        #expect(event["sourcetype"] as? String == "editor")
        #expect(event["subject"] as? String == "~/app")
        #expect((event["data"] as? [String: String]) == ["file_path": "Sources/a.swift"])
    }

    @Test func wrongPasswordIsReportedAsAuthFailure() async throws {
        let rejecting = try #require(authUrl.isEmpty ? nil : authUrl, "MQTT_AUTH_INTEGRATION_URL is not set")
        let outcome = await publisher(url: rejecting, username: "someone", password: "wrong-password").publish(
            .fileSaved(filePath: "a.swift"), projectRoot: nil)
        #expect(outcome == .failed(code: "broker_auth_failed"))
    }
}
