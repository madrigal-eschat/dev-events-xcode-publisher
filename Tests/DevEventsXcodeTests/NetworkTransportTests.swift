import DevEventsCore
import Foundation
import Testing

@testable import DevEventsXcode

@Suite(.serialized)
struct NetworkTransportTests {
    let message = MQTTMessage(topic: "dev-events/test", payload: Data(#"{"a":1}"#.utf8))
    let options = MQTTConnectOptions(clientId: "c", username: nil, password: nil)

    func endpoint(_ port: UInt16) throws -> BrokerEndpoint {
        try BrokerEndpoint(url: "tcp://127.0.0.1:\(port)")
    }

    @Test func publishesToBroker() async throws {
        let broker = try FakeBroker()
        defer { broker.stop() }
        let port = try await broker.start()
        try await publishOnce([message], options: options, transport: NetworkTransport(endpoint: endpoint(port)))
        let expected =
            try MQTTPacket.connect(clientId: "c", username: nil, password: nil, keepAlive: 30)
            + MQTTPacket.publish(topic: message.topic, payload: message.payload) + MQTTPacket.disconnect
        #expect(await eventually { broker.received.current == expected })
    }

    @Test func reportsRefusal() async throws {
        let broker = try FakeBroker(mode: .refuse(code: 5))
        defer { broker.stop() }
        let port = try await broker.start()
        await #expect(throws: MQTTError.refused(code: 5)) {
            try await publishOnce([message], options: options, transport: NetworkTransport(endpoint: endpoint(port)))
        }
    }

    @Test func timesOutWhenBrokerIsSilent() async throws {
        let broker = try FakeBroker(mode: .silent)
        defer { broker.stop() }
        let port = try await broker.start()
        let transport = NetworkTransport(endpoint: try endpoint(port), timeout: 0.3)
        await #expect(throws: MQTTError.timedOut) {
            try await publishOnce([message], options: options, transport: transport)
        }
    }

    @Test func failsWhenNothingListens() async throws {
        let broker = try FakeBroker()
        let port = try await broker.start()
        broker.stop()
        try await Task.sleep(for: .milliseconds(100))
        let transport = NetworkTransport(endpoint: try endpoint(port), timeout: 3)
        do {
            try await publishOnce([message], options: options, transport: transport)
            Issue.record("expected a failure")
        } catch let error as MQTTError {
            #expect(error.code == "connection_failed" || error.code == "timed_out")
        }
    }

    @Test func sendAndReceiveFailAfterClose() async throws {
        let broker = try FakeBroker(mode: .silent)
        defer { broker.stop() }
        let port = try await broker.start()
        let transport = NetworkTransport(endpoint: try endpoint(port), timeout: 5)
        try await transport.open()
        transport.close()
        await #expect(throws: MQTTError.self) { try await transport.send(Data([1])) }
        await #expect(throws: MQTTError.self) { _ = try await transport.receive(exactly: 4) }
    }

    @Test func receiveFailsWhenBrokerCloses() async throws {
        let broker = try FakeBroker(mode: .silent)
        let port = try await broker.start()
        let transport = NetworkTransport(endpoint: try endpoint(port), timeout: 5)
        try await transport.open()
        try await transport.send(Data([1]))
        #expect(await eventually { !broker.received.current.isEmpty })
        broker.stop()
        await #expect(throws: MQTTError.connectionClosed) { _ = try await transport.receive(exactly: 4) }
        transport.close()
    }

    @Test func tlsEndpointBuildsTransport() throws {
        _ = NetworkTransport(endpoint: try BrokerEndpoint(url: "mqtts://127.0.0.1"))
    }

    @Test func onceRunsOnce() {
        let once = Once()
        let count = Locked(0)
        once.run { count.withLock { $0 += 1 } }
        once.run { count.withLock { $0 += 1 } }
        #expect(count.current == 1)
    }
}
