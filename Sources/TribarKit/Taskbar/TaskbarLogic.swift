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

/// One button on the bar: a single window, or every window of an app when grouping is on.
public struct TaskbarButton: Identifiable, Equatable {
    public var windows: [TaskbarItem]
    public var isGroup: Bool

    /// Stable while the button stays on the bar: the app for a group, the window otherwise.
    public var id: String { isGroup ? "app-\(pid)" : "window-\(primary.id)" }
    /// The window a click acts on first: the focused one, else the first.
    public var primary: TaskbarItem { windows.first(where: \.isFocused) ?? windows[0] }
    public var pid: Int32 { windows[0].pid }
    public var bundleID: String? { windows[0].bundleID }
    public var appName: String { windows[0].appName }
    public var title: String { isGroup && windows.count > 1 ? appName : primary.title }
    public var isFocused: Bool { windows.contains(where: \.isFocused) }
    public var isMinimized: Bool { windows.allSatisfy(\.isMinimized) }
    public var badge: String? { windows[0].badge }
}

/// How the bar is drawn, derived from the user's settings.
public struct TaskbarAppearance: Equatable {
    public var style: TaskbarStyle = .bar
    public var height: CGFloat = 46
    public var showsLabels = true
    public var alignment: TaskbarAlignment = .leading
    public var tint: TaskbarTint = .none
    public var showsPins = true
    public var showsTray = true
    public var showsClock = true
    public var clockShowsDate = true
    public var clock24Hour = false
    public var fontSize: CGFloat = TaskbarMetrics.defaultFontSize
    public var showsStart = true
    public var startIcon: StartIcon = .apple
    public var showsShowDesktop = true
    public var widgets: Set<TaskbarWidget> = []

    public init() {}

    /// Space left around a floating bar.
    public var inset: CGFloat { style == .floating ? 8 : 0 }
    public var cornerRadius: CGFloat { style == .floating ? min(20, (height * 0.36).rounded()) : 0 }
}

/// Sizes for everything on the bar. Text size is the user's own choice and never follows the
/// height; a short bar gives up padding, and puts the date beside the time, before it gives
/// up legibility.
public struct TaskbarMetrics: Equatable {
    public var rows: Int
    public var rowHeight: CGFloat
    public var totalHeight: CGFloat
    public var iconSize: CGFloat
    public var pinIconSize: CGFloat
    public var fontSize: CGFloat
    public var buttonHeight: CGFloat
    public var labelledWidth: CGFloat
    public var minButtonWidth: CGFloat
    /// The narrowest a titled button gets: its icon and a little air.
    public var compactWidth: CGFloat
    /// True when the bar is too short for the date to sit under the time.
    public var clockOnOneLine: Bool

    public static let rowGap: CGFloat = 2
    public static let defaultFontSize: CGFloat = 12

    public init(height: CGFloat, rows: Int, showsLabels: Bool, fontSize: CGFloat = TaskbarMetrics.defaultFontSize) {
        let rows = max(1, min(rows, 2))
        self.rows = rows
        self.fontSize = fontSize
        // A row is never shorter than its text needs.
        let minimumRow = (fontSize * 1.5).rounded() + 6
        // Two rows are each a little shorter than one, so the bar does not double in size.
        rowHeight = rows == 1 ? max(height, minimumRow) : max(minimumRow, (height * 0.74).rounded())
        totalHeight = rows == 1 ? rowHeight : rowHeight * 2 + Self.rowGap
        // Padding around a button shrinks on a short bar: 10 points at full size, 4 when tight.
        let padding: CGFloat = rows == 2 ? 4 : (rowHeight >= 44 ? 10 : (rowHeight >= 36 ? 8 : 4))
        buttonHeight = rowHeight - padding
        iconSize = min(buttonHeight - 6, max(16, (rowHeight * 0.48).rounded()))
        pinIconSize = min(totalHeight - 10, (min(totalHeight, 52) * 0.60).rounded())
        // Wide enough for a useful amount of title at this text size.
        labelledWidth = max(150, (fontSize * 14.5).rounded())
        minButtonWidth = showsLabels ? max(80, (fontSize * 7).rounded()) : buttonHeight + 6
        compactWidth = iconSize + 8
        clockOnOneLine = totalHeight < (fontSize * 2.6).rounded() + 8
    }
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

    /// Turns windows into buttons: one each, or one per app (in order of the app's first window).
    public static func buttons(from items: [TaskbarItem], groupByApp: Bool) -> [TaskbarButton] {
        guard groupByApp else { return items.map { TaskbarButton(windows: [$0], isGroup: false) } }
        var order: [Int32] = []
        var byApp: [Int32: [TaskbarItem]] = [:]
        for item in items {
            if byApp[item.pid] == nil { order.append(item.pid) }
            byApp[item.pid, default: []].append(item)
        }
        return order.map { TaskbarButton(windows: byApp[$0] ?? [], isGroup: true) }
    }

    /// The window a click on a grouped button should bring forward: the next one after the
    /// focused window, or the first when none of the app's windows is focused.
    public static func nextWindow(in button: TaskbarButton) -> TaskbarItem {
        guard let index = button.windows.firstIndex(where: \.isFocused) else { return button.windows[0] }
        return button.windows[(index + 1) % button.windows.count]
    }

    /// One row normally; two when the buttons no longer fit at their smallest width.
    public static func rowCount(buttonCount: Int, availableWidth: CGFloat, minButtonWidth: CGFloat,
                                spacing: CGFloat, allowSecondRow: Bool) -> Int {
        guard allowSecondRow, buttonCount > 1, availableWidth > 0 else { return 1 }
        let capacity = Int((availableWidth + spacing) / (minButtonWidth + spacing))
        return buttonCount > max(capacity, 1) ? 2 : 1
    }

    // MARK: Reordering by drag

    /// Where a dragged button should move to, given where the pointer is, or nil to leave the
    /// order alone. `order` lists the button ids as shown; frames share the pointer's coordinates.
    ///
    /// The button moves once the pointer passes the middle of a neighbour, so it does not
    /// flip back and forth while the pointer sits on a boundary.
    public static func dragTarget(order: [String], frames: [String: CGRect], dragged: String, pointer: CGPoint) -> Int? {
        guard let from = order.firstIndex(of: dragged) else { return nil }
        for (index, id) in order.enumerated() where id != dragged {
            guard let frame = frames[id], frame.insetBy(dx: 0, dy: -8).contains(pointer) else { continue }
            // A button on another row is simply taken over.
            if let own = frames[dragged], abs(own.midY - frame.midY) > frame.height / 2 { return index }
            if from < index, pointer.x > frame.midX { return index }
            if from > index, pointer.x < frame.midX { return index }
            return nil
        }
        return nil
    }

    /// `order` with the element at `from` moved so that it ends up at `to`.
    public static func moved<Element>(_ order: [Element], from: Int, to: Int) -> [Element] {
        guard order.indices.contains(from), order.indices.contains(to), from != to else { return order }
        var result = order
        let element = result.remove(at: from)
        result.insert(element, at: to)
        return result
    }

    /// New ordering numbers after buttons are rearranged. The windows keep the same set of
    /// numbers, handed out again in the new order, so other displays' windows are unaffected.
    public static func reorderedSequence(buttons: [TaskbarButton], firstSeen: [UInt32: Int]) -> [UInt32: Int] {
        let windows = buttons.flatMap(\.windows).map(\.id)
        let numbers = windows.compactMap { firstSeen[$0] }.sorted()
        guard numbers.count == windows.count else { return firstSeen }
        var result = firstSeen
        for (id, number) in zip(windows, numbers) { result[id] = number }
        return result
    }

    /// How a window button uses the width it was given. Buttons share the bar's room equally,
    /// so as more windows open each one narrows a little: first its padding tightens, then its
    /// title gets shorter, and only when no more than a letter or two would be left does it
    /// show the icon alone.
    public struct ButtonFit: Equatable {
        public var showsTitle: Bool
        /// Whether a grouped button still has room for its window count.
        public var showsCount: Bool
        public var padding: CGFloat
        public var spacing: CGFloat
        /// The width left for the title.
        public var titleWidth: CGFloat
    }

    public static func buttonFit(width: CGFloat, iconSize: CGFloat, fontSize: CGFloat,
                                 wantsTitle: Bool, hasCount: Bool) -> ButtonFit {
        let iconOnly = ButtonFit(showsTitle: false, showsCount: false, padding: 0, spacing: 0, titleWidth: 0)
        guard wantsTitle else { return iconOnly }
        // 9 points of padding on a roomy button, easing down to 4 on a narrow one. Not rounded,
        // so the title never gets longer as its button gets narrower.
        let padding = min(9, max(4, width / 13))
        let spacing = min(7, max(5, padding - 2))
        var titleWidth = width - padding * 2 - iconSize - spacing
        // Room for about three letters; less than that reads as noise.
        guard titleWidth >= (fontSize * 1.5).rounded() else { return iconOnly }
        let countWidth = (fontSize * 1.9).rounded() + spacing
        let showsCount = hasCount && titleWidth - countWidth >= fontSize * 3
        if showsCount { titleWidth -= countWidth }
        return ButtonFit(showsTitle: true, showsCount: showsCount, padding: padding, spacing: spacing,
                         titleWidth: titleWidth)
    }

    /// Splits buttons across rows, top row first, keeping their order.
    public static func rows<Element>(_ elements: [Element], count: Int) -> [[Element]] {
        guard count > 1, elements.count > 1 else { return [elements] }
        let firstRow = Int((Double(elements.count) / 2).rounded(.up))
        return [Array(elements[..<firstRow]), Array(elements[firstRow...])]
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
