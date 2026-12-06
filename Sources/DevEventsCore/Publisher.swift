import Foundation

/// What happened to one event. Used for logs and tests; never contains
/// payload data.
public enum PublishOutcome: Equatable, Sendable {
    case sent(topic: String)
    case disabled
    case offHomeNetwork
    case failed(code: String)
}

/// The machine facts a publish needs, injected so tests are deterministic.
public struct PublishEnvironment: Sendable {
    public var hostname: String
    public var home: String
    public var localAddresses: @Sendable () -> [String]
    public var password: @Sendable () -> String?
    public var now: @Sendable () -> Date
    public var makeID: @Sendable () -> String
    public var makeTransport: @Sendable (BrokerEndpoint) -> any MQTTTransport

    public init(
        hostname: String,
        home: String,
        localAddresses: @escaping @Sendable () -> [String],
        password: @escaping @Sendable () -> String?,
        now: @escaping @Sendable () -> Date = { Date() },
        makeID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        makeTransport: @escaping @Sendable (BrokerEndpoint) -> any MQTTTransport
    ) {
        self.hostname = hostname
        self.home = home
        self.localAddresses = localAddresses
        self.password = password
        self.now = now
        self.makeID = makeID
        self.makeTransport = makeTransport
    }
}

/// Applies settings and privacy rules to an event and publishes it.
public struct EventPublisher: Sendable {
    public let settings: PublisherSettings
    public let environment: PublishEnvironment
    /// Appended to the client ID so the CLI and watcher do not displace each
    /// other on the broker.
    public let clientIdSuffix: String

    public init(settings: PublisherSettings, environment: PublishEnvironment, clientIdSuffix: String) {
        self.settings = settings
        self.environment = environment
        self.clientIdSuffix = clientIdSuffix
    }

    /// The topic and envelope for `event`, or nil when its mode is OFF.
    public func message(for event: DevEvent, projectRoot: String?) -> MQTTMessage? {
        guard let data = event.payload(mode: settings.mode(for: event.type)) else { return nil }
        let host = resolveHostLabel(configured: settings.hostLabel, hostname: environment.hostname)
        let subject =
            settings.includeProject ? projectRoot.map { homeRelativePath($0, home: environment.home) } : nil
        let envelope = CloudEvent(
            type: event.type, data: data, hostLabel: host, subject: subject, time: environment.now(),
            id: environment.makeID())
        let topic = buildTopic(prefix: settings.topicPrefix, hostLabel: host, includeHost: settings.includeHost)
        return MQTTMessage(topic: topic, payload: envelope.jsonData())
    }

    /// Publishes `event` fire-and-forget at QoS 0.
    public func publish(_ event: DevEvent, projectRoot: String?) async -> PublishOutcome {
        guard let message = message(for: event, projectRoot: projectRoot) else { return .disabled }
        guard isOnHomeNetwork(subnet: settings.homeSubnet, localAddresses: environment.localAddresses()) else {
            return .offHomeNetwork
        }
        do {
            let endpoint = try BrokerEndpoint(url: settings.brokerUrl)
            let options = MQTTConnectOptions(
                clientId: settings.clientId + clientIdSuffix,
                username: settings.username.isEmpty ? nil : settings.username,
                password: settings.username.isEmpty ? nil : environment.password())
            try await publishOnce([message], options: options, transport: environment.makeTransport(endpoint))
            return .sent(topic: message.topic)
        } catch let error as MQTTError {
            return .failed(code: error.code)
        } catch {
            return .failed(code: "invalid_broker_url")
        }
    }
}
