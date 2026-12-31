import SwiftUI

struct SidebarView: View {
    @Bindable var store: K9Store
    var onSelectNavigation: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isSearchingConversations = false
    @State private var conversationQuery = ""
    @FocusState private var isConversationSearchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            K9WindowDragArea()
                .frame(height: K9Surface.topChromeHeight)

            SidebarScopeSwitcher(
                store: store,
                onSelectNavigation: onSelectNavigation
            )
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            let previews = visiblePreviews
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    queuesSection
                    if !previews.isEmpty {
                        previewsSection(previews)
                            .padding(.top, 20)
                    }
                    conversationsHeader
                        .padding(.top, 20)
                    conversationsList
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .padding(.bottom, 14)
            }
            .k9ScrollEdgeFade(K9Surface.baseBackground(colorScheme), top: 28, bottom: 40)
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 2) {
                if store.showsFinishSetup {
                    SidebarFinishSetupRow(colorScheme: colorScheme) {
                        store.openSetupGuide(at: store.firstIncompleteSetupStep)
                        onSelectNavigation?()
                    }
                    .transition(.opacity)
                }
                if !store.cloudTests.isEmpty {
                    SidebarCloudTestsFooterRow(
                        store: store,
                        colorScheme: colorScheme,
                        onSelectNavigation: onSelectNavigation
                    )
                    .transition(.opacity)
                }
                if store.scopeHasIOSRepo {
                    SidebarSimulatorFooterRow(
                        store: store,
                        colorScheme: colorScheme,
                        reduceMotion: reduceMotion,
                        onSelectNavigation: onSelectNavigation
                    )
                }
                SidebarServerFooterView(
                    store: store,
                    onSelectNavigation: onSelectNavigation
                )
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .frame(maxHeight: .infinity)
        .background(K9Surface.baseBackground(colorScheme))
    }

    private var queuesSection: some View {
        let visible = K9Tab.allCases.filter { $0 != .workbench && $0 != .settings && store.isTabVisible($0) }
        let browse = visible.filter(\.isBrowseTab)
        let tools = visible.filter(\.isToolTab)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(visible.filter { !$0.isBrowseTab && !$0.isToolTab }) { tab in
                tabRow(tab)
            }
            if !browse.isEmpty {
                navSectionHeader(String(localized: "Browse"))
                ForEach(browse) { tab in
                    tabRow(tab)
                }
            }
            if !tools.isEmpty {
                navSectionHeader(String(localized: "Tools"))
                ForEach(tools) { tab in
                    tabRow(tab)
                }
            }
        }
    }

    private func navSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.k9(.meta, weight: .medium))
            .foregroundStyle(K9TextColor.tertiary)
            .padding(.horizontal, 8)
            .padding(.top, 18)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func tabRow(_ tab: K9Tab) -> some View {
        SidebarTabRow(
            tab: tab,
            isSelected: store.selectedTab == tab,
            badgeCount: count(for: tab),
            dot: statusDot(for: tab),
            colorScheme: colorScheme,
            reduceMotion: reduceMotion,
            onSelect: {
                store.selectTab(tab)
                onSelectNavigation?()
            }
        )
        .equatable()
    }

    private var filteredConversations: [WorkbenchSessionSummary] {
        let query = conversationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.visibleWorkbenchSessions }
        return store.visibleWorkbenchSessions.filter { session in
            session.title.localizedCaseInsensitiveContains(query)
                || (session.preview?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var conversationsHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 2) {
                Text(store.showsArchivedWorkbenchSessions ? String(localized: "Archived Conversations") : K9Tab.workbench.title)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                K9IconButton(
                    symbolName: "magnifyingglass",
                    label: isSearchingConversations
                        ? String(localized: "Hide Search")
                        : String(localized: "Search Conversations"),
                    size: .compact,
                    isOn: isSearchingConversations
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        if isSearchingConversations {
                            closeConversationSearch()
                        } else {
                            isSearchingConversations = true
                            isConversationSearchFocused = true
                        }
                    }
                }
                K9IconButton(
                    symbolName: "square.and.pencil",
                    label: String(localized: "New Conversation"),
                    shortcut: "⇧⌘N",
                    size: .compact
                ) {
                    startNewConversation()
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 3)
            .frame(minHeight: 24)

            if isSearchingConversations {
                conversationSearchField
                    .transition(.opacity)
            }
        }
        .padding(.bottom, 4)
    }

    private var conversationSearchField: some View {
        K9SearchField(
            prompt: String(localized: "Search conversations"),
            text: $conversationQuery,
            isFocused: $isConversationSearchFocused,
            onLeave: {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    closeConversationSearch()
                }
            }
        )
    }

    private func closeConversationSearch() {
        conversationQuery = ""
        isConversationSearchFocused = false
        isSearchingConversations = false
    }

    private var conversationsList: some View {
        let sessions = filteredConversations
        let isSearching = !conversationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let showsDraftRow = store.selectedTab == .workbench
            && store.selectedWorkbenchSessionId == nil
            && !store.showsArchivedWorkbenchSessions
            && !isSearching
        let isWorkbenchTab = store.selectedTab == .workbench
        let selectedSessionId = store.selectedWorkbenchSessionId
        let unreadIds = store.unreadWorkbenchSessionIds
        let offlineReason = store.offlineReason
        let isServerStopped = store.connectionState == .serverStopped
        let scheme = colorScheme
        let reduced = reduceMotion

        return LazyVStack(alignment: .leading, spacing: 2) {
            if showsDraftRow {
                draftConversationRow
            }
            ForEach(sessions) { session in
                SidebarConversationRow(
                    session: session,
                    isSelected: isWorkbenchTab && selectedSessionId == session.id,
                    isUnread: unreadIds.contains(session.id),
                    isServerStopped: isServerStopped,
                    offlineReason: offlineReason,
                    colorScheme: scheme,
                    reduceMotion: reduced,
                    onSelect: {
                        store.selectWorkbenchSession(session)
                        onSelectNavigation?()
                    },
                    onRename: {
                        store.selectWorkbenchSession(session)
                        store.renamingWorkbenchSessionId = session.id
                        onSelectNavigation?()
                    },
                    onToggleArchive: {
                        Task { await store.setWorkbenchSessionArchived(session.id, archived: !session.isArchived) }
                    }
                )
                .equatable()
            }
            if sessions.isEmpty && !showsDraftRow {
                if store.snapshot != nil {
                    K9EmptyRow(
                        isSearching
                            ? String(localized: "No conversations match your search.")
                            : (store.showsArchivedWorkbenchSessions
                                ? String(localized: "Archived conversations show up here.")
                                : String(localized: "Conversations with the K9 Agent show up here."))
                    )
                } else if store.connectionState == .serverStopped {
                    K9EmptyRow(String(localized: "Conversations load once the K9 server is running."))
                } else {
                    K9Spinner(size: .area)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
            }
            if !isSearching {
                let showsArchived = store.showsArchivedWorkbenchSessions
                SidebarArchiveToggleRow(
                    showsArchived: showsArchived,
                    count: store.workbenchSessionCount(archived: !showsArchived),
                    colorScheme: scheme
                ) {
                    store.showsArchivedWorkbenchSessions.toggle()
                    store.selectTab(.workbench)
                    onSelectNavigation?()
                }
                .equatable()
            }
        }
    }

    private var draftConversationRow: some View {
        SidebarConversationRowLabel(
            title: String(localized: "New Conversation"),
            stamp: String(localized: "Now"),
            isSelected: true,
            isHovered: false,
            isUnread: false,
            colorScheme: colorScheme,
            reduceMotion: reduceMotion
        ) {
            EmptyView()
        }
        .accessibilityAddTraits(.isSelected)
    }

    private func startNewConversation() {
        closeConversationSearch()
        store.startWorkbenchConversation()
        onSelectNavigation?()
    }

    private var visiblePreviews: [WebPreview] {
        guard store.scopeHasWebRepo else { return [] }
        return store.scopedPreviews
    }

    private func previewsSection(_ previews: [WebPreview]) -> some View {
        let activeCount = previews.filter(\.isActive).count
        let activeCountText = String(localized: "\(String(activeCount)) of \(String(previews.count)) previews running")
        let activePreviewTaskId = store.activePreviewTaskId
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(String(localized: "Previews"))
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Text(verbatim: "\(String(activeCount))/\(String(previews.count))")
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    .help(activeCountText)
                    .accessibilityLabel(activeCountText)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            ForEach(previews) { preview in
                let isActive = activePreviewTaskId == preview.taskId
                let task = store.task(for: preview.taskId)
                SidebarPreviewRow(
                    preview: preview,
                    title: task?.title ?? String(localized: "Preview"),
                    numberText: task?.displayNumber,
                    isActive: isActive,
                    colorScheme: colorScheme,
                    onToggle: {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            if isActive {
                                store.closePreview()
                            } else {
                                store.openPreview(taskId: preview.taskId)
                            }
                        }
                        onSelectNavigation?()
                    },
                    onOpenTask: {
                        guard let task = store.task(for: preview.taskId) else { return }
                        store.jumpToTaskDetail(task)
                        onSelectNavigation?()
                    }
                )
                .equatable()
            }
        }
    }

    private func count(for tab: K9Tab) -> Int {
        switch tab {
        case .overview:
            return store.waitingOnYouCount
        case .liveRex:
            return store.liveRexTabCount
        case .runtime:
            return store.runningCount
        case .comments:
            return store.unreadCommentDisplayCount
        case .workbench, .prs, .issues, .evaluations, .local, .settings:
            return 0
        }
    }

    private func statusDot(for tab: K9Tab) -> SidebarStatusDot? {
        switch tab {
        case .workbench, .comments:
            return nil
        case .overview:
            return store.hasAgentReplyInScope
                ? SidebarStatusDot(hue: .blue, label: String(localized: "New reply"))
                : nil
        case .liveRex:
            if store.allAwaitingInputCount > 0 || store.hasBlockedAgentInScope {
                return SidebarStatusDot(hue: .amber, label: String(localized: "An agent is waiting for you"))
            }
            if store.runningCount > 0 || store.hasWorkingAgentInScope {
                return SidebarStatusDot(hue: .blue, label: String(localized: "An agent is working"))
            }
            return nil
        case .runtime:
            return store.allAwaitingInputCount > 0
                ? SidebarStatusDot(hue: .amber, label: String(localized: "An agent is waiting for you"))
                : nil
        case .prs, .issues, .evaluations, .local, .settings:
            return nil
        }
    }
}

private struct SidebarStatusDot: Equatable {
    let hue: K9Hue
    let label: String
}

private struct SidebarTabRow: View, Equatable {
    let tab: K9Tab
    let isSelected: Bool
    let badgeCount: Int
    let dot: SidebarStatusDot?
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    static func == (lhs: SidebarTabRow, rhs: SidebarTabRow) -> Bool {
        lhs.tab == rhs.tab
            && lhs.isSelected == rhs.isSelected
            && lhs.badgeCount == rhs.badgeCount
            && lhs.dot == rhs.dot
            && lhs.colorScheme == rhs.colorScheme
            && lhs.reduceMotion == rhs.reduceMotion
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: tab.symbolName)
                    .font(.k9Icon(K9IconSize.standard, weight: .regular))
                    .foregroundStyle(isSelected ? K9TextColor.primary : K9TextColor.secondary)
                    .k9IconSlot(18)

                Text(tab.title)
                    .font(.k9(.body))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if let dot {
                    Circle()
                        .fill(dot.hue.symbolColor)
                        .k9IconSlot(6, height: 6)
                        .help(dot.label)
                        .accessibilityLabel(dot.label)
                }

                if badgeCount > 0 {
                    K9CountBadge(count: badgeCount, hue: tab == .overview ? .amber : nil)
                        .k9Help(waitingText)
                        .accessibilityLabel(waitingText ?? String(badgeCount))
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: K9TextScale.shared.scaled(30))
            .background(
                K9RowBackground(
                    isSelected: isSelected,
                    isHovered: isHovered,
                    colorScheme: colorScheme
                )
                .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: isSelected)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var waitingText: String? {
        tab == .overview ? String(localized: "\(String(badgeCount)) waiting on you") : nil
    }
}

private struct SidebarConversationRow: View, Equatable {
    let session: WorkbenchSessionSummary
    let isSelected: Bool
    let isUnread: Bool
    let isServerStopped: Bool
    let offlineReason: String?
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    let onSelect: () -> Void
    let onRename: () -> Void
    let onToggleArchive: () -> Void

    @State private var isHovered = false

    static func == (lhs: SidebarConversationRow, rhs: SidebarConversationRow) -> Bool {
        lhs.session == rhs.session
            && lhs.isSelected == rhs.isSelected
            && lhs.isUnread == rhs.isUnread
            && lhs.isServerStopped == rhs.isServerStopped
            && lhs.offlineReason == rhs.offlineReason
            && lhs.colorScheme == rhs.colorScheme
            && lhs.reduceMotion == rhs.reduceMotion
    }

    var body: some View {
        let stamp = K9Formatter.formatListStamp(session.updatedAt)

        Button(action: onSelect) {
            SidebarConversationRowLabel(
                title: session.title,
                stamp: stamp,
                isSelected: isSelected,
                isHovered: isHovered,
                isUnread: isUnread,
                colorScheme: colorScheme,
                reduceMotion: reduceMotion
            ) {
                indicator
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button(String(localized: "Rename"), action: onRename)
                .k9Disabled(offlineReason, when: session.isArchived)
            Divider()
            if session.isArchived {
                Button(String(localized: "Restore"), action: onToggleArchive)
                    .k9Disabled(offlineReason)
            } else {
                Button(String(localized: "Archive"), action: onToggleArchive)
                    .k9Disabled(offlineReason, when: session.busy)
            }
        }
        .help(session.title)
        .accessibilityLabel(accessibilityLabel(stamp: stamp))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var isWorking: Bool {
        session.busy && !isServerStopped
    }

    private var waitingText: String? {
        if session.pendingActions > 0 {
            return String(localized: "Waiting for your confirmation")
        }
        return session.openQuestions > 0 && !session.isArchived ? String(localized: "Waiting for your answer") : nil
    }

    @ViewBuilder
    private var indicator: some View {
        if let waitingText {
            K9AgentIndicatorView(mark: .blocked, label: waitingText)
        } else if isWorking {
            K9AgentIndicatorView(
                mark: .working,
                label: WorkbenchFormat.activityLabel(session.activity)
            )
        } else if isUnread {
            K9AgentIndicatorView(mark: .replied, label: String(localized: "New reply"))
        }
    }

    private func accessibilityLabel(stamp: String) -> String {
        var parts = [session.title]
        if let waitingText {
            parts.append(waitingText)
        } else if isWorking {
            parts.append(WorkbenchFormat.activityLabel(session.activity))
        } else if isUnread {
            parts.append(String(localized: "New reply"))
        }
        parts.append(stamp)
        return parts.joined(separator: ", ")
    }
}

private struct SidebarConversationRowLabel<Indicator: View>: View {
    let title: String
    let stamp: String
    let isSelected: Bool
    let isHovered: Bool
    let isUnread: Bool
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    @ViewBuilder let indicator: () -> Indicator

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.k9(.body, weight: isUnread ? .semibold : .regular))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            indicator()
            Text(stamp)
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(minHeight: K9TextScale.shared.scaled(30))
        .background(
            K9RowBackground(
                isSelected: isSelected,
                isHovered: isHovered,
                colorScheme: colorScheme
            )
            .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: isSelected)
        )
        .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
    }
}

private struct SidebarArchiveToggleRow: View, Equatable {
    let showsArchived: Bool
    let count: Int
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    static func == (lhs: SidebarArchiveToggleRow, rhs: SidebarArchiveToggleRow) -> Bool {
        lhs.showsArchived == rhs.showsArchived
            && lhs.count == rhs.count
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 6) {
                if showsArchived {
                    Image(systemName: "chevron.left")
                        .font(.k9Icon(K9IconSize.compact, weight: .medium))
                }
                Text(showsArchived ? String(localized: "Back to Conversations") : String(localized: "Archived"))
                    .font(.k9(.caption))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if count > 0 {
                    K9CountBadge(count: count)
                }
            }
            .foregroundStyle(isHovered ? K9TextColor.primary : K9TextColor.secondary)
            .padding(.horizontal, 8)
            .frame(minHeight: K9TextScale.shared.scaled(30))
            .background(
                K9RowBackground(isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
    }
}

private struct SidebarFinishSetupRow: View {
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "checklist")
                    .font(.k9Icon(K9IconSize.standard, weight: .regular))
                    .foregroundStyle(K9TextColor.secondary)
                    .k9IconSlot(18)

                Text("Finish Setup")
                    .font(.k9(.body))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Circle()
                    .fill(K9Hue.amber.symbolColor)
                    .k9IconSlot(6, height: 6)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: K9TextScale.shared.scaled(30))
            .background(
                K9RowBackground(isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .help(String(localized: "Setup isn't finished."))
        .accessibilityHint(String(localized: "Setup isn't finished."))
    }
}

private struct SidebarPreviewRow: View, Equatable {
    let preview: WebPreview
    let title: String
    let numberText: String?
    let isActive: Bool
    let colorScheme: ColorScheme
    let onToggle: () -> Void
    let onOpenTask: () -> Void

    @State private var isHovered = false

    static func == (lhs: SidebarPreviewRow, rhs: SidebarPreviewRow) -> Bool {
        lhs.preview == rhs.preview
            && lhs.title == rhs.title
            && lhs.numberText == rhs.numberText
            && lhs.isActive == rhs.isActive
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "globe")
                    .font(.k9Icon(K9IconSize.standard, weight: .regular))
                    .foregroundStyle(isActive ? K9TextColor.primary : K9TextColor.secondary)
                    .k9IconSlot(18)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.k9(.body))
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(verbatim: detailText)
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if preview.isStarting {
                    K9Spinner()
                        .help(preview.displayLabel)
                        .accessibilityHidden(true)
                } else {
                    Circle()
                        .fill(preview.tone.symbolColor)
                        .k9IconSlot(6, height: 6)
                        .help(preview.displayLabel)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                K9RowBackground(
                    isSelected: isActive,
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
            Button(toggleTitle, systemImage: "globe", action: onToggle)
            if numberText != nil {
                Button(String(localized: "Open Task"), systemImage: "arrow.right.circle", action: onOpenTask)
            }
            if let url = URL(string: preview.url) {
                Divider()
                Button(String(localized: "Open in Browser"), systemImage: "arrow.up.right.square") {
                    NSWorkspace.shared.open(url)
                }
                Button(String(localized: "Copy Link"), systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(preview.url, forType: .string)
                }
            }
        }
        .help(helpText)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var toggleTitle: String {
        isActive ? String(localized: "Hide Live Preview") : String(localized: "Show Live Preview")
    }

    private var helpText: String {
        "\(toggleTitle)\n\(preview.url)"
    }

    private var detailText: String {
        [preview.displayLabel, ":\(String(preview.port))", numberText].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct SidebarCloudTestRow: View {
    let slot: CloudTestSlotStatus
    let task: TaskRecord?
    let taskLabel: String?
    let onOpenURL: (URL) -> Void
    let onOpenTask: (TaskRecord) -> Void

    var body: some View {
        K9PopoverMenuRow(
            title: titleText,
            subtitle: subtitleText,
            tone: slot.tone,
            toneLabel: slot.displayLabel,
            trailingSymbolName: trailingSymbolName,
            action: primaryAction
        )
        .disabled(slot.sessionURL == nil && task == nil)
        .contextMenu {
            if let url = slot.sessionURL {
                Button(String(localized: "Open in Browser"), systemImage: "arrow.up.right.square") {
                    onOpenURL(url)
                }
                Button(String(localized: "Copy Link"), systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
            if let task {
                if slot.sessionURL != nil {
                    Divider()
                }
                Button(String(localized: "Open Task"), systemImage: "arrow.right.circle") {
                    onOpenTask(task)
                }
            }
        }
        .help(helpText)
    }

    private var titleText: String {
        if let task {
            return "\(task.displayNumber) · \(task.title)"
        }
        if let taskLabel, !taskLabel.isEmpty {
            return taskLabel
        }
        if !slot.repoDisplayName.isEmpty {
            return slot.repoDisplayName
        }
        return String(localized: "Slot \(String(slot.slot))")
    }

    private var subtitleText: String {
        slot.conciseCommand.isEmpty
            ? slot.displayLabel
            : "\(slot.displayLabel) · \(slot.conciseCommand)"
    }

    private var trailingSymbolName: String? {
        if slot.sessionURL != nil {
            return "arrow.up.right.square"
        }
        return task != nil ? "chevron.right" : nil
    }

    private var helpText: String {
        var lines = [titleText, subtitleText]
        if let url = slot.sessionURL {
            lines.append(url.absoluteString)
            lines.append(String(localized: "Click to open the cloud test in your browser."))
        } else if task != nil {
            lines.append(String(localized: "Click to open the task."))
        }
        return lines.joined(separator: "\n")
    }

    private func primaryAction() {
        if let url = slot.sessionURL {
            onOpenURL(url)
        } else if let task {
            onOpenTask(task)
        }
    }
}

private struct SidebarCloudTestsFooterRow: View {
    @Bindable var store: K9Store
    let colorScheme: ColorScheme
    var onSelectNavigation: (() -> Void)?

    @State private var isHovered = false
    @State private var isPopoverPresented = false

    var body: some View {
        Button {
            isPopoverPresented.toggle()
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "cloud")
                    .font(.k9Icon(K9IconSize.standard, weight: .regular))
                    .foregroundStyle(K9TextColor.secondary)
                    .k9IconSlot(18)
                Text(String(localized: "Cloud Tests"))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                HStack(alignment: .center, spacing: 6) {
                    Circle()
                        .fill(K9Hue.blue.symbolColor)
                        .k9IconSlot(6, height: 6)
                        .accessibilityHidden(true)
                    Text(verbatim: countText)
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: K9TextScale.shared.scaled(28))
            .background(
                K9RowBackground(
                    isSelected: isPopoverPresented,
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
        .onChange(of: store.cloudTests.isEmpty) { _, isEmpty in
            if isEmpty {
                isPopoverPresented = false
            }
        }
        .help(helpText)
        .accessibilityLabel("\(String(localized: "Cloud Tests")) \(countText)")
        .accessibilityValue(isPopoverPresented ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .popover(isPresented: $isPopoverPresented, arrowEdge: .trailing) {
            cloudTestsPopover
                .focusEffectDisabled()
        }
    }

    private var countText: String {
        "\(String(store.cloudTests.count))/\(String(store.cloudTestLimit))"
    }

    private var helpText: String {
        var lines = [
            String(localized: "\(String(store.cloudTests.count)) of \(String(store.cloudTestLimit)) cloud test slots in use.")
        ]
        for slot in store.cloudTests {
            let target = slot.taskId.map { store.displayNumber(of: $0) }
                ?? (slot.repoDisplayName.isEmpty ? String(localized: "Slot \(String(slot.slot))") : slot.repoDisplayName)
            let parts = [target, slot.conciseCommand, slot.displayLabel].filter { !$0.isEmpty }
            lines.append(parts.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }

    private var cloudTestsPopover: some View {
        VStack(alignment: .leading, spacing: 1) {
            K9PopoverMenuSectionHeader(title: String(localized: "Cloud Tests"))
            ForEach(store.cloudTests) { slot in
                let task = slot.taskId.flatMap { store.task(for: $0) }
                SidebarCloudTestRow(
                    slot: slot,
                    task: task,
                    taskLabel: slot.taskId.map { store.displayNumber(of: $0) },
                    onOpenURL: { url in
                        isPopoverPresented = false
                        NSWorkspace.shared.open(url)
                    },
                    onOpenTask: { task in
                        isPopoverPresented = false
                        store.jumpToTaskDetail(task)
                        onSelectNavigation?()
                    }
                )
            }
        }
        .padding(5)
        .frame(width: 300)
    }
}

private struct SidebarSimulatorRow: View {
    let sim: SimulatorLease
    let numberText: String?
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        K9PopoverMenuRow(
            title: sim.name,
            subtitle: "\(numberText ?? String(sim.udid.prefix(8))) · \(sim.displayLabel)",
            tone: sim.tone,
            toneLabel: sim.displayLabel,
            isSelected: isActive,
            action: action
        )
        .help(helpText)
    }

    private var helpText: String {
        if let numberText {
            return String(localized: "\(sim.name) (\(sim.udid)) runs \(numberText). Click to view it live.")
        }
        switch sim.booted {
        case true:
            return String(localized: "\(sim.name) (\(sim.udid)) is booted and no task uses it. K9 shuts it down after 10 minutes without a task. Click to view it live.")
        case false:
            return String(localized: "\(sim.name) (\(sim.udid)) is shut down. Click to view it live.")
        case nil:
            return String(localized: "No task uses \(sim.name) (\(sim.udid)). Click to view it live.")
        }
    }
}

private struct SidebarSimulatorFooterRow: View {
    @Bindable var store: K9Store
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    var onSelectNavigation: (() -> Void)?

    @State private var isHovered = false
    @State private var isSimulatorPopoverPresented = false

    var body: some View {
        Button {
            isSimulatorPopoverPresented.toggle()
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "iphone")
                    .font(.k9Icon(K9IconSize.standard, weight: .regular))
                    .foregroundStyle(K9TextColor.secondary)
                    .k9IconSlot(18)
                Text(String(localized: "Simulators"))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                ViewThatFits(in: .horizontal) {
                    Text(usageText)
                    if !store.simulators.isEmpty {
                        Text(verbatim: "\(String(store.busySimulatorCount))/\(limitText)")
                    }
                }
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: K9TextScale.shared.scaled(28))
            .background(
                K9RowBackground(
                    isSelected: isSimulatorPopoverPresented,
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
        .help(helpText)
        .accessibilityValue(isSimulatorPopoverPresented ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .popover(isPresented: $isSimulatorPopoverPresented, arrowEdge: .trailing) {
            simulatorPopover
                .focusEffectDisabled()
        }
    }

    private var limitText: String {
        String(store.simulatorLimit ?? store.simulators.count)
    }

    private var usageText: String {
        if store.simulators.isEmpty {
            return store.snapshot == nil ? "" : String(localized: "None")
        }
        return String(localized: "\(String(store.busySimulatorCount))/\(limitText) in use")
    }

    private var helpText: String {
        if store.simulators.isEmpty {
            return emptyText
        }
        return String(localized: "\(String(store.busySimulatorCount)) of \(limitText) in use · \(String(store.bootedSimulatorCount)) booted · \(String(store.simulators.count)) in total")
    }

    private var emptyText: String {
        String(localized: "Simulators K9 uses to test iOS apps show up here.")
    }

    private var simulatorPopover: some View {
        let activeUdid = store.activeSimulatorUdid
        return VStack(alignment: .leading, spacing: 1) {
            K9PopoverMenuSectionHeader(title: String(localized: "Simulators"))
            if store.simulators.isEmpty {
                K9EmptyRow(emptyText)
            } else {
                ForEach(store.simulators) { sim in
                    SidebarSimulatorRow(
                        sim: sim,
                        numberText: sim.taskId.map { store.displayNumber(of: $0) },
                        isActive: activeUdid?.caseInsensitiveCompare(sim.udid) == .orderedSame
                    ) {
                        isSimulatorPopoverPresented = false
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            store.toggleSimulator(sim.udid)
                        }
                        onSelectNavigation?()
                    }
                }
            }
        }
        .padding(5)
        .frame(width: 280)
    }
}

private struct SidebarServerFooterView: View {
    @Bindable var store: K9Store
    var onSelectNavigation: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            serverStatus
            settingsButton
        }
        .padding(.leading, 8)
        .padding(.trailing, 3)
        .frame(minHeight: K9TextScale.shared.scaled(28))
    }

    private var isInTransit: Bool {
        store.connectionState == .connecting || store.connectionState == .disconnected
    }

    private var statusText: String {
        if store.connectionState.isConnected, let pid = store.serverPid {
            return String(localized: "K9 server is running (pid \(String(pid))).")
        }
        return "\(String(localized: "K9 Server")) · \(store.connectionState.statusLine)"
    }

    private var serverStatus: some View {
        HStack(alignment: .center, spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                ZStack {
                    if isInTransit {
                        K9Spinner()
                    } else {
                        Circle()
                            .fill(store.connectionState.tone.symbolColor)
                            .k9IconSlot(7, height: 7)
                    }
                }
                .k9IconSlot(18)

                Text(isInTransit ? store.connectionState.statusLine : String(localized: "K9 Server"))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 10)
                    .layoutPriority(1)

                if !isInTransit {
                    ViewThatFits(in: .horizontal) {
                        Text(store.connectionState.statusLine)
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                            .lineLimit(1)
                        Color.clear
                            .frame(width: 0, height: 0)
                    }
                    .padding(.leading, 8)
                }

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .help(statusText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(statusText)

            serverActionButton
        }
    }

    private var serverActionButton: some View {
        let isConnected = store.connectionState.isConnected
        let label = isConnected ? String(localized: "Stop K9 Server") : String(localized: "Start K9 Server")
        return Button {
            Task {
                if store.connectionState.isConnected {
                    await store.stopServer()
                } else {
                    await store.startServer()
                }
            }
        } label: {
            ZStack {
                Text(String(localized: "Stop"))
                    .hidden()
                Text(String(localized: "Start"))
                    .hidden()
                Text(isConnected ? String(localized: "Stop") : String(localized: "Start"))
            }
        }
        .buttonStyle(.k9Filled)
        .controlSize(.small)
        .fixedSize()
        .layoutPriority(2)
        .disabled(store.isPerformingAction)
        .help(label)
        .accessibilityLabel(label)
    }

    private var settingsButton: some View {
        let isSelected = store.selectedTab == .settings
        let problemCount = store.configProblemCount
        let title = K9Tab.settings.title
        return K9IconButton(
            symbolName: K9Tab.settings.symbolName,
            label: problemCount > 0
                ? "\(title) · \(String(localized: "\(problemCount) configuration problems"))"
                : title,
            shortcut: "⌘,",
            size: .compact,
            isOn: isSelected
        ) {
            store.selectTab(.settings)
            onSelectNavigation?()
        }
        .overlay(alignment: .topTrailing) {
            if problemCount > 0 {
                Circle()
                    .fill(K9Hue.amber.symbolColor)
                    .k9IconSlot(6, height: 6)
                    .padding(2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .fixedSize()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
