import Foundation
import Yams

/// A settings file problem. The message names the key, never its value.
public struct SettingsError: Error, Equatable, CustomStringConvertible {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// Publisher settings, stored as YAML. The broker password is not part of
/// this type; it lives in the Keychain.
public struct PublisherSettings: Equatable, Sendable {
    public var brokerUrl = "tcp://localhost:1883"
    public var username = ""
    public var clientId = ""
    public var topicPrefix = "dev-events"
    public var includeHost = true
    public var hostLabel = ""
    public var homeSubnet = ""
    public var includeProject = true
    public var watchPaths: [String] = []
    public var requireXcodeFrontmost = true
    public var eventModes: [EventType: EventMode] = Dictionary(
        uniqueKeysWithValues: EventType.allCases.map { ($0, EventMode.off) }
    )

    public init() {}

    public func mode(for type: EventType) -> EventMode {
        eventModes[type] ?? .off
    }

    public var allEventsOff: Bool {
        EventType.allCases.allSatisfy { mode(for: $0) == .off }
    }
}

extension PublisherSettings: Codable {
    enum CodingKeys: String, CodingKey, CaseIterable {
        case brokerUrl, username, clientId, topicPrefix, includeHost, hostLabel
        case homeSubnet, includeProject, watchPaths, requireXcodeFrontmost, eventModes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            do {
                return try container.decodeIfPresent(T.self, forKey: key) ?? fallback
            } catch {
                throw SettingsError("Invalid publisher setting: \(key.rawValue)")
            }
        }
        let defaults = PublisherSettings()
        brokerUrl = try value(.brokerUrl, defaults.brokerUrl)
        username = try value(.username, defaults.username)
        clientId = try value(.clientId, defaults.clientId)
        topicPrefix = try value(.topicPrefix, defaults.topicPrefix)
        includeHost = try value(.includeHost, defaults.includeHost)
        hostLabel = try value(.hostLabel, defaults.hostLabel)
        homeSubnet = try value(.homeSubnet, defaults.homeSubnet)
        includeProject = try value(.includeProject, defaults.includeProject)
        watchPaths = try value(.watchPaths, defaults.watchPaths)
        requireXcodeFrontmost = try value(.requireXcodeFrontmost, defaults.requireXcodeFrontmost)
        let rawModes: [String: String] = try value(.eventModes, [:])
        eventModes = defaults.eventModes
        for (rawType, rawMode) in rawModes {
            guard let type = EventType(rawValue: rawType) else {
                throw SettingsError("Unsupported event type in eventModes: \(rawType)")
            }
            guard let mode = EventMode(rawValue: rawMode) else {
                throw SettingsError("Invalid mode for \(rawType); use OFF, REDACTED or FULL")
            }
            eventModes[type] = mode
        }
        try validate()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(brokerUrl, forKey: .brokerUrl)
        try container.encode(username, forKey: .username)
        try container.encode(clientId, forKey: .clientId)
        try container.encode(topicPrefix, forKey: .topicPrefix)
        try container.encode(includeHost, forKey: .includeHost)
        try container.encode(hostLabel, forKey: .hostLabel)
        try container.encode(homeSubnet, forKey: .homeSubnet)
        try container.encode(includeProject, forKey: .includeProject)
        try container.encode(watchPaths, forKey: .watchPaths)
        try container.encode(requireXcodeFrontmost, forKey: .requireXcodeFrontmost)
        let modes = Dictionary(uniqueKeysWithValues: eventModes.map { ($0.key.rawValue, $0.value.rawValue) })
        try container.encode(modes, forKey: .eventModes)
    }

    /// Checks values that decode but cannot work.
    public func validate() throws {
        _ = try BrokerEndpoint(url: brokerUrl)
        if topicPrefix.isEmpty || topicPrefix.contains(where: { $0 == "+" || $0 == "#" }) {
            throw SettingsError("topicPrefix must be non-empty and contain no MQTT wildcards")
        }
        if hostLabel.contains("/") {
            throw SettingsError("hostLabel must not contain '/'")
        }
        if !homeSubnet.isEmpty, IPv4CIDR(homeSubnet) == nil {
            throw SettingsError("homeSubnet must be an IPv4 CIDR such as 192.168.1.0/24")
        }
    }

    /// Settings as stable YAML (keys sorted) for the config file.
    public func encodedYAML() throws -> Data {
        let encoder = YAMLEncoder()
        encoder.options.sortKeys = true
        return Data(try encoder.encode(self).utf8)
    }

    /// Settings from the YAML config file.
    public static func decode(from data: Data) throws -> PublisherSettings {
        do {
            return try YAMLDecoder().decode(PublisherSettings.self, from: data)
        } catch {
            // Yams wraps errors thrown while decoding; keep the setting's name.
            if case DecodingError.dataCorrupted(let context) = error,
                let settingsError = context.underlyingError as? SettingsError
            {
                throw settingsError
            }
            throw SettingsError("Settings file is not a YAML mapping")
        }
    }

    /// Settings from the JSON file that versions before the YAML file used.
    public static func decodeLegacyJSON(from data: Data) throws -> PublisherSettings {
        do {
            return try JSONDecoder().decode(PublisherSettings.self, from: data)
        } catch let error as SettingsError {
            throw error
        } catch {
            throw SettingsError("Legacy settings file is not a JSON object")
        }
    }
}
