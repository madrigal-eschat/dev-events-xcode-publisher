import Foundation
import Testing

@testable import DevEventsCore

/// An in-memory transport that records what would be published and can fail
/// like a broker session.
final class FakeTransport: MQTTTransport {
    struct Call: Equatable {
        let messages: [MQTTMessage]
        let options: MQTTConnectOptions
    }

    let recorded = Locked<[Call]>([])
    let failure: MQTTError?

    init(failure: MQTTError? = nil) {
        self.failure = failure
    }

    func publish(_ messages: [MQTTMessage], options: MQTTConnectOptions) async throws {
        recorded.withLock { $0.append(Call(messages: messages, options: options)) }
        if let failure { throw failure }
    }

    var calls: [Call] { recorded.withLock { $0 } }
}

struct MQTTErrorTests {
    @Test func codesAreStable() {
        #expect(MQTTError.connectionFailed("x").code == "connection_failed")
        #expect(MQTTError.connectionClosed.code == "connection_closed")
        #expect(MQTTError.timedOut.code == "timed_out")
        #expect(MQTTError.malformedPacket.code == "malformed_packet")
        #expect(MQTTError.refused(code: 4).code == "broker_auth_failed")
        #expect(MQTTError.refused(code: 5).code == "broker_auth_failed")
        #expect(MQTTError.refused(code: 2).code == "broker_refused_2")
    }

    @Test func messageAndOptionsCarryTheirFields() {
        let message = MQTTMessage(topic: "t", payload: Data("{}".utf8))
        let options = MQTTConnectOptions(clientId: "c", username: "u", password: "p")
        #expect(message.topic == "t" && message.payload == Data("{}".utf8))
        #expect(options.clientId == "c" && options.username == "u" && options.password == "p")
    }
}
