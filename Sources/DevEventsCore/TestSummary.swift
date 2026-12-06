import Foundation

/// Counts and duration from `xcrun xcresulttool get test-results summary`.
/// Only numeric fields are read; test names and failure messages in the
/// same JSON are ignored.
public struct TestSummary: Equatable, Sendable {
    public let counts: TestCounts
    public let durationMs: Int?

    public init(counts: TestCounts, durationMs: Int?) {
        self.counts = counts
        self.durationMs = durationMs
    }

    private struct Raw: Decodable {
        let passedTests: Int
        let failedTests: Int
        let skippedTests: Int
        let startTime: Double?
        let finishTime: Double?
    }

    /// Parses the summary JSON, or returns nil if it lacks the counts.
    public static func parse(_ json: Data) -> TestSummary? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: json) else { return nil }
        var duration: Int?
        if let start = raw.startTime, let finish = raw.finishTime, finish >= start {
            duration = Int(((finish - start) * 1000).rounded())
        }
        return TestSummary(
            counts: TestCounts(passed: raw.passedTests, failed: raw.failedTests, skipped: raw.skippedTests),
            durationMs: duration)
    }
}
