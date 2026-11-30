import SwiftUI
import AppKit

/// Renders the small subset of Markdown used in release notes.
struct MarkdownView: View {
    let blocks: [MarkdownBlock]

    init(_ text: String) {
        blocks = MarkdownBlocks.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let text):
                    Text(Self.inline(text))
                        .font(.system(size: level == 1 ? 17 : (level == 2 ? 15 : 13), weight: .semibold))
                        .padding(.top, level <= 2 ? 8 : 4)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•").foregroundStyle(.secondary)
                        Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
                    }
                case .paragraph(let text):
                    Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.system(size: 13))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

private struct AppBadge: View {
    /// Read straight from the app's icon file, which never waits on the system icon service.
    private static let image: NSImage = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let image = NSImage(contentsOf: url) {
            return image
        }
        return NSImage(size: NSSize(width: 56, height: 56))
    }()

    var body: some View {
        Image(nsImage: Self.image)
            .resizable()
            .frame(width: 56, height: 56)
    }
}

/// The popup that announces an update and installs it.
struct UpdateView: View {
    @ObservedObject var controller: UpdateController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                AppBadge()
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }

            if let info = controller.info {
                Text("What's New").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                ScrollView {
                    MarkdownView(info.notes.isEmpty ? "No release notes were published for this version." : info.notes)
                        .padding(12)
                }
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
            } else {
                Spacer()
            }

            status

            HStack {
                if controller.info != nil, !controller.phase.isBusy {
                    Button("Skip This Version") { controller.skipThisVersion() }
                }
                Spacer()
                if case .failed = controller.phase {
                    Button("Open Download Page") { controller.openDownloadPage() }
                }
                if controller.info != nil {
                    Button("Later") { controller.remindLater() }
                        .disabled(controller.phase.isBusy)
                    Button("Install and Restart") { controller.install() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(controller.phase.isBusy)
                } else {
                    Button("OK") { controller.remindLater() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 520, height: 440)
    }

    private var title: String {
        if let info = controller.info { return "Tribar \(info.version) is available" }
        if case .checking = controller.phase { return "Checking for updates…" }
        return "Tribar is up to date"
    }

    private var subtitle: String {
        if controller.info != nil {
            return "You have \(AppInfo.version). Installing takes a few seconds and restarts Tribar."
        }
        return "You have \(AppInfo.version)."
    }

    @ViewBuilder
    private var status: some View {
        switch controller.phase {
        case .downloading(let fraction):
            ProgressView(value: fraction) { Text("Downloading… \(Int(fraction * 100))%").font(.system(size: 12)) }
        case .verifying:
            ProgressView { Text("Checking the download…").font(.system(size: 12)) }.progressViewStyle(.linear)
        case .installing:
            ProgressView { Text("Installing and restarting…").font(.system(size: 12)) }.progressViewStyle(.linear)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }
}

/// The What's New page: release notes for the running version, then earlier ones.
struct WhatsNewView: View {
    let version: String
    let notes: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                AppBadge()
                VStack(alignment: .leading, spacing: 4) {
                    Text("What's New in Tribar").font(.system(size: 16, weight: .semibold))
                    Text("You are running version \(version).").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            ScrollView {
                MarkdownView(text).padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
            HStack {
                Spacer()
                Button("Done") { NSApp.keyWindow?.close() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 480)
    }

    private var text: String {
        if notes.isEmpty { return "Release notes are not available in this build." }
        // Drop the file's title line; the window already has one.
        let lines = notes.components(separatedBy: "\n")
        return lines.drop { $0.hasPrefix("# ") || $0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
    }
}
