import Foundation

/// A dotted version number such as 1.4.2. A leading "v" and any "-suffix" are ignored.
public struct AppVersion: Comparable, Equatable, CustomStringConvertible {
    public let parts: [Int]

    public init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        let core = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? text
        let pieces = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !pieces.isEmpty else { return nil }
        var parts: [Int] = []
        for piece in pieces {
            guard let number = Int(piece), number >= 0 else { return nil }
            parts.append(number)
        }
        while parts.count > 1, parts.last == 0 { parts.removeLast() }
        self.parts = parts
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }
}

/// The parts of a GitHub release that the updater reads.
public struct ReleaseFeed: Decodable, Equatable {
    public struct Asset: Decodable, Equatable {
        public var name: String
        public var browser_download_url: String
        public var size: Int?
        /// "sha256:<hex>", as GitHub reports it.
        public var digest: String?
    }

    public var tag_name: String
    public var body: String?
    public var draft: Bool?
    public var html_url: String?
    public var assets: [Asset]
}

/// An update that can be installed.
public struct UpdateInfo: Equatable {
    public var version: String
    public var notes: String
    public var downloadURL: URL
    public var size: Int?
    public var sha256: String?
    public var pageURL: URL?
}

/// Pure update rules, kept free of AppKit and networking so they can be unit tested.
public enum UpdateLogic {
    public static func parse(_ data: Data) throws -> ReleaseFeed {
        try JSONDecoder().decode(ReleaseFeed.self, from: data)
    }

    /// The update a release offers to someone running `current`, or nil when the release is
    /// not newer, is a draft, or carries no disk image.
    public static func update(from release: ReleaseFeed, current: String) -> UpdateInfo? {
        guard release.draft != true,
              let offered = AppVersion(release.tag_name),
              let running = AppVersion(current), offered > running,
              let asset = release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }),
              let url = URL(string: asset.browser_download_url) else { return nil }
        var sha256: String?
        if let digest = asset.digest?.lowercased(), digest.hasPrefix("sha256:") {
            sha256 = String(digest.dropFirst("sha256:".count))
        }
        var shown = release.tag_name.trimmingCharacters(in: .whitespacesAndNewlines)
        if shown.hasPrefix("v") || shown.hasPrefix("V") { shown.removeFirst() }
        return UpdateInfo(version: shown, notes: notes(fromBody: release.body ?? ""),
                          downloadURL: url, size: asset.size, sha256: sha256,
                          pageURL: release.html_url.flatMap(URL.init(string:)))
    }

    /// The What's New text of a release: everything above the first horizontal rule. The
    /// part below it holds install instructions for the download page.
    public static func notes(fromBody body: String) -> String {
        var kept: [String] = []
        for line in body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces) == "---" { break }
            kept.append(line)
        }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether an automatic check should interrupt the user with this update.
    public static func shouldOffer(_ info: UpdateInfo, skippedVersion: String?) -> Bool {
        guard let skippedVersion, let skipped = AppVersion(skippedVersion), let offered = AppVersion(info.version) else {
            return true
        }
        return offered > skipped
    }

    /// The section of a changelog under the "## <version>" heading, without the heading.
    public static func changelogSection(for version: String, in changelog: String) -> String? {
        guard let wanted = AppVersion(version) else { return nil }
        var collecting = false
        var lines: [String] = []
        for line in changelog.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                if collecting { break }
                let title = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                let first = title.split(separator: " ").first.map(String.init) ?? ""
                collecting = AppVersion(first) == wanted
                continue
            }
            if collecting { lines.append(line) }
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// The small subset of Markdown used in release notes.
public enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case bullet(String)
    case paragraph(String)
}

public enum MarkdownBlocks {
    public static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph.removeAll()
            }
        }
        for rawLine in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("#") {
                flush()
                let level = line.prefix { $0 == "#" }.count
                let title = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { blocks.append(.heading(level: min(level, 3), text: title)) }
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                blocks.append(.bullet(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
            } else if rawLine.hasPrefix("  "), case .bullet(let previous)? = blocks.last, paragraph.isEmpty {
                // An indented line continues the bullet above it.
                blocks[blocks.count - 1] = .bullet(previous + " " + line)
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }
}
