import AppKit
import SwiftUI

struct FollowupRunActivityView: View {
    let store: K9Store
    let taskId: String
    let message: FollowupMessage
    let compact: Bool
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

    private var titleFont: Font {
        .system(size: compact ? 11 : 11.5)
    }

    var body: some View {
        if isRunning {
            VStack(alignment: .leading, spacing: 4) {
                if let start = K9Formatter.parseISO(transcript?.run?.startedAt) {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(String(localized: "Working for \(Self.clock(context.date.timeIntervalSince(start)))"))
                            .monospacedDigit()
                    }
                    .font(titleFont)
                    .foregroundStyle(K9TextColor.secondary)
                }
                if rows.isEmpty {
                    Text(runningFallback)
                        .font(.system(size: compact ? 11.5 : 12))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    TranscriptRowsView(rows: rows, compact: compact)
                }
            }
        } else if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    isOpen.toggle()
                } label: {
                    HStack(alignment: .center, spacing: 4) {
                        Text(workedTitle)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
                        Spacer(minLength: 0)
                    }
                    .font(titleFont)
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))

                if isOpen {
                    TranscriptRowsView(rows: rows, compact: compact)
                        .padding(.bottom, 2)
                }
            }
        }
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
    let rows: [TranscriptRow]
    let compact: Bool

    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            ForEach(TranscriptItem.items(from: rows)) { item in
                switch item {
                case .row(let row):
                    rowView(row)
                case .group(let id, let tools):
                    TranscriptToolGroupRow(
                        tools: tools,
                        compact: compact,
                        isOpen: expanded.contains(id),
                        toggle: { toggle(id) }
                    )
                    if expanded.contains(id) {
                        VStack(alignment: .leading, spacing: compact ? 3 : 4) {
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
            K9MarkdownBody(markdown: row.text)
                .padding(.vertical, 2)
        case .user:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "person.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 14)
                Text(row.text)
                    .font(.system(size: compact ? 11.5 : 12))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        case .thinking:
            TranscriptReasoningRow(
                text: row.text,
                compact: compact,
                isOpen: expanded.contains(row.id),
                toggle: { toggle(row.id) }
            )
        case .tool:
            toolRow(row)
        }
    }

    private func toolRow(_ tool: TranscriptRow) -> some View {
        TranscriptToolRow(
            tool: tool,
            compact: compact,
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

private struct TranscriptDisclosureChevron: View {
    let isOpen: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(K9TextColor.tertiary)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isOpen)
    }
}

private struct TranscriptRowIcon: View {
    let symbolName: String

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(K9TextColor.secondary)
            .frame(width: 14)
            .accessibilityHidden(true)
    }
}

private struct TranscriptReasoningRow: View {
    let text: String
    let compact: Bool
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: toggle) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TranscriptRowIcon(symbolName: "brain")
                    Text(String(localized: "Reasoning"))
                    TranscriptDisclosureChevron(isOpen: isOpen)
                    Spacer(minLength: 0)
                }
                .font(.system(size: compact ? 11 : 11.5))
                .foregroundStyle(K9TextColor.secondary)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))

            if isOpen {
                Text(text)
                    .font(.system(size: compact ? 11 : 11.5))
                    .lineSpacing(2)
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}

private struct TranscriptToolGroupRow: View {
    let tools: [TranscriptRow]
    let compact: Bool
    let isOpen: Bool
    let toggle: () -> Void

    private var isRunning: Bool {
        tools.contains { $0.status == .running }
    }

    private var failedCount: Int {
        tools.filter { $0.status == .failed }.count
    }

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                TranscriptRowIcon(symbolName: TranscriptToolRow.symbolName(for: tools[0].kind))
                Text(Self.summary(of: tools))
                    .lineLimit(2)
                if isRunning {
                    ProgressView()
                        .controlSize(.mini)
                } else if failedCount > 0 {
                    Label(String(localized: "\(failedCount) failed"), systemImage: "xmark.circle")
                        .font(.system(size: 10.5))
                        .foregroundStyle(K9Hue.red.textColor)
                        .labelStyle(.titleAndIcon)
                        .fixedSize()
                }
                TranscriptDisclosureChevron(isOpen: isOpen)
                Spacer(minLength: 0)
            }
            .font(.system(size: compact ? 11 : 11.5))
            .foregroundStyle(K9TextColor.secondary)
            .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))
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
            parts.append(n == 1 ? String(localized: "Ran \(n) command") : String(localized: "Ran \(n) commands"))
        }
        if case let n = files(.edit), n > 0 {
            parts.append(n == 1 ? String(localized: "Edited \(n) file") : String(localized: "Edited \(n) files"))
        }
        if case let n = files(.write), n > 0 {
            parts.append(n == 1 ? String(localized: "Wrote \(n) file") : String(localized: "Wrote \(n) files"))
        }
        if case let n = files(.read), n > 0 {
            parts.append(n == 1 ? String(localized: "Read \(n) file") : String(localized: "Read \(n) files"))
        }
        if case let n = count(.search), n > 0 {
            parts.append(n == 1 ? String(localized: "Ran \(n) search") : String(localized: "Ran \(n) searches"))
        }
        if case let n = count(.listing), n > 0 {
            parts.append(n == 1 ? String(localized: "Listed \(n) folder") : String(localized: "Listed \(n) folders"))
        }
        if case let n = count(.web), n > 0 {
            parts.append(n == 1 ? String(localized: "Used the web once") : String(localized: "Used the web \(n) times"))
        }
        if case let n = count(.mcp), n > 0 {
            parts.append(n == 1 ? String(localized: "Called \(n) tool") : String(localized: "Called \(n) tools"))
        }
        if count(.todo) > 0 {
            parts.append(String(localized: "Updated the to-do list"))
        }
        if case let n = count(.other), n > 0 {
            parts.append(parts.isEmpty
                ? (n == 1 ? String(localized: "Used \(n) tool") : String(localized: "Used \(n) tools"))
                : (n == 1 ? String(localized: "\(n) other tool") : String(localized: "\(n) other tools")))
        }
        return parts.joined(separator: String(localized: "transcript.summary.separator", defaultValue: ", "))
    }
}

private struct TranscriptToolRow: View {
    let tool: TranscriptRow
    let compact: Bool
    let isOpen: Bool
    let toggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var copiedOutput = false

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

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: toggle) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TranscriptRowIcon(symbolName: Self.symbolName(for: tool.kind))
                    Text(tool.title)
                        .font(titleIsCode
                            ? .system(size: compact ? 10.5 : 11, weight: .regular, design: .monospaced)
                            : .system(size: compact ? 11 : 11.5))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(isOpen ? nil : 1)
                        .truncationMode(.middle)
                    statusBadge
                    if canExpand {
                        TranscriptDisclosureChevron(isOpen: isOpen)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canExpand)
            .help(tool.title)
            .accessibilityValue(canExpand ? (isOpen ? String(localized: "Expanded") : String(localized: "Collapsed")) : "")

            if isOpen, canExpand {
                details
                    .padding(.leading, 20)
            }
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch tool.status {
        case .running:
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel(String(localized: "Running"))
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(K9TextColor.tertiary)
                .accessibilityLabel(String(localized: "Done"))
        case .failed:
            Label(
                tool.exitCode.map { String(localized: "Exit \($0)") } ?? String(localized: "Failed"),
                systemImage: "xmark.circle"
            )
            .font(.system(size: 10.5))
            .foregroundStyle(K9Hue.red.textColor)
            .labelStyle(.titleAndIcon)
            .fixedSize()
        case .noResult:
            Label(String(localized: "No result"), systemImage: "minus.circle")
                .font(.system(size: 10.5))
                .foregroundStyle(K9TextColor.tertiary)
                .labelStyle(.titleAndIcon)
                .fixedSize()
        }
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let detail = tool.detail, !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 10.5, design: tool.kind == .command ? .monospaced : .default))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let output = tool.output, !output.isEmpty {
                ZStack(alignment: .topTrailing) {
                    ScrollView(.vertical) {
                        Text(output)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 7)
                            .padding(.trailing, 28)
                            .padding(.vertical, 7)
                    }
                    .frame(maxHeight: 180)
                    .fixedSize(horizontal: false, vertical: true)

                    Button {
                        copyOutput(output)
                    } label: {
                        Image(systemName: copiedOutput ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(copiedOutput ? K9Hue.green.symbolColor : K9TextColor.secondary)
                            .frame(width: 22, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(K9Surface.cardFill(colorScheme).opacity(0.92))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                    .help(String(localized: "Copy output"))
                }
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(K9Surface.inputFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                )
                if tool.outputTruncated {
                    Text(String(localized: "Output truncated."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(K9TextColor.tertiary)
                }
            } else if tool.status == .done || tool.status == .failed {
                Text(String(localized: "No output."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
    }

    private func copyOutput(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(K9Motion.hoverEase) {
            copiedOutput = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(K9Motion.hoverEase) {
                copiedOutput = false
            }
        }
    }

    static func symbolName(for kind: TranscriptToolKind) -> String {
        switch kind {
        case .command: "terminal"
        case .edit: "pencil"
        case .write: "doc.badge.plus"
        case .read: "doc.text"
        case .search, .listing: "magnifyingglass"
        case .web: "globe"
        case .agent: "person.2"
        case .todo: "checklist"
        case .mcp: "puzzlepiece.extension"
        case .other: "wrench.and.screwdriver"
        }
    }
}
