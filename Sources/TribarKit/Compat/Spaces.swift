import Foundation

/// A read of the desktop Spaces at one moment.
public struct SpaceSnapshot: Equatable {
    public var current: Set<UInt64> = []
    public var fullscreen: Set<UInt64> = []
    public var all: Set<UInt64> = []

    public init() {}

    public static func read() -> SpaceSnapshot {
        var snapshot = SpaceSnapshot()
        for display in PrivateAPI.managedDisplaySpaces() {
            if let current = display["Current Space"] as? [String: Any], let id = spaceID(current) {
                snapshot.current.insert(id)
            }
            for space in (display["Spaces"] as? [[String: Any]]) ?? [] {
                guard let id = spaceID(space) else { continue }
                snapshot.all.insert(id)
                if (space["type"] as? NSNumber)?.intValue == 4 {
                    snapshot.fullscreen.insert(id)
                }
            }
        }
        return snapshot
    }

    private static func spaceID(_ dictionary: [String: Any]) -> UInt64? {
        if let id = dictionary["id64"] as? NSNumber { return id.uint64Value }
        if let id = dictionary["ManagedSpaceID"] as? NSNumber { return id.uint64Value }
        return nil
    }
}
