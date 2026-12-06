import DevEventsCore
import Foundation
import Network

/// An `MQTTTransport` over Network.framework, with system TLS for `ssl://`
/// and `mqtts://`. The whole session is bounded by `timeout`: when it
/// expires the connection is cancelled and pending calls fail.
public final class NetworkTransport: MQTTTransport, @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "dev-events-xcode.mqtt")
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var expired = false

    public init(endpoint: BrokerEndpoint, timeout: TimeInterval = 10) {
        let parameters: NWParameters = endpoint.useTLS ? .tls : .tcp
        connection = NWConnection(
            host: NWEndpoint.Host(endpoint.host), port: NWEndpoint.Port(rawValue: endpoint.port) ?? .any,
            using: parameters)
        self.timeout = timeout
    }

    public func open() async throws {
        queue.asyncAfter(deadline: .now() + timeout) { [self] in
            lock.withLock { expired = true }
            connection.cancel()
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    once.run { continuation.resume() }
                case .failed(let error), .waiting(let error):
                    once.run { continuation.resume(throwing: self.failure(error)) }
                case .cancelled:
                    once.run { continuation.resume(throwing: self.failure(nil)) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    public func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
                content: data,
                completion: .contentProcessed { [self] error in
                    if let error {
                        continuation.resume(throwing: failure(error))
                    } else {
                        continuation.resume()
                    }
                })
        }
    }

    public func receive(exactly count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { [self] data, _, _, error in
                if let data, data.count == count {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: failure(error))
                }
            }
        }
    }

    public func close() {
        connection.cancel()
    }

    private func failure(_ error: NWError?) -> MQTTError {
        if lock.withLock({ expired }) { return .timedOut }
        guard let error else { return .connectionClosed }
        return .connectionFailed(String(describing: error))
    }
}

/// Runs a closure at most once, for continuations resumed from callbacks.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        let first = lock.withLock {
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}
