import CoreServices
import Foundation

/// Per-file FSEvents for a set of folders. Reports changed paths in
/// batches; FSEvents cannot say which process made a change.
public final class FileEventStream: @unchecked Sendable {
    private let paths: [String]
    private let latency: TimeInterval
    private let queue = DispatchQueue(label: "dev-events-xcode.fsevents")
    private var stream: FSEventStreamRef?
    private var handler: (@Sendable ([String]) -> Void)?

    public init(paths: [String], latency: TimeInterval = 0.5) {
        self.paths = paths
        self.latency = latency
    }

    /// Starts watching. Returns false if FSEvents refused the stream.
    @discardableResult
    public func start(_ handler: @escaping @Sendable ([String]) -> Void) -> Bool {
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
            copyDescription: nil)
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let stream = Unmanaged<FileEventStream>.fromOpaque(info).takeUnretainedValue()
            let changed = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] ?? []
            stream.handler?(changed)
        }
        guard
            let created = FSEventStreamCreate(
                nil, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                latency, flags)
        else { return false }
        stream = created
        FSEventStreamSetDispatchQueue(created, queue)
        return FSEventStreamStart(created)
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit {
        stop()
    }
}
