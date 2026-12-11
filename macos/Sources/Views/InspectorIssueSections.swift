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
        task.isIssue && (task.issueBrief != nil || task.issueBody != nil)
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
            title: String(localized: "Issue Overview"),
            symbolName: "text.alignleft",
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
                        .font(K9Type.caption)
                        .foregroundStyle(K9TextColor.tertiary)
                    K9MarkdownBody(markdown: originalPost)
                } else {
                    Text(String(localized: "The reporter left no description."))
                        .font(K9Type.body)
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
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 14, height: 14, alignment: .center)
                Text(title)
                    .font(K9Type.captionSemibold)
            }
            .foregroundStyle(K9TextColor.secondary)
            content()
        }
    }

    private func prose(_ text: String) -> some View {
        Text(K9MarkdownBlock.inline(text))
            .font(K9Type.body)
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
                        .font(.system(size: 9.5, weight: .semibold))
                        .rotationEffect(.degrees(showsOriginal ? 90 : 0))
                        .frame(width: 12, height: 14, alignment: .center)
                    Text(String(localized: "Original Post"))
                        .font(K9Type.captionSemibold)
                    Text("@\(task.author)")
                        .font(K9Type.caption)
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
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(bulletColor)
                    Text(K9MarkdownBlock.inline(item))
                        .font(K9Type.body)
                        .lineSpacing(3)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

enum K9MarkdownBlock: Hashable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case listItem(marker: String, indent: Int, text: String)
    case quote(String)
    case code(String)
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
        var code: [String]? = nil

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

        for rawLine in text.components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    blocks.append(.code(code?.joined(separator: "\n") ?? ""))
                    code = nil
                } else {
                    code?.append(rawLine)
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                code = []
                continue
            }
            if trimmed.isEmpty {
                flush()
                continue
            }
            if let match = trimmed.firstMatch(of: /^(#{1,6})\s+(.+?)\s*#*$/) {
                flush()
                blocks.append(.heading(level: match.1.count, text: String(match.2)))
                continue
            }
            if trimmed.wholeMatch(of: /(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/) != nil {
                flush()
                blocks.append(.rule)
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
                continue
            }
            if let match = trimmed.firstMatch(of: /^>\s?(.*)$/) {
                if !paragraph.isEmpty {
                    flush()
                }
                quote.append(String(match.1))
                continue
            }
            if !quote.isEmpty {
                flush()
            }
            paragraph.append(trimmed)
        }
        if let code {
            blocks.append(.code(code.joined(separator: "\n")))
        }
        flush()
        return blocks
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
                .font(.system(size: level <= 1 ? 15 : (level == 2 ? 14 : 13), weight: .semibold))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        case .paragraph(let text):
            bodyText(text)
        case .listItem(let marker, let indent, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker)
                    .font(.system(size: 12.5, weight: .medium))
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
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let text):
            Text(text)
                .font(K9Type.code)
                .lineSpacing(2)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(K9Surface.inputFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                )
        case .rule:
            Divider()
        }
    }

    private func bodyText(_ text: String) -> some View {
        Text(K9MarkdownBlock.inline(text))
            .font(.system(size: 12.5))
            .lineSpacing(3)
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}
