import SwiftUI
import AppKit

final class SwitcherModel: ObservableObject {
    @Published var windows: [WindowInfo] = []
    @Published var selection: Int = 0
    @Published var shown = false
    /// The search text while searching, or nil when the switcher is not in search mode.
    @Published var query: String?
    var searchHeight: CGFloat { query == nil ? 0 : 44 }
    @Published var layout = SwitcherLayout.compute(count: 1, screen: CGSize(width: 1440, height: 900))
    var onHover: ((Int) -> Void)?
    var onClick: ((Int) -> Void)?
}

struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    @ObservedObject var thumbnails: Thumbnailer

    var body: some View {
        let layout = model.layout
        let columns = Array(repeating: GridItem(.fixed(layout.cell.width), spacing: SwitcherLayout.spacing),
                            count: layout.columns)
        VStack(spacing: 0) {
            if let query = model.query {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text(query.isEmpty ? "Type to search windows" : query)
                        .foregroundStyle(query.isEmpty ? .secondary : .primary)
                    Spacer()
                    Text("Return to switch · Esc to cancel").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .font(.system(size: 15))
                .padding(.horizontal, SwitcherLayout.padding + 4)
                .frame(height: model.searchHeight)
            }
            if model.windows.isEmpty {
                Text("No window matches")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LazyVGrid(columns: columns, spacing: SwitcherLayout.spacing) {
                    ForEach(Array(model.windows.enumerated()), id: \.element.id) { index, window in
                        SwitcherCell(window: window,
                                     image: thumbnails.images[window.id],
                                     selected: index == model.selection,
                                     layout: layout)
                            .onHover { inside in if inside { model.onHover?(index) } }
                            .onTapGesture { model.onClick?(index) }
                    }
                }
                .padding(SwitcherLayout.padding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: max(layout.panel.width, model.query == nil ? 0 : 360), height: layout.panel.height + model.searchHeight)
        .scaleEffect(model.shown ? 1 : 0.96)
        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: model.shown)
    }
}

private struct SwitcherCell: View {
    let window: WindowInfo
    let image: CGImage?
    let selected: Bool
    let layout: SwitcherLayout

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 6) {
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
                        .opacity(window.isMinimized || window.isAppHidden ? 0.6 : 1)
                } else {
                    AppIcon(pid: window.pid)
                        .frame(width: layout.thumbnail.height * 0.72, height: layout.thumbnail.height * 0.72)
                }
                if let marker {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: marker)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                        }
                        Spacer()
                    }
                }
            }
            .frame(width: layout.thumbnail.width, height: layout.thumbnail.height)

            HStack(spacing: 6) {
                if image != nil {
                    AppIcon(pid: window.pid)
                        .frame(width: 18, height: 18)
                }
                Text(window.displayTitle)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: layout.thumbnail.width, height: SwitcherLayout.labelHeight - 6)
        }
        .padding(SwitcherLayout.cellInset)
        .frame(width: layout.cell.width, height: layout.cell.height)
        .background(shape.fill(selected ? Color.primary.opacity(0.16) : Color.clear))
        .overlay(shape.strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 3))
        .contentShape(shape)
    }

    /// A small badge for windows that are not simply visible on this Space.
    private var marker: String? {
        if window.isMinimized { return "minus" }
        if window.isAppHidden { return "eye.slash" }
        if window.isFullscreen { return "arrow.up.left.and.arrow.down.right" }
        if !window.isOnCurrentSpace { return "rectangle.on.rectangle" }
        return nil
    }
}
