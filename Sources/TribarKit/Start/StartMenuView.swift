import SwiftUI
import AppKit

/// The Start menu: installed apps ordered by use with the most used at the bottom, next to
/// the button, and a search field that already has the keyboard.
struct StartMenuView: View {
    static let width: CGFloat = 320
    static let rowHeight: CGFloat = 36
    static let maxListHeight: CGFloat = 468
    @ObservedObject var catalog: AppCatalog
    var onLaunch: (AppEntry) -> Void
    var onDismiss: () -> Void
    @State private var query = ""
    /// Counted from the bottom, so 0 is the entry nearest the search field.
    @State private var selectionFromBottom = 0
    @FocusState private var focused: Bool

    var body: some View {
        let apps = StartLogic.ordered(catalog.apps, query: query)
        let selected = apps.isEmpty ? nil : apps[max(0, apps.count - 1 - min(selectionFromBottom, apps.count - 1))]
        VStack(alignment: .leading, spacing: 8) {
            if apps.isEmpty {
                Text(catalog.apps.isEmpty ? "Reading your apps…" : "No app matches.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(apps) { app in
                                StartRow(app: app, selected: app.id == selected?.id) { onLaunch(app) }
                                    .id(app.id)
                            }
                        }
                    }
                    .frame(height: min(CGFloat(apps.count) * (Self.rowHeight + 2), Self.maxListHeight))
                    .onAppear { scroll(proxy, to: selected) }
                    .onChange(of: selected?.id) { _, _ in scroll(proxy, to: selected) }
                    .onChange(of: apps.count) { _, _ in scroll(proxy, to: selected) }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search apps", text: $query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { if let selected { onLaunch(selected) } }
                    .onKeyPress(.upArrow) {
                        selectionFromBottom = min(selectionFromBottom + 1, max(apps.count - 1, 0))
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        selectionFromBottom = max(selectionFromBottom - 1, 0)
                        return .handled
                    }
            }
            .font(.system(size: 14))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.08)))
        }
        .padding(12)
        .frame(width: Self.width)
        .onExitCommand(perform: onDismiss)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selectionFromBottom = 0 }
    }

    private func scroll(_ proxy: ScrollViewProxy, to app: AppEntry?) {
        guard let app else { return }
        proxy.scrollTo(app.id, anchor: .bottom)
    }
}

private struct StartRow: View {
    let app: AppEntry
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                AppIcon(path: app.path).frame(width: 26, height: 26)
                Text(app.name).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: StartMenuView.rowHeight)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.28) : Color.primary.opacity(hovering ? 0.10 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The Start button's face.
struct StartIconView: View {
    let icon: StartIcon
    let size: CGFloat

    var body: some View {
        switch icon {
        case .apple:
            // The glyph comes from the system font; the brushed-metal look is a gradient over it.
            Text("\u{F8FF}")
                .font(.system(size: size * 1.02))
                .foregroundStyle(LinearGradient(stops: [
                    .init(color: Color(white: 0.98), location: 0.0),
                    .init(color: Color(white: 0.78), location: 0.38),
                    .init(color: Color(white: 0.52), location: 0.55),
                    .init(color: Color(white: 0.86), location: 0.78),
                    .init(color: Color(white: 0.66), location: 1.0),
                ], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.45), radius: 0.6, y: 0.6)
                .offset(y: -size * 0.04)
        case .grid:
            Image(systemName: "square.grid.2x2.fill").font(.system(size: size * 0.78))
        case .tribar:
            Image(systemName: "line.3.horizontal").font(.system(size: size * 0.86, weight: .semibold))
        }
    }
}
