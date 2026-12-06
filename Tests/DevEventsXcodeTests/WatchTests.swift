import AppKit
import DevEventsCore
import Foundation
import Testing

@testable import DevEventsXcode

let reflogPrefix =
    "0000000000000000000000000000000000000000 1111111111111111111111111111111111111111 A <a@b.invalid> 1 +0000"

/// A FocusObserver reading the bundle identifier from `userInfo["bundle"]`,
/// since tests cannot create an `NSRunningApplication` for Xcode.
func testFocusObserver(_ center: NotificationCenter) -> FocusObserver {
    FocusObserver(center: center) { $0.userInfo?["bundle"] as? String }
}

func postFocus(_ center: NotificationCenter, _ name: Notification.Name, bundle: String) {
    center.post(name: name, object: nil, userInfo: ["bundle": bundle])
}

struct FocusObserverTests {
    let xcode = FocusObserver.xcodeBundleIdentifier

    @Test func mapsXcodeActivation() {
        #expect(
            FocusObserver.event(name: NSWorkspace.didActivateApplicationNotification, bundleIdentifier: xcode)
                == .editorFocusGained)
        #expect(
            FocusObserver.event(name: NSWorkspace.didDeactivateApplicationNotification, bundleIdentifier: xcode)
                == .editorFocusLost)
        #expect(FocusObserver.event(name: NSWorkspace.didLaunchApplicationNotification, bundleIdentifier: xcode) == nil)
        #expect(
            FocusObserver.event(
                name: NSWorkspace.didActivateApplicationNotification, bundleIdentifier: "com.apple.Terminal") == nil)
        #expect(FocusObserver.event(name: NSWorkspace.didActivateApplicationNotification, bundleIdentifier: nil) == nil)
        _ = FocusObserver.isXcodeFrontmost()
    }

    @Test func readsWorkspaceApplicationKey() {
        let note = Notification(
            name: NSWorkspace.didActivateApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        #expect(FocusObserver.workspaceBundleIdentifier(note) == NSRunningApplication.current.bundleIdentifier)
        #expect(FocusObserver.workspaceBundleIdentifier(Notification(name: .init("x"))) == nil)
    }

    @Test func deliversXcodeEventsUntilStopped() {
        let center = NotificationCenter()
        let observer = testFocusObserver(center)
        let mapped = Locked<[DevEvent]>([])
        observer.start { event in mapped.withLock { $0.append(event) } }
        postFocus(center, NSWorkspace.didActivateApplicationNotification, bundle: xcode)
        postFocus(center, NSWorkspace.didActivateApplicationNotification, bundle: "other")
        postFocus(center, NSWorkspace.didDeactivateApplicationNotification, bundle: xcode)
        observer.stop()
        postFocus(center, NSWorkspace.didActivateApplicationNotification, bundle: xcode)
        #expect(mapped.current == [.editorFocusGained, .editorFocusLost])
        _ = FocusObserver()
    }
}

struct FileEventStreamTests {
    @Test func reportsFileWrites() async throws {
        let directory = try TemporaryDirectory()
        let stream = FileEventStream(paths: [directory.path], latency: 0.05)
        let paths = Locked<[String]>([])
        #expect(stream.start { changed in paths.withLock { $0 += changed } })
        try await Task.sleep(for: .milliseconds(200))
        try directory.write("hello.swift", "x")
        #expect(await eventually { paths.current.contains("\(directory.path)/hello.swift") })
        stream.stop()
        stream.stop()
    }

    @Test func refusesEmptyPathList() {
        #expect(!FileEventStream(paths: []).start { _ in })
    }
}

struct WatchRouterTests {
    func repository() throws -> TemporaryDirectory {
        let directory = try TemporaryDirectory()
        try directory.write(".git/HEAD", "ref: refs/heads/main\n")
        try directory.write(".git/logs/HEAD", "\(reflogPrefix)\tcommit (initial): secret\n")
        try directory.write(".git/logs/refs/remotes/origin/main", "\(reflogPrefix)\tfetch\n")
        try directory.write("Sources/a.swift", "a")
        return directory
    }

    @Test func reportsCommitsCheckoutsAndPushesOnce() throws {
        let directory = try repository()
        let router = WatchRouter(roots: [directory.path])
        let head = "\(directory.path)/.git/logs/HEAD"
        let remote = "\(directory.path)/.git/logs/refs/remotes/origin/main"
        #expect(router.events(for: [head]).isEmpty)

        try directory.append(".git/logs/HEAD", "\(reflogPrefix)\tcommit: another secret\n")
        #expect(router.events(for: [head]).map(\.0) == [.vcsCommitted])
        #expect(router.events(for: [head]).isEmpty)

        try directory.write(".git/HEAD", "ref: refs/heads/feature\n")
        try directory.append(".git/logs/HEAD", "\(reflogPrefix)\tcheckout: moving from main to feature\n")
        let checkout = router.events(for: [head])
        #expect(checkout.map(\.0) == [.vcsBranchChanged(branch: "feature")])
        #expect(checkout.map(\.1) == [directory.path])

        try directory.append(".git/logs/HEAD", "\(reflogPrefix)\tpull: Fast-forward\n")
        #expect(router.events(for: [head]).isEmpty)

        try directory.append(".git/logs/refs/remotes/origin/main", "\(reflogPrefix)\tfetch\n")
        #expect(router.events(for: [remote]).isEmpty)
        try directory.append(".git/logs/refs/remotes/origin/main", "\(reflogPrefix)\tupdate by push\n")
        #expect(router.events(for: [remote]).map(\.0) == [.vcsPushed])
        try directory.write(".git/logs/refs/remotes/origin/new", "\(reflogPrefix)\tupdate by push\n")
        #expect(router.events(for: ["\(directory.path)/.git/logs/refs/remotes/origin/new"]).map(\.0) == [.vcsPushed])

        try FileManager.default.removeItem(atPath: head)
        #expect(router.events(for: [head]).isEmpty)
    }

    @Test func reportsSavedFilesWithDebounceAndIgnores() throws {
        let directory = try repository()
        try directory.write("build/out.o", "")
        try directory.write(".DS_Store", "")
        try directory.write(
            "App.xcodeproj/project.xcworkspace/xcuserdata/me.xcuserdatad/UserInterfaceState.xcuserstate", "")
        try directory.write("x.xcuserstate", "")
        let router = WatchRouter(roots: [directory.path], saveInterval: 1)
        let now = Date()
        let file = "\(directory.path)/Sources/a.swift"
        let saved = router.events(for: [file], now: now)
        #expect(saved.map(\.0) == [.fileSaved(filePath: "Sources/a.swift")])
        #expect(saved.map(\.1) == [directory.path])
        #expect(router.events(for: [file], now: now + 0.5).isEmpty)
        #expect(router.events(for: [file], now: now + 2).count == 1)
        let ignored = [
            "build/out.o", ".DS_Store",
            "App.xcodeproj/project.xcworkspace/xcuserdata/me.xcuserdatad/UserInterfaceState.xcuserstate",
            "x.xcuserstate", "Sources", "missing.swift", ".git/HEAD",
        ].map { "\(directory.path)/\($0)" }
        #expect(router.events(for: ignored + ["/elsewhere/a.swift"]).isEmpty)
    }

    @Test func followsWorktreeGitFiles() throws {
        let main = try repository()
        let worktree = try TemporaryDirectory()
        try main.write(".git/worktrees/wt/HEAD", "ref: refs/heads/wt\n")
        try main.write(".git/worktrees/wt/commondir", "../..\n")
        try main.write(".git/worktrees/wt/logs/HEAD", "")
        try worktree.write(".git", "gitdir: \(main.path)/.git/worktrees/wt\n")
        let router = WatchRouter(roots: [worktree.path])
        #expect(router.watchedPaths == [worktree.path, "\(main.path)/.git/worktrees/wt", "\(main.path)/.git"])
        try main.append(".git/logs/refs/remotes/origin/main", "\(reflogPrefix)\tupdate by push\n")
        #expect(router.events(for: ["\(main.path)/.git/logs/refs/remotes/origin/main"]).map(\.1) == [worktree.path])
        try main.append(".git/worktrees/wt/logs/HEAD", "\(reflogPrefix)\tcommit: x\n")
        #expect(router.events(for: ["\(main.path)/.git/worktrees/wt/logs/HEAD"]).map(\.0) == [.vcsCommitted])
    }

    @Test func handlesFoldersWithoutGit() throws {
        let plain = try TemporaryDirectory()
        let broken = try TemporaryDirectory()
        try broken.write(".git", "nonsense")
        let router = WatchRouter(roots: [plain.path, broken.path, "/nonexistent/folder"])
        #expect(router.repositories.isEmpty)
        #expect(router.watchedPaths == [plain.path, broken.path, "/nonexistent/folder"])
        #expect(WatchRouter.lastLine("/nonexistent") == nil)
    }
}

struct WatcherTests {
    func publisher(_ transport: RecordingTransport, modes: [EventType]) -> EventPublisher {
        var settings = PublisherSettings()
        for type in modes { settings.eventModes[type] = .full }
        let environment = PublishEnvironment(
            hostname: "h", home: "/Users/j", localAddresses: { [] }, password: { nil },
            makeTransport: { _ in transport })
        return EventPublisher(settings: settings, environment: environment, clientIdSuffix: "")
    }

    @Test func queuePublishesInOrderAndLogs() async {
        let transport = RecordingTransport()
        let logs = Locked<[String]>([])
        let queue = EventQueue(publisher: publisher(transport, modes: [.vcsCommitted, .vcsPushed])) { line in
            logs.withLock { $0.append(line) }
        }
        await queue.enqueue(.vcsCommitted, projectRoot: nil)
        await queue.enqueue(.editorFocusLost, projectRoot: nil)
        await queue.enqueue(.vcsPushed, projectRoot: nil).value
        #expect(transport.publishedJSON.map { $0.contains("vcs.committed") } == [true, false])
        #expect(
            logs.current == [
                "devevents-xcode: devevents.vcs.committed sent to dev-events/h",
                "devevents-xcode: devevents.editor.focus.lost skipped (mode OFF)",
                "devevents-xcode: devevents.vcs.pushed sent to dev-events/h",
            ])
    }

    @Test func watcherPublishesFilesOnlyWhenXcodeIsFrontmost() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("a.swift", "")
        let transport = RecordingTransport()
        let frontmost = Locked(false)
        var settings = PublisherSettings()
        settings.watchPaths = [directory.path]
        let watcher = Watcher(
            settings: settings, publisher: publisher(transport, modes: [.fileSaved, .editorFocusGained]),
            home: "/Users/j", focus: testFocusObserver(NotificationCenter()), isXcodeFrontmost: { frontmost.current },
            log: { _ in })
        #expect(watcher.watchedRootCount == 1)
        #expect(watcher.start())
        watcher.handle(["\(directory.path)/a.swift"])
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.publishedJSON.isEmpty)
        frontmost.withLock { $0 = true }
        watcher.handle(["\(directory.path)/a.swift"])
        #expect(await eventually { transport.publishedJSON.count == 1 })
        #expect(transport.publishedJSON.first?.contains(#""file_path":"a.swift""#) == true)
        try directory.write("b.swift", "via FSEvents")
        #expect(await eventually { transport.publishedJSON.contains { $0.contains(#""file_path":"b.swift""#) } })
        watcher.stop()
    }

    @Test func watcherWithoutRootsDeliversFocusEvents() async {
        let center = NotificationCenter()
        let transport = RecordingTransport()
        let watcher = Watcher(
            settings: PublisherSettings(), publisher: publisher(transport, modes: [.editorFocusGained]), home: "/h",
            focus: testFocusObserver(center), isXcodeFrontmost: { false }, log: { _ in })
        #expect(watcher.watchedRootCount == 0)
        #expect(watcher.start())
        postFocus(center, NSWorkspace.didActivateApplicationNotification, bundle: FocusObserver.xcodeBundleIdentifier)
        #expect(await eventually { transport.publishedJSON.count == 1 })
        #expect(transport.publishedJSON.first?.contains("devevents.editor.focus.gained") == true)
        watcher.stop()
    }

    @Test func frontmostGateCanBeTurnedOff() async throws {
        let directory = try TemporaryDirectory()
        try directory.write("a.swift", "")
        var settings = PublisherSettings()
        settings.watchPaths = [directory.path]
        settings.requireXcodeFrontmost = false
        let transport = RecordingTransport()
        let watcher = Watcher(
            settings: settings, publisher: publisher(transport, modes: [.fileSaved]), home: "/h",
            focus: testFocusObserver(NotificationCenter()), isXcodeFrontmost: { false }, log: { _ in })
        watcher.handle(["\(directory.path)/a.swift"])
        #expect(await eventually { transport.publishedJSON.count == 1 })
    }

    @Test func tildeExpansion() {
        #expect(("~" as NSString).expandingTildeInPath(home: "/h") == "/h")
        #expect(("~/a" as NSString).expandingTildeInPath(home: "/h") == "/h/a")
        #expect(("/a" as NSString).expandingTildeInPath(home: "/h") == "/a")
    }
}
