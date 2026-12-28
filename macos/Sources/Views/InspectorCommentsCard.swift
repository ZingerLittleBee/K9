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

    static func anchorId(_ commentId: String) -> String {
        "k9-comment-\(commentId)"
    }

    private var focusedCommentId: String? {
        guard let focus = store.commentFocus, focus.taskId == task.id else { return nil }
        return focus.commentId
    }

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

    private var translationKey: String {
        "\(task.id)|\(isExpanded)|\(isConnected)|" + displayedEntries.map(\.id).joined(separator: ",")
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
            revealFocusedComment()
        }
        .onChange(of: "\(focusedCommentId ?? "")|\(entries.count)", initial: true) { _, _ in
            revealFocusedComment()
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
        .task(id: translationKey) {
            guard isExpanded, response != nil else { return }
            await store.ensureCommentTranslations(taskId: task.id, entries: displayedEntries)
        }
        .task(id: markReadKey) {
            guard shouldMarkRead else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, shouldMarkRead else { return }
            await store.markCommentsRead(task, through: readThrough)
        }
    }

    private var canComment: Bool {
        task.acceptsGitHubComments
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            commentList
            if canComment {
                if !entries.isEmpty || response == nil {
                    Divider()
                }
                K9GitHubCommentComposer(store: store, task: task)
            }
        }
    }

    @ViewBuilder
    private var commentList: some View {
        if entries.isEmpty {
            if response != nil {
                if !canComment {
                    statusLine(String(localized: "No comments to show"))
                }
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
                K9CommentSummaryView(store: store, task: task)
                ForEach(displayedEntries) { entry in
                    if entry.id == entries.first?.id {
                        entryRow(entry)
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
            .k9LoadsCommentSummary(store: store, task: task)
        }
    }

    private func revealFocusedComment() {
        guard let focusedCommentId else { return }
        if !isExpanded {
            isExpanded = true
        }
        if !showsAll,
           let index = entries.firstIndex(where: { $0.id == focusedCommentId }),
           index >= collapsedCount
        {
            showsAll = true
        }
    }

    private func statusLine(_ text: String) -> some View {
        Text(text)
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func entryRow(_ entry: TaskCommentEntry) -> some View {
        let isFocused = entry.id == focusedCommentId
        return VStack(alignment: .leading, spacing: 7) {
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
                entry.kindText
                    .font(.k9(.caption))
                    .foregroundStyle(entry.kindColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let source = entry.sourceLabel {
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
                    K9MetaTag(text: state.displayLabel, symbolName: state.symbolName, hue: state.tone.hue)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(state.help(reason: entry.k9Reason))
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
                K9CommentBodyView(store: store, taskId: task.id, entry: entry)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isFocused ? Color.accentColor.opacity(0.10) : K9Surface.subtleFill(colorScheme))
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
                    isFocused
                        ? Color.accentColor.opacity(0.55)
                        : (entry.unread ? K9Hue.blue.borderColor : K9Surface.hairlineBorder(colorScheme)),
                    lineWidth: isFocused ? 1 : 0.5
                )
        )
        .id(Self.anchorId(entry.id))
    }
}
