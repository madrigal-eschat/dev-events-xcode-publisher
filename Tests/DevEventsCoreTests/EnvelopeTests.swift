import Foundation
import Testing

@testable import DevEventsCore

struct EnvelopeTests {
    static let time = Date(timeIntervalSince1970: 1_782_730_800.123)

    @Test func encodesCloudEventsEnvelope() throws {
        let event = CloudEvent(
            type: .fileSaved, data: ["file_path": .string("src/a.swift")], hostLabel: "jeff",
            subject: "~/projects/app", time: Self.time, id: "id-1")
        let json = String(decoding: event.jsonData(), as: UTF8.self)
        let expected =
            #"{"data":{"file_path":"src/a.swift"},"id":"id-1","source":"editor/jeff/xcode/xcode","#
            + #""sourcetype":"editor","specversion":"1.0","subject":"~/projects/app","#
            + #""time":"2026-06-29T11:00:00.123Z","type":"devevents.file.saved"}"#
        #expect(json == expected)
    }

    @Test func omitsMissingOrEmptySubject() {
        for subject in [nil, ""] as [String?] {
            let event = CloudEvent(
                type: .vcsPushed, data: [:], hostLabel: "h", subject: subject, time: Self.time, id: "x")
            let json = String(decoding: event.jsonData(), as: UTF8.self)
            #expect(!json.contains("subject"))
            #expect(json.contains(#""data":{}"#))
        }
    }

    @Test func topicIncludesHostWhenEnabled() {
        #expect(buildTopic(prefix: "dev-events", hostLabel: "jeff", includeHost: true) == "dev-events/jeff")
        #expect(buildTopic(prefix: "dev-events", hostLabel: "jeff", includeHost: false) == "dev-events")
    }

    @Test func hostLabelUsesOverrideOrFirstHostnameLabel() {
        #expect(resolveHostLabel(configured: "box", hostname: "jeff.local") == "box")
        #expect(resolveHostLabel(configured: "", hostname: "jeff.local") == "jeff")
        #expect(resolveHostLabel(configured: "", hostname: "") == "localhost")
    }

    @Test func pathsAreHomeRelative() {
        #expect(homeRelativePath("/Users/j/code/app", home: "/Users/j") == "~/code/app")
        #expect(homeRelativePath("/Users/j/", home: "/Users/j") == "~")
        #expect(homeRelativePath("/Users/jo/app", home: "/Users/j") == "/Users/jo/app")
        #expect(homeRelativePath("/", home: "/Users/j") == "/")
    }

    @Test func filePathsAreProjectRelative() {
        #expect(
            projectRelativePath("/Users/j/app/src/a.swift", root: "/Users/j/app/", home: "/Users/j") == "src/a.swift")
        #expect(
            projectRelativePath("/Users/j/other/a.swift", root: "/Users/j/app", home: "/Users/j") == "~/other/a.swift")
        #expect(projectRelativePath("/opt/a.swift", root: nil, home: "/Users/j") == "/opt/a.swift")
    }
}
