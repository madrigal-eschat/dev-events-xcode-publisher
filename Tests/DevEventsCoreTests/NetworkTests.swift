import Testing

@testable import DevEventsCore

struct NetworkTests {
    @Test(arguments: [
        ("tcp://localhost:1883", "localhost", 1883, false),
        ("mqtt://broker", "broker", 1883, false),
        ("ssl://broker", "broker", 8883, true),
        ("MQTTS://broker:9000", "broker", 9000, true),
    ])
    func parsesBrokerURLs(url: String, host: String, port: Int, tls: Bool) throws {
        let endpoint = try BrokerEndpoint(url: url)
        #expect(endpoint.host == host)
        #expect(Int(endpoint.port) == port)
        #expect(endpoint.useTLS == tls)
    }

    @Test(arguments: [
        ("http://broker", "brokerUrl scheme must be tcp, mqtt, ssl or mqtts"),
        ("broker", "brokerUrl is not a valid URL"),
        ("tcp://", "Broker URL must include a hostname"),
        ("tcp://user@broker", "Broker URL must not contain a username or password"),
        ("tcp://broker:0", "brokerUrl port is out of range"),
        ("tcp://broker:70000", "brokerUrl port is out of range"),
        ("tcp://bro ker", "brokerUrl is not a valid URL"),
    ])
    func rejectsBadBrokerURLs(url: String, message: String) {
        #expect(throws: SettingsError(message)) { try BrokerEndpoint(url: url) }
    }

    @Test func cidrMatchesAddresses() throws {
        let cidr = try #require(IPv4CIDR("192.168.1.77/24"))
        #expect(cidr.prefixLength == 24)
        #expect(cidr.contains("192.168.1.5"))
        #expect(!cidr.contains("192.168.2.5"))
        #expect(!cidr.contains("not an ip"))
        #expect(try #require(IPv4CIDR("0.0.0.0/0")).contains("8.8.8.8"))
        #expect(try #require(IPv4CIDR("10.1.2.3/32")).contains("10.1.2.3"))
    }

    @Test(arguments: ["10.0.0.0", "10.0.0.0/33", "10.0.0/8", "10.0.0.256/8", "a.b.c.d/8", "1.2.3.4/x", "1.2.3.0004/8"])
    func rejectsBadCIDRs(text: String) {
        #expect(IPv4CIDR(text) == nil)
    }

    @Test func homeNetworkGate() {
        #expect(isOnHomeNetwork(subnet: "", localAddresses: []))
        #expect(isOnHomeNetwork(subnet: "10.0.0.0/8", localAddresses: ["192.168.0.2", "10.9.9.9"]))
        #expect(!isOnHomeNetwork(subnet: "10.0.0.0/8", localAddresses: ["192.168.0.2"]))
        #expect(!isOnHomeNetwork(subnet: "bad", localAddresses: ["10.0.0.1"]))
    }
}
