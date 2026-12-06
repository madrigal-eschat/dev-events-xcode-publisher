import Foundation

/// Host, port and TLS choice parsed from a broker URL.
public struct BrokerEndpoint: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let useTLS: Bool

    /// Accepts `tcp://`, `mqtt://`, `ssl://` and `mqtts://` URLs without
    /// credentials. The default port is 1883, or 8883 with TLS.
    public init(url: String) throws {
        guard let components = URLComponents(string: url), let scheme = components.scheme?.lowercased() else {
            throw SettingsError("brokerUrl is not a valid URL")
        }
        switch scheme {
        case "tcp", "mqtt": useTLS = false
        case "ssl", "mqtts": useTLS = true
        default: throw SettingsError("brokerUrl scheme must be tcp, mqtt, ssl or mqtts")
        }
        guard let host = components.host, !host.isEmpty else {
            throw SettingsError("Broker URL must include a hostname")
        }
        if components.user != nil || components.password != nil {
            throw SettingsError("Broker URL must not contain a username or password")
        }
        let port = components.port ?? (useTLS ? 8883 : 1883)
        guard let port = UInt16(exactly: port), port > 0 else {
            throw SettingsError("brokerUrl port is out of range")
        }
        self.host = host
        self.port = port
    }
}

/// An IPv4 network in CIDR notation, used for the home-network gate.
public struct IPv4CIDR: Equatable, Sendable {
    public let network: UInt32
    public let prefixLength: Int

    public init?(_ text: String) {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let length = Int(parts[1]), (0...32).contains(length),
            let address = IPv4CIDR.parse(String(parts[0]))
        else { return nil }
        prefixLength = length
        network = address & IPv4CIDR.mask(length)
    }

    public func contains(_ address: String) -> Bool {
        guard let value = IPv4CIDR.parse(address) else { return false }
        return value & IPv4CIDR.mask(prefixLength) == network
    }

    static func mask(_ length: Int) -> UInt32 {
        length == 0 ? 0 : UInt32.max << UInt32(32 - length)
    }

    static func parse(_ text: String) -> UInt32? {
        let octets = text.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return nil }
        var value: UInt32 = 0
        for octet in octets {
            guard octet.count <= 3, octet.allSatisfy(\.isASCII), let byte = UInt8(octet) else { return nil }
            value = value << 8 | UInt32(byte)
        }
        return value
    }
}

/// Whether publishing is allowed on the current network. A blank subnet
/// always allows; otherwise one local IPv4 address must be inside it.
public func isOnHomeNetwork(subnet: String, localAddresses: [String]) -> Bool {
    if subnet.isEmpty { return true }
    guard let cidr = IPv4CIDR(subnet) else { return false }
    return localAddresses.contains(where: cidr.contains)
}
