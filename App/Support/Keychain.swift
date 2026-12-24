import AurralKit
import Foundation
import Security

/// Holds the one signed-in session. The password itself is never stored.
enum Keychain {
    private static let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "session",
        kSecAttrAccount: "aurral",
    ]

    static func save(_ session: Session) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        clear()
        let item = query.merging([
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load() -> Session? {
        var result: CFTypeRef?
        let search = query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: data)
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
    }
}
