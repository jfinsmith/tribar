import Foundation
import CoreGraphics

/// Pure switcher rules, kept free of AppKit so they can be unit tested.
public enum SwitcherLogic {
    /// The windows the switcher offers, most recently used first.
    /// With `onlyPID`, only that app's windows are offered.
    public static func candidates(from windows: [WindowInfo], includeOtherSpaces: Bool, onlyPID: Int32? = nil) -> [WindowInfo] {
        windows
            .filter { onlyPID == nil || $0.pid == onlyPID }
            .filter { includeOtherSpaces || $0.isOnCurrentSpace || $0.isMinimized }
            .sorted { $0.focusStamp > $1.focusStamp }
    }

    /// Narrows the windows to those whose app or title contains every word of the query.
    /// Windows whose app name starts with the query come first; otherwise the order is kept.
    public static func search(_ windows: [WindowInfo], query: String) -> [WindowInfo] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return windows }
        let matches = windows.filter { window in
            let haystack = (window.appName + " " + window.title).lowercased()
            return words.allSatisfy(haystack.contains)
        }
        let first = words[0]
        let leading = matches.filter { $0.appName.lowercased().hasPrefix(first) }
        let rest = matches.filter { !$0.appName.lowercased().hasPrefix(first) }
        return leading + rest
    }

    /// Where the selection starts: the previous window going forward, the oldest going back.
    public static func initialSelection(count: Int, reverse: Bool) -> Int {
        guard count > 1 else { return 0 }
        return reverse ? count - 1 : 1
    }

    public static func step(_ index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((index + delta) % count + count) % count
    }

    /// Arrow-key movement inside the grid. Left and right wrap through the whole list;
    /// up and down stay in their column and stop at the edges.
    public static func move(_ index: Int, dx: Int, dy: Int, count: Int, columns: Int) -> Int {
        guard count > 0, columns > 0 else { return 0 }
        if dx != 0 { return step(index, by: dx, count: count) }
        let target = index + dy * columns
        return (0..<count).contains(target) ? target : index
    }

    /// After a window is closed from the switcher, keep the selection in range.
    public static func selectionAfterRemoval(_ index: Int, newCount: Int) -> Int {
        guard newCount > 0 else { return 0 }
        return min(index, newCount - 1)
    }
}

/// Sizes the thumbnail grid so every window fits on the screen.
public struct SwitcherLayout: Equatable {
    public var columns: Int
    public var rows: Int
    public var thumbnail: CGSize
    public var cell: CGSize
    public var panel: CGSize

    public static let spacing: CGFloat = 6
    public static let padding: CGFloat = 18
    public static let cellInset: CGFloat = 10
    public static let labelHeight: CGFloat = 30

    public static func compute(count: Int, screen: CGSize, maxThumbnailWidth: CGFloat = 208) -> SwitcherLayout {
        let count = max(count, 1)
        let maxWidth = screen.width * 0.92
        let maxHeight = screen.height * 0.82
        var best = make(count: count, columns: 1, thumbWidth: 96, maxWidth: maxWidth)
        for thumbWidth in stride(from: max(96, maxThumbnailWidth), through: 96, by: -16) {
            let cellWidth = thumbWidth + cellInset * 2
            let fit = Int((maxWidth - padding * 2 + spacing) / (cellWidth + spacing))
            let columns = max(1, min(count, fit))
            let layout = make(count: count, columns: columns, thumbWidth: thumbWidth, maxWidth: maxWidth)
            best = layout
            if layout.panel.height <= maxHeight { break }
        }
        return best
    }

    private static func make(count: Int, columns: Int, thumbWidth: CGFloat, maxWidth: CGFloat) -> SwitcherLayout {
        let thumbnail = CGSize(width: thumbWidth, height: (thumbWidth * 0.625).rounded())
        let cell = CGSize(width: thumbnail.width + cellInset * 2,
                          height: thumbnail.height + cellInset * 2 + labelHeight)
        let rows = Int((Double(count) / Double(columns)).rounded(.up))
        let panel = CGSize(width: CGFloat(columns) * cell.width + CGFloat(columns - 1) * spacing + padding * 2,
                           height: CGFloat(rows) * cell.height + CGFloat(rows - 1) * spacing + padding * 2)
        return SwitcherLayout(columns: columns, rows: rows, thumbnail: thumbnail, cell: cell, panel: panel)
    }
}
