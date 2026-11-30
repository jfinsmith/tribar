import AppKit

/// One key press or modifier change, as seen by the global key tap.
struct KeyEvent {
    var type: CGEventType
    var keyCode: Int64
    var flags: CGEventFlags
    var isRepeat: Bool
    /// The typed character without the effect of Option or Control, lowercased.
    var characters: String
}

/// A keyboard event tap. The handler returns true to swallow an event.
final class KeyTap {
    typealias Handler = (KeyEvent) -> Bool

    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    var handler: Handler?

    var isRunning: Bool { port != nil }

    @discardableResult
    func start() -> Bool {
        guard port == nil else { return true }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                                           callback: keyTapCallback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque())
        else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        self.source = source
        return true
    }

    func stop() {
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(port)
        self.port = nil
        self.source = nil
    }

    fileprivate func reenable() {
        if let port { CGEvent.tapEnable(tap: port, enable: true) }
    }

    fileprivate func dispatch(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard let handler else { return false }
        var characters = ""
        if type == .keyDown {
            characters = NSEvent(cgEvent: event)?.charactersIgnoringModifiers?.lowercased() ?? ""
        }
        return handler(KeyEvent(type: type,
                                keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                                flags: event.flags,
                                isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                                characters: characters))
    }
}

private func keyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                            context: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let context else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<KeyTap>.fromOpaque(context).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        tap.reenable()
        return Unmanaged.passUnretained(event)
    }
    return tap.dispatch(type, event) ? nil : Unmanaged.passUnretained(event)
}

/// A keyboard shortcut: one key plus an exact set of modifiers.
public struct Hotkey: Equatable {
    public var keyCode: Int64
    public var modifiers: CGEventFlags

    static let relevant: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]

    func matches(_ event: KeyEvent) -> Bool {
        event.type == .keyDown && event.keyCode == keyCode && event.flags.intersection(Self.relevant) == modifiers
    }
}

/// The one global key tap, shared by everything in Tribar that listens for keys: the
/// switcher, and the shortcuts that open the Start menu and the clipboard history.
final class GlobalKeys {
    static let shared = GlobalKeys()

    private let tap = KeyTap()
    private var handlers: [(id: String, priority: Int, handler: (KeyEvent) -> Bool)] = []

    private init() {
        tap.handler = { [weak self] event in self?.dispatch(event) ?? false }
    }

    var isRunning: Bool { tap.isRunning }

    /// Adds a handler. Higher priorities see a key first; the first to return true swallows it.
    /// Returns false when the tap could not start (Accessibility not granted yet).
    @discardableResult
    func register(_ id: String, priority: Int = 0, handler: @escaping (KeyEvent) -> Bool) -> Bool {
        handlers.removeAll { $0.id == id }
        handlers.append((id, priority, handler))
        handlers.sort { $0.priority > $1.priority }
        return tap.start()
    }

    /// Adds a plain shortcut that runs `action` and swallows the key.
    @discardableResult
    func register(_ id: String, hotkey: Hotkey, action: @escaping () -> Void) -> Bool {
        register(id) { event in
            guard hotkey.matches(event) else { return false }
            if !event.isRepeat { action() }
            return true
        }
    }

    func unregister(_ id: String) {
        handlers.removeAll { $0.id == id }
        if handlers.isEmpty { tap.stop() }
    }

    func isRegistered(_ id: String) -> Bool {
        handlers.contains { $0.id == id }
    }

    private func dispatch(_ event: KeyEvent) -> Bool {
        if event.type == .flagsChanged {
            // Everyone hears modifier changes; nobody may swallow them.
            for entry in handlers { _ = entry.handler(event) }
            return false
        }
        for entry in handlers where entry.handler(event) { return true }
        return false
    }
}

enum KeyCode {
    static let tab: Int64 = 48
    static let grave: Int64 = 50
    static let escape: Int64 = 53
    static let returnKey: Int64 = 36
    static let space: Int64 = 49
    static let delete: Int64 = 51
    static let slash: Int64 = 44
    static let left: Int64 = 123
    static let right: Int64 = 124
    static let down: Int64 = 125
    static let up: Int64 = 126
    static let w: Int64 = 13
    static let m: Int64 = 46
    static let q: Int64 = 12
    static let s: Int64 = 1
    static let v: Int64 = 9
}
