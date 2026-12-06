import DevEventsCore
import Foundation

/// Turns FSEvents paths under the watched project roots into file and git
/// events. Reflog lines are compared with the last line seen, so a change
/// is reported once; only the fixed reflog prefix is read.
public final class WatchRouter: @unchecked Sendable {
    struct Repository {
        let root: String
        let gitDirectory: String
        let commonDirectory: String
    }

    static let ignoredComponents: Set<String> = [
        ".git", "DerivedData", ".build", "build", "xcuserdata", ".swiftpm", "node_modules",
    ]

    let roots: [String]
    let repositories: [Repository]
    private let saveInterval: TimeInterval
    private let lock = NSLock()
    private var lastReflogLine: [String: String] = [:]
    private var lastSave: [String: Date] = [:]

    public init(roots: [String], saveInterval: TimeInterval = 1) {
        self.saveInterval = saveInterval
        self.roots = roots.map(WatchRouter.realPath)
        repositories = self.roots.compactMap(WatchRouter.repository)
        for repository in repositories {
            for log in reflogFiles(of: repository) {
                lastReflogLine[log] = Self.lastLine(log)
            }
        }
    }

    /// Every folder FSEvents must watch, including git folders of worktrees
    /// that live outside their root.
    public var watchedPaths: [String] {
        var paths = roots
        for repository in repositories {
            for path in [repository.gitDirectory, repository.commonDirectory]
            where !paths.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                paths.append(path)
            }
        }
        return paths
    }

    /// Events for a batch of changed paths, with the project root of each.
    public func events(for paths: [String], now: Date = Date()) -> [(DevEvent, String)] {
        var events: [(DevEvent, String)] = []
        for path in paths {
            if let event = gitEvent(path) {
                events.append(event)
            } else if let event = fileEvent(path, now: now) {
                events.append(event)
            }
        }
        return events
    }

    private func gitEvent(_ path: String) -> (DevEvent, String)? {
        for repository in repositories {
            if path == "\(repository.gitDirectory)/logs/HEAD" {
                guard let message = newReflogMessage(path), let change = Reflog.headChange(message) else { return nil }
                switch change {
                case .committed:
                    return (.vcsCommitted, repository.root)
                case .checkout:
                    let head = (try? String(contentsOfFile: "\(repository.gitDirectory)/HEAD", encoding: .utf8)) ?? ""
                    return (.vcsBranchChanged(branch: Reflog.branch(headFile: head)), repository.root)
                }
            }
            if path.hasPrefix("\(repository.commonDirectory)/logs/refs/remotes/") {
                guard let message = newReflogMessage(path), Reflog.isPush(message) else { return nil }
                return (.vcsPushed, repository.root)
            }
        }
        return nil
    }

    private func fileEvent(_ path: String, now: Date) -> (DevEvent, String)? {
        guard let root = roots.first(where: { path.hasPrefix($0 + "/") }) else { return nil }
        let relative = String(path.dropFirst(root.count + 1))
        let components = relative.split(separator: "/").map(String.init)
        if components.contains(where: { Self.ignoredComponents.contains($0) || $0.hasPrefix(".") })
            || relative.hasSuffix(".xcuserstate")
        {
            return nil
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }
        let duplicate = lock.withLock {
            defer { lastSave[path] = now }
            return lastSave[path].map { now.timeIntervalSince($0) < saveInterval } ?? false
        }
        return duplicate ? nil : (.fileSaved(filePath: relative), root)
    }

    private func newReflogMessage(_ path: String) -> Substring? {
        guard let line = Self.lastLine(path) else { return nil }
        let isNew = lock.withLock {
            defer { lastReflogLine[path] = line }
            return lastReflogLine[path] != line
        }
        return isNew ? Reflog.lastMessage(line) : nil
    }

    private func reflogFiles(of repository: Repository) -> [String] {
        var files = ["\(repository.gitDirectory)/logs/HEAD"]
        let remotes = "\(repository.commonDirectory)/logs/refs/remotes"
        if let enumerator = FileManager.default.enumerator(atPath: remotes) {
            for case let name as String in enumerator {
                files.append("\(remotes)/\(name)")
            }
        }
        return files
    }

    static func lastLine(_ path: String) -> String? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").last.map(String.init)
    }

    static func repository(root: String) -> Repository? {
        let dotGit = "\(root)/.git"
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDirectory) else { return nil }
        var gitDirectory = dotGit
        if !isDirectory.boolValue {
            let text = (try? String(contentsOfFile: dotGit, encoding: .utf8)) ?? ""
            guard let resolved = Reflog.gitDirectory(gitFile: text, relativeTo: root) else { return nil }
            gitDirectory = realPath(resolved)
        }
        var common = gitDirectory
        if let text = try? String(contentsOfFile: "\(gitDirectory)/commondir", encoding: .utf8) {
            let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
            common = realPath(line.hasPrefix("/") ? line : "\(gitDirectory)/\(line)")
        }
        return Repository(root: root, gitDirectory: gitDirectory, commonDirectory: common)
    }

    /// The canonical path, matching what FSEvents reports (`/private/var`
    /// rather than `/var`).
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
