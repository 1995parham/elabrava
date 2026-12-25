import Foundation
import LocalAuthentication
import Security

/// The name of an item in the store (`docs/specs/secrets.md`, "The
/// store"): a request's `pin:` item, or a Fill Password item, which no
/// request reaches.
public enum SecretAccount: Sendable, Hashable {
    case pin(SecretKey)
    case fill(String)

    /// The most characters of a Fill Password item's name.
    public static let longestName = 128

    /// A Fill Password item's name as the person typed it: trimmed, one
    /// line, no control or format characters, at most `longestName`
    /// characters; nil for anything else.
    public static func fillName(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= longestName, SecretKey(.askpass, name).validated != nil else { return nil }
        return name
    }

    public var text: String {
        switch self {
        case .pin(let key): "pin:\(key.text)"
        case .fill(let name): "fill:\(name)"
        }
    }
}

/// One saved item, without its secret.
public struct SecretItem: Sendable, Equatable {
    public var account: SecretAccount
    /// The name the person sees: the label without `Elabrava: `.
    public var name: String
    public var modified: Date

    public init(account: SecretAccount, name: String, modified: Date) {
        self.account = account
        self.name = name
        self.modified = modified
    }
}

/// Where the secrets are kept. The app's is the login keychain
/// (`KeychainStore`); a test's is in memory. Each call may wait on the
/// system (a keychain that asks to be unlocked), so the app calls it off
/// the main thread.
public protocol SecretStore: Sendable {
    /// The item's secret; nil when there is none.
    func secret(_ account: SecretAccount) -> String?
    /// The item without its secret; nil when there is none.
    func item(_ account: SecretAccount) -> SecretItem?
    /// Saves `secret` as the item, with `name` for the person; replaces one
    /// that is there. Whether it was saved.
    @discardableResult func save(_ secret: String, as account: SecretAccount, name: String) -> Bool
    /// Deletes the item; whether there was one.
    @discardableResult func delete(_ account: SecretAccount) -> Bool
    /// Every Fill Password item, the newest first.
    func fillItems() -> [SecretItem]
}

/// Asks the person to prove who they are before a secret leaves the store.
public protocol SecretCheck: Sendable {
    /// Calls `done` with true once the person passed, on any thread.
    func check(reason: String, done: @escaping @Sendable (Bool) -> Void)
}

/// Touch ID, or the login password when the Mac has no Touch ID or the
/// person picks it (`LAPolicy.deviceOwnerAuthentication`).
public struct DeviceOwnerCheck: SecretCheck {
    public init() {}

    public func check(reason: String, done: @escaping @Sendable (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return done(false) }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { passed, _ in done(passed) }
    }
}

/// The reason the check shows: the app's own words, the item's name and
/// the programs that ask as the kernel names them, never a request's text.
public enum SecretReason {
    public static func use(_ item: SecretItem, asker: SecretAsker? = nil) -> String {
        use(item.account, name: item.name) + (asker.map { ", asked by \($0.text)" } ?? "")
    }

    private static func use(_ account: SecretAccount, name: String) -> String {
        switch account {
        case .pin(let key) where key.source == .gpg: "use the saved passphrase for “\(name)”"
        case .pin, .fill: "use the saved password “\(name)”"
        }
    }
}

/// The login keychain: one generic password per item, with the service
/// `Elabrava`. It is the file-based keychain, as the data protection
/// keychain needs an entitlement a self-signed app cannot have; macOS
/// lets the app that saved an item read it, by its designated requirement.
public struct KeychainStore: SecretStore {
    public static let service = "Elabrava"
    static let labelPrefix = "Elabrava: "

    public init() {}

    private func query(_ account: SecretAccount) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account.text,
        ]
    }

    public func secret(_ account: SecretAccount) -> String? {
        var query = query(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func item(_ account: SecretAccount) -> SecretItem? {
        var query = query(account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let attributes = result as? [String: Any]
        else { return nil }
        return Self.item(attributes, account: account)
    }

    @discardableResult
    public func save(_ secret: String, as account: SecretAccount, name: String) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: Data(secret.utf8), kSecAttrLabel as String: Self.labelPrefix + name,
        ]
        let status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        return SecItemAdd(query(account).merging(attributes) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    public func delete(_ account: SecretAccount) -> Bool {
        SecItemDelete(query(account) as CFDictionary) == errSecSuccess
    }

    public func fillItems() -> [SecretItem] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Self.service,
            kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let list = result as? [[String: Any]]
        else { return [] }
        return list.compactMap { attributes -> SecretItem? in
            guard let text = attributes[kSecAttrAccount as String] as? String, text.hasPrefix("fill:") else { return nil }
            return Self.item(attributes, account: .fill(String(text.dropFirst("fill:".count))))
        }
        .sorted { $0.modified > $1.modified }
    }

    private static func item(_ attributes: [String: Any], account: SecretAccount) -> SecretItem {
        let label = attributes[kSecAttrLabel as String] as? String ?? ""
        let name = label.hasPrefix(labelPrefix) ? String(label.dropFirst(labelPrefix.count)) : label
        let modified = attributes[kSecAttrModificationDate as String] as? Date ?? .distantPast
        return SecretItem(account: account, name: name, modified: modified)
    }
}
