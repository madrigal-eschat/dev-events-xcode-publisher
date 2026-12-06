import Foundation
import Security

/// The Security framework calls the Keychain store makes. Production uses
/// `.system`; tests inject an in-memory fake so they never touch a real
/// keychain.
public struct SecItemAPI: Sendable {
    public var copyMatching: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    public var add: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    public var delete: @Sendable (CFDictionary) -> OSStatus

    public init(
        copyMatching: @escaping @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus,
        add: @escaping @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus,
        delete: @escaping @Sendable (CFDictionary) -> OSStatus
    ) {
        self.copyMatching = copyMatching
        self.add = add
        self.delete = delete
    }

    /// The real login Keychain.
    public static let system = SecItemAPI(copyMatching: SecItemCopyMatching, add: SecItemAdd, delete: SecItemDelete)
}

/// The broker password as a generic password item in the login Keychain.
public struct KeychainPasswordStore: Sendable {
    public static let defaultService = "dev-events-xcode"
    public static let defaultAccount = "broker-password"

    public let service: String
    public let account: String
    let api: SecItemAPI

    public init(service: String = defaultService, account: String = defaultAccount, api: SecItemAPI = .system) {
        self.service = service
        self.account = account
        self.api = api
    }

    /// A Keychain failure, carrying only the OSStatus.
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let status: OSStatus
        public var description: String { "Keychain error \(status)" }
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    /// The stored password, or nil if there is none or it cannot be read.
    public func read() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard api.copyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Stores `password`, replacing any existing item.
    public func save(_ password: String) throws {
        try delete()
        var item = query
        item[kSecValueData as String] = Data(password.utf8)
        let status = api.add(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    /// Removes the item. Removing a missing item is not an error.
    public func delete() throws {
        let status = api.delete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
