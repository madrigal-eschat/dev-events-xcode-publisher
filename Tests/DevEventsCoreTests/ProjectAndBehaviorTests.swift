import Foundation
import Testing

@testable import DevEventsCore

final class MemoryStartTimeStore: StartTimeStore {
    private let dates = Locked<[String: Date]>([:])

    func save(_ date: Date, for key: String) {
        dates.withLock { $0[key] = date }
    }

    func take(for key: String) -> Date? {
        dates.withLock { $0.removeValue(forKey: key) }
    }
}

struct ProjectLocatorTests {
    @Test(arguments: [
        ("/Users/j/app/App.xcworkspace", "/Users/j/app"),
        ("/Users/j/app/App.xcodeproj", "/Users/j/app"),
        ("/Users/j/app/App.xcodeproj/project.xcworkspace", "/Users/j/app"),
        ("/Users/j/pkg/.swiftpm/xcode/package.xcworkspace", "/Users/j/pkg"),
        ("/App.xcodeproj", "/"),
    ])
    func rootOfXcodeDocument(path: String, root: String) {
        #expect(ProjectLocator.root(ofXcodeDocument: path) == root)
    }

    @Test func behaviorEnvironmentPrefersWorkspace() {
        #expect(
            ProjectLocator.root(behaviorEnvironment: [
                "XcodeWorkspacePath": "/a/W.xcworkspace", "XcodeProjectPath": "/b/P.xcodeproj",
            ]) == "/a")
        #expect(
            ProjectLocator.root(behaviorEnvironment: ["XcodeWorkspacePath": "", "XcodeProjectPath": "/b/P.xcodeproj"])
                == "/b")
        #expect(ProjectLocator.root(behaviorEnvironment: [:]) == nil)
    }

    @Test func findsNearestProjectFolder() {
        let tree: [String: [String]] = [
            "/Users/j/app/Sources/App": ["main.swift"],
            "/Users/j/app/Sources": ["App"],
            "/Users/j/app": ["Package.swift", "Sources"],
            "/Users/j/ws": ["W.xcworkspace"],
            "/Users/j/proj": ["P.xcodeproj"],
            "/Users/j/repo": [".git"],
        ]
        let list = { (path: String) in tree[path] }
        #expect(
            ProjectLocator.root(containing: "/Users/j/app/Sources/App/main.swift", listDirectory: list)
                == "/Users/j/app")
        #expect(ProjectLocator.root(containing: "/Users/j/ws/a.swift", listDirectory: list) == "/Users/j/ws")
        #expect(ProjectLocator.root(containing: "/Users/j/proj/a.swift", listDirectory: list) == "/Users/j/proj")
        #expect(ProjectLocator.root(containing: "/Users/j/repo/a.swift", listDirectory: list) == "/Users/j/repo")
        #expect(ProjectLocator.root(containing: "/tmp/x/a.swift", listDirectory: list) == nil)
    }
}

struct BehaviorHandlerTests {
    let environment = ["XcodeWorkspacePath": "/Users/j/app/App.xcworkspace"]
    let start = Date(timeIntervalSince1970: 1000)

    func handler(summary: TestSummary? = nil, seen: Locked<[String?]>? = nil) -> BehaviorHandler {
        BehaviorHandler(store: MemoryStartTimeStore()) { root, _ in
            seen?.withLock { $0.append(root) }
            return summary
        }
    }

    @Test func buildStartAndSuccessMeasureDuration() {
        let handler = handler()
        let (started, root) = handler.handle(.buildStarted, environment: environment, now: start)
        #expect(started == .taskStarted(name: "Build"))
        #expect(root == "/Users/j/app")
        let (finished, _) = handler.handle(.buildSucceeded, environment: environment, now: start + 1.5)
        #expect(finished == .taskSucceeded(durationMs: 1500, name: "Build"))
    }

    @Test func buildFailureWithoutStartHasZeroDuration() {
        let (event, root) = handler().handle(.buildFailed, environment: [:], now: start)
        #expect(event == .taskFailed(durationMs: 0, name: "Build"))
        #expect(root == nil)
    }

    @Test func clockGoingBackwardsGivesZero() {
        #expect(BehaviorHandler.durationMs(from: start, to: start - 5) == 0)
    }

    @Test func testRunUsesSummaryCountsAndDuration() {
        let seen = Locked<[String?]>([])
        let summary = TestSummary(counts: TestCounts(passed: 3, failed: 1, skipped: 0), durationMs: 42)
        let handler = handler(summary: summary, seen: seen)
        #expect(handler.handle(.testStarted, environment: environment, now: start).0 == .testStarted)
        let (event, _) = handler.handle(.testFailed, environment: environment, now: start + 9)
        #expect(event == .testFinished(succeeded: false, durationMs: 42, counts: summary.counts))
        #expect(seen.withLock { $0 } == ["/Users/j/app"])
    }

    @Test func testRunFallsBackToOwnTimingWithoutSummary() {
        let handler = handler()
        _ = handler.handle(.testStarted, environment: environment, now: start)
        let (event, _) = handler.handle(.testSucceeded, environment: environment, now: start + 2)
        #expect(event == .testFinished(succeeded: true, durationMs: 2000, counts: nil))
    }

    @Test func everyKindNamesItsXcodeBehavior() {
        #expect(
            BehaviorKind.allCases.map(\.xcodeBehaviorName) == [
                "Building > Starts", "Building > Succeeds", "Building > Fails",
                "Testing > Starts", "Testing > Succeeds", "Testing > Fails",
            ])
    }
}
