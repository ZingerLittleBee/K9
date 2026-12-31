import SwiftUI

struct IssueOverviewCardView: View {
    let task: TaskRecord
    let defaultExpanded: Bool
    var reduceMotion: Bool = false
    @K9StoredExpansion("k9.inspector.issueOverviewExpanded.unprocessed") private var isUnprocessedExpanded = true
    @K9StoredExpansion("k9.inspector.issueOverviewExpanded") private var isProcessedExpanded = false
    @State private var showsOriginal = false

    private var isExpanded: Bool {
        defaultExpanded ? isUnprocessedExpanded : isProcessedExpanded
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
        K9CollapsibleSection(
            title: task.isFeatureEval ? String(localized: "Requirement Overview") : String(localized: "Issue Overview"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                if defaultExpanded {
                    isUnprocessedExpanded.toggle()
                } else {
                    isProcessedExpanded.toggle()
                }
            }
        ) {
            if brief != nil {
                K9MetaTag(text: String(localized: "AI Summary"), symbolName: "sparkles")
            }
        } content: {
            if brief == nil, originalPost == nil {
                K9EmptyRow(String(localized: "The reporter left no description."))
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    if let brief {
                        summarySections(brief)
                        if let originalPost {
                            originalDisclosure(originalPost)
                        }
                    } else if let originalPost {
                        Text(String(localized: "No summary yet. Showing the original post."))
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                        K9MarkdownBody(markdown: originalPost)
                    }
                }
                .padding(K9Layout.cardInset)
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: task.id) { _, _ in
            showsOriginal = false
        }
    }

    @ViewBuilder
    private func summarySections(_ brief: IssueBrief) -> some View {
        if !brief.request.isEmpty {
            K9LabeledRow(title: task.kind == .issueBug ? String(localized: "Reported Problem") : String(localized: "Request")) {
                prose(brief.request)
            }
        }
        if !brief.motivation.isEmpty {
            K9LabeledRow(title: String(localized: "Why It Matters")) {
                prose(brief.motivation)
            }
        }
        if !brief.keyPoints.isEmpty {
            K9LabeledRow(title: String(localized: "Key Points")) {
                IssueBulletList(items: brief.keyPoints)
            }
        }
        if !brief.openQuestions.isEmpty && task.status != .needsDecision && task.step != .confirmFix {
            K9LabeledRow(title: String(localized: "Open Questions")) {
                IssueBulletList(items: brief.openQuestions)
            }
        }
    }

    private func prose(_ text: String) -> some View {
        Text(K9MarkdownBlock.inline(text))
            .font(.k9(.body))
            .lineSpacing(3)
            .foregroundStyle(K9TextColor.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func originalDisclosure(_ originalPost: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                K9DisclosureButton(title: String(localized: "Original Post"), isExpanded: showsOriginal) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsOriginal.toggle()
                    }
                }
                if !task.author.isEmpty {
                    K9AvatarView(login: task.author, size: 16)
                    Text(verbatim: task.author)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
            }

            if showsOriginal {
                K9MarkdownBody(markdown: originalPost)
                    .padding(K9Layout.wellInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .k9WellSurface()
            }
        }
    }
}

struct IssueBulletList: View {
    let items: [String]
    var isVerified: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    marker
                        .frame(width: K9TextScale.shared.scaled(10), alignment: .leading)
                        .accessibilityHidden(true)
                    Text(K9MarkdownBlock.inline(item))
                        .font(.k9(.body))
                        .lineSpacing(3)
                        .foregroundStyle(K9TextColor.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var marker: some View {
        if isVerified {
            Image(systemName: "checkmark")
                .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                .foregroundStyle(K9Hue.green.symbolColor)
        } else {
            Text(verbatim: "•")
                .font(.k9(.body))
                .foregroundStyle(K9TextColor.tertiary)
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

private final class K9ParsedMarkdownBox: NSObject {
    let blocks: [K9MarkdownBlock]

    init(_ blocks: [K9MarkdownBlock]) {
        self.blocks = blocks
    }
}

private final class K9InlineMarkdownBox: NSObject {
    let attributed: AttributedString

    init(_ attributed: AttributedString) {
        self.attributed = attributed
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

    private static let blocksCache: NSCache<NSString, K9ParsedMarkdownBox> = {
        let cache = NSCache<NSString, K9ParsedMarkdownBox>()
        cache.countLimit = 256
        return cache
    }()

    private static let inlineCache: NSCache<NSString, K9InlineMarkdownBox> = {
        let cache = NSCache<NSString, K9InlineMarkdownBox>()
        cache.countLimit = 1024
        return cache
    }()

    private static let htmlCommentRegex = try? NSRegularExpression(pattern: "<!--[\\s\\S]*?-->")
    private static let htmlImgRegex = try? NSRegularExpression(pattern: "<img[^>]*?src=[\"']([^\"']+)[\"'][^>]*>", options: [.caseInsensitive])
    private static let emptyAltImageRegex = try? NSRegularExpression(pattern: "!\\[\\]\\(([^)\\s]+)[^)]*\\)")
    private static let namedImageRegex = try? NSRegularExpression(pattern: "!\\[([^\\]]+)\\]\\(([^)\\s]+)[^)]*\\)")
    private static let headingRegex = try? NSRegularExpression(pattern: "^(#{1,6})\\s+(.+?)\\s*#*$")
    private static let ruleRegex = try? NSRegularExpression(pattern: "^((?:-\\s*){3,}|(?:\\*\\s*){3,}|(?:_\\s*){3,})$")
    private static let listItemRegex = try? NSRegularExpression(pattern: "^(\\s*)([-*+]|\\d+[.)])\\s+(.*)$")
    private static let taskItemRegex = try? NSRegularExpression(pattern: "^\\[([ xX])\\]\\s+(.*)$")
    private static let quoteRegex = try? NSRegularExpression(pattern: "^>\\s?(.*)$")
    private static let tableDelimiterRegex = try? NSRegularExpression(pattern: "^:?-{1,}:?$")

    private static let inlineMarkdownTriggers = CharacterSet(charactersIn: "*_`~[\\<")
    private static let inlineOptions = AttributedString.MarkdownParsingOptions(
        interpretedSyntax: .inlineOnlyPreservingWhitespace,
        failurePolicy: .returnPartiallyParsedIfPossible
    )

    private static func replacing(_ regex: NSRegularExpression?, in text: String, template: String) -> String {
        guard let regex else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    private static func firstMatch(_ regex: NSRegularExpression?, in text: String) -> NSTextCheckingResult? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range)
    }

    private static func capture(_ match: NSTextCheckingResult, at index: Int, in text: String) -> Substring? {
        guard let range = Range(match.range(at: index), in: text) else { return nil }
        return text[range]
    }

    static func parse(_ source: String) -> [K9MarkdownBlock] {
        let cacheKey = source as NSString
        if let cached = blocksCache.object(forKey: cacheKey) {
            return cached.blocks
        }

        var text = source.contains("\r\n") ? source.replacingOccurrences(of: "\r\n", with: "\n") : source
        if text.contains("<!--") {
            text = replacing(htmlCommentRegex, in: text, template: "")
        }
        if text.range(of: "<img", options: .caseInsensitive) != nil {
            text = replacing(htmlImgRegex, in: text, template: "![]($1)")
        }
        if text.contains("![") {
            text = replacing(emptyAltImageRegex, in: text, template: "[image]($1)")
            text = replacing(namedImageRegex, in: text, template: "[$1]($2)")
        }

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
               trimmed.contains("|"),
               let table = parseTable(lines: lines, startIndex: index)
            {
                flush()
                blocks.append(.table(headers: table.headers, alignments: table.alignments, rows: table.rows))
                index = table.nextIndex
                continue
            }
            if trimmed.hasPrefix("#"),
               let match = firstMatch(headingRegex, in: trimmed),
               let hashes = capture(match, at: 1, in: trimmed),
               let headingText = capture(match, at: 2, in: trimmed)
            {
                flush()
                blocks.append(.heading(level: hashes.count, text: String(headingText)))
                index += 1
                continue
            }
            if (trimmed.hasPrefix("-") || trimmed.hasPrefix("*") || trimmed.hasPrefix("_")),
               firstMatch(ruleRegex, in: trimmed) != nil
            {
                flush()
                blocks.append(.rule)
                index += 1
                continue
            }
            if let match = firstMatch(listItemRegex, in: rawLine),
               let indentRaw = capture(match, at: 1, in: rawLine),
               let markerRaw = capture(match, at: 2, in: rawLine),
               let contentRaw = capture(match, at: 3, in: rawLine)
            {
                flush()
                let indent = min(4, indentRaw.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) } / 2)
                var marker = markerRaw.first?.isNumber == true ? String(markerRaw) : "•"
                var content = String(contentRaw)
                if content.hasPrefix("["),
                   let task = firstMatch(taskItemRegex, in: content),
                   let check = capture(task, at: 1, in: content),
                   let rest = capture(task, at: 2, in: content)
                {
                    marker = check == " " ? "☐" : "☑"
                    content = String(rest)
                }
                blocks.append(.listItem(marker: marker, indent: indent, text: content))
                index += 1
                continue
            }
            if trimmed.hasPrefix(">"),
               let match = firstMatch(quoteRegex, in: trimmed),
               let quoted = capture(match, at: 1, in: trimmed)
            {
                if !paragraph.isEmpty {
                    flush()
                }
                quote.append(String(quoted))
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
        blocksCache.setObject(K9ParsedMarkdownBox(blocks), forKey: cacheKey)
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
            guard firstMatch(tableDelimiterRegex, in: clean) != nil else { return nil }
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
        guard text.rangeOfCharacter(from: inlineMarkdownTriggers) != nil || text.contains("://") else {
            return AttributedString(text)
        }
        let cacheKey = text as NSString
        if let cached = inlineCache.object(forKey: cacheKey) {
            return cached.attributed
        }
        let parsed = (try? AttributedString(markdown: text, options: inlineOptions)) ?? AttributedString(text)
        inlineCache.setObject(K9InlineMarkdownBox(parsed), forKey: cacheKey)
        return parsed
    }
}

private enum K9MarkdownRun: Hashable {
    case prose([K9MarkdownBlock])
    case code(language: String?, text: String)
    case table(headers: [String], alignments: [K9MarkdownTableAlignment], rows: [[String]])
    case rule

    static func group(_ blocks: [K9MarkdownBlock]) -> [K9MarkdownRun] {
        var runs: [K9MarkdownRun] = []
        var prose: [K9MarkdownBlock] = []

        func flushProse() {
            guard !prose.isEmpty else { return }
            runs.append(.prose(prose))
            prose = []
        }

        for block in blocks {
            switch block {
            case .heading, .paragraph, .listItem, .quote:
                prose.append(block)
            case .code(let language, let text):
                flushProse()
                runs.append(.code(language: language, text: text))
            case .table(let headers, let alignments, let rows):
                flushProse()
                runs.append(.table(headers: headers, alignments: alignments, rows: rows))
            case .rule:
                flushProse()
                runs.append(.rule)
            }
        }
        flushProse()
        return runs
    }
}

private extension K9MarkdownBlock {
    var isHeading: Bool {
        if case .heading = self { return true }
        return false
    }
}

struct K9MarkdownLinkContext {
    var baseRoots: [URL] = []
    var onOpenFileInK9: ((K9FilePreviewTarget) -> Void)? = nil
    var onNotice: ((String) -> Void)? = nil
}

private struct K9MarkdownLinkContextKey: EnvironmentKey {
    static let defaultValue = K9MarkdownLinkContext()
}

extension EnvironmentValues {
    var k9MarkdownLinkContext: K9MarkdownLinkContext {
        get { self[K9MarkdownLinkContextKey.self] }
        set { self[K9MarkdownLinkContextKey.self] = newValue }
    }
}

struct K9FileTargetMenuItems: View {
    let target: K9FilePreviewTarget
    var onNotice: ((String) -> Void)? = nil
    let onOpenInK9: () -> Void

    @Environment(\.k9MarkdownLinkContext) private var linkContext

    var body: some View {
        let apps = K9ExternalOpener.installedApps(for: target.url)
        Button(action: onOpenInK9) {
            Label(String(localized: "Open in K9"), systemImage: target.isDirectory ? "folder" : "doc.text")
        }
        Button {
            K9ExternalOpener.openExternally(target.url)
        } label: {
            Label(String(localized: "Open Externally"), systemImage: "arrow.up.forward.app")
        }
        if !apps.isEmpty {
            Menu {
                ForEach(apps) { app in
                    Button {
                        K9ExternalOpener.open(target.url, withApplication: app.url)
                    } label: {
                        Label {
                            Text(app.name)
                        } icon: {
                            Image(nsImage: Self.menuAppIcon(for: app.url))
                        }
                    }
                }
            } label: {
                Label(String(localized: "Open With"), systemImage: "arrow.up.forward.app")
            }
        }
        Divider()
        Button {
            K9ExternalOpener.revealInFinder(target.url)
        } label: {
            Label(String(localized: "Reveal in Finder"), systemImage: "folder")
        }
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(target.url.path, forType: .string)
            (onNotice ?? linkContext.onNotice)?(String(localized: "Copied path"))
        } label: {
            Label(String(localized: "Copy Path"), systemImage: "doc.on.doc")
        }
    }

    private static func menuAppIcon(for appURL: URL) -> NSImage {
        let rawIcon = NSWorkspace.shared.icon(forFile: appURL.path)
        let icon = (rawIcon.copy() as? NSImage) ?? rawIcon
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }
}

struct K9FileLinkButton: View {
    let target: K9FilePreviewTarget
    var label: String? = nil
    var showsIcon: Bool = true
    let onOpenInK9: () -> Void

    private var displayTitle: String {
        if let label, !label.isEmpty {
            return label
        }
        if let lineRange = target.lineRange {
            return "\(target.displayPath):\(lineRange.displayLabel)"
        }
        return target.displayPath
    }

    var body: some View {
        Button(action: onOpenInK9) {
            HStack(alignment: .center, spacing: 4) {
                if showsIcon {
                    Image(systemName: target.isDirectory ? "folder" : "doc.text")
                        .font(.k9Icon(K9IconSize.mini, weight: .medium))
                        .foregroundStyle(K9Hue.blue.symbolColor)
                        .accessibilityHidden(true)
                }
                Text(verbatim: displayTitle)
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9Hue.blue.textColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .buttonStyle(K9TagButtonStyle())
        .help(target.url.path)
        .contextMenu {
            K9FileTargetMenuItems(target: target, onOpenInK9: onOpenInK9)
        }
    }
}

struct K9MarkdownBody: View, Equatable {
    let markdown: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @Environment(\.k9MarkdownLinkContext) private var linkContext

    init(markdown: String) {
        self.markdown = markdown
    }

    static func == (lhs: K9MarkdownBody, rhs: K9MarkdownBody) -> Bool {
        lhs.markdown == rhs.markdown
    }

    var body: some View {
        let runs = K9MarkdownRun.group(K9MarkdownBlock.parse(markdown))
        let textScalePercent = K9TextScale.shared.percent
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                runView(run, textScalePercent: textScalePercent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func runView(_ run: K9MarkdownRun, textScalePercent: Int) -> some View {
        switch run {
        case .prose(let blocks):
            K9MarkdownProseView(
                blocks: blocks,
                textScalePercent: textScalePercent,
                colorScheme: colorScheme,
                openURL: openURL,
                linkContext: linkContext
            )
            .alignmentGuide(.firstTextBaseline) { _ in
                NSFont.systemFont(ofSize: K9TextStyle.body.pointSize).ascender
            }
            .padding(.top, blocks.first?.isHeading == true ? 4 : 0)
        case .code(let language, let text):
            K9MarkdownCodeBlockView(language: language, code: text)
        case .table(let headers, let alignments, let rows):
            K9MarkdownTableView(headers: headers, alignments: alignments, rows: rows)
        case .rule:
            Divider()
        }
    }
}

private struct K9MarkdownCodeBlockView: View {
    let language: String?
    let code: String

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
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                K9MessageCopyButton(
                    text: code,
                    compact: true,
                    helpText: String(localized: "Copy Code"),
                    isCopied: $copied
                )
            }
            .padding(.leading, K9Layout.wellInset)
            .padding(.trailing, 4)
            .padding(.top, 4)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .lineSpacing(2.5)
                    .foregroundStyle(K9TextColor.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, K9Layout.wellInset)
                    .padding(.top, 2)
                    .padding(.bottom, K9Layout.wellInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .k9WellSurface()
        .clipShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
    }
}

private struct K9MarkdownTableView: View {
    let headers: [String]
    let alignments: [K9MarkdownTableAlignment]
    let rows: [[String]]

    @Environment(\.colorScheme) private var colorScheme

    private struct Cell: Identifiable {
        let id: Int
        let text: String
        let row: Int
        let column: Int
    }

    private var cells: [Cell] {
        let table = [headers] + rows
        var result: [Cell] = []
        for (rowIndex, row) in table.enumerated() {
            for column in headers.indices {
                result.append(Cell(
                    id: result.count,
                    text: row.indices.contains(column) ? row[column] : "",
                    row: rowIndex,
                    column: column
                ))
            }
        }
        return result
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            K9MarkdownTableLayout(columnCount: headers.count, minColumnWidth: 64, maxColumnWidth: 280) {
                ForEach(cells) { cell in
                    cellView(cell)
                }
            }
        }
    }

    private func cellView(_ cell: Cell) -> some View {
        let isHeader = cell.row == 0
        let colAlign = alignments.indices.contains(cell.column) ? alignments[cell.column] : .leading
        return Text(K9MarkdownBlock.inline(cell.text))
            .font(isHeader ? .k9(.caption, weight: .semibold) : .k9(.caption))
            .lineSpacing(isHeader ? 0 : 2)
            .foregroundStyle(isHeader ? K9TextColor.secondary : K9TextColor.primary)
            .tint(K9Hue.blue.textColor)
            .multilineTextAlignment(colAlign.textAlignment)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, cell.column == 0 ? 0 : 12)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .frame(
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: Alignment(horizontal: colAlign.horizontalAlignment, vertical: .top)
            )
            .overlay(alignment: .top) {
                if !isHeader {
                    Rectangle()
                        .fill(K9Surface.hairlineBorder(colorScheme))
                        .frame(height: 0.5)
                }
            }
    }
}

private struct K9MarkdownTableLayout: Layout {
    let columnCount: Int
    let minColumnWidth: CGFloat
    let maxColumnWidth: CGFloat

    struct Cache {
        var columnWidths: [CGFloat]
        var rowHeights: [CGFloat]
    }

    func makeCache(subviews: Subviews) -> Cache {
        measure(subviews)
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = measure(subviews)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        CGSize(width: cache.columnWidths.reduce(0, +), height: cache.rowHeights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var y = bounds.minY
        for (row, height) in cache.rowHeights.enumerated() {
            var x = bounds.minX
            for (column, width) in cache.columnWidths.enumerated() {
                let index = row * columnCount + column
                guard subviews.indices.contains(index) else { break }
                subviews[index].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: width, height: height)
                )
                x += width
            }
            y += height
        }
    }

    private func measure(_ subviews: Subviews) -> Cache {
        guard columnCount > 0 else { return Cache(columnWidths: [], rowHeights: []) }
        var widths = Array(repeating: minColumnWidth, count: columnCount)
        for (index, subview) in subviews.enumerated() {
            let ideal = ceil(subview.sizeThatFits(.unspecified).width)
            widths[index % columnCount] = max(widths[index % columnCount], min(maxColumnWidth, ideal))
        }
        let rowCount = (subviews.count + columnCount - 1) / columnCount
        var heights = Array(repeating: CGFloat(0), count: rowCount)
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(ProposedViewSize(width: widths[index % columnCount], height: nil))
            heights[index / columnCount] = max(heights[index / columnCount], ceil(size.height))
        }
        return Cache(columnWidths: widths, rowHeights: heights)
    }
}
