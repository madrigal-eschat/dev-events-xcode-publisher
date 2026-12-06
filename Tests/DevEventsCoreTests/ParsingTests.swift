import Foundation
import Testing

@testable import DevEventsCore

struct TestSummaryTests {
    @Test func parsesCountsAndDuration() {
        let json = #"""
            {"title":"T","passedTests":10,"failedTests":2,"skippedTests":1,"expectedFailures":0,
             "startTime":1000.25,"finishTime":1001.5,"testFailures":[{"failureText":"secret"}]}
            """#
        #expect(
            TestSummary.parse(Data(json.utf8))
                == TestSummary(counts: TestCounts(passed: 10, failed: 2, skipped: 1), durationMs: 1250))
    }

    @Test func durationIsOptional() {
        let json = #"{"passedTests":1,"failedTests":0,"skippedTests":0,"startTime":5,"finishTime":4}"#
        #expect(TestSummary.parse(Data(json.utf8))?.durationMs == nil)
        #expect(TestSummary.parse(Data(#"{"passedTests":1,"failedTests":0,"skippedTests":0}"#.utf8))?.durationMs == nil)
    }

    @Test func rejectsIncompleteJSON() {
        #expect(TestSummary.parse(Data(#"{"passedTests":1}"#.utf8)) == nil)
        #expect(TestSummary.parse(Data("nope".utf8)) == nil)
    }
}

struct ReflogTests {
    let sha = "0000000000000000000000000000000000000000 1111111111111111111111111111111111111111 A <a@b> 1 +0000"

    @Test func lastMessageSkipsBlankLinesAndReturnsMessage() {
        let text = "\(sha)\tcommit (initial): first\n\(sha)\tcheckout: moving from main to x\n\n"
        #expect(Reflog.lastMessage(text) == "checkout: moving from main to x")
        #expect(Reflog.lastMessage("") == nil)
        #expect(Reflog.lastMessage("no tab here\n") == nil)
    }

    @Test(arguments: [
        ("commit: msg", Reflog.HeadChange.committed),
        ("commit (initial): msg", .committed),
        ("commit (amend): msg", .committed),
        ("commit (merge): msg", .committed),
        ("checkout: moving from a to b", .checkout),
    ])
    func classifiesHeadChanges(message: String, change: Reflog.HeadChange) {
        #expect(Reflog.headChange(Substring(message)) == change)
    }

    @Test(arguments: ["pull: Fast-forward", "rebase (finish): returning", "reset: moving to HEAD~1", "committed"])
    func ignoresOtherHeadChanges(message: String) {
        #expect(Reflog.headChange(Substring(message)) == nil)
    }

    @Test func detectsPushes() {
        #expect(Reflog.isPush("update by push"))
        #expect(!Reflog.isPush("fetch"))
        #expect(!Reflog.isPush("pull: fast-forward"))
    }

    @Test func readsBranchFromHEAD() {
        #expect(Reflog.branch(headFile: "ref: refs/heads/feature/x\n") == "feature/x")
        #expect(Reflog.branch(headFile: "ref: refs/heads/\n") == nil)
        #expect(Reflog.branch(headFile: "1111111111111111111111111111111111111111\n") == nil)
        #expect(Reflog.branch(headFile: "") == nil)
    }

    @Test func resolvesGitFile() {
        #expect(
            Reflog.gitDirectory(gitFile: "gitdir: /r/.git/worktrees/w\n", relativeTo: "/w") == "/r/.git/worktrees/w")
        #expect(
            Reflog.gitDirectory(gitFile: "gitdir: ../.git/modules/s\n", relativeTo: "/r/s") == "/r/s/../.git/modules/s")
        #expect(Reflog.gitDirectory(gitFile: "gitdir: \n", relativeTo: "/r") == nil)
        #expect(Reflog.gitDirectory(gitFile: "junk", relativeTo: "/r") == nil)
        #expect(Reflog.gitDirectory(gitFile: "", relativeTo: "/r") == nil)
    }
}
