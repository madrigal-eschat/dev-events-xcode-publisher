import Foundation

/// MQTT failures, reported by code so logs never carry broker secrets.
public enum MQTTError: Error, Equatable, Sendable {
    case connectionFailed(String)
    case connectionClosed
    case timedOut
    case malformedPacket
    case refused(code: UInt8)

    /// A short diagnostic code like the Orca publisher's.
    public var code: String {
        switch self {
        case .connectionFailed: "connection_failed"
        case .connectionClosed: "connection_closed"
        case .timedOut: "timed_out"
        case .malformedPacket: "malformed_packet"
        case .refused(let code): code == 4 || code == 5 ? "broker_auth_failed" : "broker_refused_\(code)"
        }
    }
}

/// A session to one broker: connects, publishes every message at QoS 0 and
/// disconnects, throwing `MQTTError` on failure. `MQTTNIOTransport`
/// implements it with mqtt-nio; tests use an in-memory fake.
public protocol MQTTTransport: Sendable {
    func publish(_ messages: [MQTTMessage], options: MQTTConnectOptions) async throws
}

/// One message ready to publish.
public struct MQTTMessage: Equatable, Sendable {
    public let topic: String
    public let payload: Data

    public init(topic: String, payload: Data) {
        self.topic = topic
        self.payload = payload
    }
}

/// Credentials and identity for a CONNECT.
public struct MQTTConnectOptions: Equatable, Sendable {
    public let clientId: String
    public let username: String?
    public let password: String?

    public init(clientId: String, username: String?, password: String?) {
        self.clientId = clientId
        self.username = username
        self.password = password
    }
}
