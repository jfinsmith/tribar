import Foundation

/// The format of macOS 27's "Allow in the Menu Bar" list (System Settings › Menu Bar).
///
/// The list is a binary property list stored under the key `trackedApplications`: an array
/// that alternates keys and entries.
///
///     [ {bundle: {_0: "com.example.app"}},
///       {isAllowed: true, location: {…}, menuItemLocations: [{…}]}, … ]
///
/// The system creates every entry itself and ignores entries written from scratch, so only
/// `isAllowed` of an existing entry is ever changed and every other field is written back
/// exactly as read.
///
/// The format and the matching rules were worked out and published by the Chest project
/// (https://github.com/boringbar/chest, MIT licence, © 2026 BORINGBAR, LLC). This file is an
/// adaptation of its `AllowList`.
public enum AllowList {
    public struct Entry: Equatable {
        /// What the entry is keyed by: a bundle identifier, or a binary's path for an app
        /// that the system tracks by its executable.
        public let key: String
        public let isAllowed: Bool
        /// The processes whose icons this entry switches, which can differ from `key`.
        public let itemKeys: [String]

        public init(key: String, isAllowed: Bool, itemKeys: [String] = []) {
            self.key = key
            self.isAllowed = isAllowed
            self.itemKeys = itemKeys
        }
    }

    public static func entries(in list: [Any]) -> [Entry] {
        stride(from: 0, to: list.count - 1, by: 2).compactMap { index in
            guard let key = identity(ofKey: list[index]),
                  let entry = list[index + 1] as? [String: Any] else { return nil }
            return Entry(key: key, isAllowed: entry["isAllowed"] as? Bool ?? true, itemKeys: itemKeys(of: entry))
        }
    }

    /// The entries that switch an app's icons: its own, or, when it has none, those of the
    /// apps that list it as an item location (the app it is a helper of).
    static func switching(_ identities: Set<String>, in entries: [Entry]) -> [Entry] {
        let own = entries.filter { identities.contains($0.key) }
        return own.isEmpty ? entries.filter { !identities.isDisjoint(with: $0.itemKeys) } : own
    }

    /// Whether the app's icons are allowed, or nil when no entry switches them.
    public static func isAllowed(_ identities: Set<String>, in list: [Any]) -> Bool? {
        let matching = switching(identities, in: entries(in: list))
        return matching.isEmpty ? nil : matching.contains(where: \.isAllowed)
    }

    /// `list` with `isAllowed` set for one app. `identities` are the names the app may be
    /// listed under (its bundle identifier and its executable's path).
    /// - Returns: the new list, whether anything changed, and whether any entry matched.
    public static func setting(_ allowed: Bool, for identities: Set<String>,
                               in list: [Any]) -> (list: [Any], changed: Bool, found: Bool) {
        var list = list
        var changed = false
        var found = false
        let allKeys = Set(entries(in: list).map(\.key))
        let hasOwnEntry = !identities.isDisjoint(with: allKeys)
        for index in stride(from: 0, to: list.count - 1, by: 2) {
            guard let key = identity(ofKey: list[index]),
                  var entry = list[index + 1] as? [String: Any] else { continue }
            let matches = hasOwnEntry
                ? identities.contains(key)
                : !identities.isDisjoint(with: itemKeys(of: entry))
            guard matches else { continue }
            found = true
            guard entry["isAllowed"] as? Bool != allowed else { continue }
            entry["isAllowed"] = allowed
            list[index + 1] = entry
            changed = true
        }
        return (list, changed, found)
    }

    static func identity(ofKey key: Any) -> String? {
        guard let dictionary = key as? [String: Any] else { return nil }
        if let bundle = (dictionary["bundle"] as? [String: Any])?["_0"] as? String {
            return bundle
        }
        if let binary = (dictionary["adhocBinary"] as? [String: Any])?["_0"] as? [String: Any],
           let relative = binary["relative"] as? String {
            return URL(string: relative)?.path ?? relative
        }
        return nil
    }

    static func itemKeys(of entry: [String: Any]) -> [String] {
        (entry["menuItemLocations"] as? [Any] ?? []).compactMap(identity(ofKey:))
    }
}
