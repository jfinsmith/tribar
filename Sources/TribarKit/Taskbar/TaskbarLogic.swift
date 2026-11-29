import Foundation
import CoreGraphics

public struct TaskbarItem: Identifiable, Equatable {
    public let id: UInt32
    public var pid: Int32
    public var bundleID: String?
    public var appName: String
    public var title: String
    public var isMinimized: Bool
    public var isFocused: Bool
    public var badge: String?
}

/// Pure taskbar rules, kept free of AppKit so they can be unit tested.
public enum TaskbarLogic {
    /// The buttons for one display: its windows on the current Space, in the order they first appeared.
    public static func items(windows: [WindowInfo], screenFrame: CGRect, isMainScreen: Bool,
                             allSpaces: Bool, focusedID: UInt32?, firstSeen: [UInt32: Int],
                             badges: [String: String]) -> [TaskbarItem] {
        windows
            .filter { window in
                guard allSpaces || window.isOnCurrentSpace || window.isMinimized else { return false }
                return belongs(window, to: screenFrame, isMainScreen: isMainScreen)
            }
            .sorted { (firstSeen[$0.id] ?? Int.max, $0.id) < (firstSeen[$1.id] ?? Int.max, $1.id) }
            .map { window in
                TaskbarItem(id: window.id, pid: window.pid, bundleID: window.bundleID, appName: window.appName,
                            title: window.displayTitle, isMinimized: window.isMinimized,
                            isFocused: window.id == focusedID && !window.isMinimized,
                            badge: window.bundleID.flatMap { badges[$0] })
            }
    }

    /// A window belongs to the display holding its centre. Windows with no usable position
    /// fall back to the main display so they are never lost.
    public static func belongs(_ window: WindowInfo, to screenFrame: CGRect, isMainScreen: Bool) -> Bool {
        let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
        if screenFrame.contains(center) { return true }
        if window.frame.isEmpty { return isMainScreen }
        return false
    }

    /// Where a window should end up so it does not sit under the bar. Returns nil when the
    /// window is already clear or belongs to another display. All rectangles use top-left
    /// global coordinates; `barTop` is the y of the bar's upper edge and `usableTop` the y
    /// just below the menu bar. With `preferMoving`, the window keeps its size and slides up,
    /// which is the fallback for windows that refuse to shrink.
    public static func clearedFrame(for window: CGRect, screenFrame: CGRect, barTop: CGFloat, usableTop: CGFloat,
                                    preferMoving: Bool = false, minimumHeight: CGFloat = 160) -> CGRect? {
        let center = CGPoint(x: window.midX, y: window.midY)
        guard screenFrame.contains(center), window.maxY > barTop + 1, window.minY < barTop else { return nil }
        let shrunk = barTop - window.minY
        if !preferMoving, shrunk >= minimumHeight {
            return CGRect(x: window.minX, y: window.minY, width: window.width, height: shrunk)
        }
        // Slide it up, but never above the menu bar.
        let y = max(usableTop, barTop - window.height)
        return CGRect(x: window.minX, y: y, width: window.width, height: min(window.height, barTop - y))
    }
}
