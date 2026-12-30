import AurralKit
import Foundation
import Security

/// Holds the sessions of everybody on this TV, for the app and its Top Shelf.
/// The passwords themselves are never stored.
enum Keychain {
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "session", kSecAttrAccount: account]
    }

    private static func write<Value: Encodable>(_ value: Value, as account: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        SecItemDelete(query(account) as CFDictionary)
        let item = query(account).merging([
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        SecItemAdd(item as CFDictionary, nil)
    }

    private static func read<Value: Decodable>(_ account: String) -> Value? {
        var result: CFTypeRef?
        let search = query(account).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    static func save(_ people: People) {
        write(people, as: "people")
        // Where versions for one person look, in case somebody goes back to one.
        if let session = people.current?.session { write(session, as: "aurral") } else { SecItemDelete(query("aurral") as CFDictionary) }
    }

    static func load() -> People {
        if let people: People = read("people") { return people }
        var people = People()
        if let session: Session = read("aurral") { people.choose(people.add(session)) }
        return people
    }

    /// Sessions saved before there was a Top Shelf are where it can't see them.
    /// Saving again puts them in the group the two share.
    static func share() {
        guard !UserDefaults.standard.bool(forKey: "sessionIsShared") else { return }
        let people = load()
        guard !people.list.isEmpty else { return }
        save(people)
        UserDefaults.standard.set(true, forKey: "sessionIsShared")
    }

    static func clear() {
        for account in ["people", "aurral"] { SecItemDelete(query(account) as CFDictionary) }
    }
}
