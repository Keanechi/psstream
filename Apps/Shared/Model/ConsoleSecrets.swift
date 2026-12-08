import Foundation
import Security
import RemotePlayKit

/// Pairing secrets (RP-Key, regist key) per console, in this device's Keychain. Never in
/// consoles.json or UserDefaults (CLAUDE.md, Secrets; S-011 pairing.md 6).
enum ConsoleSecrets {
    private static let service = "com.keanechi.psstream.pairing"

    private static func query(_ id: Console.ID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.uuidString]
    }

    static func save(_ result: RegistrationResult, for id: Console.ID) throws {
        let data = try JSONEncoder().encode(result)
        SecItemDelete(query(id) as CFDictionary)
        var add = query(id)
        add[kSecValueData] = data
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func load(for id: Console.ID) -> RegistrationResult? {
        var q = query(id)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(RegistrationResult.self, from: data)
    }

    static func delete(for id: Console.ID) {
        SecItemDelete(query(id) as CFDictionary)
    }
}

/// The PSN account ID (S-011 pairing.md 1), in the Keychain since it identifies the user's account.
/// Earlier builds kept it in UserDefaults inside `StreamSettings`; `AppModel` migrates it once.
enum AccountIDStore {
    private static var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.keanechi.psstream.account",
            kSecAttrAccount: "psnAccountID",
        ]
    }

    static func load() -> String? {
        var q = query
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Nil deletes. Updates in place, so a failed write never loses the old value. False if the Keychain refused.
    @discardableResult
    static func save(_ value: String?) -> Bool {
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var add = query
        add[kSecValueData] = data
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
