import Testing

@testable import DevEventsCore

struct DevEventTests {
    @Test func offModeSendsNothing() {
        for event in DevEventTests.allEvents {
            #expect(event.payload(mode: .off) == nil)
        }
    }

    @Test func typesMatchProtocolNames() {
        let types = DevEventTests.allEvents.map(\.type.rawValue)
        #expect(
            types == [
                "devevents.task.started", "devevents.task.succeeded", "devevents.task.failed",
                "devevents.test.started", "devevents.test.succeeded", "devevents.test.failed",
                "devevents.file.saved", "devevents.breakpoint.hit", "devevents.vcs.committed",
                "devevents.vcs.pushed", "devevents.vcs.branch.changed", "devevents.editor.focus.gained",
                "devevents.editor.focus.lost",
            ])
    }

    @Test func fullModeIncludesOptionalFields() {
        #expect(DevEvent.taskStarted(name: "Build").payload(mode: .full) == ["name": .string("Build")])
        #expect(
            DevEvent.taskSucceeded(durationMs: 12, name: "Build").payload(mode: .full)
                == ["duration_ms": .int(12), "name": .string("Build")])
        #expect(
            DevEvent.taskFailed(durationMs: 3, name: "Build").payload(mode: .full)
                == ["duration_ms": .int(3), "name": .string("Build")])
        #expect(
            DevEvent.fileSaved(filePath: "src/a.swift").payload(mode: .full) == ["file_path": .string("src/a.swift")])
        #expect(
            DevEvent.breakpointHit(filePath: "a.swift", line: 4).payload(mode: .full)
                == ["file_path": .string("a.swift"), "line": .int(4)])
        #expect(DevEvent.vcsBranchChanged(branch: "main").payload(mode: .full) == ["branch": .string("main")])
    }

    @Test func redactedModeKeepsRequiredFieldsOnly() {
        #expect(DevEvent.taskStarted(name: "Build").payload(mode: .redacted) == [:])
        #expect(DevEvent.taskFailed(durationMs: 3, name: "Build").payload(mode: .redacted) == ["duration_ms": .int(3)])
        #expect(DevEvent.fileSaved(filePath: "a").payload(mode: .redacted) == [:])
        #expect(DevEvent.breakpointHit(filePath: "a", line: 1).payload(mode: .redacted) == [:])
        #expect(DevEvent.vcsBranchChanged(branch: "main").payload(mode: .redacted) == [:])
    }

    @Test func missingOptionalValuesAreOmittedInFullMode() {
        #expect(DevEvent.breakpointHit(filePath: nil, line: nil).payload(mode: .full) == [:])
        #expect(DevEvent.vcsBranchChanged(branch: nil).payload(mode: .full) == [:])
    }

    @Test func fieldlessEventsSendEmptyData() {
        for event in [DevEvent.testStarted, .vcsCommitted, .vcsPushed, .editorFocusGained, .editorFocusLost] {
            #expect(event.payload(mode: .full) == [:])
        }
    }

    @Test func testCountsAreRealInFullAndNormalisedInRedacted() {
        let counts = TestCounts(passed: 10, failed: 2, skipped: 1)
        let failed = DevEvent.testFinished(succeeded: false, durationMs: 5, counts: counts)
        #expect(
            failed.payload(mode: .full)
                == ["duration_ms": .int(5), "passed": .int(10), "failed": .int(2), "skipped": .int(1)])
        #expect(
            failed.payload(mode: .redacted)
                == ["duration_ms": .int(5), "passed": .int(0), "failed": .int(1), "skipped": .int(0)])
        let passed = DevEvent.testFinished(succeeded: true, durationMs: 5, counts: nil)
        #expect(
            passed.payload(mode: .full)
                == ["duration_ms": .int(5), "passed": .int(1), "failed": .int(0), "skipped": .int(0)])
    }

    static let allEvents: [DevEvent] = [
        .taskStarted(name: "Build"), .taskSucceeded(durationMs: 1, name: "Build"),
        .taskFailed(durationMs: 1, name: "Build"), .testStarted,
        .testFinished(succeeded: true, durationMs: 1, counts: nil),
        .testFinished(succeeded: false, durationMs: 1, counts: nil), .fileSaved(filePath: "a"),
        .breakpointHit(filePath: "a", line: 1), .vcsCommitted, .vcsPushed, .vcsBranchChanged(branch: "b"),
        .editorFocusGained, .editorFocusLost,
    ]
}
