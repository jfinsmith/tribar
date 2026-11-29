import SwiftUI
import AppKit

final class MenuBarModel: ObservableObject {
    @Published var hidden: [MenuBarEntry] = []
    @Published var query = ""
    @Published var showingAll = false
    @Published var supported = true

    var onActivate: ((MenuBarEntry) -> Void)?
    var onToggleShowAll: (() -> Void)?
    var onSettings: (() -> Void)?
    var onQuit: (() -> Void)?
    var onDismiss: (() -> Void)?

    var filtered: [MenuBarEntry] { MenuBarLogic.filter(hidden, query: query) }
}

/// The panel that drops down from the count button.
struct MenuBarDropdownView: View {
    static let width: CGFloat = 290
    @ObservedObject var model: MenuBarModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.supported {
                message("Hiding menu bar icons on this version of macOS is not available in this build yet.")
            } else if model.hidden.isEmpty {
                message(model.showingAll
                    ? "All icons are showing. Hold ⌘ and drag an icon to the left of the divider line to hide it, then choose Hide Icons."
                    : "Nothing is hidden yet. Choose Show All Icons, then hold ⌘ and drag icons to the left of the divider line.")
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Filter", text: $model.query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08)))

                let rows = model.filtered
                if rows.isEmpty {
                    message("No hidden icon matches.")
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(rows) { entry in
                                MenuBarRow(entry: entry) { model.onActivate?(entry) }
                            }
                        }
                    }
                    .frame(height: min(CGFloat(rows.count) * 34, 340))
                }
            }

            Divider()
            HStack {
                Button(model.showingAll ? "Hide Icons" : "Show All Icons") { model.onToggleShowAll?() }
                    .disabled(!model.supported)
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
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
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
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.13 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
