import Foundation

/// A CloudEvents 1.0 envelope in structured JSON mode.
public struct CloudEvent: Equatable, Sendable, Encodable {
    public let specversion = "1.0"
    public let id: String
    public let type: String
    public let source: String
    public let sourcetype = "editor"
    public let subject: String?
    public let time: String
    public let data: [String: PayloadValue]

    enum CodingKeys: String, CodingKey {
        case specversion, id, type, source, sourcetype, subject, time, data
    }

    public init(
        type: EventType, data: [String: PayloadValue], hostLabel: String, subject: String?, time: Date, id: String
    ) {
        self.id = id
        self.type = type.rawValue
        self.source = "editor/\(hostLabel)/xcode/xcode"
        self.subject = subject.flatMap { $0.isEmpty ? nil : $0 }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.time = formatter.string(from: time)
        self.data = data
    }

    /// Compact JSON with stable key order. `subject` is omitted when absent.
    public func jsonData() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Strings and integers always encode.
        return (try? encoder.encode(self)) ?? Data()
    }
}

/// The MQTT topic: `{prefix}/{host}` with the host, otherwise `{prefix}`.
public func buildTopic(prefix: String, hostLabel: String, includeHost: Bool) -> String {
    includeHost ? "\(prefix)/\(hostLabel)" : prefix
}

/// The configured host label, or the first label of the machine hostname
/// (`jeff.local` gives `jeff`).
public func resolveHostLabel(configured: String, hostname: String) -> String {
    if !configured.isEmpty { return configured }
    let first = hostname.split(separator: ".").first.map(String.init) ?? ""
    return first.isEmpty ? "localhost" : first
}

/// A path relative to the home directory (`~/projects/app`), or the absolute
/// path when it is outside the home directory.
public func homeRelativePath(_ path: String, home: String) -> String {
    let path = normalise(path)
    let home = normalise(home)
    if path == home { return "~" }
    if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
    return path
}

/// `file` relative to `root` when it is inside it, else home-relative.
public func projectRelativePath(_ file: String, root: String?, home: String) -> String {
    let file = normalise(file)
    if let root {
        let root = normalise(root)
        if file.hasPrefix(root + "/") { return String(file.dropFirst(root.count + 1)) }
    }
    return homeRelativePath(file, home: home)
}

func normalise(_ path: String) -> String {
    var path = path
    while path.count > 1, path.hasSuffix("/") { path.removeLast() }
    return path
}
