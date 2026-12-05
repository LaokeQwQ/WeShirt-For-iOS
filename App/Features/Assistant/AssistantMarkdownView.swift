import SwiftUI

/// Native SwiftUI Markdown renderer for AI Assistant responses.
/// Supports headings, bullet/ordered lists, fenced code blocks, tables, blockquotes,
/// horizontal rules, and inline formatting without a copy button.
struct AssistantMarkdownView: View {
    let markdown: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MarkdownBlockParser.parse(markdown).enumerated()), id: \.offset) { _, block in
                renderBlock(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func renderBlock(_ block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(level, text):
            inlineText(text)
                .font(headingFont(level))
                .foregroundStyle(.primary)
                .padding(.top, level <= 2 ? 4 : 2)

        case let .paragraph(text):
            inlineText(text)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

        case let .bulletList(items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(theme.accent)
                        inlineText(item)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

        case let .orderedList(items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .top, spacing: 6) {
                        Text("\(idx + 1).")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .frame(minWidth: 18, alignment: .trailing)
                        inlineText(item)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

        case let .blockquote(text):
            HStack(alignment: .top, spacing: 10) {
                Capsule()
                    .fill(theme.accent.opacity(0.65))
                    .frame(width: 3)
                inlineText(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

        case let .codeBlock(language, code):
            VStack(alignment: .leading, spacing: 4) {
                if !language.isEmpty {
                    Text(language)
                        .font(.caption2.monospaced().weight(.medium))
                        .foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.caption.monospaced())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: true, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )

        case let .table(headers, rows):
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(Array(headers.enumerated()), id: \.offset) { colIndex, cell in
                            inlineText(cell)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(minWidth: 76, alignment: .leading)
                            if colIndex < headers.count - 1 {
                                Divider()
                            }
                        }
                    }
                    .background(theme.accentSoftSurface)

                    ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                        Divider()
                        HStack(spacing: 0) {
                            ForEach(Array(headers.indices), id: \.self) { colIndex in
                                let value = colIndex < row.count ? row[colIndex] : ""
                                inlineText(value)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .frame(minWidth: 76, alignment: .leading)
                                if colIndex < headers.count - 1 {
                                    Divider()
                                }
                            }
                        }
                        .background(rowIndex.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.025))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

        case .divider:
            Divider()
                .padding(.vertical, 2)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .headline.weight(.bold)
        case 2: .subheadline.weight(.bold)
        default: .subheadline.weight(.semibold)
        }
    }

    private func inlineText(_ raw: String) -> Text {
        let sanitized = sanitizeUnsupportedLinks(raw)
        if let attributed = try? AttributedString(
            markdown: sanitized,
            options: AttributedString.MarkdownParsingOptions(
                allowsExtendedAttributes: false,
                interpretedSyntax: .inlineOnlyPreservingWhitespace,
                failurePolicy: .returnPartiallyParsedIfPossible
            )
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }

    /// Strips non-HTTPS markdown links so only safe HTTPS targets remain clickable.
    private func sanitizeUnsupportedLinks(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\(([^)]+)\)"#) else {
            return text
        }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var output = text
        for match in matches.reversed() {
            guard match.numberOfRanges == 3 else { continue }
            let label = ns.substring(with: match.range(at: 1))
            let target = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !target.lowercased().hasPrefix("https://") {
                if let range = Range(match.range, in: output) {
                    output.replaceSubrange(range, with: label)
                }
            }
        }
        return output
    }
}

private enum MarkdownBlock: Sendable {
    case heading(Int, String)
    case paragraph(String)
    case bulletList([String])
    case orderedList([String])
    case blockquote(String)
    case codeBlock(String, String)
    case table([String], [[String]])
    case divider
}

private enum MarkdownBlockParser {
    static func parse(_ source: String) -> [MarkdownBlock] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [MarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                index += 1
                continue
            }

            // Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                index += 1
                var codeLines: [String] = []
                while index < lines.count {
                    if lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        index += 1
                        break
                    }
                    codeLines.append(lines[index])
                    index += 1
                }
                blocks.append(.codeBlock(lang, codeLines.joined(separator: "\n")))
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.divider)
                index += 1
                continue
            }

            // Heading (# .. ####)
            if let heading = parseHeading(trimmed) {
                blocks.append(heading)
                index += 1
                continue
            }

            // Markdown table
            if index + 1 < lines.count,
               trimmed.contains("|"),
               isTableSeparator(lines[index + 1]) {
                let headers = splitTableRow(trimmed)
                index += 2
                var rows: [[String]] = []
                while index < lines.count {
                    let rowLine = lines[index].trimmingCharacters(in: .whitespaces)
                    if rowLine.isEmpty || !rowLine.contains("|") {
                        break
                    }
                    rows.append(splitTableRow(rowLine))
                    index += 1
                }
                if !headers.isEmpty {
                    blocks.append(.table(headers, rows))
                    continue
                }
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }
                    var content = String(candidate.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    index += 1
                }
                blocks.append(.blockquote(quoteLines.joined(separator: "\n")))
                continue
            }

            // Bullet list
            if isBulletItem(trimmed) {
                var items: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard let text = extractBulletItem(candidate) else { break }
                    items.append(text)
                    index += 1
                }
                blocks.append(.bulletList(items))
                continue
            }

            // Ordered list
            if extractOrderedItem(trimmed) != nil {
                var items: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard let text = extractOrderedItem(candidate) else { break }
                    items.append(text)
                    index += 1
                }
                blocks.append(.orderedList(items))
                continue
            }

            // Paragraph
            var paraLines: [String] = []
            while index < lines.count {
                let current = lines[index]
                let currentTrimmed = current.trimmingCharacters(in: .whitespaces)
                if currentTrimmed.isEmpty
                    || currentTrimmed.hasPrefix("```")
                    || currentTrimmed.hasPrefix(">")
                    || currentTrimmed == "---"
                    || parseHeading(currentTrimmed) != nil
                    || isBulletItem(currentTrimmed)
                    || extractOrderedItem(currentTrimmed) != nil {
                    break
                }
                if index + 1 < lines.count,
                   currentTrimmed.contains("|"),
                   isTableSeparator(lines[index + 1]) {
                    break
                }
                paraLines.append(current)
                index += 1
            }
            if !paraLines.isEmpty {
                blocks.append(.paragraph(paraLines.joined(separator: "\n")))
            } else {
                index += 1
            }
        }

        return blocks
    }

    private static func parseHeading(_ line: String) -> MarkdownBlock? {
        var hashes = 0
        for ch in line {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard hashes >= 1, hashes <= 4 else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : .heading(hashes, title)
    }

    private static func isBulletItem(_ line: String) -> Bool {
        extractBulletItem(line) != nil
    }

    private static func extractBulletItem(_ line: String) -> String? {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func extractOrderedItem(_ line: String) -> String? {
        var idx = line.startIndex
        var digits = 0
        while idx < line.endIndex, line[idx].isNumber {
            digits += 1
            idx = line.index(after: idx)
        }
        guard digits > 0, idx < line.endIndex, line[idx] == "." else { return nil }
        let next = line.index(after: idx)
        guard next < line.endIndex, line[next] == " " else { return nil }
        return String(line[line.index(after: next)...]).trimmingCharacters(in: .whitespaces)
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|"), trimmed.contains("-") else { return false }
        let cells = splitTableRow(trimmed)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let cleaned = cell.trimmingCharacters(in: .whitespaces)
            return !cleaned.isEmpty && cleaned.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
