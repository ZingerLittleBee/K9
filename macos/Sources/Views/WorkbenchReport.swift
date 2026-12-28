import SwiftUI

struct WorkbenchReportText: Hashable {
    let headline: String?
    let body: String
    let summary: String

    private static let headlineWidth = 60.0
    private static let blockPrefixes = ["- ", "* ", "+ ", "> ", "|", "```", "---"]

    init(_ markdown: String) {
        let lines = markdown.components(separatedBy: "\n")
        guard let index = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            headline = nil
            body = markdown
            summary = ""
            return
        }
        let line = lines[index].trimmingCharacters(in: .whitespaces)
        let heading = line.hasPrefix("#")
            ? String(line.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
            : line
        let startsBlock = Self.blockPrefixes.contains { line.hasPrefix($0) }
            || line.prefix(while: \.isNumber).count > 0 && line.drop(while: \.isNumber).hasPrefix(". ")
        let sentence = Self.firstSentence(of: heading)
        let title = Self.withoutTrailingColon(Self.unwrapped(sentence.text))
        summary = title
        guard !startsBlock, !title.isEmpty, Self.width(of: title) <= Self.headlineWidth, Self.isBalanced(title) else {
            headline = nil
            body = markdown
            return
        }
        headline = title
        let rest = lines[(index + 1)...].joined(separator: "\n")
        body = (sentence.rest.isEmpty ? rest : "\(sentence.rest)\n\(rest)")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstSentence(of line: String) -> (text: String, rest: String) {
        var isInCode = false
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            let next = line.index(after: index)
            if character == "`" {
                isInCode.toggle()
            } else if !isInCode {
                let endsWide = "。！？".contains(character)
                let endsNarrow = ".!?".contains(character) && (next == line.endIndex || line[next] == " ")
                if endsWide || endsNarrow {
                    var end = next
                    while end < line.endIndex, "*”」』）)".contains(line[end]) {
                        end = line.index(after: end)
                    }
                    let text = character == "。" || character == "."
                        ? String(line[..<index]) + line[next..<end]
                        : String(line[..<end])
                    return (text, line[end...].trimmingCharacters(in: .whitespaces))
                }
            }
            index = next
        }
        return (line, "")
    }

    private static func unwrapped(_ text: String) -> String {
        guard text.count > 4, text.hasPrefix("**"), text.hasSuffix("**") else { return text }
        let inner = String(text.dropFirst(2).dropLast(2))
        return inner.contains("**") ? text : inner
    }

    private static func withoutTrailingColon(_ text: String) -> String {
        guard let last = text.last, last == "：" || last == ":" else { return text }
        return String(text.dropLast())
    }

    private static func isBalanced(_ text: String) -> Bool {
        text.components(separatedBy: "**").count % 2 == 1 && text.filter { $0 == "`" }.count % 2 == 0
    }

    private static func width(of text: String) -> Double {
        text.unicodeScalars.reduce(0) { total, scalar in
            scalar == "*" || scalar == "`" ? total : total + (scalar.value >= 0x2E80 ? 1 : 0.55)
        }
    }

    static func inline(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
}

struct WorkbenchTaskPill: View {
    let task: TaskRecord
    var isOpen: Bool = false
    var showsStatus: Bool = false
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 4) {
                K9Octicon(name: task.kind.octiconName, size: 12)
                    .foregroundStyle(K9TextColor.secondary)
                Text(task.workbenchReferenceLabel)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                if showsStatus {
                    Image(systemName: task.workbenchStatusSymbolName)
                        .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                        .foregroundStyle(task.workbenchStatusTone.symbolColor)
                        .padding(.leading, 4)
                    Text(task.workbenchStatusText)
                        .font(.k9(.meta, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(fill)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(task.title)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private var fill: Color {
        if isOpen {
            return K9Surface.sidebarSelectedFill(colorScheme)
        }
        return isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme)
    }

    private var accessibilityText: String {
        [task.workbenchReferenceLabel, showsStatus ? task.workbenchStatusText : nil, task.title]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

struct WorkbenchTranscriptDivider: View {
    let text: String
    var showsLine: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsLine {
                line
            }
            Text(text)
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(showsLine ? K9TextColor.primary : K9TextColor.secondary)
                .monospacedDigit()
                .fixedSize()
            if showsLine {
                line
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(.isHeader)
    }

    private var line: some View {
        Rectangle()
            .fill(K9Surface.strongBorder(colorScheme))
            .frame(height: 0.5)
            .frame(maxWidth: .infinity)
    }
}
