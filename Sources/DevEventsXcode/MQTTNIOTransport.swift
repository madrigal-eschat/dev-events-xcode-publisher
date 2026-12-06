import DevEventsCore
import Foundation
import MQTTNIO
import NIOCore
import NIOTransportServices

/// An `MQTTTransport` over mqtt-nio on a Network.framework event loop group
/// (NIOTransportServices), so `ssl://` and `mqtts://` use the system's TLS
/// and no second TLS stack runs. Every call builds one client and one
/// single-thread event loop group and shuts both down before returning, so
/// the short-lived CLI exits at once. `connectTimeout` bounds the bootstrap and
/// `timeout` each broker response (CONNACK).
public struct MQTTNIOTransport: MQTTTransport {
    /// Bound, in seconds, on the connection bootstrap: DNS lookup, TCP
    /// connect and TLS handshake. It does not cover the CONNACK wait.
    /// Network.framework reports a refused connection as "waiting" and
    /// mqtt-nio's bootstrap waits it out, so a down broker fails after this
    /// long.
    public static let connectTimeout: TimeInterval = 0.25
    /// Bound, in seconds, on each broker response (the CONNACK).
    public static let responseTimeout: TimeInterval = 3

    private let endpoint: BrokerEndpoint
    private let connectTimeout: TimeAmount
    private let timeout: TimeAmount

    public init(
        endpoint: BrokerEndpoint, connectTimeout: TimeInterval = MQTTNIOTransport.connectTimeout,
        timeout: TimeInterval = MQTTNIOTransport.responseTimeout
    ) {
        self.endpoint = endpoint
        self.connectTimeout = .milliseconds(Int64(connectTimeout * 1000))
        self.timeout = .milliseconds(Int64(timeout * 1000))
    }

    public func publish(_ messages: [MQTTMessage], options: MQTTConnectOptions) async throws {
        let group = NIOTSEventLoopGroup(loopCount: 1)
        let client = MQTTClient(
            host: endpoint.host, port: Int(endpoint.port), identifier: options.clientId,
            eventLoopGroupProvider: .shared(group),
            configuration: MQTTClient.Configuration(
                version: .v3_1_1, disablePing: true, keepAliveInterval: .seconds(30), connectTimeout: connectTimeout,
                timeout: timeout, userName: options.username, password: options.password, useSSL: endpoint.useTLS))
        do {
            try await client.connect()
            for message in messages {
                try await client.publish(
                    to: message.topic, payload: ByteBuffer(bytes: message.payload), qos: .atMostOnce)
            }
            try await client.disconnect()
        } catch {
            await Self.shutDown(client, group)
            throw Self.mapError(error)
        }
        await Self.shutDown(client, group)
    }

    private static func shutDown(_ client: MQTTClient, _ group: NIOTSEventLoopGroup) async {
        try? await client.shutdown()
        try? await group.shutdownGracefully()
    }

    /// Maps what mqtt-nio and the network stack throw to the stable failure
    /// codes in the logs and README. CONNACK refusals keep their return code.
    static func mapError(_ error: Error) -> DevEventsCore.MQTTError {
        if let error = error as? MQTTNIO.MQTTError {
            switch error {
            case .connectionError(let value): return .refused(code: value.rawValue)
            case .timeout: return .timedOut
            case .noConnection, .serverClosedConnection, .serverDisconnection: return .connectionClosed
            case .failedToConnect, .unexpectedMessage, .decodeError, .badResponse, .unrecognisedPacketType:
                return .malformedPacket
            default: return .connectionFailed(String(describing: error))
            }
        }
        if error is MQTTPacketError { return .malformedPacket }
        if let error = error as? ChannelError, case .connectTimeout = error { return .timedOut }
        return .connectionFailed(String(describing: error))
    }
}
