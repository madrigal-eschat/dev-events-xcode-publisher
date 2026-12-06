import Foundation
import Testing

@testable import DevEventsCore

/// An in-memory broker side: records what the client sends and replays a
/// scripted response.
final class FakeTransport: MQTTTransport {
    struct State {
        var sent: [Data] = []
        var opened = false
        var closed = false
    }

    let state = Locked(State())
    let connack: Data
    let openError: MQTTError?

    init(connack: Data = Data([0x20, 0x02, 0x00, 0x00]), openError: MQTTError? = nil) {
        self.connack = connack
        self.openError = openError
    }

    func open() async throws {
        if let openError { throw openError }
        state.withLock { $0.opened = true }
    }

    func send(_ data: Data) async throws {
        state.withLock { $0.sent.append(data) }
    }

    func receive(exactly count: Int) async throws -> Data {
        guard connack.count >= count else { throw MQTTError.connectionClosed }
        return connack.prefix(count)
    }

    func close() {
        state.withLock { $0.closed = true }
    }

    var sent: [Data] { state.withLock { $0.sent } }
    var closed: Bool { state.withLock { $0.closed } }
}

struct MQTTPacketTests {
    @Test func connectWithoutCredentials() throws {
        let packet = try MQTTPacket.connect(clientId: "c1", username: nil, password: "ignored", keepAlive: 30)
        #expect([UInt8](packet) == [0x10, 14, 0, 4, 77, 81, 84, 84, 4, 0x02, 0, 30, 0, 2, 99, 49])
    }

    @Test func connectWithUsernameAndPassword() throws {
        let packet = try MQTTPacket.connect(clientId: "c", username: "u", password: "p", keepAlive: 300)
        #expect([UInt8](packet) == [0x10, 19, 0, 4, 77, 81, 84, 84, 4, 0xC2, 1, 44, 0, 1, 99, 0, 1, 117, 0, 1, 112])
    }

    @Test func connectWithUsernameOnly() throws {
        let packet = try MQTTPacket.connect(clientId: "c", username: "u", password: "", keepAlive: 0)
        #expect([UInt8](packet)[9] == 0x82)
        let empty = try MQTTPacket.connect(clientId: "c", username: "", password: "p", keepAlive: 0)
        #expect([UInt8](empty)[9] == 0x02)
    }

    @Test func publishPacket() throws {
        let packet = try MQTTPacket.publish(topic: "a/b", payload: Data("{}".utf8))
        #expect([UInt8](packet) == [0x30, 7, 0, 3, 97, 47, 98, 123, 125])
        #expect(MQTTPacket.disconnect == Data([0xE0, 0x00]))
    }

    @Test(
        arguments: [
            (0, [0x00]), (127, [0x7F]), (128, [0x80, 0x01]), (16_383, [0xFF, 0x7F]),
            (16_384, [0x80, 0x80, 0x01]), (268_435_455, [0xFF, 0xFF, 0xFF, 0x7F]),
        ] as [(Int, [UInt8])])
    func remainingLength(length: Int, bytes: [UInt8]) throws {
        #expect([UInt8](try MQTTPacket.remainingLength(length)) == bytes)
    }

    @Test func remainingLengthLimits() {
        #expect(throws: MQTTError.malformedPacket) { try MQTTPacket.remainingLength(268_435_456) }
        #expect(throws: MQTTError.malformedPacket) { try MQTTPacket.remainingLength(-1) }
        #expect(throws: MQTTError.stringTooLong) { try MQTTPacket.string(String(repeating: "a", count: 65_536)) }
    }

    @Test func connackHandling() throws {
        try MQTTPacket.checkConnack(Data([0x20, 0x02, 0x01, 0x00]))
        #expect(throws: MQTTError.refused(code: 5)) { try MQTTPacket.checkConnack(Data([0x20, 0x02, 0x00, 0x05])) }
        #expect(throws: MQTTError.malformedPacket) { try MQTTPacket.checkConnack(Data([0x20, 0x03, 0x00, 0x00])) }
        #expect(throws: MQTTError.malformedPacket) { try MQTTPacket.checkConnack(Data([0x30, 0x02, 0x00, 0x00])) }
        #expect(throws: MQTTError.malformedPacket) { try MQTTPacket.checkConnack(Data([0x20])) }
    }

    @Test func errorCodes() {
        #expect(MQTTError.connectionFailed("x").code == "connection_failed")
        #expect(MQTTError.connectionClosed.code == "connection_closed")
        #expect(MQTTError.timedOut.code == "timed_out")
        #expect(MQTTError.malformedPacket.code == "malformed_packet")
        #expect(MQTTError.refused(code: 4).code == "broker_auth_failed")
        #expect(MQTTError.refused(code: 5).code == "broker_auth_failed")
        #expect(MQTTError.refused(code: 2).code == "broker_refused_2")
        #expect(MQTTError.stringTooLong.code == "string_too_long")
    }
}

struct PublishOnceTests {
    let options = MQTTConnectOptions(clientId: "c", username: nil, password: nil)
    let message = MQTTMessage(topic: "t", payload: Data("{}".utf8))

    @Test func sendsConnectPublishDisconnectAndCloses() async throws {
        let transport = FakeTransport()
        try await publishOnce([message], options: options, transport: transport)
        let sent = transport.sent
        #expect(sent.count == 3)
        #expect(sent[0].first == 0x10)
        #expect(sent[1] == (try MQTTPacket.publish(topic: "t", payload: Data("{}".utf8))))
        #expect(sent[2] == MQTTPacket.disconnect)
        #expect(transport.closed)
    }

    @Test func refusedConnectionPublishesNothingAndCloses() async {
        let transport = FakeTransport(connack: Data([0x20, 0x02, 0x00, 0x05]))
        await #expect(throws: MQTTError.refused(code: 5)) {
            try await publishOnce([message], options: options, transport: transport)
        }
        #expect(transport.sent.count == 1)
        #expect(transport.closed)
    }

    @Test func openFailureStillCloses() async {
        let transport = FakeTransport(openError: .connectionFailed("refused"))
        await #expect(throws: MQTTError.connectionFailed("refused")) {
            try await publishOnce([message], options: options, transport: transport)
        }
        #expect(transport.closed)
    }
}
