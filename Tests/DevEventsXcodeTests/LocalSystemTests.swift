import DevEventsCore
import Foundation
import Testing

@testable import DevEventsXcode

/// An in-memory stand-in for the Security framework's SecItem calls, so the
/// tests never read or write a real keychain.
final class FakeKeychain: @unchecked Sendable {
    let items = Locked<[String: Data]>([:])
    let queries = Locked<[[String: Any]]>([])
    var addStatus: OSStatus = errSecSuccess
    var deleteStatus: OSStatus?

    static func key(_ query: CFDictionary) -> String {
        let dictionary = query as? [String: Any] ?? [:]
        let service = dictionary[kSecAttrService as String] as? String ?? ""
        let account = dictionary[kSecAttrAccount as String] as? String ?? ""
        return "\(service)|\(account)"
    }

    var api: SecItemAPI {
        SecItemAPI(
            copyMatching: { [self] query, result in
                queries.withLock { $0.append(query as? [String: Any] ?? [:]) }
                guard let data = items.withLock({ $0[Self.key(query)] }) else { return errSecItemNotFound }
                result?.pointee = data as CFData
                return errSecSuccess
            },
            add: { [self] item, _ in
                guard addStatus == errSecSuccess else { return addStatus }
                let data = (item as? [String: Any])?[kSecValueData as String] as? Data
                items.withLock { $0[Self.key(item)] = data }
                return errSecSuccess
            },
            delete: { [self] query in
                if let deleteStatus { return deleteStatus }
                let removed = items.withLock { $0.removeValue(forKey: Self.key(query)) }
                return removed == nil ? errSecItemNotFound : errSecSuccess
            })
    }
}

struct KeychainTests {
    @Test func savesReadsAndDeletes() throws {
        let keychain = FakeKeychain()
        let store = KeychainPasswordStore(service: "svc", account: "acct", api: keychain.api)
        #expect(store.read() == nil)
        try store.save("first")
        try store.save("second")
        #expect(store.read() == "second")
        #expect(keychain.items.current == ["svc|acct": Data("second".utf8)])
        let query = keychain.queries.current.last ?? [:]
        #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(query[kSecReturnData as String] as? Bool == true)
        try store.delete()
        #expect(store.read() == nil)
        try store.delete()
    }

    @Test func reportsFailures() {
        let keychain = FakeKeychain()
        keychain.addStatus = errSecAuthFailed
        let store = KeychainPasswordStore(api: keychain.api)
        #expect(throws: KeychainPasswordStore.Failure(status: errSecAuthFailed)) { try store.save("pw") }
        keychain.deleteStatus = errSecInteractionNotAllowed
        #expect(throws: KeychainPasswordStore.Failure(status: errSecInteractionNotAllowed)) { try store.delete() }
    }

    @Test func defaultsNameTheItemAndUseSystemAPI() {
        let store = KeychainPasswordStore()
        #expect(store.service == "dev-events-xcode")
        #expect(store.account == "broker-password")
        _ = SecItemAPI.system
        #expect(KeychainPasswordStore.Failure(status: -25300).description == "Keychain error -25300")
    }
}

struct FileStartTimeStoreTests {
    @Test func savesAndTakesOnce() throws {
        let directory = try TemporaryDirectory()
        let store = FileStartTimeStore(directory: "\(directory.path)/state")
        let date = Date(timeIntervalSince1970: 1234.5)
        store.save(date, for: "build|/a")
        #expect(store.take(for: "build|/b") == nil)
        #expect(store.take(for: "build|/a") == date)
        #expect(store.take(for: "build|/a") == nil)
    }

    @Test func fileNamesAreHashes() {
        let store = FileStartTimeStore(directory: "/d")
        #expect(store.file(for: "x").hasPrefix("/d/"))
        #expect(store.file(for: "x").count == "/d/".count + 64 + ".start".count)
    }
}

struct LocalSystemTests {
    @Test func reportsLoopbackAndHostname() {
        #expect(LocalSystem.ipv4Addresses().contains("127.0.0.1"))
        #expect(!LocalSystem.hostname.isEmpty)
        #expect(LocalSystem.string(fromCString: [104, 105, 0, 120]) == "hi")
    }

    @Test func listsDirectories() throws {
        let directory = try TemporaryDirectory()
        try directory.write("a.txt", "")
        #expect(LocalSystem.listDirectory(directory.path) == ["a.txt"])
        #expect(LocalSystem.listDirectory("\(directory.path)/missing") == nil)
    }

    @Test func configFileHonoursXDGConfigHome() {
        let xdg = SupportPaths(home: "/Users/j", xdgConfigHome: "/Users/j/cfg")
        #expect(xdg.configFile == "/Users/j/cfg/dev-events/xcode-publisher.yaml")
        #expect(xdg.stateDirectory == SupportPaths(home: "/Users/j").stateDirectory)
        // The XDG spec says to ignore empty and relative values.
        for ignored in ["", "relative/cfg"] {
            let paths = SupportPaths(home: "/Users/j", xdgConfigHome: ignored)
            #expect(paths.configFile == "/Users/j/.config/dev-events/xcode-publisher.yaml")
        }
    }

    @Test func supportPaths() {
        let paths = SupportPaths(home: "/Users/j")
        #expect(paths.configFile == "/Users/j/.config/dev-events/xcode-publisher.yaml")
        #expect(paths.legacyConfigFile == "/Users/j/Library/Application Support/dev-events-xcode/config.json")
        #expect(paths.stateDirectory.hasSuffix("dev-events-xcode/state"))
        #expect(paths.behaviorsDirectory.hasSuffix("dev-events-xcode/behaviors"))
        #expect(paths.lldbScript.hasSuffix("lldb/devevents_lldb.py"))
        #expect(
            paths.launchAgentPlist == "/Users/j/Library/LaunchAgents/com.github.madrigal-eschat.dev-events-xcode.plist")
        #expect(paths.logFile == "/Users/j/Library/Logs/dev-events-xcode.log")
        #expect(paths.derivedData == "/Users/j/Library/Developer/Xcode/DerivedData")
    }
}

struct XCResultReaderTests {
    let summaryJSON = Data(#"{"passedTests":4,"failedTests":1,"skippedTests":2,"startTime":10,"finishTime":12}"#.utf8)

    func derivedData(_ directory: TemporaryDirectory, workspace: String, bundles: [String]) throws {
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["WorkspacePath": workspace], format: .xml, options: 0)
        let folder = "DD/App-abc"
        try directory.write("\(folder)/info.plist", "")
        try plist.write(to: URL(fileURLWithPath: "\(directory.path)/\(folder)/info.plist"))
        for bundle in bundles {
            try FileManager.default.createDirectory(
                atPath: "\(directory.path)/\(folder)/Logs/Test/\(bundle)", withIntermediateDirectories: true)
        }
        try directory.write("DD/Other-def/info.plist", "not a plist")
    }

    @Test func readsNewestBundleSummary() throws {
        let directory = try TemporaryDirectory()
        try derivedData(directory, workspace: "/Users/j/app/App.xcodeproj/project.xcworkspace", bundles: ["a.xcresult"])
        Thread.sleep(forTimeInterval: 0.05)
        try derivedData(
            directory, workspace: "/Users/j/app/App.xcodeproj/project.xcworkspace", bundles: ["b.xcresult", "x.log"])
        let calls = Locked<[[String]]>([])
        let json = summaryJSON
        let reader = XCResultReader(derivedData: "\(directory.path)/DD") { executable, arguments in
            calls.withLock { $0.append([executable] + arguments) }
            return json
        }
        let summary = reader.summary(projectRoot: "/Users/j/app", startedAt: nil)
        #expect(summary == TestSummary(counts: TestCounts(passed: 4, failed: 1, skipped: 2), durationMs: 2000))
        #expect(calls.current.first?.first == "/usr/bin/xcrun")
        #expect(calls.current.first?.contains("\(directory.path)/DD/App-abc/Logs/Test/b.xcresult") == true)
    }

    @Test func ignoresOldBundlesAndOtherProjects() throws {
        let directory = try TemporaryDirectory()
        try derivedData(directory, workspace: "/Users/j/app/App.xcworkspace", bundles: ["a.xcresult"])
        let reader = XCResultReader(derivedData: "\(directory.path)/DD") { _, _ in Data() }
        #expect(reader.summary(projectRoot: "/Users/j/app", startedAt: Date().addingTimeInterval(60)) == nil)
        #expect(reader.summary(projectRoot: "/Users/j/other", startedAt: nil) == nil)
        #expect(reader.summary(projectRoot: nil, startedAt: nil) == nil)
        #expect(reader.summary(projectRoot: "/Users/j/app", startedAt: nil) == nil)
    }

    @Test func processRunnerReturnsOutputOnSuccessOnly() {
        #expect(ProcessRunner.output("/bin/echo", ["hi"]) == Data("hi\n".utf8))
        #expect(ProcessRunner.output("/usr/bin/false", []) == nil)
        #expect(ProcessRunner.output("/nonexistent/tool", []) == nil)
    }

    @Test func defaultRunnerIsProcessRunner() {
        let reader = XCResultReader(derivedData: "/nonexistent")
        #expect(reader.run("/bin/echo", ["x"]) == Data("x\n".utf8))
    }
}
