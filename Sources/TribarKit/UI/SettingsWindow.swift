import AppKit
import Combine
import SwiftUI
import ServiceManagement

public enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case switcher = "Switcher"
    case taskbar = "Taskbar"
    case menuBar = "Menu Bar"
    case permissions = "Permissions"
    public var id: String { rawValue }
}

final class SettingsNavigation: ObservableObject {
    @Published var tab: SettingsTab = .general
}

public final class SettingsWindow: NSObject, NSWindowDelegate {
    public static let shared = SettingsWindow()
    private var window: NSWindow?
    private let navigation = SettingsNavigation()

    public var isVisible: Bool { window?.isVisible ?? false }

    public func show(tab: SettingsTab? = nil) {
        if let tab { navigation.tab = tab }
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Tribar Settings"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: SettingsView(settings: .shared, navigation: navigation))
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        TabView(selection: $navigation.tab) {
            GeneralPane(settings: settings).tabItem { Text("General") }.tag(SettingsTab.general)
            SwitcherPane(settings: settings).tabItem { Text("Switcher") }.tag(SettingsTab.switcher)
            TaskbarPane(settings: settings).tabItem { Text("Taskbar") }.tag(SettingsTab.taskbar)
            MenuBarPane(settings: settings).tabItem { Text("Menu Bar") }.tag(SettingsTab.menuBar)
            PermissionsPane().tabItem { Text("Permissions") }.tag(SettingsTab.permissions)
        }
        .padding(16)
        .frame(width: 580, height: 620)
    }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GeneralPane: View {
    @ObservedObject var settings: Settings
    @ObservedObject private var updates = UpdateController.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Modules") {
                Toggle("Window switcher", isOn: $settings.switcherEnabled)
                Toggle("Taskbar", isOn: $settings.taskbarEnabled)
                Toggle("Menu bar count button", isOn: $settings.menuBarEnabled)
            }
            Section("Notch") {
                Toggle("Notch panel", isOn: $settings.notchEnabled)
                Note("On a MacBook with a notch: rest the pointer on the notch, or drag files up to it, for media controls, the date and next event, the battery, and a shelf to park files on. Does nothing on a display without a notch.")
            }
            Section("Privacy") {
                Toggle("Show window thumbnails", isOn: $settings.useThumbnails)
                Note("Thumbnails are captured only at the moment the switcher or a taskbar preview opens. While one is captured, macOS shows its screen-recording indicator in the menu bar; that indicator belongs to macOS and no app can hide it. Switch thumbnails off and Tribar never captures the screen, so the indicator never appears and app icons are shown instead.")
            }
            Section("Startup") {
                Toggle("Open Tribar at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                        }
                    }
                if let loginError { Note("Could not change the login item: \(loginError)") }
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $settings.autoUpdateCheck)
                HStack {
                    Button("Check Now") { updates.check(userInitiated: true) }
                        .disabled(updates.phase == .checking || updates.phase.isBusy)
                    Button("What's New") { updates.showWhatsNew() }
                    Spacer()
                    Text(updateStatus).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Note("Tribar \(AppInfo.version). With automatic checks on, Tribar looks for a new version every six hours and asks before installing.")
            }
        }
        .formStyle(.grouped)
    }
}

extension GeneralPane {
    fileprivate var updateStatus: String {
        switch updates.phase {
        case .checking: return "Checking…"
        case .available: return "Version \(updates.info?.version ?? "") is available"
        case .upToDate: return "Up to date"
        case .failed(let message): return message
        case .downloading, .verifying, .installing: return "Installing…"
        case .idle:
            guard let last = updates.lastCheck else { return "" }
            return "Last checked \(last.formatted(date: .abbreviated, time: .shortened))"
        }
    }
}

private struct SwitcherPane: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section("Shortcut") {
                Picker("Switch windows with", selection: $settings.switcherShortcut) {
                    ForEach(SwitcherShortcut.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Include windows on other Spaces", isOn: $settings.switcherAllSpaces)
                Picker("Thumbnail size", selection: $settings.switcherSize) {
                    ForEach(SwitcherSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("While the switcher is open") {
                Note("With the switcher open, press S or / and type to search; Return switches, Esc cancels. The key above Tab (`) with the same modifier switches between the windows of the app in front. Tab and Shift-Tab move through windows. The arrow keys and the pointer also select. W closes the window, M minimizes it, Q quits its app, Esc cancels. A quick tap of the shortcut jumps to the previous window without showing the panel.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct TaskbarPane: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section("Look") {
                Picker("Style", selection: $settings.taskbarStyle) {
                    ForEach(TaskbarStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Height")
                    Slider(value: $settings.taskbarHeight, in: Settings.taskbarHeightRange, step: 2)
                    Text("\(Int(settings.taskbarHeight))").monospacedDigit().foregroundStyle(.secondary).frame(width: 26)
                }
                HStack {
                    Text("Text size")
                    Slider(value: $settings.taskbarTextSize, in: Settings.taskbarTextSizeRange, step: 1)
                    Text("\(Int(settings.taskbarTextSize))").monospacedDigit().foregroundStyle(.secondary).frame(width: 26)
                }
                Note("Text keeps its size whatever the height. A short bar tightens its spacing and puts the date beside the time.")
                Picker("Colour", selection: $settings.taskbarTint) {
                    ForEach(TaskbarTint.allCases) { Text($0.label).tag($0) }
                }
                Picker("Buttons sit on the", selection: $settings.taskbarAlignment) {
                    ForEach(TaskbarAlignment.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Show window titles", isOn: $settings.taskbarShowsLabels)
                Toggle("Add a second row when the buttons no longer fit", isOn: $settings.taskbarSecondRow)
            }
            Section("Start menu") {
                Toggle("Start button", isOn: $settings.startEnabled)
                Picker("Icon", selection: $settings.startIcon) {
                    ForEach(StartIcon.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!settings.startEnabled)
                Picker("Shortcut", selection: $settings.startShortcut) {
                    ForEach(StartShortcut.allCases) { Text($0.label).tag($0) }
                }
                .disabled(!settings.startEnabled)
                Note("Opens a list of your apps, most used at the bottom next to the button. Start typing to search; Return opens the highlighted app.")
            }
            Section("Next to the clock") {
                Toggle("Clock", isOn: $settings.taskbarShowsClock)
                Toggle("Show Desktop button", isOn: $settings.taskbarShowsShowDesktop)
                Toggle("Hidden menu bar icons count (the ^ number)", isOn: $settings.taskbarShowsTray)
                ForEach(TaskbarWidget.allCases) { widget in
                    Toggle(widget.label, isOn: Binding(get: { settings.isWidgetOn(widget) },
                                                       set: { settings.setWidget(widget, on: $0) }))
                    Note(widget.note)
                }
                Note("Control-Option-V opens the clipboard history from anywhere. Choosing an entry pastes it into the app in front. You can also right-click any of these on the taskbar and choose Hide from Taskbar.")
            }
            Section("World clocks") {
                ForEach(settings.worldClocks, id: \.self) { identifier in
                    HStack {
                        Text(identifier.replacingOccurrences(of: "_", with: " "))
                        Spacer()
                        Button("Remove") { settings.worldClocks.removeAll { $0 == identifier } }
                    }
                }
                Menu("Add a clock…") {
                    ForEach(AgendaLogic.timeZoneRegions(TimeZone.knownTimeZoneIdentifiers), id: \.region) { group in
                        Menu(group.region) {
                            ForEach(group.zones, id: \.self) { identifier in
                                Button((identifier.split(separator: "/").dropFirst().joined(separator: " / "))
                                    .replacingOccurrences(of: "_", with: " ")) {
                                    if !settings.worldClocks.contains(identifier) { settings.worldClocks.append(identifier) }
                                }
                            }
                        }
                    }
                }
                Note("World clocks appear in the popup that opens when you click the clock.")
            }
            Section("What it shows") {
                Toggle("Pinned apps", isOn: $settings.taskbarShowsPins)
                Toggle("One button per app instead of per window", isOn: $settings.taskbarGroupsByApp)
                Toggle("Windows from all Spaces", isOn: $settings.taskbarAllSpaces)
                Toggle("Date under the clock", isOn: $settings.clockShowsDate).disabled(!settings.taskbarShowsClock)
                Toggle("24-hour time", isOn: $settings.clock24Hour).disabled(!settings.taskbarShowsClock)
            }
            Section("Behaviour") {
                Toggle("Hide the Dock while the taskbar is on", isOn: $settings.taskbarHideDock)
                Note("The Dock restarts once when this changes, and comes back exactly as it was when you turn this off or quit Tribar.")
                Toggle("Keep windows from sitting under the taskbar", isOn: $settings.taskbarKeepWindowsClear)
            }
            Section("Using it") {
                Note("Click a button to bring its window forward; click the focused window's button to minimize it. With one button per app, each click steps to the app's next window. Middle-click closes a window. Right-click for more, including pinning an app. Click the clock for today's events and tasks.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct MenuBarPane: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Form {
            Section("Count button") {
                Toggle("Show the count button in the menu bar", isOn: $settings.menuBarEnabled)
                switch MenuBarMode.current {
                case .divider:
                    Note("The button shows how many icons are hidden. Click it for the list, then click an icon's name to open it. To choose what is hidden: click the button, choose Show All Icons, then hold ⌘ and drag icons to the left of the thin divider line.")
                case .systemSwitches:
                    Note("The button shows how many icons are hidden. Click it for the list, then click an icon's name to open it. The same list lets you hide and show each app's icon. Hiding uses macOS's own “Allow in the Menu Bar” switches, so Focus and the camera and microphone indicators stay visible. Quitting Tribar brings every icon back.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct PermissionsPane: View {
    @State private var accessibility = Permissions.accessibility
    @State private var screenRecording = Permissions.screenRecording
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Accessibility (required)") {
                status(accessibility)
                Note("Lets Tribar see other apps' windows, bring them forward, and read the menu bar. Nothing works without it.")
                if !accessibility {
                    Button("Grant Accessibility…") {
                        Permissions.requestAccessibility()
                        Permissions.openAccessibilitySettings()
                    }
                }
            }
            Section("Screen Recording (optional)") {
                status(screenRecording)
                Note("Adds live thumbnails of windows. Without it, Tribar shows app icons instead. Tribar never records or sends anything. A change takes effect after Tribar is reopened.")
                if !screenRecording {
                    Button("Grant Screen Recording…") {
                        Permissions.requestScreenRecording()
                        Permissions.openScreenRecordingSettings()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in
            accessibility = Permissions.accessibility
            screenRecording = Permissions.screenRecording
        }
    }

    private func status(_ granted: Bool) -> some View {
        Label(granted ? "Granted" : "Not granted", systemImage: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
            .foregroundStyle(granted ? Color.green : Color.red)
    }
}

public enum AppInfo {
    public static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
    }
}
