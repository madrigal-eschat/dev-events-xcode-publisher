/// dev-events types this publisher can emit. Every case is defined in the
/// dev-events `MESSAGE-FORMAT.md`; types Xcode cannot provide are left out.
public enum EventType: String, CaseIterable, Codable, Sendable {
    case taskStarted = "devevents.task.started"
    case taskSucceeded = "devevents.task.succeeded"
    case taskFailed = "devevents.task.failed"
    case testStarted = "devevents.test.started"
    case testSucceeded = "devevents.test.succeeded"
    case testFailed = "devevents.test.failed"
    case fileSaved = "devevents.file.saved"
    case breakpointHit = "devevents.breakpoint.hit"
    case vcsCommitted = "devevents.vcs.committed"
    case vcsPushed = "devevents.vcs.pushed"
    case vcsBranchChanged = "devevents.vcs.branch.changed"
    case editorFocusGained = "devevents.editor.focus.gained"
    case editorFocusLost = "devevents.editor.focus.lost"
}

/// Per-event publishing mode, as in the JetBrains and Orca publishers.
public enum EventMode: String, Codable, Sendable {
    /// Not published.
    case off = "OFF"
    /// Published with required fields only; test counts are normalised.
    case redacted = "REDACTED"
    /// Published with every field.
    case full = "FULL"
}
