import Foundation
import CoreGraphics

/// One user-facing window of another app.
public struct WindowInfo: Identifiable, Equatable, Codable {
    public let id: UInt32
    public var pid: Int32
    public var appName: String
    public var bundleID: String?
    public var title: String
    /// Global coordinates, origin at the top left of the main display.
    public var frame: CGRect
    public var isMinimized: Bool
    public var isAppHidden: Bool
    public var isFullscreen: Bool
    public var isOnCurrentSpace: Bool
    /// Larger means focused more recently.
    public var focusStamp: UInt64

    public init(id: UInt32, pid: Int32, appName: String, bundleID: String? = nil, title: String,
                frame: CGRect = .zero, isMinimized: Bool = false, isAppHidden: Bool = false,
                isFullscreen: Bool = false, isOnCurrentSpace: Bool = true, focusStamp: UInt64 = 0) {
        self.id = id
        self.pid = pid
        self.appName = appName
        self.bundleID = bundleID
        self.title = title
        self.frame = frame
        self.isMinimized = isMinimized
        self.isAppHidden = isAppHidden
        self.isFullscreen = isFullscreen
        self.isOnCurrentSpace = isOnCurrentSpace
        self.focusStamp = focusStamp
    }

    public var displayTitle: String {
        title.isEmpty ? appName : title
    }
}

/// What the registry needs to know about a running app, captured on the main thread.
public struct AppSnapshot: Equatable {
    public var pid: Int32
    public var name: String
    public var bundleID: String?
    public var isHidden: Bool
    public var isFrontmost: Bool
}
