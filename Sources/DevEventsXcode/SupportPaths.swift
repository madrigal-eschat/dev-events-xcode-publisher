/// Where the publisher keeps its files for one user.
public struct SupportPaths: Equatable, Sendable {
    public static let launchAgentLabel = "com.github.madrigal-eschat.dev-events-xcode"

    public let home: String

    public init(home: String) {
        self.home = home
    }

    public var supportDirectory: String { "\(home)/Library/Application Support/dev-events-xcode" }
    public var configFile: String { "\(supportDirectory)/config.json" }
    public var stateDirectory: String { "\(supportDirectory)/state" }
    public var behaviorsDirectory: String { "\(supportDirectory)/behaviors" }
    public var lldbScript: String { "\(supportDirectory)/lldb/devevents_lldb.py" }
    public var launchAgentPlist: String { "\(home)/Library/LaunchAgents/\(Self.launchAgentLabel).plist" }
    public var logFile: String { "\(home)/Library/Logs/dev-events-xcode.log" }
    public var derivedData: String { "\(home)/Library/Developer/Xcode/DerivedData" }
}
