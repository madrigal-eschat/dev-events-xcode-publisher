import Foundation

/// MQTT failures, reported by code so logs never carry broker secrets.
public enum MQTTError: Error, Equatable, Sendable {
    case connectionFailed(String)
    case connectionClosed
    case timedOut
    case malformedPacket
    case refused(code: UInt8)
    case stringTooLong

    /// A short diagnostic code like the Orca publisher's.
    public var code: String {
        switch self {
        case .connectionFailed: "connection_failed"
        case .connectionClosed: "connection_closed"
        case .timedOut: "timed_out"
        case .malformedPacket: "malformed_packet"
        case .refused(let code): code == 4 || code == 5 ? "broker_auth_failed" : "broker_refused_\(code)"
        case .stringTooLong: "string_too_long"
        }
    }
}

/// MQTT 3.1.1 packet encoding for the four packets a QoS 0 publisher needs.
public enum MQTTPacket {
    /// CONNECT with a clean session. The password is sent only with a
    /// username, as MQTT 3.1.1 requires.
    public static func connect(clientId: String, username: String?, password: String?, keepAlive: UInt16) throws -> Data
    {
        var flags: UInt8 = 0x02
        var payload = try string(clientId)
        if let username, !username.isEmpty {
            flags |= 0x80
            payload += try string(username)
            if let password, !password.isEmpty {
                flags |= 0x40
                payload += try string(password)
            }
        }
        var variable = try string("MQTT")
        variable.append(contentsOf: [0x04, flags, UInt8(keepAlive >> 8), UInt8(keepAlive & 0xFF)])
        return try packet(type: 0x10, body: variable + payload)
    }

    /// PUBLISH at QoS 0, not retained.
    public static func publish(topic: String, payload: Data) throws -> Data {
        try packet(type: 0x30, body: string(topic) + payload)
    }

    public static let disconnect = Data([0xE0, 0x00])

    /// Checks a 4-byte CONNACK and throws if the broker refused.
    public static func checkConnack(_ bytes: Data) throws {
        let bytes = [UInt8](bytes)
        guard bytes.count == 4, bytes[0] == 0x20, bytes[1] == 0x02 else { throw MQTTError.malformedPacket }
        if bytes[3] != 0 { throw MQTTError.refused(code: bytes[3]) }
    }

    static func string(_ value: String) throws -> Data {
        let utf8 = Data(value.utf8)
        guard utf8.count <= 0xFFFF else { throw MQTTError.stringTooLong }
        return Data([UInt8(utf8.count >> 8), UInt8(utf8.count & 0xFF)]) + utf8
    }

    static func packet(type: UInt8, body: Data) throws -> Data {
        try Data([type]) + remainingLength(body.count) + body
    }

    /// The variable-length "remaining length" field (1 to 4 bytes).
    static func remainingLength(_ length: Int) throws -> Data {
        guard length >= 0, length <= 268_435_455 else { throw MQTTError.malformedPacket }
        var value = length
        var bytes = Data()
        repeat {
            var byte = UInt8(value % 128)
            value /= 128
            if value > 0 { byte |= 0x80 }
            bytes.append(byte)
        } while value > 0
        return bytes
    }
}

/// A byte stream to a broker. `NetworkTransport` implements it with
/// Network.framework; tests use an in-memory fake.
public protocol MQTTTransport: Sendable {
    func open() async throws
    func send(_ data: Data) async throws
    /// Reads exactly `count` bytes.
    func receive(exactly count: Int) async throws -> Data
    func close()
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

/// Connects, publishes at QoS 0, and disconnects. The transport is always
/// closed, also on failure.
public func publishOnce(_ messages: [MQTTMessage], options: MQTTConnectOptions, transport: any MQTTTransport)
    async throws
{
    defer { transport.close() }
    try await transport.open()
    try await transport.send(
        MQTTPacket.connect(
            clientId: options.clientId, username: options.username, password: options.password, keepAlive: 30))
    try MQTTPacket.checkConnack(await transport.receive(exactly: 4))
    for message in messages {
        try await transport.send(MQTTPacket.publish(topic: message.topic, payload: message.payload))
    }
    try await transport.send(MQTTPacket.disconnect)
}
