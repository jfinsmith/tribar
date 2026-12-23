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
        let cleared = TaskbarLogic.clearedFrame(for: frame, screenFrame: screen, barTop: 854, usableTop: 25)
        XCTAssertEqual(cleared, CGRect(x: 0, y: 25, width: 1440, height: 829))
    }

    func testWindowClearOfTheBarIsLeftAlone() {
        let frame = CGRect(x: 100, y: 100, width: 600, height: 400)
        XCTAssertNil(TaskbarLogic.clearedFrame(for: frame, screenFrame: screen, barTop: 854, usableTop: 25))
        let onOtherDisplay = CGRect(x: 1500, y: 700, width: 600, height: 380)
        XCTAssertNil(TaskbarLogic.clearedFrame(for: onOtherDisplay, screenFrame: screen, barTop: 854, usableTop: 25))
    }

    func testWindowThatCannotShrinkIsMovedUp() {
        // A fixed-size window: 408 tall, reaching 96 points under the bar.
        let frame = CGRect(x: 62, y: 352, width: 230, height: 408)
        let moved = TaskbarLogic.clearedFrame(for: frame, screenFrame: screen, barTop: 664, usableTop: 25, preferMoving: true)
        XCTAssertEqual(moved, CGRect(x: 62, y: 256, width: 230, height: 408))
        // Taller than the space available: pinned under the menu bar and clipped to the bar.
        let tall = CGRect(x: 0, y: 300, width: 500, height: 900)
        let pinned = TaskbarLogic.clearedFrame(for: tall, screenFrame: screen, barTop: 854, usableTop: 25, preferMoving: true)
        XCTAssertEqual(pinned, CGRect(x: 0, y: 25, width: 500, height: 829))
    }

    func testSmallWindowIsMovedInsteadOfShrunk() {
        let frame = CGRect(x: 100, y: 760, width: 300, height: 130)
        let cleared = TaskbarLogic.clearedFrame(for: frame, screenFrame: screen, barTop: 854, usableTop: 25)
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

    func testSystemSwitchesHiddenAndHideable() {
        var dropbox = entry("Dropbox", x: 900)
        dropbox.bundleID = "com.getdropbox.dropbox"
        var second = entry("Dropbox: Sync", x: 930)
        second.bundleID = "com.getdropbox.dropbox"
        var vpn = entry("VPN", x: 960)
        vpn.bundleID = "com.example.vpn"
        var unlisted = entry("Tool", x: 990)
        unlisted.executablePath = "/tmp/tool"
        let entries = [dropbox, second, vpn, unlisted]

        XCTAssertEqual(MenuBarLogic.hidden(entries, hiddenApps: ["com.example.vpn"]).map(\.label), ["VPN"])
        XCTAssertEqual(MenuBarLogic.hidden(entries, hiddenApps: ["/tmp/tool"]).map(\.label), ["Tool"])
        // One row per app, hidden apps left out, apps macOS has not listed left out.
        let hideable = MenuBarLogic.hideable(entries, hiddenApps: ["com.example.vpn"]) { $0.bundleID != nil }
        XCTAssertEqual(hideable.map(\.label), ["Dropbox"])
    }

    func testLabels() {
        XCTAssertEqual(MenuBarLogic.label(itemText: "Clock", appName: "MenuBarAgent", bundleID: "com.apple.MenuBarAgent"), "Clock")
        XCTAssertEqual(MenuBarLogic.label(itemText: "Syncing", appName: "Dropbox", bundleID: "com.getdropbox.dropbox"), "Dropbox: Syncing")
        XCTAssertEqual(MenuBarLogic.label(itemText: "Dropbox", appName: "Dropbox", bundleID: nil), "Dropbox")
        XCTAssertEqual(MenuBarLogic.label(itemText: nil, appName: "Dropbox", bundleID: nil), "Dropbox")
        XCTAssertEqual(MenuBarLogic.label(itemText: "  ", appName: "", bundleID: nil), "Menu bar icon")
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

final class AllowListTests: XCTestCase {
    private func key(_ bundle: String) -> [String: Any] { ["bundle": ["_0": bundle]] }
    private func binaryKey(_ path: String) -> [String: Any] { ["adhocBinary": ["_0": ["relative": "file://" + path]]] }
    private func entry(_ allowed: Bool, items: [[String: Any]], extra: String = "kept") -> [String: Any] {
        ["isAllowed": allowed, "location": ["x": extra], "menuItemLocations": items]
    }

    private var list: [Any] {
        [
            key("com.example.one"), entry(true, items: [key("com.example.one")]),
            key("com.example.outer"), entry(true, items: [key("com.example.outer.helper")]),
            binaryKey("/Users/me/Tool.app/Contents/MacOS/Tool"), entry(false, items: [binaryKey("/Users/me/Tool.app/Contents/MacOS/Tool")]),
        ]
    }

    func testEntriesAreReadInOrder() {
        let entries = AllowList.entries(in: list)
        XCTAssertEqual(entries.map(\.key), ["com.example.one", "com.example.outer", "/Users/me/Tool.app/Contents/MacOS/Tool"])
        XCTAssertEqual(entries.map(\.isAllowed), [true, true, false])
        XCTAssertEqual(entries[1].itemKeys, ["com.example.outer.helper"])
    }

    func testSettingFlipsOnlyTheMatchingEntryAndKeepsOtherFields() {
        let result = AllowList.setting(false, for: ["com.example.one"], in: list)
        XCTAssertTrue(result.changed)
        XCTAssertTrue(result.found)
        XCTAssertEqual(AllowList.entries(in: result.list).map(\.isAllowed), [false, true, false])
        let changed = result.list[1] as? [String: Any]
        XCTAssertEqual((changed?["location"] as? [String: String])?["x"], "kept")
        XCTAssertEqual(result.list.count, list.count)
    }

    func testHelperIsSwitchedThroughTheAppThatListsIt() {
        let result = AllowList.setting(false, for: ["com.example.outer.helper", "/Applications/Outer.app/Helper"], in: list)
        XCTAssertTrue(result.found)
        XCTAssertEqual(AllowList.entries(in: result.list).map(\.isAllowed), [true, false, false])
        XCTAssertEqual(AllowList.isAllowed(["com.example.outer.helper"], in: list), true)
    }

    func testAppTrackedByItsBinaryPath() {
        let identities: Set<String> = ["/Users/me/Tool.app/Contents/MacOS/Tool"]
        XCTAssertEqual(AllowList.isAllowed(identities, in: list), false)
        let result = AllowList.setting(true, for: identities, in: list)
        XCTAssertTrue(result.changed)
        XCTAssertEqual(AllowList.entries(in: result.list).map(\.isAllowed), [true, true, true])
    }

    func testUnknownAppChangesNothing() {
        let result = AllowList.setting(false, for: ["com.example.unknown"], in: list)
        XCTAssertFalse(result.found)
        XCTAssertFalse(result.changed)
        XCTAssertNil(AllowList.isAllowed(["com.example.unknown"], in: list))
    }

    func testSettingTheSameValueIsNotAChange() {
        let result = AllowList.setting(true, for: ["com.example.one"], in: list)
        XCTAssertTrue(result.found)
        XCTAssertFalse(result.changed)
    }
}

final class UpdateLogicTests: XCTestCase {
    func testVersionsCompareNumerically() {
        XCTAssertTrue(AppVersion("0.10.0")! > AppVersion("0.9.9")!)
        XCTAssertTrue(AppVersion("1.0")! == AppVersion("1.0.0")!)
        XCTAssertTrue(AppVersion("v1.2.3")! == AppVersion("1.2.3")!)
        XCTAssertTrue(AppVersion("1.2.3-beta")! == AppVersion("1.2.3")!)
        XCTAssertTrue(AppVersion("2")! > AppVersion("1.99.99")!)
        XCTAssertFalse(AppVersion("1.0.0")! < AppVersion("1.0")!)
        XCTAssertNil(AppVersion("dev"))
        XCTAssertNil(AppVersion("1..2"))
        XCTAssertNil(AppVersion(""))
        XCTAssertEqual(AppVersion("v0.2.0")?.description, "0.2")
    }

    private func feed(tag: String, draft: Bool = false, asset: String = "Tribar-0.2.0.dmg") -> Data {
        let json = """
        {"tag_name": "\(tag)", "draft": \(draft), "html_url": "https://example.com/release",
         "body": "### Switcher\\n\\n- Faster.\\n\\n---\\n\\nInstall steps",
         "assets": [{"name": "notes.txt", "browser_download_url": "https://example.com/notes.txt", "size": 3},
                    {"name": "\(asset)", "browser_download_url": "https://example.com/t.dmg", "size": 1234,
                     "digest": "sha256:ABCDEF"}]}
        """
        return Data(json.utf8)
    }

    func testNewerReleaseIsOffered() throws {
        let release = try UpdateLogic.parse(feed(tag: "v0.2.0"))
        let update = UpdateLogic.update(from: release, current: "0.1.0")
        XCTAssertEqual(update?.version, "0.2.0")
        XCTAssertEqual(update?.downloadURL.absoluteString, "https://example.com/t.dmg")
        XCTAssertEqual(update?.size, 1234)
        XCTAssertEqual(update?.sha256, "abcdef")
        XCTAssertEqual(update?.notes, "### Switcher\n\n- Faster.")
        XCTAssertEqual(update?.pageURL?.absoluteString, "https://example.com/release")
    }

    func testSameOlderDraftOrImagelessReleasesAreNotOffered() throws {
        XCTAssertNil(UpdateLogic.update(from: try UpdateLogic.parse(feed(tag: "v0.2.0")), current: "0.2.0"))
        XCTAssertNil(UpdateLogic.update(from: try UpdateLogic.parse(feed(tag: "v0.2.0")), current: "0.3.0"))
        XCTAssertNil(UpdateLogic.update(from: try UpdateLogic.parse(feed(tag: "v0.2.0", draft: true)), current: "0.1.0"))
        XCTAssertNil(UpdateLogic.update(from: try UpdateLogic.parse(feed(tag: "v0.2.0", asset: "Tribar.zip")), current: "0.1.0"))
        XCTAssertNil(UpdateLogic.update(from: try UpdateLogic.parse(feed(tag: "nightly")), current: "0.1.0"))
        // A development build has no comparable version and is never offered an update.
        XCTAssertNil(UpdateLogic.update(from: try UpdateLogic.parse(feed(tag: "v0.2.0")), current: "dev"))
    }

    func testMalformedFeedThrows() {
        XCTAssertThrowsError(try UpdateLogic.parse(Data("{\"message\": \"Not Found\"}".utf8)))
    }

    func testSkippedVersionIsNotOfferedAgainButLaterOnesAre() {
        let info = UpdateInfo(version: "0.3.0", notes: "", downloadURL: URL(string: "https://example.com")!)
        XCTAssertTrue(UpdateLogic.shouldOffer(info, skippedVersion: nil))
        XCTAssertFalse(UpdateLogic.shouldOffer(info, skippedVersion: "0.3.0"))
        XCTAssertFalse(UpdateLogic.shouldOffer(info, skippedVersion: "0.4.0"))
        XCTAssertTrue(UpdateLogic.shouldOffer(info, skippedVersion: "0.2.0"))
    }

    func testChangelogSection() {
        let changelog = "# Notes\n\n## 0.2.0\n\n- Second.\n\n### Detail\n\n- More.\n\n## 0.1.0\n\n- First.\n"
        XCTAssertEqual(UpdateLogic.changelogSection(for: "0.2.0", in: changelog), "- Second.\n\n### Detail\n\n- More.")
        XCTAssertEqual(UpdateLogic.changelogSection(for: "v0.1", in: changelog), "- First.")
        XCTAssertNil(UpdateLogic.changelogSection(for: "9.9.9", in: changelog))
    }

    func testMarkdownBlocks() {
        let text = "## Title\n\nFirst line\nsame paragraph.\n\n- One\n- Two\n  continued\n\n### Small\n* Star"
        XCTAssertEqual(MarkdownBlocks.parse(text), [
            .heading(level: 2, text: "Title"),
            .paragraph("First line same paragraph."),
            .bullet("One"),
            .bullet("Two continued"),
            .heading(level: 3, text: "Small"),
            .bullet("Star"),
        ])
        XCTAssertEqual(MarkdownBlocks.parse("").count, 0)
    }

    func testDownloadIsCheckedAgainstPublishedSizeAndDigest() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tribar-test-\(UUID().uuidString)")
        try Data("hello".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let digest = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        XCTAssertEqual(try UpdateInstaller.sha256(of: file), digest)
        let url = URL(string: "https://example.com")!
        XCTAssertNoThrow(try UpdateInstaller.verifyDownload(file, info: UpdateInfo(version: "1", notes: "", downloadURL: url, size: 5, sha256: digest)))
        XCTAssertNoThrow(try UpdateInstaller.verifyDownload(file, info: UpdateInfo(version: "1", notes: "", downloadURL: url, size: 5, sha256: digest.uppercased())))
        XCTAssertThrowsError(try UpdateInstaller.verifyDownload(file, info: UpdateInfo(version: "1", notes: "", downloadURL: url, size: 6, sha256: digest))) {
            XCTAssertEqual($0 as? UpdateError, .wrongSize)
        }
        XCTAssertThrowsError(try UpdateInstaller.verifyDownload(file, info: UpdateInfo(version: "1", notes: "", downloadURL: url, size: 5, sha256: String(repeating: "0", count: 64)))) {
            XCTAssertEqual($0 as? UpdateError, .wrongDigest)
        }
    }
}

final class TaskbarLayoutTests: XCTestCase {
    private func item(_ id: UInt32, pid: Int32, focused: Bool = false, minimized: Bool = false) -> TaskbarItem {
        TaskbarItem(id: id, pid: pid, bundleID: "app.\(pid)", appName: "App\(pid)", title: "W\(id)",
                    isMinimized: minimized, isFocused: focused, badge: nil)
    }

    func testUngroupedButtonsAreOnePerWindow() {
        let buttons = TaskbarLogic.buttons(from: [item(1, pid: 10), item(2, pid: 10), item(3, pid: 20)], groupByApp: false)
        XCTAssertEqual(buttons.map(\.id), ["window-1", "window-2", "window-3"])
        XCTAssertEqual(buttons.map(\.title), ["W1", "W2", "W3"])
    }

    func testGroupedButtonsAreOnePerAppInFirstWindowOrder() {
        let items = [item(1, pid: 10), item(2, pid: 20), item(3, pid: 10, focused: true), item(4, pid: 30, minimized: true)]
        let buttons = TaskbarLogic.buttons(from: items, groupByApp: true)
        XCTAssertEqual(buttons.map(\.id), ["app-10", "app-20", "app-30"])
        XCTAssertEqual(buttons.map(\.windows.count), [2, 1, 1])
        XCTAssertEqual(buttons[0].title, "App10")
        XCTAssertEqual(buttons[1].title, "W2")
        XCTAssertTrue(buttons[0].isFocused)
        XCTAssertEqual(buttons[0].primary.id, 3)
        XCTAssertFalse(buttons[0].isMinimized)
        XCTAssertTrue(buttons[2].isMinimized)
    }

    func testGroupedClickStepsThroughTheAppsWindows() {
        let unfocused = TaskbarLogic.buttons(from: [item(1, pid: 10), item(2, pid: 10), item(3, pid: 10)], groupByApp: true)[0]
        XCTAssertEqual(TaskbarLogic.nextWindow(in: unfocused).id, 1)
        let middle = TaskbarLogic.buttons(from: [item(1, pid: 10), item(2, pid: 10, focused: true), item(3, pid: 10)], groupByApp: true)[0]
        XCTAssertEqual(TaskbarLogic.nextWindow(in: middle).id, 3)
        let last = TaskbarLogic.buttons(from: [item(1, pid: 10), item(2, pid: 10), item(3, pid: 10, focused: true)], groupByApp: true)[0]
        XCTAssertEqual(TaskbarLogic.nextWindow(in: last).id, 1)
    }

    func testButtonsShortenTheirTitlesGraduallyAsTheyNarrow() {
        func fit(_ width: CGFloat, count: Bool = false, wantsTitle: Bool = true) -> TaskbarLogic.ButtonFit {
            TaskbarLogic.buttonFit(width: width, iconSize: 20, fontSize: 12, wantsTitle: wantsTitle, hasCount: count)
        }
        // A roomy button has full padding; the title takes the rest.
        let wide = fit(174)
        XCTAssertTrue(wide.showsTitle)
        XCTAssertEqual(wide.padding, 9)
        XCTAssertEqual(wide.titleWidth, 174 - 18 - 20 - 7)
        // Narrower buttons still show a title, each a little shorter than the last: no cliff.
        var previous = wide.titleWidth
        for width in stride(from: CGFloat(170), through: 52, by: -2) {
            let narrow = fit(width)
            XCTAssertTrue(narrow.showsTitle, "no title at \(width)")
            XCTAssertLessThanOrEqual(narrow.titleWidth, previous)
            XCTAssertGreaterThan(narrow.titleWidth, previous - 6, "title jumped at \(width)")
            XCTAssertGreaterThanOrEqual(narrow.padding, 4)
            previous = narrow.titleWidth
        }
        // The old cut-off was six letters' width (72 points at this size); titles now outlast it.
        XCTAssertTrue(fit(60).showsTitle)
        XCTAssertGreaterThanOrEqual(fit(52).titleWidth, 18)
        // With no room for about three letters the icon stands alone, centred.
        let tiny = fit(44)
        XCTAssertFalse(tiny.showsTitle)
        XCTAssertEqual(tiny.padding, 0)
        XCTAssertFalse(fit(28).showsTitle)
        // The window count of a grouped button goes before the title does.
        XCTAssertTrue(fit(174, count: true).showsCount)
        XCTAssertLessThan(fit(174, count: true).titleWidth, wide.titleWidth)
        XCTAssertFalse(fit(80, count: true).showsCount)
        XCTAssertTrue(fit(80, count: true).showsTitle)
        XCTAssertEqual(fit(80, count: true).titleWidth, fit(80).titleWidth)
        // Titles switched off in Settings stay off at any width.
        XCTAssertFalse(fit(174, wantsTitle: false).showsTitle)
        // The narrowest button is the icon and a little air.
        let metrics = TaskbarMetrics(height: 46, rows: 1, showsLabels: true)
        XCTAssertEqual(metrics.compactWidth, metrics.iconSize + 8)
        XCTAssertLessThan(metrics.compactWidth, metrics.minButtonWidth)
    }

    func testSecondRowAppearsOnlyWhenButtonsDoNotFit() {
        // 600 points fit five 116-point buttons with 4-point gaps.
        XCTAssertEqual(TaskbarLogic.rowCount(buttonCount: 5, availableWidth: 600, minButtonWidth: 116, spacing: 4, allowSecondRow: true), 1)
        XCTAssertEqual(TaskbarLogic.rowCount(buttonCount: 6, availableWidth: 600, minButtonWidth: 116, spacing: 4, allowSecondRow: true), 2)
        XCTAssertEqual(TaskbarLogic.rowCount(buttonCount: 6, availableWidth: 600, minButtonWidth: 116, spacing: 4, allowSecondRow: false), 1)
        XCTAssertEqual(TaskbarLogic.rowCount(buttonCount: 1, availableWidth: 10, minButtonWidth: 116, spacing: 4, allowSecondRow: true), 1)
        XCTAssertEqual(TaskbarLogic.rowCount(buttonCount: 3, availableWidth: -50, minButtonWidth: 116, spacing: 4, allowSecondRow: true), 1)
    }

    func testRowsKeepOrderWithTheLongerRowOnTop() {
        XCTAssertEqual(TaskbarLogic.rows([1, 2, 3, 4, 5], count: 2), [[1, 2, 3], [4, 5]])
        XCTAssertEqual(TaskbarLogic.rows([1, 2, 3, 4], count: 2), [[1, 2], [3, 4]])
        XCTAssertEqual(TaskbarLogic.rows([1, 2, 3], count: 1), [[1, 2, 3]])
        XCTAssertEqual(TaskbarLogic.rows([1], count: 2), [[1]])
        XCTAssertEqual(TaskbarLogic.rows([Int](), count: 2), [[]])
    }

    func testMetricsScaleWithHeight() {
        let small = TaskbarMetrics(height: 32, rows: 1, showsLabels: true)
        let normal = TaskbarMetrics(height: 46, rows: 1, showsLabels: true)
        let large = TaskbarMetrics(height: 68, rows: 1, showsLabels: true)
        XCTAssertEqual(normal.totalHeight, 46)
        XCTAssertEqual(normal.iconSize, 22)
        XCTAssertLessThan(small.iconSize, normal.iconSize)
        XCTAssertGreaterThan(large.iconSize, normal.iconSize)
        for metrics in [small, normal, large] {
            XCTAssertLessThan(metrics.buttonHeight, metrics.rowHeight)
            XCTAssertLessThan(metrics.iconSize, metrics.buttonHeight)
        }
    }

    func testTextSizeDoesNotFollowHeight() {
        // The same text size at every height: a short bar gives up padding, not legibility.
        for height in [CGFloat(26), 32, 46, 68] {
            let metrics = TaskbarMetrics(height: height, rows: 1, showsLabels: true, fontSize: 13)
            XCTAssertEqual(metrics.fontSize, 13)
            XCTAssertGreaterThanOrEqual(metrics.buttonHeight, 13 * 1.5, "text must fit at height \(height)")
        }
        // A bar cannot be made shorter than its text needs.
        let tiny = TaskbarMetrics(height: 12, rows: 1, showsLabels: true, fontSize: 14)
        XCTAssertEqual(tiny.totalHeight, 27)
        // A short bar keeps more of its height for the buttons.
        let short = TaskbarMetrics(height: 28, rows: 1, showsLabels: true)
        let tall = TaskbarMetrics(height: 46, rows: 1, showsLabels: true)
        XCTAssertEqual(short.rowHeight - short.buttonHeight, 4)
        XCTAssertEqual(tall.rowHeight - tall.buttonHeight, 10)
        // The date moves beside the time when there is no room for two lines.
        XCTAssertTrue(short.clockOnOneLine)
        XCTAssertFalse(tall.clockOnOneLine)
        // Bigger text asks for wider buttons.
        XCTAssertGreaterThan(TaskbarMetrics(height: 46, rows: 1, showsLabels: true, fontSize: 16).minButtonWidth, tall.minButtonWidth)
    }

    func testTwoRowsAreShorterThanTwiceOneRow() {
        let one = TaskbarMetrics(height: 46, rows: 1, showsLabels: true)
        let two = TaskbarMetrics(height: 46, rows: 2, showsLabels: true)
        XCTAssertEqual(two.rows, 2)
        XCTAssertGreaterThan(two.totalHeight, one.totalHeight)
        XCTAssertLessThan(two.totalHeight, one.totalHeight * 2)
        XCTAssertEqual(two.totalHeight, two.rowHeight * 2 + TaskbarMetrics.rowGap)
        XCTAssertEqual(TaskbarMetrics(height: 46, rows: 9, showsLabels: true).rows, 2)
        // Icon-only buttons are roughly square and much narrower than labelled ones.
        XCTAssertLessThan(TaskbarMetrics(height: 46, rows: 1, showsLabels: false).minButtonWidth, one.minButtonWidth * 0.6)
    }

    func testFloatingStyleHasInsetAndRoundCorners() {
        var appearance = TaskbarAppearance()
        XCTAssertEqual(appearance.inset, 0)
        XCTAssertEqual(appearance.cornerRadius, 0)
        appearance.style = .floating
        XCTAssertEqual(appearance.inset, 8)
        XCTAssertEqual(appearance.cornerRadius, 17)
        appearance.height = 68
        XCTAssertEqual(appearance.cornerRadius, 20)
    }

    func testSwitcherSizesAndSameAppFilter() {
        let screen = CGSize(width: 1512, height: 944)
        XCTAssertEqual(SwitcherLayout.compute(count: 3, screen: screen, maxThumbnailWidth: SwitcherSize.small.maxThumbnailWidth).thumbnail.width, 160)
        XCTAssertEqual(SwitcherLayout.compute(count: 3, screen: screen, maxThumbnailWidth: SwitcherSize.large.maxThumbnailWidth).thumbnail.width, 272)
        // Large thumbnails still shrink to fit a crowded screen.
        let crowded = SwitcherLayout.compute(count: 30, screen: screen, maxThumbnailWidth: 272)
        XCTAssertLessThan(crowded.thumbnail.width, 272)
        XCTAssertLessThanOrEqual(crowded.panel.width, screen.width)

        let windows = [WindowInfo(id: 1, pid: 10, appName: "A", title: "1", focusStamp: 3),
                       WindowInfo(id: 2, pid: 20, appName: "B", title: "2", focusStamp: 2),
                       WindowInfo(id: 3, pid: 10, appName: "A", title: "3", focusStamp: 1)]
        XCTAssertEqual(SwitcherLogic.candidates(from: windows, includeOtherSpaces: true, onlyPID: 10).map(\.id), [1, 3])
        XCTAssertEqual(SwitcherLogic.candidates(from: windows, includeOtherSpaces: true, onlyPID: 99).count, 0)
    }
}

final class AgendaLogicTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = 1
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testMonthGridStartsOnTheRightWeekday() {
        // November 2026 starts on a Sunday and has 30 days.
        let november = AgendaLogic.monthGrid(containing: date(2026, 11, 30), calendar: calendar)
        XCTAssertEqual(november.count, 5)
        XCTAssertEqual(november[0], [1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(november[4], [29, 30, nil, nil, nil, nil, nil])
        // December 2026 starts on a Tuesday.
        let december = AgendaLogic.monthGrid(containing: date(2026, 12, 1), calendar: calendar)
        XCTAssertEqual(december[0], [nil, nil, 1, 2, 3, 4, 5])
        XCTAssertEqual(december.last?.compactMap { $0 }.last, 31)
        XCTAssertTrue(december.allSatisfy { $0.count == 7 })
    }

    func testMonthGridFollowsTheFirstDayOfTheWeek() {
        var monday = calendar
        monday.firstWeekday = 2
        let november = AgendaLogic.monthGrid(containing: date(2026, 11, 15), calendar: monday)
        XCTAssertEqual(november[0], [nil, nil, nil, nil, nil, nil, 1])
        XCTAssertEqual(AgendaLogic.weekdaySymbols(calendar: monday).count, 7)
        XCTAssertEqual(AgendaLogic.weekdaySymbols(calendar: monday).first, "M")
        XCTAssertEqual(AgendaLogic.weekdaySymbols(calendar: calendar).first, "S")
        // February 2027 has 28 days and starts on a Monday: exactly four rows.
        XCTAssertEqual(AgendaLogic.monthGrid(containing: date(2027, 2, 10), calendar: monday).count, 4)
    }

    func testEventsSortAllDayFirstThenByStart() {
        func event(_ title: String, _ hour: Int, allDay: Bool = false) -> AgendaEvent {
            AgendaEvent(id: title, title: title, start: date(2026, 11, 30, hour), end: date(2026, 11, 30, hour + 1),
                        isAllDay: allDay, calendarColor: [0, 0, 0], location: nil)
        }
        let sorted = AgendaLogic.sorted([event("Lunch", 12), event("Holiday", 0, allDay: true), event("Standup", 9)])
        XCTAssertEqual(sorted.map(\.title), ["Holiday", "Standup", "Lunch"])
    }

    func testEventTimeText() {
        let meeting = AgendaEvent(id: "m", title: "Meeting", start: date(2026, 11, 30, 9, 30), end: date(2026, 11, 30, 14, 5),
                                  isAllDay: false, calendarColor: [0, 0, 0], location: nil)
        XCTAssertEqual(AgendaLogic.timeText(for: meeting, uses24Hour: false, calendar: calendar), "9:30 AM – 2:05 PM")
        XCTAssertEqual(AgendaLogic.timeText(for: meeting, uses24Hour: true, calendar: calendar), "09:30 – 14:05")
        var allDay = meeting
        allDay.isAllDay = true
        XCTAssertEqual(AgendaLogic.timeText(for: allDay, uses24Hour: false, calendar: calendar), "All day")
        var instant = meeting
        instant.end = instant.start
        XCTAssertEqual(AgendaLogic.timeText(for: instant, uses24Hour: true, calendar: calendar), "09:30")
        XCTAssertEqual(AgendaLogic.clockText(date(2026, 11, 30, 0, 7), uses24Hour: false, timeZone: calendar.timeZone), "12:07 AM")
    }

    func testTasksSortDatedFirstAndOverdueIsDetected() {
        let now = date(2026, 11, 30, 12)
        let timedEarlier = AgendaTask(id: "a", title: "Call", due: date(2026, 11, 30, 9), hasDueTime: true, listName: "")
        let timedLater = AgendaTask(id: "b", title: "Email", due: date(2026, 11, 30, 17), hasDueTime: true, listName: "")
        let dayOnlyToday = AgendaTask(id: "c", title: "Laundry", due: date(2026, 11, 30), hasDueTime: false, listName: "")
        let dayOnlyYesterday = AgendaTask(id: "d", title: "Bins", due: date(2026, 11, 29), hasDueTime: false, listName: "")
        let undated = AgendaTask(id: "e", title: "Someday", due: nil, hasDueTime: false, listName: "")
        let sorted = AgendaLogic.sorted([undated, timedLater, dayOnlyToday, timedEarlier, dayOnlyYesterday])
        XCTAssertEqual(sorted.map(\.id), ["d", "c", "a", "b", "e"])
        XCTAssertTrue(AgendaLogic.isOverdue(timedEarlier, now: now, calendar: calendar))
        XCTAssertFalse(AgendaLogic.isOverdue(timedLater, now: now, calendar: calendar))
        XCTAssertFalse(AgendaLogic.isOverdue(dayOnlyToday, now: now, calendar: calendar))
        XCTAssertTrue(AgendaLogic.isOverdue(dayOnlyYesterday, now: now, calendar: calendar))
        XCTAssertFalse(AgendaLogic.isOverdue(undated, now: now, calendar: calendar))
    }
}

final class StartLogicTests: XCTestCase {
    private let apps = [
        AppEntry(name: "Safari", path: "/Applications/Safari.app", bundleID: "com.apple.Safari", score: 90),
        AppEntry(name: "Visual Studio Code", path: "/Applications/Visual Studio Code.app", bundleID: "com.microsoft.VSCode", score: 40),
        AppEntry(name: "Photoshop", path: "/Applications/Photoshop.app", bundleID: "com.adobe.Photoshop", score: 5),
        AppEntry(name: "Slack", path: "/Applications/Slack.app", bundleID: "com.tinyspeck.slackmacgap", score: 70),
        AppEntry(name: "System Settings", path: "/System/Applications/System Settings.app", bundleID: "com.apple.systempreferences", score: 5),
    ]

    func testMostUsedIsAtTheBottom() {
        let ordered = StartLogic.ordered(apps, query: "")
        XCTAssertEqual(ordered.last?.name, "Safari")
        XCTAssertEqual(ordered.map(\.name), ["System Settings", "Photoshop", "Visual Studio Code", "Slack", "Safari"])
    }

    func testSearchPutsTheBestMatchAtTheBottom() {
        // "s" starts Safari and Slack (and System Settings); the most used of the best matches is last.
        XCTAssertEqual(StartLogic.ordered(apps, query: "s").last?.name, "Safari")
        XCTAssertEqual(StartLogic.ordered(apps, query: "sl").map(\.name), ["Slack"])
        // The start of a word ("Studio") beats the letters appearing mid-word ("System").
        XCTAssertEqual(StartLogic.ordered(apps, query: "st").map(\.name), ["System Settings", "Visual Studio Code"])
        XCTAssertEqual(StartLogic.ordered(apps, query: "zzz").count, 0)
        XCTAssertEqual(StartLogic.ordered(apps, query: "  ").count, apps.count)
    }

    func testMatchRanks() {
        XCTAssertEqual(StartLogic.matchRank(name: "Safari", query: "safari"), 0)
        XCTAssertEqual(StartLogic.matchRank(name: "Safari", query: "SAF"), 1)
        XCTAssertEqual(StartLogic.matchRank(name: "Visual Studio Code", query: "code"), 2)
        XCTAssertEqual(StartLogic.matchRank(name: "Visual Studio Code", query: "vsc"), 3)
        XCTAssertEqual(StartLogic.matchRank(name: "Photoshop", query: "shop"), 4)
        XCTAssertEqual(StartLogic.matchRank(name: "Photoshop", query: "phshp"), 5)
        XCTAssertNil(StartLogic.matchRank(name: "Photoshop", query: "xyz"))
    }

    func testScoreAndDuplicates() {
        XCTAssertEqual(StartLogic.score(systemUseCount: 10, activations: 4), 22)
        let copies = [AppEntry(name: "A", path: "/Applications/A.app", bundleID: "a"),
                      AppEntry(name: "A", path: "/Users/me/Applications/A.app", bundleID: "a"),
                      AppEntry(name: "B", path: "/Applications/B.app", bundleID: nil)]
        XCTAssertEqual(StartLogic.deduplicated(copies).map(\.path), ["/Applications/A.app", "/Applications/B.app"])
    }
}

final class WidgetLogicTests: XCTestCase {
    func testClipboardKeepsNewestFirstWithoutDuplicates() {
        var entries: [ClipboardEntry] = []
        for (index, text) in ["one", "two", "three", "two"].enumerated() {
            entries = ClipboardLogic.adding(text, to: entries, nextID: index + 1)
        }
        XCTAssertEqual(entries.map(\.text), ["two", "three", "one"])
        var many: [ClipboardEntry] = []
        for index in 0..<60 { many = ClipboardLogic.adding("copy \(index)", to: many, nextID: index) }
        XCTAssertEqual(many.count, ClipboardLogic.limit)
        XCTAssertEqual(many.first?.text, "copy 59")
    }

    func testClipboardSkipsPrivateAndEmptyCopies() {
        XCTAssertTrue(ClipboardLogic.shouldRecord(text: "hello", types: ["public.utf8-plain-text"]))
        XCTAssertFalse(ClipboardLogic.shouldRecord(text: "hunter2", types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
        XCTAssertFalse(ClipboardLogic.shouldRecord(text: "temp", types: ["org.nspasteboard.TransientType"]))
        XCTAssertFalse(ClipboardLogic.shouldRecord(text: "   \n", types: []))
        XCTAssertFalse(ClipboardLogic.shouldRecord(text: nil, types: []))
        XCTAssertFalse(ClipboardLogic.shouldRecord(text: String(repeating: "x", count: ClipboardLogic.maxLength + 1), types: []))
    }

    func testClipboardWaitsForTextThatHasNotArrivedYet() {
        // Announced but not supplied yet: try again rather than giving up on the copy.
        XCTAssertEqual(ClipboardLogic.read(text: nil, types: ["public.utf8-plain-text"]), .notReady)
        XCTAssertEqual(ClipboardLogic.read(text: "", types: []), .notReady)
        XCTAssertEqual(ClipboardLogic.read(text: "hello", types: []), .record)
        // Whitespace alone, private markers and oversized text are final answers.
        XCTAssertEqual(ClipboardLogic.read(text: "  \n ", types: []), .skip)
        XCTAssertEqual(ClipboardLogic.read(text: nil, types: ["org.nspasteboard.ConcealedType"]), .skip)
        XCTAssertEqual(ClipboardLogic.read(text: "secret", types: ["org.nspasteboard.ConcealedType"]), .skip)
        XCTAssertEqual(ClipboardLogic.read(text: String(repeating: "x", count: ClipboardLogic.maxLength + 1), types: []), .skip)
    }

    func testClipboardPreviewAndFilter() {
        XCTAssertEqual(ClipboardLogic.preview("  line one\n\tline   two  "), "line one line two")
        XCTAssertEqual(ClipboardLogic.preview(String(repeating: "a", count: 200), limit: 10), "aaaaaaaaaa…")
        let entries = [ClipboardEntry(id: 1, text: "Hello World"), ClipboardEntry(id: 2, text: "goodbye")]
        XCTAssertEqual(ClipboardLogic.filter(entries, query: "WORLD").map(\.id), [1])
        XCTAssertEqual(ClipboardLogic.filter(entries, query: " ").count, 2)
    }

    func testBatterySymbolsAndLowState() {
        XCTAssertEqual(BatteryState(percent: 100, isCharging: false, isPluggedIn: false).symbol, "battery.100percent")
        XCTAssertEqual(BatteryState(percent: 50, isCharging: false, isPluggedIn: false).symbol, "battery.50percent")
        XCTAssertEqual(BatteryState(percent: 8, isCharging: false, isPluggedIn: false).symbol, "battery.0percent")
        XCTAssertEqual(BatteryState(percent: 8, isCharging: true, isPluggedIn: true).symbol, "battery.100percent.bolt")
        XCTAssertTrue(BatteryState(percent: 15, isCharging: false, isPluggedIn: false).isLow)
        XCTAssertFalse(BatteryState(percent: 15, isCharging: true, isPluggedIn: true).isLow)
        XCTAssertEqual(CPUMonitor.load(busy: 25, total: 100), 25)
        XCTAssertEqual(CPUMonitor.load(busy: 0, total: 0), 0)
        XCTAssertEqual(CPUMonitor.load(busy: 300, total: 100), 100)
    }

    func testSwitcherSearch() {
        let windows = [WindowInfo(id: 1, pid: 1, appName: "Safari", title: "Apple – Start", focusStamp: 3),
                       WindowInfo(id: 2, pid: 2, appName: "Notes", title: "Shopping list for Safari trip", focusStamp: 2),
                       WindowInfo(id: 3, pid: 3, appName: "Mail", title: "Inbox", focusStamp: 1)]
        XCTAssertEqual(SwitcherLogic.search(windows, query: "").map(\.id), [1, 2, 3])
        XCTAssertEqual(SwitcherLogic.search(windows, query: "inb").map(\.id), [3])
        // Both mention Safari; the app whose name starts with the query comes first.
        XCTAssertEqual(SwitcherLogic.search(windows, query: "saf").map(\.id), [1, 2])
        XCTAssertEqual(SwitcherLogic.search(windows, query: "notes shop").map(\.id), [2])
        XCTAssertEqual(SwitcherLogic.search(windows, query: "nothing here").count, 0)
    }

    func testWorldClock() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let home = TimeZone(identifier: "America/New_York")!
        // 30 November 2026, 20:30 in New York (UTC-5) is 01:30 UTC the next day.
        let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 1, minute: 30))!
        let tokyo = AgendaLogic.worldClock(identifier: "Asia/Tokyo", now: now, home: home, uses24Hour: true)
        XCTAssertEqual(tokyo, AgendaLogic.WorldClock(city: "Tokyo", time: "10:30", offset: "+14h, tomorrow"))
        let losAngeles = AgendaLogic.worldClock(identifier: "America/Los_Angeles", now: now, home: home, uses24Hour: false)
        XCTAssertEqual(losAngeles, AgendaLogic.WorldClock(city: "Los Angeles", time: "5:30 PM", offset: "−3h"))
        let kolkata = AgendaLogic.worldClock(identifier: "Asia/Kolkata", now: now, home: home, uses24Hour: true)
        XCTAssertEqual(kolkata?.offset, "+10h 30m, tomorrow")
        XCTAssertEqual(AgendaLogic.worldClock(identifier: "America/New_York", now: now, home: home, uses24Hour: true)?.offset, "same time")
        XCTAssertNil(AgendaLogic.worldClock(identifier: "Nowhere/Land", now: now, home: home, uses24Hour: true))
        let regions = AgendaLogic.timeZoneRegions(["Europe/Paris", "Asia/Tokyo", "Europe/Berlin", "UTC"])
        XCTAssertEqual(regions.map(\.region), ["Asia", "Europe"])
        XCTAssertEqual(regions.last?.zones, ["Europe/Berlin", "Europe/Paris"])
    }

    func testNotchGeometry() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notch = NotchLogic.notchFrame(screen: screen, leftAreaWidth: 661, rightAreaWidth: 661, topInset: 32)
        XCTAssertEqual(notch, CGRect(x: 661, y: 950, width: 190, height: 32))
        XCTAssertNil(NotchLogic.notchFrame(screen: screen, leftAreaWidth: 0, rightAreaWidth: 0, topInset: 0))
        XCTAssertNil(NotchLogic.notchFrame(screen: screen, leftAreaWidth: 756, rightAreaWidth: 756, topInset: 32))
        let panel = NotchLogic.panelFrame(notch: notch!, screen: screen, contentHeight: 148)
        XCTAssertEqual(panel, CGRect(x: 476, y: 802, width: 560, height: 180))
        XCTAssertEqual(panel.midX, notch!.midX)
        XCTAssertEqual(panel.maxY, screen.maxY)
        XCTAssertTrue(NotchLogic.isAtNotch(CGPoint(x: 756, y: 970), notch: notch!))
        XCTAssertTrue(NotchLogic.isAtNotch(CGPoint(x: 756, y: 981.5), notch: notch!))
        XCTAssertFalse(NotchLogic.isAtNotch(CGPoint(x: 756, y: 900), notch: notch!))
        XCTAssertFalse(NotchLogic.isAtNotch(CGPoint(x: 400, y: 970), notch: notch!))
        XCTAssertTrue(NotchLogic.isInDropZone(CGPoint(x: 560, y: 900), notch: notch!))
        XCTAssertFalse(NotchLogic.isInDropZone(CGPoint(x: 200, y: 900), notch: notch!))
        XCTAssertEqual(NotchLogic.adding(["/b", "/a"], to: ["/a"]), ["/a", "/b"])
        XCTAssertEqual(NotchLogic.adding(["/c", "/d"], to: ["/a", "/b"], limit: 3), ["/b", "/c", "/d"])
    }
}

final class TaskbarDragTests: XCTestCase {
    private let order = ["a", "b", "c", "d"]
    private let frames: [String: CGRect] = [
        "a": CGRect(x: 0, y: 5, width: 100, height: 36), "b": CGRect(x: 104, y: 5, width: 100, height: 36),
        "c": CGRect(x: 208, y: 5, width: 100, height: 36), "d": CGRect(x: 312, y: 5, width: 100, height: 36),
    ]

    func testDraggingRightMovesOncePastTheNeighboursMiddle() {
        // Just inside "b" is not enough; past its middle is.
        XCTAssertNil(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "a", pointer: CGPoint(x: 120, y: 20)))
        XCTAssertEqual(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "a", pointer: CGPoint(x: 160, y: 20)), 1)
        XCTAssertEqual(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "a", pointer: CGPoint(x: 380, y: 20)), 3)
    }

    func testDraggingLeftMovesOncePastTheNeighboursMiddle() {
        XCTAssertNil(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "d", pointer: CGPoint(x: 290, y: 20)))
        XCTAssertEqual(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "d", pointer: CGPoint(x: 240, y: 20)), 2)
        XCTAssertEqual(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "d", pointer: CGPoint(x: 20, y: 20)), 0)
    }

    func testNoMoveOverItselfInGapsOrOffTheBar() {
        XCTAssertNil(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "b", pointer: CGPoint(x: 150, y: 20)))
        XCTAssertNil(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "b", pointer: CGPoint(x: 102, y: 20)))
        XCTAssertNil(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "b", pointer: CGPoint(x: 250, y: 200)))
        XCTAssertNil(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "zzz", pointer: CGPoint(x: 250, y: 20)))
        // A little above or below the bar still counts, so the drag need not be perfectly level.
        XCTAssertEqual(TaskbarLogic.dragTarget(order: order, frames: frames, dragged: "a", pointer: CGPoint(x: 280, y: 46)), 2)
    }

    func testDraggingOntoAnotherRowTakesThatPlace() {
        var twoRows = frames
        twoRows["c"] = CGRect(x: 0, y: 43, width: 100, height: 36)
        twoRows["d"] = CGRect(x: 104, y: 43, width: 100, height: 36)
        XCTAssertEqual(TaskbarLogic.dragTarget(order: order, frames: twoRows, dragged: "a", pointer: CGPoint(x: 110, y: 60)), 3)
    }

    func testMovedKeepsEveryElement() {
        XCTAssertEqual(TaskbarLogic.moved(order, from: 0, to: 2), ["b", "c", "a", "d"])
        XCTAssertEqual(TaskbarLogic.moved(order, from: 3, to: 0), ["d", "a", "b", "c"])
        XCTAssertEqual(TaskbarLogic.moved(order, from: 1, to: 1), order)
        XCTAssertEqual(TaskbarLogic.moved(order, from: 9, to: 0), order)
    }

    func testReorderedSequenceReusesTheSameNumbers() {
        func item(_ id: UInt32, pid: Int32) -> TaskbarItem {
            TaskbarItem(id: id, pid: pid, bundleID: nil, appName: "App", title: "W\(id)", isMinimized: false, isFocused: false, badge: nil)
        }
        // Window 99 is on another display and keeps its number.
        let firstSeen: [UInt32: Int] = [1: 10, 2: 20, 3: 30, 99: 25]
        let buttons = TaskbarLogic.buttons(from: [item(1, pid: 1), item(2, pid: 2), item(3, pid: 3)], groupByApp: false)
        let rearranged = TaskbarLogic.moved(buttons, from: 2, to: 0)
        let result = TaskbarLogic.reorderedSequence(buttons: rearranged, firstSeen: firstSeen)
        XCTAssertEqual(result, [3: 10, 1: 20, 2: 30, 99: 25])
        // A grouped button moves all of its windows together.
        let grouped = TaskbarLogic.buttons(from: [item(1, pid: 1), item(2, pid: 2), item(3, pid: 1)], groupByApp: true)
        let swapped = TaskbarLogic.moved(grouped, from: 1, to: 0)
        XCTAssertEqual(TaskbarLogic.reorderedSequence(buttons: swapped, firstSeen: firstSeen), [2: 10, 1: 20, 3: 30, 99: 25])
    }
}

final class TaskbarOrderTests: XCTestCase {
    private typealias Window = TaskbarOrder.Window
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func shown(_ order: TaskbarOrder, _ windows: [TaskbarOrder.Window]) -> [UInt32] {
        windows.map(\.id).sorted { (order.sequence[$0] ?? Int.max) < (order.sequence[$1] ?? Int.max) }
    }

    private let a1 = Window(id: 10, pid: 1, bundleID: "a")
    private let b1 = Window(id: 20, pid: 2, bundleID: "b")
    private let c1 = Window(id: 30, pid: 3, bundleID: "c")

    func testAWindowKeepsItsPlaceWhileBrieflyMissing() {
        var order = TaskbarOrder()
        order.update(windows: [a1, b1, c1], now: start)
        XCTAssertEqual(shown(order, [a1, b1, c1]), [10, 20, 30])
        // "a" drops out of the list (another Space, or its app is busy) and comes back.
        order.update(windows: [b1, c1], now: start.addingTimeInterval(5))
        order.update(windows: [b1, c1], now: start.addingTimeInterval(120))
        order.update(windows: [a1, b1, c1], now: start.addingTimeInterval(125))
        XCTAssertEqual(shown(order, [a1, b1, c1]), [10, 20, 30])
        XCTAssertTrue(order.absentSince.isEmpty)
    }

    func testAWindowGoneForLongIsForgotten() {
        var order = TaskbarOrder()
        order.update(windows: [a1, b1], now: start)
        order.update(windows: [b1], now: start.addingTimeInterval(1))
        XCTAssertNotNil(order.sequence[10])
        order.update(windows: [b1], now: start.addingTimeInterval(TaskbarOrder.grace + 5))
        XCTAssertNil(order.sequence[10])
        XCTAssertNil(order.absentSince[10])
    }

    func testANewWindowJoinsItsAppsOtherWindows() {
        var order = TaskbarOrder()
        order.update(windows: [a1, b1, c1], now: start)
        let a2 = Window(id: 40, pid: 1, bundleID: "a")
        order.update(windows: [a1, b1, c1, a2], now: start)
        XCTAssertEqual(shown(order, [a1, b1, c1, a2]), [10, 40, 20, 30])
        let a3 = Window(id: 50, pid: 1, bundleID: "a")
        order.update(windows: [a1, b1, c1, a2, a3], now: start)
        XCTAssertEqual(shown(order, [a1, b1, c1, a2, a3]), [10, 40, 50, 20, 30])
    }

    func testAReopenedAppReturnsToItsOldPlace() {
        var order = TaskbarOrder()
        order.update(windows: [a1, b1, c1], now: start)
        XCTAssertEqual(order.appOrder, ["a", "b", "c"])
        // "b" quits and is forgotten, then is opened again as a new process with a new window.
        order.update(windows: [a1, c1], now: start.addingTimeInterval(1))
        order.update(windows: [a1, c1], now: start.addingTimeInterval(TaskbarOrder.grace + 5))
        XCTAssertEqual(order.appOrder, ["a", "b", "c"])
        let b2 = Window(id: 60, pid: 9, bundleID: "b")
        order.update(windows: [a1, c1, b2], now: start.addingTimeInterval(TaskbarOrder.grace + 10))
        XCTAssertEqual(shown(order, [a1, c1, b2]), [10, 60, 30])
    }

    func testANeverSeenAppGoesAtTheEnd() {
        var order = TaskbarOrder()
        order.update(windows: [a1, b1], now: start)
        let d1 = Window(id: 5, pid: 4, bundleID: "d")
        let nameless = Window(id: 6, pid: 5, bundleID: nil)
        order.update(windows: [a1, b1, d1, nameless], now: start)
        XCTAssertEqual(shown(order, [a1, b1, d1, nameless]), [10, 20, 5, 6])
        XCTAssertEqual(order.appOrder, ["a", "b", "d"])
    }

    func testDraggingChangesTheRememberedAppOrderButKeepsClosedAppsSlots() {
        var order = TaskbarOrder(appOrder: ["a", "b", "c"])
        order.update(windows: [a1, c1], now: start)
        XCTAssertEqual(shown(order, [a1, c1]), [10, 30])
        XCTAssertEqual(order.appOrder, ["a", "b", "c"])
        // The user drags "c" in front of "a".
        order.apply([30: order.sequence[10]!, 10: order.sequence[30]!], windows: [a1, c1])
        XCTAssertEqual(shown(order, [a1, c1]), [30, 10])
        XCTAssertEqual(order.appOrder, ["c", "b", "a"])
        // "b", opened later, still lands between them.
        order.update(windows: [a1, c1, b1], now: start)
        XCTAssertEqual(shown(order, [a1, c1, b1]), [30, 20, 10])
    }

    func testTheOrderSurvivesBeingSavedAndLoaded() {
        var order = TaskbarOrder()
        order.update(windows: [a1, b1, c1], now: start)
        order.apply([30: 0, 10: 1, 20: 2], windows: [a1, b1, c1])
        let restored = TaskbarOrder(sequence: TaskbarOrder.sequence(fromSaved: order.saved), appOrder: order.appOrder)
        XCTAssertEqual(shown(restored, [a1, b1, c1]), [30, 10, 20])
        // After loading, windows arriving one at a time (as they do at launch) keep that order.
        var relaunched = restored
        relaunched.update(windows: [b1], now: start)
        relaunched.update(windows: [b1, a1], now: start)
        relaunched.update(windows: [b1, a1, c1], now: start)
        XCTAssertEqual(shown(relaunched, [a1, b1, c1]), [30, 10, 20])
        XCTAssertEqual(TaskbarOrder.sequence(fromSaved: ["12": 3, "junk": 4]), [12: 3])
    }
}
