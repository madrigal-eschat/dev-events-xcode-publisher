import DevEventsCore
import Foundation
import Network

@testable import DevEventsXcode

/// A lock-protected value that can be shared with `@Sendable` closures.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }

    var current: Value { withLock { $0 } }
}

/// A fresh folder, resolved to its real path, removed on deinit.
final class TemporaryDirectory: @unchecked Sendable {
    let path: String

    init() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("devevents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        path = WatchRouter.realPath(base.path)
    }

    func write(_ relative: String, _ text: String) throws {
        let url = URL(fileURLWithPath: "\(path)/\(relative)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func append(_ relative: String, _ text: String) throws {
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: "\(path)/\(relative)"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func read(_ relative: String) -> String? {
        try? String(contentsOfFile: "\(path)/\(relative)", encoding: .utf8)
    }

    deinit {
        try? FileManager.default.removeItem(atPath: path)
    }
}

/// An in-memory transport that records sent packets.
final class RecordingTransport: MQTTTransport {
    let sent = Locked<[Data]>([])
    let connack: Data

    init(connack: Data = Data([0x20, 0x02, 0x00, 0x00])) {
        self.connack = connack
    }

    func open() async throws {}
    func send(_ data: Data) async throws { sent.withLock { $0.append(data) } }
    func receive(exactly count: Int) async throws -> Data { connack.prefix(count) }
    func close() {}

    /// The JSON payloads of the PUBLISH packets sent.
    var publishedJSON: [String] {
        sent.current.filter { $0.first == 0x30 }.map { packet in
            let bytes = [UInt8](packet)
            var index = 1
            while bytes[index] & 0x80 != 0 { index += 1 }
            index += 1
            let topicLength = Int(bytes[index]) << 8 | Int(bytes[index + 1])
            return String(decoding: bytes[(index + 2 + topicLength)...], as: UTF8.self)
        }
    }
}

/// A password store in memory.
final class MemoryPasswordStore: PasswordStore, @unchecked Sendable {
    let value = Locked<String?>(nil)
    let failure: Error?

    init(failure: Error? = nil) {
        self.failure = failure
    }

    func read() -> String? { value.current }

    func save(_ password: String) throws {
        if let failure { throw failure }
        value.withLock { $0 = password }
    }

    func delete() throws {
        if let failure { throw failure }
        value.withLock { $0 = nil }
    }
}

/// A one-connection MQTT broker stand-in on loopback built on NWListener.
final class FakeBroker: @unchecked Sendable {
    enum Mode {
        case accept
        case refuse(code: UInt8)
        case silent
    }

    let listener: NWListener
    let received = Locked(Data())
    let mode: Mode
    private let queue = DispatchQueue(label: "fake-broker")
    private var connections: [NWConnection] = []

    init(mode: Mode = .accept) throws {
        self.mode = mode
        listener = try NWListener(using: .tcp, on: .any)
    }

    /// Starts listening and returns the port.
    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [self] connection in
            connections.append(connection)
            connection.start(queue: queue)
            receive(on: connection, connackSent: false)
        }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { [self] state in
                switch state {
                case .ready: once.run { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error): once.run { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func receive(on connection: NWConnection, connackSent: Bool) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, complete, error in
            if let data { received.withLock { $0.append(data) } }
            var sent = connackSent
            if !sent {
                switch mode {
                case .accept: connection.send(content: Data([0x20, 0x02, 0, 0]), completion: .idempotent)
                case .refuse(let code): connection.send(content: Data([0x20, 0x02, 0, code]), completion: .idempotent)
                case .silent: break
                }
                sent = true
            }
            if !complete, error == nil { receive(on: connection, connackSent: sent) }
        }
    }

    func stop() {
        connections.forEach { $0.cancel() }
        listener.cancel()
    }
}

/// Polls `condition` for up to `timeout` seconds.
func eventually(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}
