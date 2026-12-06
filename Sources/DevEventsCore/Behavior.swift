import Foundation

/// The Xcode Behaviors this publisher handles. Each one gets its own wrapper
/// script because Xcode passes no event name to the script.
public enum BehaviorKind: String, CaseIterable, Sendable {
    case buildStarted = "build-started"
    case buildSucceeded = "build-succeeded"
    case buildFailed = "build-failed"
    case testStarted = "test-started"
    case testSucceeded = "test-succeeded"
    case testFailed = "test-failed"

    /// The Settings > Behaviors entry the wrapper script belongs to.
    public var xcodeBehaviorName: String {
        switch self {
        case .buildStarted: "Building > Starts"
        case .buildSucceeded: "Building > Succeeds"
        case .buildFailed: "Building > Fails"
        case .testStarted: "Testing > Starts"
        case .testSucceeded: "Testing > Succeeds"
        case .testFailed: "Testing > Fails"
        }
    }

    var timerKey: String {
        switch self {
        case .buildStarted, .buildSucceeded, .buildFailed: "build"
        case .testStarted, .testSucceeded, .testFailed: "test"
        }
    }
}

/// Small persistent key-value storage for start times between the start and
/// end Behaviors, which run as separate processes.
public protocol StartTimeStore: Sendable {
    func save(_ date: Date, for key: String)
    /// Returns and removes the saved date.
    func take(for key: String) -> Date?
}

/// Turns a Behaviors invocation into a dev-event.
public struct BehaviorHandler: Sendable {
    public static let buildTaskName = "Build"

    let store: any StartTimeStore
    let readTestCounts: @Sendable (_ projectRoot: String?, _ startedAt: Date?) -> TestSummary?

    public init(
        store: any StartTimeStore,
        readTestCounts: @escaping @Sendable (_ projectRoot: String?, _ startedAt: Date?) -> TestSummary?
    ) {
        self.store = store
        self.readTestCounts = readTestCounts
    }

    /// The event for `kind` and the project folder it concerns.
    public func handle(_ kind: BehaviorKind, environment: [String: String], now: Date) -> (DevEvent, String?) {
        let root = ProjectLocator.root(behaviorEnvironment: environment)
        let key = "\(kind.timerKey)|\(root ?? "")"
        switch kind {
        case .buildStarted:
            store.save(now, for: key)
            return (.taskStarted(name: Self.buildTaskName), root)
        case .testStarted:
            store.save(now, for: key)
            return (.testStarted, root)
        case .buildSucceeded, .buildFailed:
            let duration = Self.durationMs(from: store.take(for: key), to: now)
            let event: DevEvent =
                kind == .buildSucceeded
                ? .taskSucceeded(durationMs: duration, name: Self.buildTaskName)
                : .taskFailed(durationMs: duration, name: Self.buildTaskName)
            return (event, root)
        case .testSucceeded, .testFailed:
            let started = store.take(for: key)
            let summary = readTestCounts(root, started)
            let duration = summary?.durationMs ?? Self.durationMs(from: started, to: now)
            let event = DevEvent.testFinished(
                succeeded: kind == .testSucceeded, durationMs: duration, counts: summary?.counts)
            return (event, root)
        }
    }

    static func durationMs(from start: Date?, to end: Date) -> Int {
        guard let start else { return 0 }
        return max(0, Int((end.timeIntervalSince(start) * 1000).rounded()))
    }
}
