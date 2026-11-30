import Foundation

/// An installed app, as the Start menu lists it.
public struct AppEntry: Identifiable, Equatable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var bundleID: String?
    /// How much the app is used: higher is more.
    public var score: Double

    public init(name: String, path: String, bundleID: String? = nil, score: Double = 0) {
        self.name = name
        self.path = path
        self.bundleID = bundleID
        self.score = score
    }
}

/// Pure Start menu rules, kept free of AppKit so they can be unit tested.
public enum StartLogic {
    /// How well an app's name matches what was typed: lower is better, nil is no match.
    public static func matchRank(name: String, query: String) -> Int? {
        let name = name.lowercased()
        let query = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return 0 }
        if name == query { return 0 }
        if name.hasPrefix(query) { return 1 }
        // The start of any later word: "code" finds "Visual Studio Code".
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.dropFirst().contains(where: { $0.hasPrefix(query) }) { return 2 }
        // Initials: "vsc" finds "Visual Studio Code".
        if words.count > 1, String(words.compactMap(\.first)).hasPrefix(query) { return 3 }
        if name.contains(query) { return 4 }
        // Letters in order with gaps: "phshp" finds "Photoshop". Too loose to be useful for a
        // couple of letters, so it only applies from four.
        guard query.count >= 4 else { return nil }
        var remaining = Substring(query)
        for character in name where character == remaining.first {
            remaining = remaining.dropFirst()
            if remaining.isEmpty { return 5 }
        }
        return nil
    }

    /// The list as the menu shows it, top to bottom. The menu opens upward from the Start
    /// button, so the best entry comes last: the most used app, or the best match while searching.
    public static func ordered(_ apps: [AppEntry], query: String) -> [AppEntry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        if query.isEmpty {
            return apps.sorted { left, right in
                if left.score != right.score { return left.score < right.score }
                return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedDescending
            }
        }
        let ranked = apps.compactMap { app in matchRank(name: app.name, query: query).map { (app, $0) } }
        return ranked.sorted { left, right in
            if left.1 != right.1 { return left.1 > right.1 }
            if left.0.score != right.0.score { return left.0.score < right.0.score }
            return left.0.name.localizedCaseInsensitiveCompare(right.0.name) == .orderedDescending
        }.map(\.0)
    }

    /// Combines what Spotlight knows about past use with what Tribar has seen since.
    public static func score(systemUseCount: Double, activations: Int) -> Double {
        systemUseCount + Double(activations) * 3
    }

    /// The same app can be installed in two places; keep the first copy found.
    public static func deduplicated(_ apps: [AppEntry]) -> [AppEntry] {
        var seen = Set<String>()
        return apps.filter { app in
            let key = app.bundleID ?? app.path
            return seen.insert(key).inserted
        }
    }
}
