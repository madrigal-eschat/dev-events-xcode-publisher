import DevEventsCore
import Foundation

/// Publishes events one at a time, in the order they arrived.
public actor EventQueue {
    private let publisher: EventPublisher
    private let log: @Sendable (String) -> Void
    private var tail: Task<Void, Never>?

    public init(publisher: EventPublisher, log: @escaping @Sendable (String) -> Void) {
        self.publisher = publisher
        self.log = log
    }

    /// Queues `event`. Returns the task that publishes it.
    @discardableResult
    public func enqueue(_ event: DevEvent, projectRoot: String?) -> Task<Void, Never> {
        let previous = tail
        let publisher = publisher
        let log = log
        let task = Task {
            await previous?.value
            let outcome = await publisher.publish(event, projectRoot: projectRoot)
            log("devevents-xcode: \(event.type.rawValue) \(CLI.describe(outcome))")
        }
        tail = task
        return task
    }
}

/// The long-running `watch` command: Xcode focus, file saves and git
/// activity under `watchPaths`.
public final class Watcher: @unchecked Sendable {
    let queue: EventQueue
    let router: WatchRouter
    let requireXcodeFrontmost: Bool
    let isXcodeFrontmost: @Sendable () -> Bool
    let focus: FocusObserver
    let stream: FileEventStream

    public init(
        settings: PublisherSettings, publisher: EventPublisher, home: String,
        focus: FocusObserver, isXcodeFrontmost: @escaping @Sendable () -> Bool,
        log: @escaping @Sendable (String) -> Void
    ) {
        queue = EventQueue(publisher: publisher, log: log)
        router = WatchRouter(roots: settings.watchPaths.map { ($0 as NSString).expandingTildeInPath(home: home) })
        requireXcodeFrontmost = settings.requireXcodeFrontmost
        self.isXcodeFrontmost = isXcodeFrontmost
        self.focus = focus
        stream = FileEventStream(paths: router.watchedPaths)
    }

    /// Starts observing. Returns false when the FSEvents stream could not
    /// start; focus events still work then.
    @discardableResult
    public func start() -> Bool {
        let queue = queue
        focus.start { event in
            Task { await queue.enqueue(event, projectRoot: nil) }
        }
        guard !router.roots.isEmpty else { return true }
        return stream.start { [self] paths in
            handle(paths)
        }
    }

    /// Queues events for changed paths, honouring `requireXcodeFrontmost`.
    func handle(_ paths: [String], now: Date = Date()) {
        guard !requireXcodeFrontmost || isXcodeFrontmost() else { return }
        let queue = queue
        for (event, root) in router.events(for: paths, now: now) {
            Task { await queue.enqueue(event, projectRoot: root) }
        }
    }

    public var watchedRootCount: Int { router.roots.count }

    public func stop() {
        focus.stop()
        stream.stop()
    }
}

extension NSString {
    /// `~` expanded against `home` rather than the process's home, so tests
    /// and the CLI agree.
    func expandingTildeInPath(home: String) -> String {
        let path = self as String
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }
}
