import AppKit
import IOKit.ps
import IOKit.pwr_mgt

/// What the battery widget shows.
public struct BatteryState: Equatable {
    public var percent: Int
    public var isCharging: Bool
    public var isPluggedIn: Bool

    /// The SF Symbol for this charge.
    public var symbol: String {
        if isCharging || isPluggedIn { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    public var isLow: Bool { percent <= 20 && !isPluggedIn }
}

/// Reads the battery's charge. `state` stays nil on a Mac without a battery.
final class BatteryMonitor: ObservableObject {
    static let shared = BatteryMonitor()
    @Published private(set) var state: BatteryState?
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        let latest = Self.read()
        if latest != state { state = latest }
    }

    static func read() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let percent = Int((Double(current) / Double(maximum) * 100).rounded())
            let charging = (description[kIOPSIsChargingKey] as? Bool) ?? false
            let plugged = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return BatteryState(percent: min(max(percent, 0), 100), isCharging: charging, isPluggedIn: plugged)
        }
        return nil
    }
}

/// Measures how busy the processor is, as a share of all cores.
final class CPUMonitor: ObservableObject {
    static let shared = CPUMonitor()
    @Published private(set) var percent: Int = 0
    private var timer: Timer?
    private var previous: (busy: UInt64, total: UInt64)?

    func start() {
        guard timer == nil else { return }
        previous = Self.ticks()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        guard let now = Self.ticks() else { return }
        defer { previous = now }
        guard let previous else { return }
        let value = Self.load(busy: now.busy &- previous.busy, total: now.total &- previous.total)
        if value != percent { percent = value }
    }

    /// Busy time as a whole percentage of elapsed time.
    static func load(busy: UInt64, total: UInt64) -> Int {
        guard total > 0 else { return 0 }
        return min(100, Int((Double(busy) / Double(total) * 100).rounded()))
    }

    private static func ticks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + system + nice, user + system + nice + idle)
    }
}

/// Keeps the display from sleeping while switched on.
final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()
    @Published private(set) var isOn = false
    private var assertion: IOPMAssertionID = 0

    func toggle() {
        set(!isOn)
    }

    func set(_ on: Bool) {
        guard on != isOn else { return }
        if on {
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Tribar Keep Awake" as CFString, &assertion)
            isOn = result == kIOReturnSuccess
        } else {
            IOPMAssertionRelease(assertion)
            assertion = 0
            isOn = false
        }
    }
}

/// Presses the keyboard's media keys, which control whatever app is playing.
enum MediaKeys {
    enum Key: Int {
        case playPause = 16
        case next = 17
        case previous = 18
    }

    static func press(_ key: Key) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data = (key.rawValue << 16) | ((down ? 0xa : 0xb) << 8)
            guard let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                                 timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                                 data1: data, data2: -1) else { continue }
            event.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
