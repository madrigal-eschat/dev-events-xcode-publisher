/// Where the publisher keeps its files for one user.
public struct SupportPaths: Equatable, Sendable {
    public static let launchAgentLabel = "com.github.madrigal-eschat.dev-events-xcode"

    public let home: String
    public let xdgConfigHome: String?

    /// `xdgConfigHome` is `XDG_CONFIG_HOME`. Like the XDG spec, an empty or
    /// relative value is ignored and `~/.config` is used.
    public init(home: String, xdgConfigHome: String? = nil) {
        self.home = home
        self.xdgConfigHome = xdgConfigHome
    }

    /// The folder all dev-events command-line tools keep their settings in.
    public var configDirectory: String {
        if let xdgConfigHome, xdgConfigHome.hasPrefix("/") {
            return "\(xdgConfigHome)/dev-events"
        }
        return "\(home)/.config/dev-events"
    }

    public var supportDirectory: String { "\(home)/Library/Application Support/dev-events-xcode" }
    public var configFile: String { "\(configDirectory)/xcode-publisher.yaml" }
    /// Where settings lived before the YAML file. Read once to migrate.
    public var legacyConfigFile: String { "\(supportDirectory)/config.json" }
    public var stateDirectory: String { "\(supportDirectory)/state" }
    public var behaviorsDirectory: String { "\(supportDirectory)/behaviors" }
    public var lldbScript: String { "\(supportDirectory)/lldb/devevents_lldb.py" }
    public var launchAgentPlist: String { "\(home)/Library/LaunchAgents/\(Self.launchAgentLabel).plist" }
    public var logFile: String { "\(home)/Library/Logs/dev-events-xcode.log" }
    public var derivedData: String { "\(home)/Library/Developer/Xcode/DerivedData" }
}
