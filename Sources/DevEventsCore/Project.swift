/// Finds the project folder for Xcode paths.
public enum ProjectLocator {
    /// The project folder for a Behaviors script, from the variables Xcode
    /// sets: `XcodeWorkspacePath` first, then `XcodeProjectPath`.
    public static func root(behaviorEnvironment environment: [String: String]) -> String? {
        for key in ["XcodeWorkspacePath", "XcodeProjectPath"] {
            if let path = environment[key], !path.isEmpty {
                return root(ofXcodeDocument: path)
            }
        }
        return nil
    }

    /// The folder a `.xcworkspace` or `.xcodeproj` belongs to. A workspace
    /// inside a project and a SwiftPM package workspace map to the project
    /// or package folder.
    public static func root(ofXcodeDocument path: String) -> String {
        var components = normalise(path).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if components.count >= 4, components.suffix(3) == [".swiftpm", "xcode", "package.xcworkspace"] {
            return joined(components.dropLast(3))
        }
        components.removeLast()
        if let last = components.last, last.hasSuffix(".xcodeproj") {
            components.removeLast()
        }
        return joined(components[...])
    }

    /// The nearest ancestor of `file` that looks like a project root: it has
    /// an Xcode project or workspace, a `Package.swift`, or a `.git` entry.
    /// `listDirectory` returns a folder's entry names, or nil if unreadable.
    public static func root(containing file: String, listDirectory: (String) -> [String]?) -> String? {
        var components = normalise(file).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        while components.count > 1 {
            components.removeLast()
            let folder = joined(components[...])
            let entries = listDirectory(folder) ?? []
            let isRoot = entries.contains { name in
                name == "Package.swift" || name == ".git" || name.hasSuffix(".xcodeproj")
                    || name.hasSuffix(".xcworkspace")
            }
            if isRoot { return folder }
        }
        return nil
    }

    private static func joined(_ components: ArraySlice<String>) -> String {
        let path = components.joined(separator: "/")
        return path.isEmpty ? "/" : path
    }
}
