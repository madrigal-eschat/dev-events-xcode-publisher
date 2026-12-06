import DevEventsCore
import Foundation

/// Finds the newest test result bundle for a project in DerivedData and
/// reads its summary with `xcresulttool`.
public struct XCResultReader: Sendable {
    public let derivedData: String
    /// Runs a command and returns its standard output, or nil on failure.
    public let run: @Sendable (_ executable: String, _ arguments: [String]) -> Data?

    public init(
        derivedData: String,
        run: @escaping @Sendable (_ executable: String, _ arguments: [String]) -> Data? = ProcessRunner.output
    ) {
        self.derivedData = derivedData
        self.run = run
    }

    /// The summary of the newest `.xcresult` for `projectRoot` modified at
    /// or after `startedAt`, or nil when there is none.
    public func summary(projectRoot: String?, startedAt: Date?) -> TestSummary? {
        guard let projectRoot, let bundle = newestBundle(projectRoot: projectRoot, notBefore: startedAt) else {
            return nil
        }
        let output = run(
            "/usr/bin/xcrun", ["xcresulttool", "get", "test-results", "summary", "--path", bundle, "--compact"])
        return output.flatMap(TestSummary.parse)
    }

    /// DerivedData folders whose `info.plist` `WorkspacePath` belongs to
    /// `projectRoot`.
    func derivedDataFolders(projectRoot: String) -> [String] {
        let manager = FileManager.default
        let names = (try? manager.contentsOfDirectory(atPath: derivedData)) ?? []
        return names.map { "\(derivedData)/\($0)" }.filter { folder in
            guard let data = manager.contents(atPath: "\(folder)/info.plist"),
                let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                let workspace = plist["WorkspacePath"] as? String
            else { return false }
            return ProjectLocator.root(ofXcodeDocument: workspace) == projectRoot
        }
    }

    func newestBundle(projectRoot: String, notBefore: Date?) -> String? {
        let manager = FileManager.default
        var newest: (path: String, date: Date)?
        for folder in derivedDataFolders(projectRoot: projectRoot) {
            let testLogs = "\(folder)/Logs/Test"
            for name in (try? manager.contentsOfDirectory(atPath: testLogs)) ?? [] where name.hasSuffix(".xcresult") {
                let path = "\(testLogs)/\(name)"
                guard let date = (try? manager.attributesOfItem(atPath: path))?[.modificationDate] as? Date,
                    date >= (notBefore ?? .distantPast), date > (newest?.date ?? .distantPast)
                else { continue }
                newest = (path, date)
            }
        }
        return newest?.path
    }
}

/// Runs short helper commands.
public enum ProcessRunner {
    /// Runs `executable` and returns its standard output if it exits with
    /// status 0. Standard error is discarded.
    @Sendable public static func output(_ executable: String, _ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}
