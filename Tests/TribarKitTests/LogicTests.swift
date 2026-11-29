import XCTest
@testable import TribarKit

final class SwitcherLogicTests: XCTestCase {
    private func window(_ id: UInt32, stamp: UInt64, currentSpace: Bool = true, minimized: Bool = false) -> WindowInfo {
        WindowInfo(id: id, pid: 1, appName: "App", title: "W\(id)", isMinimized: minimized,
                   isOnCurrentSpace: currentSpace, focusStamp: stamp)
    }

    func testCandidatesAreMostRecentFirst() {
        let windows = [window(1, stamp: 5), window(2, stamp: 9), window(3, stamp: 7)]
        XCTAssertEqual(SwitcherLogic.candidates(from: windows, includeOtherSpaces: true).map(\.id), [2, 3, 1])
    }

    func testOtherSpacesCanBeLeftOutButMinimizedStay() {
        let windows = [window(1, stamp: 3), window(2, stamp: 2, currentSpace: false),
                       window(3, stamp: 1, currentSpace: false, minimized: true)]
        XCTAssertEqual(SwitcherLogic.candidates(from: windows, includeOtherSpaces: false).map(\.id), [1, 3])
        XCTAssertEqual(SwitcherLogic.candidates(from: windows, includeOtherSpaces: true).count, 3)
    }

    func testInitialSelectionIsPreviousWindow() {
        XCTAssertEqual(SwitcherLogic.initialSelection(count: 4, reverse: false), 1)
        XCTAssertEqual(SwitcherLogic.initialSelection(count: 4, reverse: true), 3)
        XCTAssertEqual(SwitcherLogic.initialSelection(count: 1, reverse: false), 0)
        XCTAssertEqual(SwitcherLogic.initialSelection(count: 0, reverse: true), 0)
    }

    func testStepWrapsBothWays() {
        XCTAssertEqual(SwitcherLogic.step(3, by: 1, count: 4), 0)
        XCTAssertEqual(SwitcherLogic.step(0, by: -1, count: 4), 3)
        XCTAssertEqual(SwitcherLogic.step(0, by: 1, count: 0), 0)
    }

    func testVerticalMoveStaysInColumnAndStopsAtEdges() {
        // 7 windows in 3 columns: rows are [0 1 2] [3 4 5] [6]
        XCTAssertEqual(SwitcherLogic.move(1, dx: 0, dy: 1, count: 7, columns: 3), 4)
        XCTAssertEqual(SwitcherLogic.move(4, dx: 0, dy: 1, count: 7, columns: 3), 4)
        XCTAssertEqual(SwitcherLogic.move(3, dx: 0, dy: 1, count: 7, columns: 3), 6)
        XCTAssertEqual(SwitcherLogic.move(1, dx: 0, dy: -1, count: 7, columns: 3), 1)
        XCTAssertEqual(SwitcherLogic.move(6, dx: 1, dy: 0, count: 7, columns: 3), 0)
    }

    func testSelectionAfterRemovalStaysInRange() {
        XCTAssertEqual(SwitcherLogic.selectionAfterRemoval(3, newCount: 3), 2)
        XCTAssertEqual(SwitcherLogic.selectionAfterRemoval(1, newCount: 3), 1)
        XCTAssertEqual(SwitcherLogic.selectionAfterRemoval(0, newCount: 0), 0)
    }

    func testLayoutFitsTheScreen() {
        for count in [1, 2, 5, 9, 17, 40] {
            for screen in [CGSize(width: 1024, height: 700), CGSize(width: 1512, height: 944), CGSize(width: 3440, height: 1400)] {
                let layout = SwitcherLayout.compute(count: count, screen: screen)
                XCTAssertGreaterThanOrEqual(layout.columns * layout.rows, count, "\(count) on \(screen)")
                XCTAssertLessThanOrEqual(layout.panel.width, screen.width, "\(count) on \(screen)")
                XCTAssertGreaterThanOrEqual(layout.columns, 1)
            }
        }
        let small = SwitcherLayout.compute(count: 3, screen: CGSize(width: 1512, height: 944))
        XCTAssertEqual(small.columns, 3)
        XCTAssertEqual(small.rows, 1)
        XCTAssertEqual(small.thumbnail.width, 208)
    }
}

final class TaskbarLogicTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

    private func window(_ id: UInt32, x: CGFloat, currentSpace: Bool = true, minimized: Bool = false,
                        bundle: String? = nil) -> WindowInfo {
        WindowInfo(id: id, pid: 1, appName: "App", bundleID: bundle, title: "W\(id)",
                   frame: CGRect(x: x, y: 100, width: 400, height: 300), isMinimized: minimized,
                   isOnCurrentSpace: currentSpace)
    }

    func testEachDisplayListsOnlyItsOwnWindows() {
        let windows = [window(1, x: 100), window(2, x: 1600), window(3, x: 900)]
        let first = TaskbarLogic.items(windows: windows, screenFrame: screen, isMainScreen: true, allSpaces: false,
                                       focusedID: nil, firstSeen: [1: 0, 2: 1, 3: 2], badges: [:])
        let other = TaskbarLogic.items(windows: windows, screenFrame: second, isMainScreen: false, allSpaces: false,
                                       focusedID: nil, firstSeen: [1: 0, 2: 1, 3: 2], badges: [:])
        XCTAssertEqual(first.map(\.id), [1, 3])
        XCTAssertEqual(other.map(\.id), [2])
    }

    func testOrderIsFirstSeenNotFocus() {
        let windows = [window(3, x: 10), window(1, x: 20), window(2, x: 30)]
        let items = TaskbarLogic.items(windows: windows, screenFrame: screen, isMainScreen: true, allSpaces: false,
                                       focusedID: 3, firstSeen: [1: 0, 2: 1, 3: 2], badges: [:])
        XCTAssertEqual(items.map(\.id), [1, 2, 3])
        XCTAssertEqual(items.filter(\.isFocused).map(\.id), [3])
    }

    func testOtherSpacesAreHiddenUnlessAsked() {
        let windows = [window(1, x: 10), window(2, x: 20, currentSpace: false),
                       window(3, x: 30, currentSpace: false, minimized: true)]
        let current = TaskbarLogic.items(windows: windows, screenFrame: screen, isMainScreen: true, allSpaces: false,
                                         focusedID: nil, firstSeen: [:], badges: [:])
        let all = TaskbarLogic.items(windows: windows, screenFrame: screen, isMainScreen: true, allSpaces: true,
                                     focusedID: nil, firstSeen: [:], badges: [:])
        XCTAssertEqual(current.map(\.id), [1, 3])
        XCTAssertEqual(all.map(\.id), [1, 2, 3])
    }

    func testBadgesAndMinimizedFocus() {
        let windows = [window(1, x: 10, minimized: true, bundle: "com.example.mail")]
        let items = TaskbarLogic.items(windows: windows, screenFrame: screen, isMainScreen: true, allSpaces: false,
                                       focusedID: 1, firstSeen: [:], badges: ["com.example.mail": "4"])
        XCTAssertEqual(items.first?.badge, "4")
        XCTAssertEqual(items.first?.isFocused, false)
    }

    func testWindowUnderTheBarIsShrunk() {
        let frame = CGRect(x: 0, y: 25, width: 1440, height: 875)
        let cleared = TaskbarLogic.clearedFrame(for: frame, screenFrame: screen, barTop: 854)
        XCTAssertEqual(cleared, CGRect(x: 0, y: 25, width: 1440, height: 829))
    }

    func testWindowClearOfTheBarIsLeftAlone() {
        let frame = CGRect(x: 100, y: 100, width: 600, height: 400)
        XCTAssertNil(TaskbarLogic.clearedFrame(for: frame, screenFrame: screen, barTop: 854))
        let onOtherDisplay = CGRect(x: 1500, y: 700, width: 600, height: 380)
        XCTAssertNil(TaskbarLogic.clearedFrame(for: onOtherDisplay, screenFrame: screen, barTop: 854))
    }

    func testSmallWindowIsMovedInsteadOfShrunk() {
        let frame = CGRect(x: 100, y: 760, width: 300, height: 130)
        let cleared = TaskbarLogic.clearedFrame(for: frame, screenFrame: screen, barTop: 854)
        XCTAssertEqual(cleared, CGRect(x: 100, y: 724, width: 300, height: 130))
    }
}

final class MenuBarLogicTests: XCTestCase {
    private func entry(_ label: String, x: CGFloat, app: String = "App") -> MenuBarEntry {
        MenuBarEntry(id: label, pid: 1, appName: app, bundleID: nil, label: label,
                     frame: CGRect(x: x, y: 0, width: 30, height: 24))
    }

    func testItemsLeftOfTheDividerAreHidden() {
        let entries = [entry("A", x: -9000), entry("B", x: -8960), entry("Clock", x: 1300), entry("Wi-Fi", x: 1250)]
        XCTAssertEqual(MenuBarLogic.hidden(entries, dividerMinX: -8900).map(\.label), ["A", "B"])
        XCTAssertEqual(MenuBarLogic.hidden(entries, dividerMinX: -9100).map(\.label), [])
        // Expanded: the divider is on screen and items left of it still count as hidden.
        let expanded = [entry("A", x: 1100), entry("B", x: 1140), entry("Clock", x: 1300)]
        XCTAssertEqual(MenuBarLogic.hidden(expanded, dividerMinX: 1172).map(\.label), ["A", "B"])
    }

    func testFilterMatchesLabelOrAppName() {
        let entries = [entry("Dropbox", x: 0), entry("Sync status", x: 0, app: "Backblaze"), entry("VPN", x: 0)]
        XCTAssertEqual(MenuBarLogic.filter(entries, query: "drop").map(\.label), ["Dropbox"])
        XCTAssertEqual(MenuBarLogic.filter(entries, query: "BACK").map(\.label), ["Sync status"])
        XCTAssertEqual(MenuBarLogic.filter(entries, query: "  ").count, 3)
        XCTAssertEqual(MenuBarLogic.filter(entries, query: "zzz").count, 0)
    }

    func testCollapsedLengthIsBounded() {
        XCTAssertEqual(MenuBarLogic.collapsedLength(widestScreen: 1512), 3024)
        XCTAssertEqual(MenuBarLogic.collapsedLength(widestScreen: 100), 500)
        XCTAssertEqual(MenuBarLogic.collapsedLength(widestScreen: 6016), 10_000)
    }
}
