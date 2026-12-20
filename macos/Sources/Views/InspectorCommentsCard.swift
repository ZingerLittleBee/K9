import AppKit
import SwiftUI

struct TaskCommentsCardView: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @K9StoredExpansion("k9.inspector.commentsExpanded") private var isExpanded = true
    @State private var showsAll = false
    @State private var loadFailed = false
    @State private var isAppActive = true
    @State private var isCardVisible = false
    @State private var isNewestEntryVisible = false

    private static let collapsedLimit = 5

    private var response: TaskCommentsResponse? {
        store.taskCommentsByTaskId[task.id]
    }

    private var entries: [TaskCommentEntry] {
        response?.comments ?? []
    }

    private var newCount: Int {
        if let response {
            return response.unreadCount
        }
        return task.hasUnreadComments ? task.unreadCommentCount : 0
    }

    private var collapsedCount: Int {
        max(Self.collapsedLimit, entries.filter(\.unread).count)
    }

    private var displayedEntries: [TaskCommentEntry] {
        showsAll ? entries : Array(entries.prefix(collapsedCount))
    }

    private var isConnected: Bool {
        store.connectionState.isConnected
    }

    private var fetchKey: String {
        "\(task.id)|\(task.latestCommentAt ?? "")|\(isConnected)"
    }

    private var readThrough: String? {
        if let newest = entries.first?.createdAt, !newest.isEmpty {
            return newest
        }
        return task.latestCommentAt
    }

    private var isOnScreen: Bool {
        isCardVisible || isNewestEntryVisible
    }

    private var isWindowActive: Bool {
        controlActiveState == .key && isAppActive
    }

    private var isOpenedByUser: Bool {
        store.userOpenedTaskId == task.id
    }

    private var shouldMarkRead: Bool {
        isConnected && task.hasUnreadComments && isOpenedByUser && isExpanded && isOnScreen && isWindowActive
    }

    private var markReadKey: String {
        [
            task.id,
            task.latestCommentAt ?? "",
            readThrough ?? "",
            String(task.hasUnreadComments),
            String(isOpenedByUser),
            String(isExpanded),
            String(isOnScreen),
            String(isWindowActive),
            String(isConnected)
        ].joined(separator: "|")
    }

    var body: some View {
        K9CollapsibleSectionCard(
            title: String(localized: "Comments"),
            symbolName: "bubble.left.and.bubble.right",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            if newCount > 0 {
                K9MetaTag(
                    text: newCount == 1
                        ? String(localized: "1 new")
                        : String(localized: "\(String(newCount)) new"),
                    hue: .blue
                )
            }
        } content: {
            cardContent
                .padding(12)
        }
        .onChange(of: task.id) { _, _ in
            showsAll = false
            loadFailed = false
            isNewestEntryVisible = false
        }
        .onScrollVisibilityChange(threshold: 0.5) { visible in
            isCardVisible = visible
        }
        .onAppear {
            isAppActive = NSApp.isActive
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isAppActive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            isAppActive = false
        }
        .task(id: fetchKey) {
            guard isConnected else {
                loadFailed = true
                return
            }
            loadFailed = false
            let loaded = await store.fetchTaskComments(for: task.id)
            if !Task.isCancelled {
                loadFailed = !loaded
            }
        }
        .task(id: markReadKey) {
            guard shouldMarkRead else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, shouldMarkRead else { return }
            await store.markCommentsRead(task, through: readThrough)
        }
    }

    @ViewBuilder
    private var cardContent: some View {
        if entries.isEmpty {
            if response != nil {
                statusLine(String(localized: "No comments to show"))
            } else if loadFailed {
                statusLine(String(localized: "Couldn't load comments"))
            } else {
                HStack(alignment: .center, spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(String(localized: "Loading comments…"))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(displayedEntries) { entry in
                    if entry.id == entries.first?.id {
                        entryRow(entry)
                            .onChange(of: task.id) { _, _ in
            showsAll = false
            loadFailed = false
            isNewestEntryVisible = false
        }
        .onScrollVisibilityChange(threshold: 0.5) { visible in
                                isNewestEntryVisible = visible
                            }
                            .onDisappear {
                                isNewestEntryVisible = false
                            }
                    } else {
                        entryRow(entry)
                    }
                }

                if entries.count > collapsedCount {
                    Button(
                        showsAll
                            ? String(localized: "Show Less")
                            : String(localized: "Show All (\(String(entries.count)))")
                    ) {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            showsAll.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9Hue.blue.textColor)
                }
            }
        }
    }

    private func statusLine(_ text: String) -> some View {
        Text(text)
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func entryRow(_ entry: TaskCommentEntry) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 6) {
                Text(verbatim: "@\(entry.author)")
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(entry.mine ? K9TextColor.secondary : .primary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if entry.mine {
                    K9MetaTag(text: String(localized: "You"))
                        .fixedSize(horizontal: true, vertical: false)
                }
                kindLabel(entry)
                    .font(.k9(.caption))
                    .foregroundStyle(kindColor(entry))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let source = sourceLabel(entry) {
                    Text(source)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Text(verbatim: "· \(K9Formatter.formatAge(entry.createdAtDate))")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if entry.unread {
                    K9MetaTag(text: String(localized: "New"), hue: .blue)
                        .fixedSize(horizontal: true, vertical: false)
                }
                Spacer(minLength: 4)
                if let state = entry.k9State {
                    K9MetaTag(text: k9StateLabel(state), symbolName: k9StateSymbol(state), hue: k9StateHue(state))
                        .fixedSize(horizontal: true, vertical: false)
                        .help(k9StateHelp(state, reason: entry.k9Reason))
                }
                if let urlString = entry.url, let url = URL(string: urlString) {
                    Link(destination: url) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.k9Icon(11))
                            .foregroundStyle(K9TextColor.secondary)
                    }
                    .help(String(localized: "Open on GitHub"))
                }
            }

            if !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                K9MarkdownBody(markdown: entry.body)
                    .equatable()
                    .opacity(entry.mine ? 0.72 : 1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(alignment: .leading) {
            if entry.unread {
                Rectangle()
                    .fill(K9Hue.blue.symbolColor)
                    .frame(width: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    entry.unread ? K9Hue.blue.borderColor : K9Surface.hairlineBorder(colorScheme),
                    lineWidth: 0.5
                )
        )
    }

    private func kindLabel(_ entry: TaskCommentEntry) -> Text {
        switch entry.kind {
        case .comment:
            return Text(String(localized: "Commented"))
        case .review:
            switch (entry.state ?? "").uppercased() {
            case "APPROVED":
                return Text(String(localized: "Approved"))
            case "CHANGES_REQUESTED":
                return Text(String(localized: "Requested Changes"))
            default:
                return Text(String(localized: "Reviewed"))
            }
        case .reviewComment:
            guard let path = entry.path, !path.isEmpty else {
                return Text(String(localized: "Commented"))
            }
            return Text("Commented on \(Text(verbatim: path).font(.k9(.meta, weight: .medium, design: .monospaced)))")
        }
    }

    private func k9StateLabel(_ state: TaskCommentK9State) -> String {
        switch state {
        case .read:
            return String(localized: "K9 Read")
        case .reading:
            return String(localized: "K9 Reading")
        case .queued:
            return String(localized: "Waiting for K9")
        case .skipped:
            return String(localized: "Not Read by K9")
        }
    }

    private func k9StateSymbol(_ state: TaskCommentK9State) -> String {
        switch state {
        case .read:
            return "checkmark"
        case .reading:
            return "ellipsis"
        case .queued:
            return "clock"
        case .skipped:
            return "minus.circle"
        }
    }

    private func k9StateHue(_ state: TaskCommentK9State) -> K9Hue? {
        switch state {
        case .read, .skipped:
            return nil
        case .reading:
            return .indigo
        case .queued:
            return .amber
        }
    }

    private func k9StateHelp(_ state: TaskCommentK9State, reason: String?) -> String {
        switch state {
        case .read:
            return String(localized: "A K9 run has read this comment")
        case .reading:
            return String(localized: "The current K9 run is reading this comment")
        case .queued, .skipped:
            switch reason {
            case "after_run":
                return String(localized: "K9 reads it after the current run")
            case "next_sync":
                return String(localized: "K9 starts a re-check at the next GitHub sync")
            case "needs_decision":
                return String(localized: "The task waits for your decision, so K9 doesn't follow up on comments")
            case "on_hold":
                return String(localized: "The task is on hold, so K9 doesn't follow up on comments")
            case "failed":
                return String(localized: "The last run failed, so K9 doesn't follow up on comments")
            case "manual_autonomy":
                return String(localized: "Autonomy is manual for this task, so K9 only notifies you")
            default:
                return String(localized: "K9 doesn't follow up on comments in the task's current state")
            }
        }
    }

    private func kindColor(_ entry: TaskCommentEntry) -> Color {
        guard entry.kind == .review else { return K9TextColor.secondary }
        switch (entry.state ?? "").uppercased() {
        case "APPROVED":
            return K9Hue.green.textColor
        case "CHANGES_REQUESTED":
            return K9Hue.red.textColor
        default:
            return K9TextColor.secondary
        }
    }

    private func sourceLabel(_ entry: TaskCommentEntry) -> String? {
        guard let source = entry.source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty else {
            return nil
        }
        if let hashIndex = source.lastIndex(of: "#") {
            let digits = source[source.index(after: hashIndex)...].prefix(while: \.isNumber)
            if !digits.isEmpty {
                return String(localized: "on issue #\(String(digits))")
            }
        }
        return source
    }
}
