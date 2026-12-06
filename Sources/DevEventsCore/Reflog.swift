/// Reads git reflog lines. Only the fixed prefix git writes before the tab
/// separated message is inspected; commit messages are never returned.
public enum Reflog {
    /// What a new line in `logs/HEAD` means for dev-events.
    public enum HeadChange: Equatable, Sendable {
        case committed
        case checkout
    }

    /// The message of the last non-empty line, or nil if there is none.
    public static func lastMessage(_ text: String) -> Substring? {
        guard let line = text.split(separator: "\n").last(where: { !$0.isEmpty }),
            let tab = line.firstIndex(of: "\t")
        else { return nil }
        return line[line.index(after: tab)...]
    }

    /// Classifies a `logs/HEAD` message: `commit: …`, `commit (amend): …`
    /// and similar are commits, `checkout: moving from …` is a branch change.
    public static func headChange(_ message: Substring) -> HeadChange? {
        if message.hasPrefix("commit:") || message.hasPrefix("commit (") { return .committed }
        if message.hasPrefix("checkout: ") { return .checkout }
        return nil
    }

    /// Whether a remote-tracking ref's reflog message records a push.
    public static func isPush(_ message: Substring) -> Bool {
        message.hasPrefix("update by push")
    }

    /// The branch named by the contents of `.git/HEAD`, or nil when HEAD is
    /// detached.
    public static func branch(headFile: String) -> String? {
        let prefix = "ref: refs/heads/"
        let line = headFile.split(separator: "\n").first.map(String.init) ?? ""
        guard line.hasPrefix(prefix) else { return nil }
        let name = String(line.dropFirst(prefix.count))
        return name.isEmpty ? nil : name
    }

    /// The git folder named by a `.git` file (`gitdir: …`) in a worktree or
    /// submodule, resolved against the folder holding the file.
    public static func gitDirectory(gitFile: String, relativeTo folder: String) -> String? {
        let prefix = "gitdir: "
        guard let line = gitFile.split(separator: "\n").first, line.hasPrefix(prefix) else { return nil }
        let path = String(line.dropFirst(prefix.count))
        if path.isEmpty { return nil }
        return path.hasPrefix("/") ? path : "\(folder)/\(path)"
    }
}
