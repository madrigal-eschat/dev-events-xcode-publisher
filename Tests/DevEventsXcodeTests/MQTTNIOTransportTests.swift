import DevEventsCore
import Foundation
import MQTTNIO
import NIOCore
import Testing

@testable import DevEventsXcode

private typealias CoreError = DevEventsCore.MQTTError

@Suite(.serialized)
struct MQTTNIOTransportTests {
    let message = MQTTMessage(topic: "dev-events/test", payload: Data(#"{"a":1}"#.utf8))
    let options = MQTTConnectOptions(clientId: "c", username: nil, password: nil)

    func transport(_ port: UInt16, timeout: TimeInterval = 5, scheme: String = "tcp") throws -> MQTTNIOTransport {
        MQTTNIOTransport(
            endpoint: try BrokerEndpoint(url: "\(scheme)://127.0.0.1:\(port)"), connectTimeout: timeout,
            timeout: timeout)
    }

    @Test func publishesEveryMessageThenDisconnects() async throws {
        let broker = try FakeBroker()
        defer { broker.stop() }
        let port = try await broker.start()
        let second = MQTTMessage(topic: "dev-events/other", payload: Data("two".utf8))
        let credentials = MQTTConnectOptions(clientId: "client-1", username: "user", password: "secret")
        try await transport(port).publish([message, second], options: credentials)
        #expect(await eventually { broker.received.current.suffix(2) == Data([0xE0, 0x00]) })
        let bytes = broker.received.current
        #expect(bytes.first == 0x10)
        for expected in ["client-1", "user", "secret", "dev-events/test", #"{"a":1}"#, "dev-events/other", "two"] {
            #expect(bytes.range(of: Data(expected.utf8)) != nil, "missing \(expected)")
        }
    }

    @Test func reportsAuthRefusalByCode() async throws {
        for code: UInt8 in [4, 5] {
            let broker = try FakeBroker(mode: .refuse(code: code))
            defer { broker.stop() }
            let port = try await broker.start()
            let transport = try transport(port)
            await #expect(throws: CoreError.refused(code: code)) {
                try await transport.publish([message], options: options)
            }
            #expect(CoreError.refused(code: code).code == "broker_auth_failed")
        }
    }

    @Test func timesOutWhenBrokerIsSilent() async throws {
        let broker = try FakeBroker(mode: .silent)
        defer { broker.stop() }
        let port = try await broker.start()
        let transport = try transport(port, timeout: 0.3)
        let started = Date()
        await #expect(throws: CoreError.timedOut) { try await transport.publish([message], options: options) }
        #expect(Date().timeIntervalSince(started) < 3)
    }

    @Test func failsWhenNothingListens() async throws {
        let broker = try FakeBroker()
        let port = try await broker.start()
        broker.stop()
        try await Task.sleep(for: .milliseconds(100))
        let transport = MQTTNIOTransport(endpoint: try BrokerEndpoint(url: "tcp://127.0.0.1:\(port)"))
        let started = Date()
        defer { #expect(Date().timeIntervalSince(started) < 1) }
        do {
            try await transport.publish([message], options: options)
            Issue.record("expected a failure")
        } catch let error as CoreError {
            #expect(error.code == "connection_failed" || error.code == "timed_out")
        }
    }

    @Test func tlsEndpointFailsAgainstPlainBroker() async throws {
        let broker = try FakeBroker(mode: .silent)
        defer { broker.stop() }
        let port = try await broker.start()
        let transport = try transport(port, timeout: 0.5, scheme: "mqtts")
        await #expect(throws: CoreError.self) { try await transport.publish([message], options: options) }
    }

    @Test func mapsMQTTNIOErrorsToStableCodes() {
        typealias NIOError = MQTTNIO.MQTTError
        let table: [(Error, CoreError)] = [
            (NIOError.connectionError(.badUserNameOrPassword), .refused(code: 4)),
            (NIOError.connectionError(.notAuthorized), .refused(code: 5)),
            (NIOError.connectionError(.identifierRejected), .refused(code: 2)),
            (NIOError.timeout, .timedOut),
            (ChannelError.connectTimeout(.seconds(1)), .timedOut),
            (NIOError.noConnection, .connectionClosed),
            (NIOError.serverClosedConnection, .connectionClosed),
            (NIOError.failedToConnect, .malformedPacket),
            (NIOError.decodeError, .malformedPacket),
            (MQTTPacketError.badParameter, .malformedPacket),
            (NIOError.alreadyConnected, .connectionFailed(String(describing: NIOError.alreadyConnected))),
            (ChannelError.ioOnClosedChannel, .connectionFailed(String(describing: ChannelError.ioOnClosedChannel))),
        ]
        for (error, expected) in table {
            #expect(MQTTNIOTransport.mapError(error) == expected)
        }
    }
}
