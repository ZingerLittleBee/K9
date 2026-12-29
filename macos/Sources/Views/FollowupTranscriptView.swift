import AppKit
import SwiftUI

struct FollowupRunActivityView: View {
    let store: K9Store
    let taskId: String
    let message: FollowupMessage
    let runningFallback: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false

    private var transcript: FollowupTranscript? {
        store.followupTranscriptsByMessageId[message.id]
    }

    private var rows: [TranscriptRow] {
        transcript?.rows ?? []
    }

    private var isRunning: Bool {
        message.status == .running
    }

    private var isLoading: Bool {
        transcript == nil
            && store.connectionState.isConnected
            && (message.runId != nil || message.content.allSatisfy(\.isWhitespace))
    }

    private var baseRoots: [URL] {
        store.candidateFileRoots(taskId: taskId)
    }

    var body: some View {
        if isRunning {
            VStack(alignment: .leading, spacing: 4) {
                if let start = K9Formatter.parseISO(transcript?.run?.startedAt) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(String(localized: "Working for \(Self.clock(context.date.timeIntervalSince(start)))"))
                            .monospacedDigit()
                    }
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                }
                if rows.isEmpty {
                    Text(runningFallback)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    TranscriptRowsView(store: store, baseRoots: baseRoots, rows: rows)
                }
            }
        } else if let loadError = store.followupTranscriptErrors[message.id] {
            VStack(alignment: .leading, spacing: 8) {
                loadFailure(loadError)
                if !rows.isEmpty {
                    finishedRun
                }
            }
        } else if !rows.isEmpty {
            finishedRun
        } else if isLoading {
            K9LoadingRow(message: String(localized: "Loading the log of this run…"))
        }
    }

    private var finishedRun: some View {
        VStack(alignment: .leading, spacing: 4) {
            K9DisclosureButton(title: workedTitle, isExpanded: isOpen) {
                isOpen.toggle()
            }
            .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: isOpen)

            if isOpen {
                TranscriptRowsView(store: store, baseRoots: baseRoots, rows: rows)
                    .padding(.bottom, 2)
            }
        }
        .onChange(of: message.id) { _, _ in
            isOpen = false
        }
    }

    private func loadFailure(_ reason: String) -> some View {
        K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: reason, actions: {
            Button {
                Task { await store.fetchFollowupTranscript(taskId: taskId, messageId: message.id) }
            } label: {
                K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
            }
            .buttonStyle(.k9Filled)
            .controlSize(.small)
            .k9Disabled(store.offlineReason)
        })
    }

    private var workedTitle: String {
        guard let start = K9Formatter.parseISO(transcript?.run?.startedAt),
              let end = K9Formatter.parseISO(transcript?.run?.finishedAt)
        else {
            return String(localized: "Details")
        }
        let seconds = max(1, Int(end.timeIntervalSince(start).rounded()))
        let formatted = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
        return String(localized: "Worked for \(formatted)")
    }

    static func loadKey(for message: FollowupMessage) -> String {
        "\(message.id)|\(message.status?.rawValue ?? "")"
    }

    static func load(store: K9Store, taskId: String, message: FollowupMessage) async {
        let isRunning = message.status == .running
        if !isRunning, let cached = store.followupTranscriptsByMessageId[message.id], cached.transcript != nil,
           cached.run?.status != "running", cached.run?.status != "pending"
        {
            return
        }
        while !store.connectionState.isConnected {
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
        }
        await store.fetchFollowupTranscript(taskId: taskId, messageId: message.id)
        guard isRunning else { return }
        while !Task.isCancelled {
            if let status = store.followupTranscriptsByMessageId[message.id]?.run?.status,
               status != "running", status != "pending"
            {
                await store.fetchTaskConversation(for: taskId)
                return
            }
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
            await store.fetchFollowupTranscript(taskId: taskId, messageId: message.id)
        }
    }

    static func clock(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        let (hours, minutes, rest) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }
}

private enum TranscriptItem: Identifiable {
    case row(TranscriptRow)
    case group(id: String, tools: [TranscriptRow])

    var id: String {
        switch self {
        case .row(let row): row.id
        case .group(let id, _): id
        }
    }

    static func items(from rows: [TranscriptRow]) -> [TranscriptItem] {
        var items: [TranscriptItem] = []
        var pending: [TranscriptRow] = []
        func flush() {
            if pending.count >= 2 {
                items.append(.group(id: "group:\(pending[0].id)", tools: pending))
            } else if let only = pending.first {
                items.append(.row(only))
            }
            pending = []
        }
        for row in rows {
            if row.type == .tool, row.kind != .agent {
                pending.append(row)
            } else {
                flush()
                items.append(.row(row))
            }
        }
        flush()
        return items
    }
}

struct TranscriptRowsView: View {
    let store: K9Store
    let baseRoots: [URL]
    let rows: [TranscriptRow]

    @State private var expanded: Set<String> = []

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 4) {
            ForEach(TranscriptItem.items(from: rows)) { item in
                switch item {
                case .row(let row):
                    rowView(row)
                case .group(let id, let tools):
                    TranscriptToolGroupRow(
                        tools: tools,
                        isOpen: expanded.contains(id),
                        toggle: { toggle(id) }
                    )
                    if expanded.contains(id) {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(tools) { tool in
                                toolRow(tool)
                            }
                        }
                        .padding(.leading, 14)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func rowView(_ row: TranscriptRow) -> some View {
        switch row.type {
        case .text:
            let linked = K9AgentLinkResolver.linkifyMarkdown(row.text, baseRoots: baseRoots) { _ in nil }
            K9MarkdownBody(markdown: linked)
                .equatable()
                .padding(.vertical, 2)
        case .user:
            let linked = K9AgentLinkResolver.linkifyMarkdown(row.text, baseRoots: baseRoots) { _ in nil }
            HStack(alignment: .firstTextBaseline, spacing: TranscriptRowIcon.gap) {
                TranscriptRowIcon(symbolName: "person")
                Text(K9MarkdownBlock.inline(linked))
                    .font(.k9(.body))
                    .foregroundStyle(K9TextColor.primary)
                    .tint(K9Hue.blue.textColor)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        case .thinking:
            TranscriptReasoningRow(
                text: row.text,
                isOpen: expanded.contains(row.id),
                toggle: { toggle(row.id) }
            )
        case .tool:
            toolRow(row)
        }
    }

    private func toolRow(_ tool: TranscriptRow) -> some View {
        TranscriptToolRow(
            store: store,
            baseRoots: baseRoots,
            tool: tool,
            isOpen: expanded.contains(tool.id),
            toggle: { toggle(tool.id) }
        )
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) {
            expanded.remove(id)
        } else {
            expanded.insert(id)
        }
    }
}

private struct TranscriptRowIcon: View {
    static let slot: CGFloat = 14
    static let gap: CGFloat = 6

    static var textInset: CGFloat {
        K9TextScale.shared.scaled(slot) + gap
    }

    let symbolName: String

    var body: some View {
        Image(systemName: symbolName)
            .font(.k9Icon(K9IconSize.compact, weight: .medium))
            .foregroundStyle(K9TextColor.secondary)
            .k9IconSlot(Self.slot)
            .accessibilityHidden(true)
    }
}

private struct TranscriptRowButton<Content: View>: View {
    let symbolName: String
    var canExpand: Bool = true
    let isOpen: Bool
    let toggle: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        if canExpand {
            Button(action: toggle) {
                row
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHovered = hovering
                }
            }
            .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))
        } else {
            row
        }
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: TranscriptRowIcon.gap) {
            TranscriptRowIcon(symbolName: symbolName)
            content()
            if canExpand {
                K9DisclosureChevron(isExpanded: isOpen, isHighlighted: isHovered)
                    .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: isOpen)
            }
            Spacer(minLength: 0)
        }
        .font(.k9(.caption))
        .foregroundStyle(canExpand && isHovered ? K9TextColor.primary : K9TextColor.secondary)
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct TranscriptReasoningRow: View {
    let text: String
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TranscriptRowButton(symbolName: "text.quote", isOpen: isOpen, toggle: toggle) {
                Text(String(localized: "Reasoning"))
            }

            if isOpen {
                Text(text)
                    .font(.k9(.caption))
                    .lineSpacing(2)
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, TranscriptRowIcon.textInset)
            }
        }
    }
}

private struct TranscriptToolGroupRow: View {
    let tools: [TranscriptRow]
    let isOpen: Bool
    let toggle: () -> Void

    private var isRunning: Bool {
        tools.contains { $0.status == .running }
    }

    private var failedCount: Int {
        tools.filter { $0.status == .failed }.count
    }

    var body: some View {
        TranscriptRowButton(
            symbolName: TranscriptToolRow.symbolName(for: tools[0].kind),
            isOpen: isOpen,
            toggle: toggle
        ) {
            Text(Self.summary(of: tools))
                .lineLimit(2)
            if isRunning {
                K9Spinner()
                    .accessibilityLabel(String(localized: "Running"))
            } else if failedCount > 0 {
                K9MiniTag(
                    text: String(localized: "\(failedCount) Failed"),
                    symbolName: "xmark.circle.fill",
                    hue: .red
                )
            }
        }
    }

    static func summary(of tools: [TranscriptRow]) -> String {
        func count(_ kind: TranscriptToolKind) -> Int {
            tools.filter { $0.kind == kind }.count
        }
        func files(_ kind: TranscriptToolKind) -> Int {
            Set(tools.filter { $0.kind == kind }.map(\.title)).count
        }
        var parts: [String] = []
        if case let n = count(.command), n > 0 {
            parts.append(String(localized: "Ran \(n) commands"))
        }
        if case let n = files(.edit), n > 0 {
            parts.append(String(localized: "Edited \(n) files"))
        }
        if case let n = files(.write), n > 0 {
            parts.append(String(localized: "Wrote \(n) files"))
        }
        if case let n = files(.read), n > 0 {
            parts.append(String(localized: "Read \(n) files"))
        }
        if case let n = count(.search), n > 0 {
            parts.append(String(localized: "Ran \(n) searches"))
        }
        if case let n = count(.listing), n > 0 {
            parts.append(String(localized: "Listed \(n) folders"))
        }
        if case let n = count(.web), n > 0 {
            parts.append(String(localized: "Used the web \(n) times"))
        }
        if case let n = count(.mcp), n > 0 {
            parts.append(String(localized: "Called \(n) tools"))
        }
        if count(.todo) > 0 {
            parts.append(String(localized: "Updated the to-do list"))
        }
        if case let n = count(.other), n > 0 {
            parts.append(parts.isEmpty ? String(localized: "Used \(n) tools") : String(localized: "\(n) other tools"))
        }
        return parts.joined(separator: String(localized: "transcript.summary.separator", defaultValue: ", "))
    }
}

private struct TranscriptToolRow: View {
    let store: K9Store
    let baseRoots: [URL]
    let tool: TranscriptRow
    let isOpen: Bool
    let toggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var copiedOutput = false
    @State private var isFileRowHovered = false

    private var canExpand: Bool {
        tool.detail?.isEmpty == false || tool.output?.isEmpty == false || tool.title.contains(where: \.isNewline)
    }

    private var titleIsCode: Bool {
        switch tool.kind {
        case .command: tool.detail?.isEmpty ?? true
        case .read, .edit, .write, .search, .listing: true
        default: false
        }
    }

    private var primaryFileTarget: K9FilePreviewTarget? {
        if let direct = K9AgentLinkResolver.resolvePathString(tool.title, baseRoots: baseRoots, requireExisting: true) {
            return direct
        }
        if let fromTitle = K9AgentLinkResolver.extractFilePaths(in: tool.title, baseRoots: baseRoots).first {
            return fromTitle
        }
        if let detail = tool.detail,
           let fromDetail = K9AgentLinkResolver.extractFilePaths(in: detail, baseRoots: baseRoots).first
        {
            return fromDetail
        }
        return nil
    }

    private var detailExtractedFiles: [K9FilePreviewTarget] {
        var combined: [K9FilePreviewTarget] = []
        var seen: Set<String> = []
        func appendAll(_ targets: [K9FilePreviewTarget]) {
            for target in targets where seen.insert(target.id).inserted {
                combined.append(target)
                if combined.count >= 8 { return }
            }
        }
        if let detail = tool.detail, !detail.isEmpty {
            appendAll(K9AgentLinkResolver.extractFilePaths(in: detail, baseRoots: baseRoots))
        }
        if combined.count < 8, let output = tool.output, !output.isEmpty {
            appendAll(K9AgentLinkResolver.extractFilePaths(in: output, baseRoots: baseRoots))
        }
        return combined
    }

    var body: some View {
        let primaryTarget = primaryFileTarget
        VStack(alignment: .leading, spacing: 4) {
            if !canExpand, let primaryTarget {
                Button {
                    store.openFileInK9(primaryTarget)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: TranscriptRowIcon.gap) {
                        TranscriptRowIcon(symbolName: Self.symbolName(for: tool.kind))
                        Text(tool.title)
                            .font(titleIsCode ? .k9(.meta, design: .monospaced) : .k9(.caption))
                            .foregroundStyle(isFileRowHovered ? K9Hue.blue.textColor : K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        statusBadge
                        Spacer(minLength: 0)
                        if isFileRowHovered {
                            Image(systemName: "chevron.right")
                                .font(.k9Icon(K9IconSize.link, weight: .semibold))
                                .foregroundStyle(K9TextColor.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(K9BareButtonStyle())
                .onHover { hovering in
                    withAnimation(K9Motion.hoverEase) {
                        isFileRowHovered = hovering
                    }
                }
                .help(primaryTarget.url.path)
                .contextMenu {
                    K9FileTargetMenuItems(target: primaryTarget) {
                        store.openFileInK9(primaryTarget)
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 6) {
                    TranscriptRowButton(
                        symbolName: Self.symbolName(for: tool.kind),
                        canExpand: canExpand,
                        isOpen: isOpen,
                        toggle: toggle
                    ) {
                        Text(tool.title)
                            .font(titleIsCode ? .k9(.meta, design: .monospaced) : .k9(.caption))
                            .lineLimit(isOpen ? nil : 1)
                            .truncationMode(.middle)
                        statusBadge
                    }
                    .help(tool.title)

                    if let primaryTarget {
                        K9IconButton(
                            symbolName: primaryTarget.isDirectory ? "folder" : "doc.text",
                            label: String(localized: "Open in K9"),
                            size: .compact
                        ) {
                            store.openFileInK9(primaryTarget)
                        }
                        .contextMenu {
                            K9FileTargetMenuItems(target: primaryTarget) {
                                store.openFileInK9(primaryTarget)
                            }
                        }
                    }
                }
                .contextMenu {
                    if let primaryTarget {
                        K9FileTargetMenuItems(target: primaryTarget) {
                            store.openFileInK9(primaryTarget)
                        }
                    }
                }
            }

            if isOpen, canExpand {
                details
                    .padding(.leading, TranscriptRowIcon.textInset)
            }
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch tool.status {
        case .running:
            K9Spinner()
                .accessibilityLabel(String(localized: "Running"))
        case .done:
            Image(systemName: "checkmark")
                .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                .foregroundStyle(K9TextColor.tertiary)
                .accessibilityLabel(String(localized: "Done"))
        case .failed:
            K9MiniTag(
                text: tool.exitCode.map { String(localized: "Exit \($0)") } ?? String(localized: "Failed"),
                symbolName: "xmark.circle.fill",
                hue: .red
            )
        case .noResult:
            K9MiniTag(
                text: String(localized: "No Result"),
                symbolName: "minus.circle",
                hue: nil
            )
        }
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let detail = tool.detail, !detail.isEmpty {
                Text(detail)
                    .font(.k9(.meta, design: tool.kind == .command ? .monospaced : .default))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let output = tool.output, !output.isEmpty {
                ZStack(alignment: .topTrailing) {
                    ScrollView(.vertical) {
                        Text(output)
                            .font(.k9(.meta, design: .monospaced))
                            .foregroundStyle(K9TextColor.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 8)
                            .padding(.trailing, 28)
                            .padding(.vertical, 8)
                    }
                    .frame(maxHeight: 180)
                    .fixedSize(horizontal: false, vertical: true)

                    K9MessageCopyButton(
                        text: output,
                        compact: true,
                        helpText: String(localized: "Copy Output"),
                        isCopied: $copiedOutput
                    )
                    .background(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .fill(K9Surface.panelBackground(colorScheme))
                    )
                    .padding(4)
                }
                .k9InputSurface()
                if tool.outputTruncated {
                    Text(String(localized: "Output truncated."))
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                }
            } else if tool.status == .done || tool.status == .failed {
                Text(String(localized: "No output."))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            let extracted = detailExtractedFiles
            if !extracted.isEmpty {
                K9FlowLayout(spacing: 12, lineSpacing: 4) {
                    ForEach(extracted) { target in
                        K9FileLinkButton(target: target) {
                            store.openFileInK9(target)
                        }
                    }
                }
            }
        }
    }

    static func symbolName(for kind: TranscriptToolKind) -> String {
        switch kind {
        case .command: "apple.terminal"
        case .edit: "pencil"
        case .write: "doc.badge.plus"
        case .read: "doc.text"
        case .search: "magnifyingglass"
        case .listing: "folder"
        case .web: "network"
        case .agent: "person.2"
        case .todo: "checklist"
        case .mcp: "powerplug"
        case .other: "ellipsis.curlybraces"
        }
    }
}
