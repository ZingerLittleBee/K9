import AppKit
import SwiftUI

struct IssueOverviewCardView: View {
    let task: TaskRecord
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var isExpanded: Bool
    @State private var showsOriginal = false

    init(task: TaskRecord, defaultExpanded: Bool, reduceMotion: Bool = false) {
        self.task = task
        self.reduceMotion = reduceMotion
        _isExpanded = State(initialValue: defaultExpanded)
    }

    static func hasContent(for task: TaskRecord) -> Bool {
        (task.isIssue || task.isFeatureEval) && (task.issueBrief != nil || task.issueBody != nil)
    }

    private var brief: IssueBrief? { task.issueBrief }

    private var originalPost: String? {
        guard let body = task.issueBody?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else {
            return nil
        }
        return body
    }

    var body: some View {
        K9CollapsibleSectionCard(
            title: task.isFeatureEval ? String(localized: "Requirement Overview") : String(localized: "Issue Overview"),
            symbolName: task.isFeatureEval ? "lightbulb" : "text.alignleft",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                isExpanded.toggle()
            }
        ) {
            if brief != nil {
                K9MetaTag(text: String(localized: "AI Summary"), symbolName: "sparkles")
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                if let brief {
                    summarySections(brief)
                    if let originalPost {
                        originalDisclosure(originalPost)
                    }
                } else if let originalPost {
                    Text(String(localized: "No summary yet. Showing the original post."))
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                    K9MarkdownBody(markdown: originalPost)
                } else {
                    Text(String(localized: "The reporter left no description."))
                        .font(.k9(.body))
                        .foregroundStyle(K9TextColor.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func summarySections(_ brief: IssueBrief) -> some View {
        if !brief.request.isEmpty {
            section(
                title: task.kind == .issueBug ? String(localized: "Reported Problem") : String(localized: "Request"),
                symbolName: task.kind == .issueBug ? "ladybug" : "lightbulb"
            ) {
                prose(brief.request)
            }
        }
        if !brief.motivation.isEmpty {
            section(title: String(localized: "Why It Matters"), symbolName: "person.wave.2") {
                prose(brief.motivation)
            }
        }
        if !brief.keyPoints.isEmpty {
            section(title: String(localized: "Key Points"), symbolName: "list.bullet") {
                IssueBulletList(items: brief.keyPoints)
            }
        }
        if !brief.openQuestions.isEmpty && task.status != .needsDecision {
            section(title: String(localized: "Open Questions"), symbolName: "questionmark.circle") {
                IssueBulletList(items: brief.openQuestions)
            }
        }
    }

    private func section<Content: View>(
        title: String,
        symbolName: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: symbolName)
                    .font(.k9Icon(10.5, weight: .semibold))
                    .frame(width: 14, height: 14, alignment: .center)
                Text(title)
                    .font(.k9(.meta, weight: .semibold))
            }
            .foregroundStyle(K9TextColor.secondary)
            content()
        }
    }

    private func prose(_ text: String) -> some View {
        Text(K9MarkdownBlock.inline(text))
            .font(.k9(.body))
            .lineSpacing(3.5)
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func originalDisclosure(_ originalPost: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    showsOriginal.toggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.k9Icon(9.5, weight: .semibold))
                        .rotationEffect(.degrees(showsOriginal ? 90 : 0))
                        .frame(width: 12, height: 14, alignment: .center)
                    Text(String(localized: "Original Post"))
                        .font(.k9(.meta, weight: .semibold))
                    Text("@\(task.author)")
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .foregroundStyle(K9TextColor.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Original Post"))

            if showsOriginal {
                K9MarkdownBody(markdown: originalPost)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                    )
            }
        }
    }
}

struct IssueBulletList: View {
    let items: [String]
    var bulletColor: Color = K9TextColor.tertiary

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("•")
                        .font(.k9(.body, weight: .bold))
                        .foregroundStyle(bulletColor)
                    Text(K9MarkdownBlock.inline(item))
                        .font(.k9(.body))
                        .lineSpacing(3)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

enum K9MarkdownTableAlignment: Hashable {
    case leading
    case center
    case trailing

    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var alignment: Alignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

enum K9MarkdownBlock: Hashable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case listItem(marker: String, indent: Int, text: String)
    case quote(String)
    case code(language: String?, text: String)
    case table(headers: [String], alignments: [K9MarkdownTableAlignment], rows: [[String]])
    case rule

    static func parse(_ source: String) -> [K9MarkdownBlock] {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        text = text.replacingOccurrences(
            of: "<img[^>]*?src=[\"']([^\"']+)[\"'][^>]*>",
            with: "![]($1)",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(of: "!\\[\\]\\(([^)\\s]+)[^)]*\\)", with: "[image]($1)", options: .regularExpression)
        text = text.replacingOccurrences(of: "!\\[([^\\]]+)\\]\\(([^)\\s]+)[^)]*\\)", with: "[$1]($2)", options: .regularExpression)

        var blocks: [K9MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var codeLines: [String]? = nil
        var codeLanguage: String? = nil
        var codeFenceChar: Character = "`"
        var codeFenceLength = 3

        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph = []
            }
            if !quote.isEmpty {
                blocks.append(.quote(quote.joined(separator: "\n")))
                quote = []
            }
        }

        let lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let rawLine = lines[index]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if codeLines != nil {
                let closingCount = trimmed.prefix(while: { $0 == codeFenceChar }).count
                let rest = trimmed.dropFirst(closingCount).trimmingCharacters(in: .whitespaces)
                if closingCount >= codeFenceLength && rest.isEmpty {
                    blocks.append(.code(language: codeLanguage, text: codeLines?.joined(separator: "\n") ?? ""))
                    codeLines = nil
                    codeLanguage = nil
                } else {
                    codeLines?.append(rawLine)
                }
                index += 1
                continue
            }
            if let fence = parseFenceStart(trimmed) {
                flush()
                codeFenceChar = fence.char
                codeFenceLength = fence.length
                codeLanguage = fence.language
                codeLines = []
                index += 1
                continue
            }
            if trimmed.isEmpty {
                flush()
                index += 1
                continue
            }
            if index + 1 < lines.count,
               let table = parseTable(lines: lines, startIndex: index)
            {
                flush()
                blocks.append(.table(headers: table.headers, alignments: table.alignments, rows: table.rows))
                index = table.nextIndex
                continue
            }
            if let match = trimmed.firstMatch(of: /^(#{1,6})\s+(.+?)\s*#*$/) {
                flush()
                blocks.append(.heading(level: match.1.count, text: String(match.2)))
                index += 1
                continue
            }
            if trimmed.wholeMatch(of: /(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/) != nil {
                flush()
                blocks.append(.rule)
                index += 1
                continue
            }
            if let match = rawLine.firstMatch(of: /^(\s*)([-*+]|\d+[.)])\s+(.*)$/) {
                flush()
                let indent = min(4, match.1.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2)
                var marker = match.2.first?.isNumber == true ? String(match.2) : "•"
                var content = String(match.3)
                if let task = content.firstMatch(of: /^\[([ xX])\]\s+(.*)$/) {
                    marker = task.1 == " " ? "☐" : "☑"
                    content = String(task.2)
                }
                blocks.append(.listItem(marker: marker, indent: indent, text: content))
                index += 1
                continue
            }
            if let match = trimmed.firstMatch(of: /^>\s?(.*)$/) {
                if !paragraph.isEmpty {
                    flush()
                }
                quote.append(String(match.1))
                index += 1
                continue
            }
            if !quote.isEmpty {
                flush()
            }
            paragraph.append(trimmed)
            index += 1
        }
        if let codeLines {
            blocks.append(.code(language: codeLanguage, text: codeLines.joined(separator: "\n")))
        }
        flush()
        return blocks
    }

    private static func parseFenceStart(_ trimmed: String) -> (char: Character, length: Int, language: String?)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let length = trimmed.prefix(while: { $0 == first }).count
        guard length >= 3 else { return nil }
        let info = trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces)
        if first == "`" && info.contains("`") {
            return nil
        }
        let rawLanguage = info.split(whereSeparator: \.isWhitespace).first.map(String.init)
        let language = rawLanguage?.isEmpty == false ? rawLanguage : nil
        return (first, length, language)
    }

    private static func splitTableCells(_ line: String) -> [String]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return nil }
        var body = trimmed
        if body.hasPrefix("|") {
            body.removeFirst()
        }
        if body.hasSuffix("|") && !body.hasSuffix("\\|") {
            body.removeLast()
        }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in body {
            if escaped {
                if ch == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped {
            current.append("\\")
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func parseTable(
        lines: [String],
        startIndex: Int
    ) -> (headers: [String], alignments: [K9MarkdownTableAlignment], rows: [[String]], nextIndex: Int)? {
        guard let headers = splitTableCells(lines[startIndex]), !headers.isEmpty else { return nil }
        guard let delimiterCells = splitTableCells(lines[startIndex + 1]),
              delimiterCells.count == headers.count
        else { return nil }
        if headers.count == 1 {
            let trimmedHeader = lines[startIndex].trimmingCharacters(in: .whitespaces)
            guard trimmedHeader.hasPrefix("|") || trimmedHeader.hasSuffix("|") else { return nil }
        }
        var alignments: [K9MarkdownTableAlignment] = []
        for cell in delimiterCells {
            let clean = cell.trimmingCharacters(in: .whitespaces)
            guard clean.wholeMatch(of: /^:?-{1,}:?$/) != nil else { return nil }
            let startsColon = clean.hasPrefix(":")
            let endsColon = clean.hasSuffix(":")
            if startsColon && endsColon {
                alignments.append(.center)
            } else if endsColon {
                alignments.append(.trailing)
            } else {
                alignments.append(.leading)
            }
        }
        var rows: [[String]] = []
        var cursor = startIndex + 2
        while cursor < lines.count {
            let candidate = lines[cursor]
            let trimmed = candidate.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty
                || parseFenceStart(trimmed) != nil
                || trimmed.hasPrefix("#")
                || trimmed.hasPrefix(">")
            {
                break
            }
            guard let rawRow = splitTableCells(candidate) else { break }
            var normalized = Array(rawRow.prefix(headers.count))
            while normalized.count < headers.count {
                normalized.append("")
            }
            rows.append(normalized)
            cursor += 1
        }
        return (headers, alignments, rows, cursor)
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

struct K9MarkdownBody: View {
    private let blocks: [K9MarkdownBlock]
    @Environment(\.colorScheme) private var colorScheme

    init(markdown: String) {
        blocks = K9MarkdownBlock.parse(markdown)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: K9MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(K9MarkdownBlock.inline(text))
                .font(.k9(level <= 1 ? .title : (level == 2 ? .headline : .body), weight: .semibold))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        case .paragraph(let text):
            bodyText(text)
        case .listItem(let marker, let indent, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .font(.k9(.body, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(minWidth: 14, alignment: .trailing)
                bodyText(text)
            }
            .padding(.leading, CGFloat(indent) * 16)
        case .quote(let text):
            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(K9Surface.strongBorder(colorScheme))
                    .frame(width: 2.5)
                Text(K9MarkdownBlock.inline(text))
                    .font(.k9(.body))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let language, let text):
            K9MarkdownCodeBlockView(language: language, code: text)
        case .table(let headers, let alignments, let rows):
            K9MarkdownTableView(headers: headers, alignments: alignments, rows: rows)
        case .rule:
            Divider()
        }
    }

    private func bodyText(_ text: String) -> some View {
        Text(K9MarkdownBlock.inline(text))
            .font(.k9(.body))
            .lineSpacing(3)
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct K9MarkdownCodeBlockView: View {
    let language: String?
    let code: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var copied = false

    private var displayLanguage: String {
        if let language, !language.isEmpty {
            return language
        }
        return String(localized: "Code")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Text(displayLanguage)
                    .font(.k9(.micro, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button {
                    copyCode()
                } label: {
                    HStack(alignment: .center, spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.k9Icon(9.5, weight: .semibold))
                        Text(copied ? String(localized: "Copied") : String(localized: "Copy"))
                            .font(.k9(.meta, weight: .medium))
                    }
                    .foregroundStyle(copied ? K9Hue.green.symbolColor : K9TextColor.secondary)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "Copy code"))
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(K9Surface.cardHeaderFill(colorScheme))

            Rectangle()
                .fill(K9Surface.hairlineBorder(colorScheme))
                .frame(height: 0.5)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .lineSpacing(2.5)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(K9Surface.inputFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
    }

    private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        withAnimation(K9Motion.hoverEase) {
            copied = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(K9Motion.hoverEase) {
                copied = false
            }
        }
    }
}

private struct K9MarkdownTableView: View {
    let headers: [String]
    let alignments: [K9MarkdownTableAlignment]
    let rows: [[String]]

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { colIndex, header in
                        let colAlign = alignments.indices.contains(colIndex) ? alignments[colIndex] : .leading
                        Text(K9MarkdownBlock.inline(header))
                            .font(.k9(.caption, weight: .semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(colAlign.textAlignment)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(minWidth: 64, maxWidth: 280, alignment: colAlign.alignment)
                            .gridColumnAlignment(colAlign.horizontalAlignment)
                    }
                }
                .background(K9Surface.cardHeaderFill(colorScheme))

                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    Rectangle()
                        .fill(K9Surface.hairlineBorder(colorScheme))
                        .frame(height: 0.5)
                        .gridCellUnsizedAxes(.horizontal)

                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { colIndex, cell in
                            let colAlign = alignments.indices.contains(colIndex) ? alignments[colIndex] : .leading
                            Text(K9MarkdownBlock.inline(cell))
                                .font(.k9(.caption))
                                .lineSpacing(2)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(colAlign.textAlignment)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(minWidth: 64, maxWidth: 280, alignment: colAlign.alignment)
                        }
                    }
                    .background(rowIndex % 2 == 1 ? K9Surface.subtleFill(colorScheme).opacity(0.55) : Color.clear)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
    }
}
