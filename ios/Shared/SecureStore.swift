import Foundation
import Security

/// Keychain storage for the session token and the credentials used to renew it.
///
/// The backend issues 7-day JWTs. Instead of logging the user out every week,
/// the app keeps the email + password in the Keychain and silently logs in
/// again when the server answers 401. Items live in the shared app group so
/// the widget can make authenticated calls too.
enum SecureStore {
    private static let service = "com.daniellizardo.monohabits"

    enum Key: String {
        case token = "auth_token"
        case email = "auth_email"
        case password = "auth_password"
    }

    /// Fallback for this process if the Keychain is unavailable (e.g. unsigned
    /// simulator builds), so a session still works until the app quits.
    private static var memory: [Key: String] = [:]

    static func get(_ key: Key) -> String? {
        if let v = read(key, group: AppGroup.id) { return v }
        return read(key, group: nil) ?? memory[key]
    }

    static func set(_ value: String?, for key: Key) {
        delete(key, group: AppGroup.id)
        delete(key, group: nil)
        memory[key] = nil
        guard let value else { return }
        if !write(value, key: key, group: AppGroup.id) {
            // Shared access group unavailable (e.g. unsigned simulator build).
            if !write(value, key: key, group: nil) { memory[key] = value }
        }
    }

    static func clearAll() {
        for key in [Key.token, .email, .password] { set(nil, for: key) }
    }

    // MARK: - Private

    private static func baseQuery(_ key: Key, group: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    private static func read(_ key: Key, group: String?) -> String? {
        var q = baseQuery(key, group: group)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func write(_ value: String, key: Key, group: String?) -> Bool {
        var q = baseQuery(key, group: group)
        q[kSecValueData as String] = Data(value.utf8)
        // Widgets refresh while the phone is locked.
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    private static func delete(_ key: Key, group: String?) {
        SecItemDelete(baseQuery(key, group: group) as CFDictionary)
    }
}
