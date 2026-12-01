import AppKit

/// Helpers reachable from the command line. They exist for the automated tests.
public enum CommandLineTools {
    /// Returns an exit code when the arguments named a tool, or nil to start the app normally.
    public static func run(_ arguments: [String]) -> Int32? {
        guard arguments.count >= 2 else { return nil }
        switch arguments[1] {
        case "--version":
            print("Tribar \(AppInfo.version)")
            return 0
        case "--test":
            guard arguments.count >= 3 else { return 2 }
            return post(command: arguments[2], argument: arguments.count >= 4 ? arguments[3] : "")
        case "--keys":
            guard arguments.count >= 3 else { return 2 }
            return postKeys(arguments[2])
        case "--drag":
            guard arguments.count >= 6, let x1 = Double(arguments[2]), let y1 = Double(arguments[3]),
                  let x2 = Double(arguments[4]), let y2 = Double(arguments[5]) else { return 2 }
            return drag(from: CGPoint(x: x1, y: y1), to: CGPoint(x: x2, y: y2))
        case "--fixture-status-item":
            guard arguments.count >= 3 else { return 2 }
            runStatusItemFixture(name: arguments[2])
            return 0
        default:
            return nil
        }
    }

    private static func post(command: String, argument: String) -> Int32 {
        let dumpPath = ProcessInfo.processInfo.environment["TRIBAR_TEST_DUMP"] ?? "/tmp/tribar-state.json"
        if command == "dump" { try? FileManager.default.removeItem(atPath: dumpPath) }
        DistributedNotificationCenter.default().postNotificationName(
            TestHooks.notificationName, object: nil,
            userInfo: ["command": command, "argument": argument], deliverImmediately: true)
        // Give the notification time to leave this process.
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        guard command == "dump" else { return 0 }
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: dumpPath) { return 0 }
            usleep(100_000)
        }
        FileHandle.standardError.write("no state dump appeared at \(dumpPath)\n".data(using: .utf8)!)
        return 1
    }

    /// Posts real keyboard events. Tokens: `opt+ opt- cmd+ cmd- shift+ shift-` press and release
    /// modifiers, `sleep:0.3` waits, and anything else is a key name such as `tab` or `esc`.
    private static func postKeys(_ script: String) -> Int32 {
        let keys: [String: CGKeyCode] = [
            "tab": 48, "esc": 53, "return": 36, "space": 49, "left": 123, "right": 124, "down": 125, "up": 126,
            "grave": 50, "slash": 44, "delete": 51,
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
            "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
            "k": 40, "n": 45, "m": 46,
        ]
        let modifiers: [String: (CGKeyCode, CGEventFlags)] = [
            "opt": (58, .maskAlternate), "cmd": (55, .maskCommand), "shift": (56, .maskShift), "ctrl": (59, .maskControl),
        ]
        let source = CGEventSource(stateID: .hidSystemState)
        var held: CGEventFlags = []
        for token in script.split(separator: " ").map(String.init) {
            if token.hasPrefix("sleep:"), let seconds = Double(token.dropFirst(6)) {
                usleep(useconds_t(seconds * 1_000_000))
                continue
            }
            if let last = token.last, last == "+" || last == "-", let modifier = modifiers[String(token.dropLast())] {
                if last == "+" { held.insert(modifier.1) } else { held.remove(modifier.1) }
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: modifier.0, keyDown: last == "+") else { return 1 }
                event.type = .flagsChanged
                event.flags = held
                event.post(tap: .cghidEventTap)
                usleep(40_000)
                continue
            }
            guard let code = keys[token] else {
                FileHandle.standardError.write("unknown key token \(token)\n".data(using: .utf8)!)
                return 2
            }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return 1 }
                event.flags = held
                event.post(tap: .cghidEventTap)
                usleep(40_000)
            }
        }
        return 0
    }

    /// Drags with the real mouse from one point to another (top-left screen coordinates).
    private static func drag(from start: CGPoint, to end: CGPoint) -> Int32 {
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType, _ point: CGPoint) {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
        post(.mouseMoved, start)
        usleep(150_000)
        post(.leftMouseDown, start)
        usleep(120_000)
        let steps = 24
        for step in 1...steps {
            let fraction = CGFloat(step) / CGFloat(steps)
            post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction))
            usleep(25_000)
        }
        usleep(250_000)
        post(.leftMouseUp, end)
        usleep(150_000)
        return 0
    }

    /// A stand-in for another app's menu bar icon, with a menu that records when it opens.
    private static func runStatusItemFixture(name: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = FixtureDelegate(name: name)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

private final class FixtureDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let name: String
    private var item: NSStatusItem?

    init(name: String) {
        self.name = name
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = name
        item.button?.setAccessibilityTitle(name)
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "\(name) first action", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "\(name) second action", action: nil, keyEquivalent: "")
        item.menu = menu
        self.item = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        FileManager.default.createFile(atPath: "/tmp/tribar-fixture-\(name)-opened", contents: Data())
    }
}
