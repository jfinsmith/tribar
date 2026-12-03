import Foundation

/// Remembers where each window's button sits on the taskbar, so the bar does not rearrange
/// itself. Kept free of AppKit so it can be unit tested.
///
/// The rules:
/// - A window keeps its place for as long as it exists, including while it is briefly out of
///   sight (on another Space, or while its app is too busy to answer).
/// - A new window of an app that already has windows goes right after that app's last one.
/// - A new app goes where it sat last time relative to the other apps; a never-seen app goes
///   at the end.
public struct TaskbarOrder: Equatable {
    public struct Window: Equatable {
        public var id: UInt32
        public var pid: Int32
        public var bundleID: String?

        public init(id: UInt32, pid: Int32, bundleID: String?) {
            self.id = id
            self.pid = pid
            self.bundleID = bundleID
        }
    }

    /// Lower numbers sit further left.
    public private(set) var sequence: [UInt32: Int] = [:]
    /// When each remembered window was last missing from the list.
    public private(set) var absentSince: [UInt32: Date] = [:]
    /// Apps in the order their windows sit, including apps that are not running now.
    public private(set) var appOrder: [String] = []

    /// How long a missing window's place is held before it is forgotten.
    public static let grace: TimeInterval = 15 * 60

    public init(sequence: [UInt32: Int] = [:], appOrder: [String] = []) {
        self.sequence = sequence
        self.appOrder = appOrder
    }

    /// Brings the order up to date with the windows that exist now.
    public mutating func update(windows: [Window], now: Date) {
        let live = Set(windows.map(\.id))
        for window in windows where sequence[window.id] != nil {
            absentSince[window.id] = nil
        }
        // Hold a missing window's place for a while: it may only be on another Space.
        for id in sequence.keys where !live.contains(id) {
            if let since = absentSince[id] {
                if now.timeIntervalSince(since) > Self.grace { forget(id) }
            } else {
                absentSince[id] = now
            }
        }
        for window in windows where sequence[window.id] == nil {
            place(window, among: windows)
        }
        refreshAppOrder(windows: windows)
    }

    private mutating func forget(_ id: UInt32) {
        sequence[id] = nil
        absentSince[id] = nil
    }

    private mutating func place(_ window: Window, among windows: [Window]) {
        let placed = windows.filter { $0.id != window.id && sequence[$0.id] != nil }
        // Next to the app's other windows.
        if let lastSibling = placed.filter({ $0.pid == window.pid }).compactMap({ sequence[$0.id] }).max() {
            insert(window.id, at: lastSibling + 1)
            return
        }
        // Where this app sat before, relative to the apps that are open now.
        if let bundleID = window.bundleID, let rank = appOrder.firstIndex(of: bundleID) {
            let later = placed
                .filter { other in other.bundleID.flatMap { appOrder.firstIndex(of: $0) }.map { $0 > rank } ?? false }
                .compactMap { sequence[$0.id] }
                .min()
            if let later {
                insert(window.id, at: later)
                return
            }
        }
        sequence[window.id] = (sequence.values.max() ?? -1) + 1
    }

    /// Gives `id` the number `position`, moving everything at or after it one step right.
    private mutating func insert(_ id: UInt32, at position: Int) {
        for (other, number) in sequence where number >= position {
            sequence[other] = number + 1
        }
        sequence[id] = position
    }

    /// Replaces the numbers after the user drags buttons into a new order.
    public mutating func apply(_ newSequence: [UInt32: Int], windows: [Window]) {
        for (id, number) in newSequence where sequence[id] != nil {
            sequence[id] = number
        }
        refreshAppOrder(windows: windows)
    }

    /// Rewrites the remembered app order from the windows on the bar. Apps that are not open
    /// keep their slots, so they come back where they were.
    private mutating func refreshAppOrder(windows: [Window]) {
        var present: [String] = []
        for window in windows.sorted(by: { (sequence[$0.id] ?? Int.max) < (sequence[$1.id] ?? Int.max) }) {
            if let bundleID = window.bundleID, !present.contains(bundleID) { present.append(bundleID) }
        }
        var remaining = present[...]
        var result: [String] = []
        for app in appOrder {
            if present.contains(app) {
                // A slot held by an open app is refilled by the open apps in their current order.
                if let next = remaining.first {
                    result.append(next)
                    remaining = remaining.dropFirst()
                }
            } else {
                result.append(app)
            }
        }
        result.append(contentsOf: remaining)
        if result.count > 200 { result = Array(result.suffix(200)) }
        appOrder = result
    }

    /// The numbers worth saving: every remembered window, as text keys for UserDefaults.
    public var saved: [String: Int] {
        Dictionary(uniqueKeysWithValues: sequence.map { (String($0.key), $0.value) })
    }

    public static func sequence(fromSaved saved: [String: Int]) -> [UInt32: Int] {
        var result: [UInt32: Int] = [:]
        for (key, value) in saved {
            if let id = UInt32(key) { result[id] = value }
        }
        return result
    }
}
