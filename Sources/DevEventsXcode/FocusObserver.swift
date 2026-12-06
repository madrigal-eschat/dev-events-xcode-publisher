import AppKit
import DevEventsCore

/// Maps app activation notifications for Xcode to focus events. Needs no
/// permission.
public final class FocusObserver: @unchecked Sendable {
    public static let xcodeBundleIdentifier = "com.apple.dt.Xcode"

    private let center: NotificationCenter
    private let bundleIdentifier: @Sendable (Notification) -> String?
    private var tokens: [NSObjectProtocol] = []

    /// `bundleIdentifier` reads the app a notification is about; the
    /// default reads `NSWorkspace.applicationUserInfoKey`.
    public init(
        center: NotificationCenter = NSWorkspace.shared.notificationCenter,
        bundleIdentifier: (@Sendable (Notification) -> String?)? = nil
    ) {
        self.center = center
        self.bundleIdentifier = bundleIdentifier ?? FocusObserver.workspaceBundleIdentifier
    }

    @Sendable public static func workspaceBundleIdentifier(_ notification: Notification) -> String? {
        (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
    }

    /// The focus event for an activation change, or nil when it is not
    /// about Xcode.
    public static func event(name: Notification.Name, bundleIdentifier: String?) -> DevEvent? {
        guard bundleIdentifier == xcodeBundleIdentifier else { return nil }
        switch name {
        case NSWorkspace.didActivateApplicationNotification: return .editorFocusGained
        case NSWorkspace.didDeactivateApplicationNotification: return .editorFocusLost
        default: return nil
        }
    }

    /// Whether Xcode is the frontmost app now.
    public static func isXcodeFrontmost() -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == xcodeBundleIdentifier
    }

    public func start(_ handler: @escaping @Sendable (DevEvent) -> Void) {
        let bundleIdentifier = bundleIdentifier
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
            tokens.append(
                center.addObserver(forName: name, object: nil, queue: nil) { notification in
                    let event = FocusObserver.event(
                        name: notification.name, bundleIdentifier: bundleIdentifier(notification))
                    if let event { handler(event) }
                })
        }
    }

    public func stop() {
        tokens.forEach(center.removeObserver)
        tokens = []
    }
}
