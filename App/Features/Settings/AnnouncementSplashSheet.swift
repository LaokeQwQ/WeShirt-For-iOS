import SwiftUI
import WeShirtCore

/// Full-screen announcement splash sheet shown on launch for unread announcement versions.
/// Supports Markdown text and safe HTTPS images, with bottom-left "退出" and bottom-right "不再提醒并退出".
public struct AnnouncementSplashSheet: View {
    private let store: AppStore
    private let announcement: AnnouncementItem
    @Environment(\.dismiss) private var dismiss
    @State private var isDismissing = false

    public init(store: AppStore, announcement: AnnouncementItem) {
        self.store = store
        self.announcement = announcement
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(announcement.title)
                        .font(.title3.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)

                    if let updatedAt = announcement.updatedAt {
                        Text("更新于 \(updatedAt.formatted(date: .abbreviated, time: .shortened)) · 版本 \(announcement.version)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    ForEach(Array(parsedBlocks.enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .markdown(let text):
                            if let attributed = try? AttributedString(
                                markdown: text,
                                options: AttributedString.MarkdownParsingOptions(
                                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                                )
                            ) {
                                Text(attributed)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Text(text)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        case .image(let alt, let url):
                            VStack(alignment: .leading, spacing: 4) {
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image
                                            .resizable()
                                            .scaledToFit()
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    case .failure:
                                        Label("图片加载失败", systemImage: "photo")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    case .empty:
                                        ProgressView()
                                            .frame(maxWidth: .infinity, minHeight: 80)
                                    @unknown default:
                                        EmptyView()
                                    }
                                }
                                if !alt.isEmpty {
                                    Text(alt)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("站点公告")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        Task {
                            isDismissing = true
                            await store.dismissSplashAnnouncement(neverAgain: false)
                            dismiss()
                        }
                    } label: {
                        Text("退出")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isDismissing)

                    Button {
                        Task {
                            isDismissing = true
                            await store.dismissSplashAnnouncement(neverAgain: true)
                            dismiss()
                        }
                    } label: {
                        Text("不再提醒并退出")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isDismissing)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.bar)
            }
        }
        .interactiveDismissDisabled(isDismissing)
    }

    private enum ContentBlock {
        case markdown(String)
        case image(alt: String, url: URL)
    }

    private var parsedBlocks: [ContentBlock] {
        var result: [ContentBlock] = []
        var textBuffer: [String] = []
        let lines = announcement.markdown.components(separatedBy: .newlines)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let imageMatch = parseSafeMarkdownImage(trimmed) {
                if !textBuffer.isEmpty {
                    result.append(.markdown(textBuffer.joined(separator: "\n")))
                    textBuffer.removeAll()
                }
                result.append(.image(alt: imageMatch.alt, url: imageMatch.url))
            } else {
                textBuffer.append(line)
            }
        }
        if !textBuffer.isEmpty {
            result.append(.markdown(textBuffer.joined(separator: "\n")))
        }
        return result
    }

    /// Parses standalone `![alt](https://...)` markdown image lines, strictly rejecting non-HTTPS schemes.
    private func parseSafeMarkdownImage(_ line: String) -> (alt: String, url: URL)? {
        guard line.hasPrefix("!["),
              let midRange = line.range(of: "]("),
              line.hasSuffix(")") else {
            return nil
        }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<midRange.lowerBound])
        let urlString = String(line[midRange.upperBound..<line.index(before: line.endIndex)])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlString),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
            return nil
        }
        return (alt, url)
    }
}
