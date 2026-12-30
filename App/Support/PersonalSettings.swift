import Foundation

/// What plays belongs to the person, and how it sounds and looks to the TV. The
/// settings of whoever is on are where the screens look for them. Everybody
/// else's are put away until they're back.
enum PersonalSettings {
    private static let keys = ["autoplay", "skipsPreviews", "playlistSort"] + ["song", "album", "artist", "genre"].flatMap { [$0 + "Sort", $0 + "SortReversed"] }
    private static let ownerKey = "settingsOwner", othersKey = "settingsOfOthers"
    private static var defaults: UserDefaults { .standard }

    private static var others: [String: [String: Any]] {
        get { defaults.dictionary(forKey: othersKey) as? [String: [String: Any]] ?? [:] }
        set { defaults.set(newValue, forKey: othersKey) }
    }

    /// Somebody new starts with the usual ones. Whoever was here before there
    /// could be several keeps what they have.
    static func use(for id: Person.ID) {
        let owner = defaults.string(forKey: ownerKey)
        guard owner != id else { return }
        if let owner {
            if !owner.isEmpty { others[owner] = Dictionary(uniqueKeysWithValues: keys.compactMap { key in defaults.object(forKey: key).map { (key, $0) } }) }
            let theirs = others[id] ?? [:]
            for key in keys { put(theirs[key], key) }
        }
        others[id] = nil
        defaults.set(id, forKey: ownerKey)
    }

    static func forget(_ id: Person.ID) {
        others[id] = nil
        guard defaults.string(forKey: ownerKey) == id else { return }
        for key in keys { put(nil, key) }
        defaults.set("", forKey: ownerKey)
    }

    private static func put(_ value: Any?, _ key: String) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
