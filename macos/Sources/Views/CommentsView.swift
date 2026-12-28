import AppKit
import SwiftUI

struct CommentsPane: View {
    @Bindable var store: K9Store
    let isActive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("k9.comments.listWidth") private var listWidth: Double = 400
    @State private var dragStartWidth: CGFloat?
    @State private var compactShowsThread = false
    @State private var focusesSearchOnReturn = false

    var body: some View {
        GeometryReader { geo in
            if geo.size.width < 640 {
                singlePane
            } else {
                let minList: CGFloat = 300
                let maxList = max(minList, min(560, geo.size.width - 400))
                let resolved = min(max(CGFloat(listWidth), minList), maxList)
                HStack(spacing: 0) {
                    CommentFeedColumn(store: store, onOpenThread: nil)
                        .frame(width: resolved)
                        .frame(maxHeight: .infinity)

                    K9ColumnResizeDivider(
                        onDragBegan: {
                            dragStartWidth = resolved
                        },
                        onDragChanged: { delta in
                            let base = dragStartWidth ?? resolved
                            listWidth = Double(min(max(base + delta, minList), maxList))
                        },
                        onDragEnded: {
                            dragStartWidth = nil
                        },
                        onReset: {
                            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                listWidth = 400
                            }
                        }
                    )

                    CommentThreadPane(store: store, onBack: nil)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .k9RaisedPanel()
                }
                .clipped()
            }
        }
        .task(id: "\(store.commentFeedSignature)|\(isActive)|\(store.connectionState.isConnected)") {
            guard isActive else { return }
            await store.fetchCommentFeed()
        }
    }

    @ViewBuilder
    private var singlePane: some View {
        let showsThread = compactShowsThread && store.selectedCommentItem != nil
        ZStack {
            if showsThread {
                CommentThreadPane(store: store, onBack: {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        compactShowsThread = false
                    }
                })
                .k9RaisedPanel(isLeading: true)
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else {
                CommentFeedColumn(
                    store: store,
                    onOpenThread: {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            compactShowsThread = true
                        }
                    },
                    focusesSearchOnAppear: $focusesSearchOnReturn
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }
        }
        .clipped()
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: showsThread)
        .onChange(of: store.searchFocusRequestId) {
            guard store.selectedTab == .comments, showsThread else { return }
            focusesSearchOnReturn = true
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                compactShowsThread = false
            }
        }
    }
}

private struct CommentDaySection: Identifiable {
    let id: String
    let title: String
    let items: [CommentFeedItem]
}

private struct CommentFeedColumn: View {
    @Bindable var store: K9Store
    var onOpenThread: (() -> Void)?
    var focusesSearchOnAppear: Binding<Bool> = .constant(false)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var filterPillNamespace
    @FocusState private var isSearchFocused: Bool
    @State private var keyMonitor: Any?

    var body: some View {
        VStack(spacing: 0) {
            header
            content(items: store.visibleCommentFeed)
        }
        .background(K9Surface.baseBackground(colorScheme))
        .onChange(of: store.searchFocusRequestId) {
            if store.selectedTab == .comments {
                isSearchFocused = true
            }
        }
        .onAppear {
            installKeyMonitor()
            if focusesSearchOnAppear.wrappedValue {
                focusesSearchOnAppear.wrappedValue = false
                Task { isSearchFocused = true }
            }
        }
        .onDisappear {
            removeKeyMonitor()
        }
    }

    private var header: some View {
        let unreadCount = store.unreadCommentDisplayCount
        return VStack(alignment: .leading, spacing: 8) {
            K9SearchField(
                prompt: String(localized: "Search comments, authors, or #number"),
                text: $store.commentSearchQuery,
                isFocused: $isSearchFocused
            )

            K9AdaptiveRow(alignment: .center, horizontalSpacing: 2, verticalSpacing: 4) {
                ForEach(K9CommentFilter.allCases) { filter in
                    FilterPillView(
                        title: filter.title,
                        isActive: store.commentFilter == filter,
                        count: filter == .unread ? unreadCount : 0,
                        namespace: filterPillNamespace,
                        colorScheme: colorScheme,
                        inset: FilterPillView.listInset,
                        onSelect: {
                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                store.commentFilter = filter
                            }
                        }
                    )
                }
            } trailing: {
                Button(String(localized: "Mark All as Read")) {
                    Task { await store.markAllCommentsReadInScope() }
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
                .fixedSize()
                .k9Disabled(
                    store.offlineReason ?? (unreadCount == 0 ? String(localized: "Every comment is read.") : nil)
                )
            }
            .frame(minHeight: K9TextScale.shared.scaled(28), alignment: .leading)
            .padding(.leading, K9Layout.listGutter - K9Layout.listInset - FilterPillView.listInset)
        }
        .padding(.horizontal, K9Layout.listInset)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func content(items: [CommentFeedItem]) -> some View {
        if !store.hasLoadedCommentFeed {
            if store.connectionState == .serverStopped {
                emptyState(
                    symbolName: "bubble.left.and.bubble.right",
                    title: String(localized: "K9 server is stopped"),
                    subtitle: String(localized: "Comments load once the K9 server is running."),
                    showsReset: false
                )
            } else if store.connectionState.isConnected, let loadError = store.commentFeedLoadError {
                K9EmptyState(
                    symbolName: "exclamationmark.triangle.fill",
                    hue: .red,
                    title: String(localized: "Couldn't load comments"),
                    message: loadError
                ) {
                    retryFeedButton
                }
            } else {
                K9Spinner(size: .area)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                if store.connectionState.isConnected, let loadError = store.commentFeedLoadError {
                    K9Callout(
                        hue: .red,
                        symbolName: "exclamationmark.triangle.fill",
                        message: K9Failure.message(String(localized: "Couldn't load the comments."), reason: loadError),
                        actions: {
                            retryFeedButton
                                .buttonStyle(.k9Filled)
                                .controlSize(.small)
                        }
                    )
                    .padding(.horizontal, K9Layout.listInset)
                    .padding(.bottom, 8)
                }
                loadedContent(items: items)
            }
        }
    }

    private var retryFeedButton: some View {
        Button {
            Task { await store.fetchCommentFeed() }
        } label: {
            K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
        }
    }

    @ViewBuilder
    private func loadedContent(items: [CommentFeedItem]) -> some View {
        if items.isEmpty {
            let isSearching = !store.commentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if store.commentFilter == .unread, !isSearching {
                emptyState(
                    symbolName: "checkmark.circle",
                    title: String(localized: "No Unread Comments"),
                    subtitle: String(localized: "New comments show up here."),
                    showsReset: false
                )
            } else if isSearching || store.commentFilter != .all {
                emptyState(
                    symbolName: "magnifyingglass",
                    title: String(localized: "No Matching Comments"),
                    subtitle: String(localized: "Try another word or number, or reset the filters."),
                    showsReset: true
                )
            } else {
                emptyState(
                    symbolName: "bubble.left.and.bubble.right",
                    title: String(localized: "No Comments Yet"),
                    subtitle: String(localized: "Comments others leave on your pull requests and issues show up here."),
                    showsReset: false
                )
            }
        } else {
            feedList(items)
        }
    }

    private func feedList(_ items: [CommentFeedItem]) -> some View {
        let sections = Self.daySections(items)
        let selectedId = store.selectedCommentId
        let scheme = colorScheme
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.items) { item in
                                CommentFeedRowView(
                                    item: item,
                                    line: taskLine(for: item),
                                    preview: store.translatedText(for: item.entry).map(TaskCommentEntry.plainPreview) ?? item.entry.plainPreview,
                                    isSelected: item.id == selectedId,
                                    colorScheme: scheme,
                                    onSelect: {
                                        isSearchFocused = false
                                        store.selectComment(item)
                                        onOpenThread?()
                                    },
                                    onOpenTask: {
                                        store.openCommentTask(item)
                                    }
                                )
                                .equatable()
                                .id(item.id)
                            }
                            Color.clear
                                .frame(height: 16)
                        } header: {
                            dayHeader(section.title)
                        }
                    }
                }
                .padding(.horizontal, K9Layout.listInset)
                .padding(.top, 1)
                .padding(.bottom, onOpenThread == nil ? K9Layout.listInset : K9Layout.pageBottomInset)
            }
            .k9ScrollEdgeFade(K9Surface.baseBackground(colorScheme), top: 0)
            .onChange(of: store.selectedCommentId) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    private func dayHeader(_ title: String) -> some View {
        Text(title)
            .font(.k9(.caption, weight: .semibold))
            .foregroundStyle(K9TextColor.primary)
            .padding(.horizontal, K9Layout.listGutter - K9Layout.listInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .bottom) {
                K9PinnedHeaderFade(color: K9Surface.baseBackground(colorScheme))
            }
            .accessibilityAddTraits(.isHeader)
    }

    private func taskLine(for item: CommentFeedItem) -> CommentTaskLine {
        guard let task = store.task(for: item.taskId) else {
            return CommentTaskLine(numberText: "", title: "", archived: nil)
        }
        return CommentTaskLine(
            numberText: task.isIssue ? "Issue \(task.displayNumber)" : task.displayNumber,
            title: task.title,
            archived: task.status == .archived
                ? CommentArchivedTag(
                    label: task.effectiveStatusDisplayLabel,
                    symbolName: task.effectiveStatusSymbolName,
                    tone: task.effectiveStatusTone
                )
                : nil
        )
    }

    private func emptyState(symbolName: String, title: String, subtitle: String, showsReset: Bool) -> some View {
        K9EmptyState(symbolName: symbolName, title: title, message: subtitle) {
            if showsReset {
                Button("Reset Filters") {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        store.commentSearchQuery = ""
                        store.commentFilter = .all
                    }
                }
            }
        }
    }

    private static func daySections(_ items: [CommentFeedItem]) -> [CommentDaySection] {
        let calendar = Calendar.current
        let now = Date()
        var sections: [CommentDaySection] = []
        var currentDay: Date?
        var currentKey = ""
        var bucket: [CommentFeedItem] = []

        func flush() {
            guard !bucket.isEmpty else { return }
            sections.append(CommentDaySection(id: currentKey, title: dayTitle(currentDay, calendar: calendar, now: now), items: bucket))
            bucket = []
        }

        for item in items {
            let day = item.entry.createdAtDate.map { calendar.startOfDay(for: $0) }
            let key = day.map { String(Int($0.timeIntervalSince1970)) } ?? "earlier"
            if key != currentKey {
                flush()
                currentKey = key
                currentDay = day
            }
            bucket.append(item)
        }
        flush()
        return sections
    }

    private static func dayTitle(_ day: Date?, calendar: Calendar, now: Date) -> String {
        guard let day else { return String(localized: "Earlier") }
        if calendar.isDateInToday(day) {
            return String(localized: "Today")
        }
        if calendar.isDateInYesterday(day) {
            return String(localized: "Yesterday")
        }
        if calendar.isDate(day, equalTo: now, toGranularity: .year) {
            return day.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated))
        }
        return day.formatted(.dateTime.year().month(.abbreviated).day())
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.isEmpty || flags == [.numericPad, .function] || flags == [.function] else {
                return event
            }
            guard let keyWindow = NSApp.keyWindow,
                  event.window === keyWindow,
                  keyWindow.attachedSheet == nil,
                  keyWindow.sheetParent == nil,
                  keyWindow.parent == nil
            else {
                return event
            }
            let isCommentsTab = MainActor.assumeIsolated { store.selectedTab == .comments }
            guard isCommentsTab else {
                return event
            }
            if let editor = keyWindow.firstResponder as? NSTextView {
                let inSearchField = MainActor.assumeIsolated { isSearchFocused }
                if !inSearchField || editor.hasMarkedText() {
                    return event
                }
                if event.keyCode == 53 {
                    if MainActor.assumeIsolated({ store.commentSearchQuery.isEmpty }) {
                        MainActor.assumeIsolated {
                            isSearchFocused = false
                        }
                        keyWindow.makeFirstResponder(nil)
                    } else {
                        MainActor.assumeIsolated {
                            store.commentSearchQuery = ""
                        }
                    }
                    return nil
                }
                if event.keyCode == 36 || event.keyCode == 76 {
                    return event
                }
            }
            switch event.keyCode {
            case 126:
                MainActor.assumeIsolated {
                    store.stepCommentSelection(delta: -1)
                }
                return nil
            case 125:
                MainActor.assumeIsolated {
                    store.stepCommentSelection(delta: 1)
                }
                return nil
            case 36, 76:
                let opened = MainActor.assumeIsolated { () -> Bool in
                    guard let item = store.selectedCommentItem else { return false }
                    store.openCommentTask(item)
                    return true
                }
                return opened ? nil : event
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

private struct CommentArchivedTag: Equatable {
    let label: String
    let symbolName: String
    let tone: K9StatusTone
}

private struct CommentTaskLine: Equatable {
    let numberText: String
    let title: String
    let archived: CommentArchivedTag?
}

private struct CommentFeedRowView: View, Equatable {
    let item: CommentFeedItem
    let line: CommentTaskLine
    let preview: String
    let isSelected: Bool
    let colorScheme: ColorScheme
    let onSelect: () -> Void
    let onOpenTask: () -> Void

    @State private var isHovered = false

    private static var isDoubleClick: Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp else { return false }
        return event.clickCount >= 2
    }

    static func == (lhs: CommentFeedRowView, rhs: CommentFeedRowView) -> Bool {
        lhs.item == rhs.item
            && lhs.line == rhs.line
            && lhs.preview == rhs.preview
            && lhs.isSelected == rhs.isSelected
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        let entry = item.entry
        let primary: Color = K9TextColor.primary
        let secondary: Color = K9TextColor.secondary
        let tertiary: Color = K9TextColor.tertiary

        Button {
            if Self.isDoubleClick {
                onOpenTask()
            } else {
                onSelect()
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                K9AvatarView(login: entry.author, size: 24)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(verbatim: entry.author)
                            .font(.k9(.caption, weight: entry.unread ? .semibold : .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        entry.kindText
                            .font(.k9(.caption))
                            .foregroundStyle(entry.kindColor)
                            .lineLimit(1)
                        if let source = entry.sourceLabel {
                            Text(source)
                                .font(.k9(.caption))
                                .foregroundStyle(secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        if entry.unread {
                            Circle()
                                .fill(K9Hue.blue.symbolColor)
                                .k9IconSlot(6, height: 6)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                                .padding(.trailing, 2)
                                .accessibilityHidden(true)
                        }
                        Text(K9Formatter.formatTime(entry.createdAtDate))
                            .font(.k9(.meta))
                            .monospacedDigit()
                            .foregroundStyle(tertiary)
                            .fixedSize()
                    }
                    HStack(alignment: .center, spacing: 4) {
                        Text(verbatim: line.numberText)
                            .font(.k9(.meta))
                            .monospacedDigit()
                            .foregroundStyle(tertiary)
                            .fixedSize()
                        Text(verbatim: line.title)
                            .font(.k9(.meta))
                            .foregroundStyle(tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let archived = line.archived {
                            K9MiniTag(
                                text: archived.label,
                                symbolName: archived.symbolName,
                                hue: archived.tone.hue
                            )
                        }
                    }
                    if !preview.isEmpty {
                        Text(verbatim: preview)
                            .font(.k9(.caption))
                            .foregroundStyle((entry.unread ? K9TextColor.primary : K9TextColor.secondary))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, K9Layout.listGutter - K9Layout.listInset)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                K9RowBackground(
                    isSelected: isSelected,
                    isHovered: isHovered,
                    colorScheme: colorScheme
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button(String(localized: "Open Task")) {
                onOpenTask()
            }
            if let url = entry.url.flatMap(URL.init(string:)) {
                Button(String(localized: "Open on GitHub")) {
                    NSWorkspace.shared.open(url)
                }
                Button(String(localized: "Copy Link")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(preview: preview))
        .accessibilityHint(String(localized: "Double-click to open the task."))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilityText(preview: String) -> String {
        var parts: [String] = []
        if item.entry.unread {
            parts.append(String(localized: "Unread"))
        }
        parts.append(item.entry.author)
        parts.append("\(line.numberText) \(line.title)")
        if !preview.isEmpty {
            parts.append(preview)
        }
        return parts.joined(separator: ", ")
    }
}

private struct CommentThreadPane: View {
    @Bindable var store: K9Store
    var onBack: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let item = store.selectedCommentItem, let task = store.task(for: item.taskId) {
                CommentThreadView(store: store, item: item, task: task, onBack: onBack)
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(K9Surface.panelBackground(colorScheme))
    }

    private var placeholder: some View {
        K9EmptyState(
            symbolName: "bubble.left.and.bubble.right",
            title: String(localized: "Select a Comment"),
            message: String(localized: "Pick a comment to read its thread here. Double-click or press Return to open its task.")
        )
    }
}

private struct CommentThreadView: View {
    @Bindable var store: K9Store
    let item: CommentFeedItem
    let task: TaskRecord
    var onBack: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var width: CGFloat = 700

    private var response: TaskCommentsResponse? {
        store.taskCommentsByTaskId[task.id]
    }

    private var thread: [TaskCommentEntry] {
        var entries = response?.comments ?? []
        if !entries.contains(where: { $0.id == item.id }) {
            entries.append(item.entry)
        }
        return entries.sorted { $0.createdAt < $1.createdAt }
    }

    private var fetchKey: String {
        "\(task.id)|\(task.latestCommentAt ?? "")|\(task.unreadCommentCount)|\(task.commentsReadAt ?? "")|\(store.connectionState.isConnected)"
    }

    private var loadError: String? {
        store.connectionState.isConnected ? store.taskCommentsLoadErrors[task.id] : nil
    }

    var body: some View {
        let entries = thread
        VStack(spacing: 0) {
            headerBar
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        titleBlock
                        threadHeader(count: entries.count)
                        if let loadError {
                            failureCallout(loadError)
                        }
                        K9CommentSummaryView(store: store, task: task)
                        ForEach(entries) { entry in
                            K9CommentEntryCard(
                                store: store,
                                taskId: task.id,
                                entry: entry,
                                isFocused: entry.id == item.id
                            )
                            .id(entry.id)
                        }
                        if let state = item.entry.k9State {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Image(systemName: state.symbolName)
                                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                                    .foregroundStyle(state.tone.symbolColor)
                                    .accessibilityHidden(true)
                                Text(state.help(reason: item.entry.k9Reason))
                                    .font(.k9(.caption))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundStyle(K9TextColor.secondary)
                            .padding(.top, 2)
                        }
                        if task.acceptsGitHubComments {
                            K9GitHubCommentComposer(store: store, task: task)
                        }
                    }
                    .padding(.top, 16)
                    .padding(.bottom, K9Layout.pageBottomInset)
                    .k9PageColumn(width: width)
                    .k9LoadsCommentSummary(store: store, task: task)
                }
                .k9ScrollEdgeFade(K9Surface.panelBackground(colorScheme))
                .task(id: "\(item.id)|\(response != nil)") {
                    try? await Task.sleep(for: .milliseconds(60))
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(item.id, anchor: .center)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(newWidth - width) >= 1 {
                width = newWidth
            }
        }
        .task(id: fetchKey) {
            await store.fetchTaskComments(for: task.id)
        }
        .task(id: translationKey(entries)) {
            guard response != nil else { return }
            await store.ensureCommentTranslations(taskId: task.id, entries: entries)
        }
    }

    private func translationKey(_ entries: [TaskCommentEntry]) -> String {
        guard response != nil else { return "" }
        return "\(task.id)|\(store.connectionState.isConnected)|" + entries.map(\.id).joined(separator: ",")
    }

    private var kindPrefix: String? {
        if task.isPR {
            return "PR"
        }
        if task.isLocal {
            return nil
        }
        return "Issue"
    }

    private var headerBar: some View {
        let link = item.entry.url.flatMap(URL.init(string:)) ?? URL(string: task.url)
        return HStack(alignment: .center, spacing: 8) {
            if let onBack {
                K9CompactBackButton(title: String(localized: "Comments"), action: onBack)
                    .padding(.leading, -K9QuietButtonStyle.inset)
            }
            Text(verbatim: [[kindPrefix, task.displayNumber].compactMap { $0 }.joined(separator: " "), store.repoTag(for: task)]
                .compactMap { $0 }
                .joined(separator: " · "))
                .font(.k9(.caption))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if let link {
                if width < 520 {
                    K9IconButton(symbolName: "arrow.up.right.square", label: String(localized: "Open on GitHub")) {
                        NSWorkspace.shared.open(link)
                    }
                } else {
                    Button {
                        NSWorkspace.shared.open(link)
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Open on GitHub"), symbolName: "arrow.up.right.square")
                    }
                    .buttonStyle(K9QuietButtonStyle())
                    .fixedSize()
                    .help(String(localized: "Open this comment on GitHub"))
                }
            }
            Button {
                store.openCommentTask(item)
            } label: {
                K9ActionButtonLabel(title: String(localized: "Open Task"), symbolName: "arrow.right.circle")
            }
            .buttonStyle(K9QuietButtonStyle())
            .fixedSize()
            .help(onBack == nil ? String(localized: "Open Task (⏎)") : String(localized: "Open Task"))
            .padding(.trailing, -K9QuietButtonStyle.inset)
        }
        .k9PageColumn(width: width)
        .frame(height: K9TextScale.shared.scaled(42))
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: task.title)
                .font(.k9(.title, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 6) {
                if let turn = store.turnGroup(for: task) {
                    K9StatusBadge(text: turn.title, tone: turn.tone)
                        .fixedSize()
                }
                if task.status == .archived {
                    K9StatusBadge(
                        text: task.effectiveStatusDisplayLabel,
                        tone: task.effectiveStatusTone,
                        symbolName: task.effectiveStatusSymbolName
                    )
                    .fixedSize()
                }
                if !task.author.isEmpty, !task.isLocal {
                    HStack(alignment: .center, spacing: 6) {
                        K9AvatarView(login: task.author, size: 18)
                        Text(verbatim: task.author)
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                    }
                }
                if task.isPR, let additions = task.additions, let deletions = task.deletions {
                    K9DiffStat(additions: additions, deletions: deletions)
                        .fixedSize()
                }
            }
        }
    }

    private func threadHeader(count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(localized: "Comments"))
                .font(.k9(.headline, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .accessibilityAddTraits(.isHeader)
            if response != nil {
                K9CountBadge(count: count)
            } else if loadError == nil, store.connectionState != .serverStopped {
                K9Spinner()
                    .accessibilityLabel(String(localized: "Loading comments…"))
            }
        }
    }

    private func failureCallout(_ message: String) -> some View {
        K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: message, actions: {
            Button {
                Task { await store.fetchTaskComments(for: task.id) }
            } label: {
                K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
            }
            .buttonStyle(.k9Filled)
            .controlSize(.small)
        })
    }
}
