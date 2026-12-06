/// A JSON scalar allowed in an event's `data` object.
public enum PayloadValue: Equatable, Sendable, Encodable {
    case string(String)
    case int(Int)

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        }
    }
}

/// Test totals read from an `.xcresult` bundle.
public struct TestCounts: Equatable, Sendable {
    public var passed: Int
    public var failed: Int
    public var skipped: Int

    public init(passed: Int, failed: Int, skipped: Int) {
        self.passed = passed
        self.failed = failed
        self.skipped = skipped
    }
}

/// An observed Xcode activity, before privacy settings are applied.
public enum DevEvent: Equatable, Sendable {
    case taskStarted(name: String)
    case taskSucceeded(durationMs: Int, name: String)
    case taskFailed(durationMs: Int, name: String)
    case testStarted
    case testFinished(succeeded: Bool, durationMs: Int, counts: TestCounts?)
    case fileSaved(filePath: String)
    case breakpointHit(filePath: String?, line: Int?)
    case vcsCommitted
    case vcsPushed
    case vcsBranchChanged(branch: String?)
    case editorFocusGained
    case editorFocusLost

    public var type: EventType {
        switch self {
        case .taskStarted: .taskStarted
        case .taskSucceeded: .taskSucceeded
        case .taskFailed: .taskFailed
        case .testStarted: .testStarted
        case .testFinished(let succeeded, _, _): succeeded ? .testSucceeded : .testFailed
        case .fileSaved: .fileSaved
        case .breakpointHit: .breakpointHit
        case .vcsCommitted: .vcsCommitted
        case .vcsPushed: .vcsPushed
        case .vcsBranchChanged: .vcsBranchChanged
        case .editorFocusGained: .editorFocusGained
        case .editorFocusLost: .editorFocusLost
        }
    }

    /// The `data` object for `mode`, or `nil` when the event must not be sent.
    /// `REDACTED` keeps required fields only and normalises test counts.
    public func payload(mode: EventMode) -> [String: PayloadValue]? {
        if mode == .off { return nil }
        let full = mode == .full
        var data: [String: PayloadValue] = [:]
        switch self {
        case .taskStarted(let name):
            if full { data["name"] = .string(name) }
        case .taskSucceeded(let durationMs, let name), .taskFailed(let durationMs, let name):
            data["duration_ms"] = .int(durationMs)
            if full { data["name"] = .string(name) }
        case .testFinished(let succeeded, let durationMs, let counts):
            let normalised = TestCounts(passed: succeeded ? 1 : 0, failed: succeeded ? 0 : 1, skipped: 0)
            let reported = full ? (counts ?? normalised) : normalised
            data["duration_ms"] = .int(durationMs)
            data["passed"] = .int(reported.passed)
            data["failed"] = .int(reported.failed)
            data["skipped"] = .int(reported.skipped)
        case .fileSaved(let filePath):
            if full { data["file_path"] = .string(filePath) }
        case .breakpointHit(let filePath, let line):
            if full, let filePath { data["file_path"] = .string(filePath) }
            if full, let line { data["line"] = .int(line) }
        case .vcsBranchChanged(let branch):
            if full, let branch { data["branch"] = .string(branch) }
        case .testStarted, .vcsCommitted, .vcsPushed, .editorFocusGained, .editorFocusLost:
            break
        }
        return data
    }
}
