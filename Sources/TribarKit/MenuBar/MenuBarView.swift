import SwiftUI
import AppKit

final class MenuBarModel: ObservableObject {
    @Published var mode: MenuBarMode = .current
    @Published var hidden: [MenuBarEntry] = []
    /// System switches mode only: apps whose icons could be hidden.
    @Published var hideable: [MenuBarEntry] = []
    @Published var query = ""
    @Published var showingAll = false
    @Published var needsAccess = false
    @Published var notice: String?

    var onActivate: ((MenuBarEntry) -> Void)?
    var onHide: ((MenuBarEntry) -> Void)?
    var onShow: ((MenuBarEntry) -> Void)?
    var onToggleShowAll: (() -> Void)?
    var onRequestAccess: (() -> Void)?
    var onSettings: (() -> Void)?
    var onQuit: (() -> Void)?
    var onDismiss: (() -> Void)?
}

/// The panel that drops down from the count button.
struct MenuBarDropdownView: View {
    static let width: CGFloat = 300
    @ObservedObject var model: MenuBarModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.needsAccess {
                accessRequest
            } else {
                content
            }
            if let notice = model.notice {
                message(notice)
            }
            Divider()
            HStack {
                if model.mode == .divider {
                    Button(model.showingAll ? "Hide Icons" : "Show All Icons") { model.onToggleShowAll?() }
                }
                Spacer()
                Button("Settings…") { model.onSettings?() }
                Button("Quit") { model.onQuit?() }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: Self.width)
        .tribarGlass(cornerRadius: 18)
        .onExitCommand { model.onDismiss?() }
        .onAppear { searchFocused = true }
    }

    @ViewBuilder
    private var content: some View {
        let hidden = MenuBarLogic.filter(model.hidden, query: model.query)
        let hideable = MenuBarLogic.filter(model.hideable, query: model.query)
        if model.hidden.count + model.hideable.count > 5 {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter", text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))
        }

        if model.hidden.isEmpty {
            message(emptyText)
        } else {
            header("Hidden")
            rows(hidden) { entry in
                MenuBarRow(entry: entry, trailingSymbol: model.mode == .systemSwitches ? "eye" : nil,
                           trailingHelp: "Show in the menu bar",
                           action: { model.onActivate?(entry) },
                           trailingAction: { model.onShow?(entry) })
            }
        }

        if model.mode == .systemSwitches, !hideable.isEmpty {
            header("In the menu bar")
            rows(hideable) { entry in
                MenuBarRow(entry: entry, trailingSymbol: "eye.slash", trailingHelp: "Hide from the menu bar",
                           action: { model.onHide?(entry) },
                           trailingAction: { model.onHide?(entry) })
            }
        }
    }

    private var emptyText: String {
        switch model.mode {
        case .systemSwitches:
            return model.hideable.isEmpty
                ? "No other app has an icon in the menu bar right now."
                : "Nothing is hidden yet. Click an app below to hide its icon."
        case .divider:
            return model.showingAll
                ? "All icons are showing. Hold ⌘ and drag an icon to the left of the divider line to hide it, then choose Hide Icons."
                : "Nothing is hidden yet. Choose Show All Icons, then hold ⌘ and drag icons to the left of the divider line."
        }
    }

    private var accessRequest: some View {
        VStack(alignment: .leading, spacing: 8) {
            message("To hide icons, Tribar uses macOS's own “Allow in the Menu Bar” switches. Allow it to use the file that holds them. It can open no other file there.")
            Button("Allow…") { model.onRequestAccess?() }
        }
    }

    @ViewBuilder
    private func rows<Row: View>(_ entries: [MenuBarEntry], @ViewBuilder row: @escaping (MenuBarEntry) -> Row) -> some View {
        if entries.isEmpty {
            message("No match.")
        } else if entries.count > 8 {
            ScrollView {
                VStack(spacing: 2) { ForEach(entries) { row($0) } }
            }
            .frame(height: 8 * 34)
        } else {
            VStack(spacing: 2) { ForEach(entries) { row($0) } }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 2)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
    }
}

private struct MenuBarRow: View {
    let entry: MenuBarEntry
    var trailingSymbol: String?
    var trailingHelp: String = ""
    let action: () -> Void
    var trailingAction: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(nsImage: IconCache.shared.icon(pid: entry.pid))
                        .resizable()
                        .frame(width: 20, height: 20)
                    Text(entry.label)
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let trailingSymbol {
                Button(action: { trailingAction?() }) {
                    Image(systemName: trailingSymbol)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(trailingHelp)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(hovering ? 0.13 : 0)))
        .onHover { hovering = $0 }
    }
}
