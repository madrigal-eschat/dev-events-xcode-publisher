import CryptoKit
import DevEventsCore
import Foundation

/// Start times saved as one small file per key, so the start and end
/// Behaviors (separate processes) can share them.
public struct FileStartTimeStore: StartTimeStore {
    public let directory: String

    public init(directory: String) {
        self.directory = directory
    }

    func file(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(directory)/\(digest).start"
    }

    public func save(_ date: Date, for key: String) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? Data(String(date.timeIntervalSince1970).utf8).write(to: URL(fileURLWithPath: file(for: key)))
    }

    public func take(for key: String) -> Date? {
        let path = file(for: key)
        defer { try? FileManager.default.removeItem(atPath: path) }
        guard let data = FileManager.default.contents(atPath: path),
            let seconds = TimeInterval(String(decoding: data, as: UTF8.self))
        else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

/// Facts about this Mac.
public enum LocalSystem {
    /// The local IPv4 addresses of all interfaces that are up.
    public static func ipv4Addresses() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var addresses: [String] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                entry.ifa_flags & UInt32(IFF_UP) != 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(
                address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                == 0
            {
                addresses.append(string(fromCString: host))
            }
        }
        return addresses
    }

    /// The machine hostname from `gethostname`, which, unlike
    /// `ProcessInfo.hostName`, never waits for DNS.
    public static var hostname: String {
        var buffer = [CChar](repeating: 0, count: 256)
        gethostname(&buffer, buffer.count)
        return string(fromCString: buffer)
    }

    static func string(fromCString buffer: [CChar]) -> String {
        String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Folder entry names, or nil if the folder cannot be read.
    public static func listDirectory(_ path: String) -> [String]? {
        try? FileManager.default.contentsOfDirectory(atPath: path)
    }
}
