import AppKit
import SwiftUI

struct TaskCommentsCardView: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @K9StoredExpansion("k9.inspector.commentsExpanded") private var isExpanded = true
    @State private var showsAll = false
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

    private var loadError: String? {
        isConnected ? store.taskCommentsLoadErrors[task.id] : nil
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
                K9StatusBadge(text: String(localized: "\(newCount) New"), tone: .blue)
            }
        } content: {
            cardContent
        }
        .onChange(of: task.id) { _, _ in
            showsAll = false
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
            await store.fetchTaskComments(for: task.id)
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
        VStack(alignment: .leading, spacing: 0) {
            commentList
            if canComment {
                if !entries.isEmpty || response == nil {
                    K9RowDivider()
                }
                K9GitHubCommentComposer(store: store, task: task, isOnPage: false)
                    .padding(K9Layout.cardInset)
            }
        }
    }

    @ViewBuilder
    private var commentList: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let loadError {
                    failureCallout(loadError)
                }
                entryList
            }
            .padding(K9Layout.cardInset)
        } else if response != nil {
            if !canComment {
                K9EmptyRow(String(localized: "Comments from GitHub show up here."))
            }
        } else if store.connectionState == .serverStopped {
            K9EmptyRow(String(localized: "Comments load once the K9 server is running."))
        } else if let loadError {
            failureCallout(loadError)
                .padding(K9Layout.cardInset)
        } else {
            K9LoadingRow(message: String(localized: "Loading comments…"))
                .padding(K9Layout.cardInset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var entryList: some View {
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
                K9TextButton(
                    title: showsAll
                        ? String(localized: "Show Less")
                        : String(localized: "Show All (\(String(entries.count)))")
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsAll.toggle()
                    }
                }
            }
        }
        .k9LoadsCommentSummary(store: store, task: task)
    }

    private func failureCallout(_ message: String) -> some View {
        K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: message, actions: {
            Button {
                Task { await store.fetchTaskComments(for: task.id) }
            } label: {
                K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        })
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

    private func entryRow(_ entry: TaskCommentEntry) -> some View {
        K9CommentEntryCard(
            store: store,
            taskId: task.id,
            entry: entry,
            isFocused: entry.id == focusedCommentId,
            showsK9State: true
        )
        .id(Self.anchorId(entry.id))
    }
}
