import Foundation
import Testing

@testable import DevEventsCore
@testable import DevEventsXcode

/// Publishes through the real client to a throwaway loopback Mosquitto.
/// Runs only when `MQTT_INTEGRATION_URL` is set; see
/// `scripts/integration-test.sh`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MQTT_INTEGRATION_URL"] != nil))
struct IntegrationTests {
    let url = ProcessInfo.processInfo.environment["MQTT_INTEGRATION_URL"] ?? ""

    /// A minimal QoS 0 subscriber for the test: CONNECT, SUBSCRIBE, then
    /// read one PUBLISH.
    func subscribe(_ transport: NetworkTransport, topic: String) async throws {
        try await transport.open()
        try await transport.send(MQTTPacket.connect(clientId: "it-sub", username: nil, password: nil, keepAlive: 30))
        try MQTTPacket.checkConnack(await transport.receive(exactly: 4))
        let body = Data([0x00, 0x01]) + (try MQTTPacket.string(topic)) + Data([0x00])
        try await transport.send(MQTTPacket.packet(type: 0x82, body: body))
        let suback = try await transport.receive(exactly: 5)
        #expect([UInt8](suback) == [0x90, 0x03, 0x00, 0x01, 0x00])
    }

    func readPublish(_ transport: NetworkTransport) async throws -> (topic: String, payload: Data) {
        let header = try await transport.receive(exactly: 1)
        #expect(header.first == 0x30)
        var length = 0
        var multiplier = 1
        while true {
            let byte = try await transport.receive(exactly: 1)[0]
            length += Int(byte & 0x7F) * multiplier
            multiplier *= 128
            if byte & 0x80 == 0 { break }
        }
        let body = [UInt8](try await transport.receive(exactly: length))
        let topicLength = Int(body[0]) << 8 | Int(body[1])
        let topic = String(decoding: body[2..<(2 + topicLength)], as: UTF8.self)
        return (topic, Data(body[(2 + topicLength)...]))
    }

    @Test func publishesEnvelopeToMosquitto() async throws {
        let endpoint = try BrokerEndpoint(url: url)
        let subscriber = NetworkTransport(endpoint: endpoint, timeout: 15)
        defer { subscriber.close() }
        try await subscribe(subscriber, topic: "dev-events-it/#")

        var settings = PublisherSettings()
        settings.brokerUrl = url
        settings.clientId = "it-pub"
        settings.topicPrefix = "dev-events-it"
        settings.eventModes[.fileSaved] = .full
        let environment = PublishEnvironment(
            hostname: "itest.local", home: "/Users/it", localAddresses: { [] }, password: { nil },
            makeTransport: { NetworkTransport(endpoint: $0) })
        let publisher = EventPublisher(settings: settings, environment: environment, clientIdSuffix: "-1")
        let outcome = await publisher.publish(.fileSaved(filePath: "Sources/a.swift"), projectRoot: "/Users/it/app")
        #expect(outcome == .sent(topic: "dev-events-it/itest"))

        let (topic, payload) = try await readPublish(subscriber)
        #expect(topic == "dev-events-it/itest")
        let event = try #require(try JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(event["specversion"] as? String == "1.0")
        #expect(event["type"] as? String == "devevents.file.saved")
        #expect(event["source"] as? String == "editor/itest/xcode/xcode")
        #expect(event["sourcetype"] as? String == "editor")
        #expect(event["subject"] as? String == "~/app")
        #expect((event["data"] as? [String: String]) == ["file_path": "Sources/a.swift"])
    }
}
