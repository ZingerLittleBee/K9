import AppKit
import GhosttyTerminal
import SwiftUI

struct LiveRexView: View {
    @Bindable var store: K9Store

    private static let collapsedRexSessionsDefaultsKey = "k9.liveRex.collapsedSessionIds"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var collapsedRexSessionIds: Set<String> = LiveRexView.loadCollapsedRexSessionIds()
    @State private var viewWidth: CGFloat = 960
    @State private var isCompactRailPresented: Bool = false
    @State private var availableWorktreeTaskIds: Set<String> = []
    @State private var lastSnapshotRefreshAt: Date?
    @State private var isRefreshingSessions = false
    @State private var renamingDescriptor: K9TerminalDescriptor?

    private var isLiveRexActive: Bool {
        store.selectedTab == .liveRex
    }

    private var usesCompactRail: Bool {
        viewWidth < 700
    }

    private var isTerminalListHidden: Bool {
        usesCompactRail || manager.isRailCollapsed
    }

    private var isServerStopped: Bool {
        store.connectionState == .serverStopped
    }

    private var isLoadingSessions: Bool {
        store.snapshot == nil && !isServerStopped
    }

    private var manager: K9TerminalManager {
        store.terminalManager
    }

    private var allDescriptors: [K9TerminalDescriptor] {
        manager.descriptors(from: store)
    }

    private var k9Descriptors: [K9TerminalDescriptor] {
        allDescriptors.filter { $0.kind.isRex && $0.isK9Session }
    }

    private var localDescriptors: [K9TerminalDescriptor] {
        allDescriptors.filter { $0.kind.isLocalShell }
    }

    private var otherRexDescriptors: [K9TerminalDescriptor] {
        allDescriptors.filter { $0.kind.isRex && !$0.isK9Session && !$0.isRemote }
    }

    private var thisMacDescriptors: [K9TerminalDescriptor] {
        allDescriptors.filter { !$0.isRemote }
    }

    private var otherRexSessionGroups: [LiveRexSessionGroup] {
        sessionGroups(from: otherRexDescriptors)
    }

    private func sessionGroups(from descriptors: [K9TerminalDescriptor]) -> [LiveRexSessionGroup] {
        var order: [String] = []
        var labelsBySessionId: [String: String] = [:]
        var descriptorsBySessionId: [String: [K9TerminalDescriptor]] = [:]

        for descriptor in descriptors {
            guard let sessionId = descriptor.kind.rexSessionId else { continue }
            if descriptorsBySessionId[sessionId] == nil {
                order.append(sessionId)
                labelsBySessionId[sessionId] = descriptor.sessionLabel
            }
            descriptorsBySessionId[sessionId, default: []].append(descriptor)
        }

        return order.compactMap { sessionId in
            guard let descriptors = descriptorsBySessionId[sessionId], !descriptors.isEmpty else {
                return nil
            }
            let label = labelsBySessionId[sessionId] ?? ""
            return LiveRexSessionGroup(
                sessionId: sessionId,
                sessionLabel: label.isEmpty ? sessionId : label,
                descriptors: descriptors
            )
        }
    }

    private func remoteDescriptors(for section: K9RemoteHostSection) -> [K9TerminalDescriptor] {
        allDescriptors.filter { $0.host == section.host }
    }

    private var railTabCount: Int {
        var count = thisMacDescriptors.count
        for section in manager.remoteHostSections where !section.isCollapsed && section.phase == .sessions {
            count += remoteDescriptors(for: section).count
        }
        return count
    }

    private var activeDescriptor: K9TerminalDescriptor? {
        guard let activeId = manager.activeTabId else { return nil }
        return allDescriptors.first(where: { $0.id == activeId })
    }

    private var isCreatingOnActiveHost: Bool {
        manager.isCreating(on: activeDescriptor?.host ?? .local)
    }

    private var activeFocusedSession: K9TerminalSession? {
        guard let activeId = manager.activeTabId else { return nil }
        return manager.focusedSession(forTabId: activeId)
    }

    private var mountedTabIds: [String] {
        var ids: [String] = []
        var seen: Set<String> = []
        for descriptor in allDescriptors {
            if manager.focusedSession(forTabId: descriptor.id) != nil,
               seen.insert(descriptor.id).inserted
            {
                ids.append(descriptor.id)
            }
        }
        if let activeId = manager.activeTabId,
           manager.focusedSession(forTabId: activeId) != nil,
           seen.insert(activeId).inserted
        {
            ids.append(activeId)
        }
        return ids.sorted()
    }

    private var worktreeTasks: [TaskRecord] {
        store.allTasks.filter { task in
            task.status != .archived && availableWorktreeTaskIds.contains(task.id)
        }
    }

    private var worktreeCandidatesKey: Int {
        guard isLiveRexActive else { return 0 }
        var hasher = Hasher()
        for task in store.allTasks where task.status != .archived {
            if let path = task.worktreePath, !path.isEmpty {
                hasher.combine(task.id)
                hasher.combine(path)
            }
        }
        return hasher.finalize()
    }

    private var defaultWorkingDirectory: String {
        if let task = store.selectedTask,
           let wt = task.worktreePath,
           FileManager.default.fileExists(atPath: wt)
        {
            return wt
        }
        let repoPath = store.scopeRepos.first?.repoPath ?? store.settings?.values.repoPath ?? ""
        let expandedRepoPath = (repoPath as NSString).expandingTildeInPath
        if !repoPath.isEmpty, FileManager.default.fileExists(atPath: expandedRepoPath) {
            return expandedRepoPath
        }
        return NSHomeDirectory()
    }

    var body: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                if !usesCompactRail && !manager.isRailCollapsed {
                    terminalRail
                        .frame(width: K9Layout.sidebarWidth)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .leading).combined(with: .opacity)
                        )
                }

                terminalCanvas
                    .k9RaisedPanel(isLeading: isTerminalListHidden)
            }

            if usesCompactRail && isCompactRailPresented {
                ZStack(alignment: .leading) {
                    Button {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            isCompactRailPresented = false
                        }
                    } label: {
                        K9Surface.scrim(colorScheme)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Hide Terminal List"))
                    .transition(.opacity)

                    terminalRail
                        .frame(width: min(260, max(220, viewWidth - 48)))
                        .background {
                            K9Surface.baseBackground(colorScheme)
                                .k9Elevation(.drawer)
                        }
                    .transition(reduceMotion ? .opacity : .move(edge: .leading))
                }
                .zIndex(15)
            }
        }
        .clipped()
        .background(K9Surface.baseBackground(colorScheme))
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: manager.isRailCollapsed)
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: isCompactRailPresented)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - viewWidth) >= 1 {
                viewWidth = width
            }
        }
        .onChange(of: usesCompactRail) { _, compact in
            if !compact && isCompactRailPresented {
                isCompactRailPresented = false
            }
        }
        .onChange(of: manager.isRailCollapsed) { _, _ in
            guard usesCompactRail else { return }
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                isCompactRailPresented.toggle()
            }
        }
        .onAppear {
            handleVisibilityChanged(isLiveRexActive)
        }
        .onDisappear {
            manager.setLiveRexTabVisible(false)
            store.syncLiveRexMetadata(isActive: false, activeTabId: nil)
        }
        .onChange(of: store.selectedTab) { _, nextTab in
            handleVisibilityChanged(nextTab == .liveRex)
        }
        .onChange(of: store.rexSessions) {
            guard isLiveRexActive else { return }
            manager.syncWithStore(store)
            ensureActiveRexSessionExpanded()
            store.syncLiveRexMetadata(isActive: true, activeTabId: manager.activeTabId)
        }
        .onChange(of: isLiveRexActive ? activeDescriptor?.matchedTaskId : nil, initial: true) { _, taskId in
            if let taskId {
                store.markAgentSeen(taskId)
            }
        }
        .onChange(of: manager.activeTabId, initial: true) { previousTabId, nextTabId in
            ensureActiveRexSessionExpanded()
            if isLiveRexActive {
                if previousTabId != nextTabId {
                    store.handleLiveRexActiveTabChange(from: previousTabId, to: nextTabId)
                } else {
                    store.markLiveRexTabSeen(nextTabId)
                }
            }
        }
        .onChange(of: manager.renameTabRequest) { _, requested in
            guard let requested else { return }
            manager.renameTabRequest = nil
            renamingDescriptor = requested
        }
        .sheet(item: $renamingDescriptor) { descriptor in
            LiveRexRenameTabSheet(
                initialTitle: manager.currentEditableTitle(for: descriptor, store: store),
                onSubmit: { newTitle in
                    renamingDescriptor = nil
                    Task {
                        await manager.renameTab(descriptor, to: newTitle, store: store)
                        activeFocusedSession?.focusTerminal()
                    }
                },
                onCancel: {
                    renamingDescriptor = nil
                    activeFocusedSession?.focusTerminal()
                }
            )
            .focusEffectDisabled()
        }
        .onChange(of: collapsedRexSessionIds) { _, next in
            persistCollapsedRexSessionIds(next)
        }
        .task(id: worktreeCandidatesKey) {
            guard isLiveRexActive else { return }
            let candidates: [(id: String, path: String)] = store.allTasks.compactMap { task in
                guard task.status != .archived, let path = task.worktreePath, !path.isEmpty else {
                    return nil
                }
                return (task.id, path)
            }
            if candidates.isEmpty {
                availableWorktreeTaskIds = []
                return
            }
            let existing = await Task.detached(priority: .utility) { () -> Set<String> in
                let fm = FileManager.default
                var found: Set<String> = []
                for candidate in candidates where fm.fileExists(atPath: candidate.path) {
                    found.insert(candidate.id)
                }
                return found
            }.value
            guard !Task.isCancelled else { return }
            if availableWorktreeTaskIds != existing {
                availableWorktreeTaskIds = existing
            }
        }
    }

    private func toggleTerminalList() {
        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
            store.toggleSecondarySidebar()
        }
    }

    private func refreshSessions() {
        isRefreshingSessions = true
        manager.reloadHostLists()
        Task {
            await store.refreshSnapshot()
            isRefreshingSessions = false
        }
    }

    private func createTab() {
        Task {
            await manager.createNewTabInCurrentSession(
                store: store,
                fallbackLocalWorkingDirectory: defaultWorkingDirectory
            )
        }
    }

    private func createSession(on host: RexHostID = .local) {
        Task {
            await manager.createNewRexSession(host: host, store: store)
        }
    }

    private func openLocalShell() {
        manager.openLocalShell(title: nil, workingDirectory: defaultWorkingDirectory)
    }

    private func handleVisibilityChanged(_ visible: Bool) {
        manager.setLiveRexTabVisible(visible)
        guard visible else {
            store.syncLiveRexMetadata(isActive: false, activeTabId: nil)
            return
        }
        manager.syncWithStore(store)
        ensureActiveRexSessionExpanded()
        store.syncLiveRexMetadata(isActive: true, activeTabId: manager.activeTabId)
        if !store.isSideChatFocused {
            activeFocusedSession?.focusTerminal()
        }
        let needsRefresh: Bool = {
            if store.serverPid == nil {
                return true
            }
            if store.rexSessions.isEmpty {
                guard let last = lastSnapshotRefreshAt else { return true }
                return Date().timeIntervalSince(last) >= 30
            }
            return false
        }()
        if needsRefresh {
            lastSnapshotRefreshAt = Date()
            Task { await store.refreshSnapshot() }
        }
    }

    private var terminalRail: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Terminals")
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)

                if railTabCount > 0 {
                    K9CountBadge(count: railTabCount)
                }

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    K9IconButton(
                        symbolName: "arrow.clockwise",
                        label: String(localized: "Refresh Rex Sessions"),
                        size: .compact,
                        isLoading: isRefreshingSessions,
                        action: refreshSessions
                    )

                    newTerminalMenu

                    K9IconButton(
                        symbolName: "list.bullet",
                        label: String(localized: "Hide Terminal List"),
                        shortcut: "⌘B",
                        size: .compact,
                        action: toggleTerminalList
                    )
                }
            }
            .padding(.leading, K9Layout.listGutter)
            .padding(.trailing, K9Layout.listInset)
            .frame(height: LiveRexPaneHeader.scaledHeight)

            railContent
        }
    }

    @ViewBuilder
    private var railContent: some View {
        if manager.showsHostHeaders || !thisMacDescriptors.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if manager.showsHostHeaders {
                        hostSections
                    } else {
                        localRailGroups
                    }
                }
                .padding(.horizontal, K9Layout.listInset)
                .padding(.top, 8)
                .padding(.bottom, K9Layout.pageBottomInset)
            }
        } else if isLoadingSessions {
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isServerStopped {
            K9EmptyState(
                symbolName: "terminal",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "Your Rex tabs show up here once the K9 server is running.")
            )
        } else {
            K9EmptyState(
                symbolName: "terminal",
                title: String(localized: "No Open Terminals"),
                message: String(localized: "Rex tabs and local shells you open show up here.")
            )
        }
    }

    @ViewBuilder
    private var localRailGroups: some View {
        if !k9Descriptors.isEmpty {
            railSection(
                title: String(localized: "K9 Rex Session"),
                descriptors: k9Descriptors
            )
        }

        if !localDescriptors.isEmpty {
            railSection(
                title: String(localized: "Local Shells"),
                descriptors: localDescriptors
            )
        }

        ForEach(otherRexSessionGroups) { group in
            rexSessionSection(group)
        }
    }

    @ViewBuilder
    private var hostSections: some View {
        LiveRexHostHeader(
            title: String(localized: "This Mac"),
            symbolName: "laptopcomputer",
            isCollapsed: manager.isLocalHostCollapsed,
            newSessionLabel: String(localized: "New Rex Session on This Mac"),
            isCreatingSession: manager.isCreating(on: .local),
            onToggle: {
                toggleHost(.local, isCollapsed: manager.isLocalHostCollapsed)
            },
            onNewSession: {
                createSession()
            }
        )

        if !manager.isLocalHostCollapsed {
            if !thisMacDescriptors.isEmpty {
                localRailGroups
            } else if isLoadingSessions {
                LiveRexHostStatusRow(kind: .connecting)
            } else if isServerStopped {
                LiveRexHostStatusRow(kind: .note(String(localized: "K9 server is stopped")))
            } else {
                LiveRexHostStatusRow(kind: .note(String(localized: "No Open Terminals")))
            }
        }

        ForEach(manager.remoteHostSections) { section in
            LiveRexHostHeader(
                title: section.label,
                symbolName: section.symbolName,
                isCollapsed: section.isCollapsed,
                newSessionLabel: String(localized: "New Rex Session on \(section.label)"),
                isCreatingSession: manager.isCreating(on: section.host),
                disabledReason: section.canCreateSession ? nil : section.phase.liveRexProblemMessage,
                onToggle: {
                    toggleHost(section.host, isCollapsed: section.isCollapsed)
                },
                onNewSession: {
                    createSession(on: section.host)
                }
            )

            if !section.isCollapsed {
                remoteHostBody(section)
            }
        }
    }

    @ViewBuilder
    private func remoteHostBody(_ section: K9RemoteHostSection) -> some View {
        switch section.phase {
        case .connecting:
            LiveRexHostStatusRow(kind: .connecting)
        case .sessions:
            ForEach(sessionGroups(from: remoteDescriptors(for: section))) { group in
                rexSessionSection(group)
            }
        case .empty:
            LiveRexHostStatusRow(kind: .note(String(localized: "No Open Terminals")))
        case .unreachable, .denied, .incompatible, .unsupported:
            LiveRexHostStatusRow(
                kind: .problem(section.phase.liveRexProblemMessage ?? ""),
                onRetry: section.phase.liveRexAllowsRetry ? { manager.retryHost(section.id) } : nil
            )
        }
    }

    private func toggleHost(_ host: RexHostID, isCollapsed: Bool) {
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            manager.setHostCollapsed(!isCollapsed, host: host)
        }
    }

    private var newTerminalMenu: some View {
        K9IconMenu(symbolName: "plus", label: String(localized: "New Terminal Tab"), size: .compact) {
            Button(action: createTab) {
                Label("New Tab", systemImage: "rectangle.badge.plus")
            }
            .disabled(isCreatingOnActiveHost)

            if manager.showsHostHeaders {
                Section(String(localized: "This Mac")) {
                    thisMacMenuItems
                }
            } else {
                thisMacMenuItems
            }
        }
    }

    @ViewBuilder
    private var thisMacMenuItems: some View {
        Button {
            createSession()
        } label: {
            Label("New Rex Session", systemImage: "plus.rectangle.on.rectangle")
        }
        .disabled(manager.isCreating(on: .local))

        Button(action: openLocalShell) {
            Label("New Local Shell", systemImage: "apple.terminal")
        }

        if !worktreeTasks.isEmpty {
            Divider()
            Menu("Open Task Worktree") {
                ForEach(worktreeTasks.prefix(12)) { task in
                    if let wt = task.worktreePath {
                        Menu {
                            Button {
                                Task {
                                    await store.openTaskInLiveRex(task)
                                }
                            } label: {
                                Label("Open in Live Rex", systemImage: "terminal")
                            }
                            Button {
                                manager.openLocalShell(
                                    title: task.rexDisplayTabLabel,
                                    workingDirectory: wt,
                                    matchedTaskId: task.id
                                )
                            } label: {
                                Label("Open Local Shell", systemImage: "apple.terminal")
                            }
                        } label: {
                            Text(verbatim: "\(task.displayTag) · \(task.title)")
                        }
                    }
                }
            }
        }
    }

    private static func loadCollapsedRexSessionIds() -> Set<String> {
        guard !K9DemoMode.isEnabled,
              let stored = UserDefaults.standard.array(forKey: collapsedRexSessionsDefaultsKey) as? [String]
        else {
            return []
        }
        return Set(stored)
    }

    private func persistCollapsedRexSessionIds(_ ids: Set<String>) {
        guard !K9DemoMode.isEnabled else { return }
        UserDefaults.standard.set(ids.sorted(), forKey: Self.collapsedRexSessionsDefaultsKey)
    }

    private func toggleRexSessionGroup(_ sessionId: String) {
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            if collapsedRexSessionIds.contains(sessionId) {
                collapsedRexSessionIds.remove(sessionId)
            } else {
                collapsedRexSessionIds.insert(sessionId)
            }
        }
    }

    private func ensureActiveRexSessionExpanded() {
        guard let activeId = manager.activeTabId,
              let descriptor = allDescriptors.first(where: { $0.id == activeId && $0.kind.isRex && !$0.isK9Session }),
              let sessionId = descriptor.kind.rexSessionId,
              collapsedRexSessionIds.contains(sessionId)
        else {
            return
        }
        collapsedRexSessionIds.remove(sessionId)
    }

    private func rexSessionSection(_ group: LiveRexSessionGroup) -> some View {
        let isExpanded = !collapsedRexSessionIds.contains(group.sessionId)
        return VStack(alignment: .leading, spacing: 4) {
            LiveRexSessionGroupHeader(
                title: group.sessionLabel,
                count: group.descriptors.count,
                isExpanded: isExpanded,
                onToggle: {
                    toggleRexSessionGroup(group.sessionId)
                }
            )

            if isExpanded {
                ForEach(group.descriptors) { descriptor in
                    railRow(descriptor, showsSessionLabel: false)
                }
            }
        }
        .padding(.bottom, 12)
    }

    private func railSection(
        title: String,
        descriptors: [K9TerminalDescriptor]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .accessibilityAddTraits(.isHeader)
                K9CountBadge(count: descriptors.count)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, K9Layout.listGutter - K9Layout.listInset)
            .padding(.vertical, 4)

            ForEach(descriptors) { descriptor in
                railRow(descriptor)
            }
        }
        .padding(.bottom, 12)
    }

    private func railRow(
        _ descriptor: K9TerminalDescriptor,
        showsSessionLabel: Bool = true
    ) -> some View {
        let linkedTask = descriptor.matchedTaskId.flatMap { store.task(for: $0) }
        let windowMeta = store.liveRexWindowMeta(for: descriptor.id)
        let localLayout = descriptor.kind.isLocalShell ? manager.layout(forTabId: descriptor.id) : nil
        let paneCount: Int = {
            if let localLayout {
                return max(1, localLayout.paneCount)
            }
            if let metaCount = windowMeta?.paneCount {
                return max(1, metaCount)
            }
            return max(1, manager.layout(forTabId: descriptor.id).paneCount)
        }()
        let paneProgramKeys: [String?] = {
            if let localLayout {
                var orderedIds = [localLayout.focusedPaneId]
                for paneId in localLayout.leafPaneIds where paneId != localLayout.focusedPaneId {
                    orderedIds.append(paneId)
                }
                return orderedIds.map { paneId in
                    guard let title = manager.paneSession(forPaneId: paneId)?.viewState.title,
                          let artwork = K9TerminalManager.detectedAgentArtwork(fromTitle: title)
                    else {
                        return nil
                    }
                    return artwork.key
                }
            }
            if let keys = windowMeta?.paneProgramKeys, !keys.isEmpty {
                return keys
            }
            return [windowMeta?.programKey]
        }()
        let isMuted = store.isLiveRexTabMuted(descriptor.id)
        let isManuallyUnread = store.isLiveRexTabManuallyUnread(descriptor.id)
        let isUnread = store.isLiveRexTabUnread(descriptor.id)
        let linkedTaskIndicator: K9AgentIndicator? = {
            guard let indicator = descriptor.matchedTaskId.flatMap({ store.agentIndicator(for: $0) }) else {
                return nil
            }
            if isMuted, case .replied = indicator {
                return nil
            }
            return indicator
        }()
        let agentStatus: LiveRexTrailingStatus? = {
            let resolved = LiveRexTrailingStatus.resolve(
                agentStatus: windowMeta?.agentStatus,
                isDoneUnread: !isMuted && windowMeta?.isDoneUnread == true,
                linkedTaskIndicator: linkedTaskIndicator
            )
            if case .done = resolved, isMuted || isManuallyUnread {
                return nil
            }
            return resolved
        }()
        let unreadHelp: String? = {
            if isManuallyUnread {
                return String(localized: "You marked this as unread to come back to")
            }
            guard isUnread else { return nil }
            if case .done = agentStatus {
                return nil
            }
            return String(localized: "Unread")
        }()
        let title = windowMeta?.displayTitle ?? descriptor.title
        let subtitle = showsSessionLabel ? descriptor.subtitle : (linkedTask?.title ?? "")
        let sessionLabel = showsSessionLabel && !descriptor.isK9Session && linkedTask == nil
            ? descriptor.sessionLabel
            : nil
        return LiveRexRailRowView(
            descriptor: descriptor,
            title: linkedTask?.status == .awaitingInput && title.hasPrefix("⚠ ") ? String(title.dropFirst(2)) : title,
            subtitle: subtitle.isEmpty ? nil : subtitle,
            sessionLabel: sessionLabel,
            taskStatus: linkedTask?.status,
            agentStatus: agentStatus,
            unreadHelp: unreadHelp,
            paneProgramKeys: paneProgramKeys,
            paneCount: paneCount,
            isMuted: isMuted,
            isUnread: isUnread,
            canMoveUp: manager.canMoveTabUp(descriptor, store: store),
            canMoveDown: manager.canMoveTabDown(descriptor, store: store),
            destinations: manager.destinationSessions(for: descriptor, store: store).map { session in
                LiveRexSessionDestination(
                    id: session.sessionId,
                    title: session.label.isEmpty ? session.sessionId : session.label
                )
            },
            isSelected: manager.activeTabId == descriptor.id,
            colorScheme: colorScheme,
            onSelect: {
                let previousTabId = manager.activeTabId
                manager.selectDescriptor(descriptor)
                if previousTabId == descriptor.id {
                    store.markLiveRexTabSeen(descriptor.id)
                }
                if usesCompactRail && isCompactRailPresented {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        isCompactRailPresented = false
                    }
                }
            },
            onRename: {
                renamingDescriptor = descriptor
            },
            onToggleMute: {
                store.toggleLiveRexTabMute(descriptor.id)
            },
            onToggleUnread: {
                store.toggleLiveRexTabUnread(
                    descriptor.id,
                    isActiveTab: manager.activeTabId == descriptor.id
                )
            },
            onMoveUp: {
                Task {
                    await manager.moveTabUp(descriptor, store: store)
                }
            },
            onMoveDown: {
                Task {
                    await manager.moveTabDown(descriptor, store: store)
                }
            },
            onMoveToSession: { targetSessionId in
                Task {
                    await manager.moveTab(descriptor, toSession: targetSessionId, store: store)
                }
            },
            onClose: {
                manager.requestCloseTab(descriptor)
            },
            onOpenTask: {
                guard let task = descriptor.matchedTaskId.flatMap({ store.task(for: $0) }) else { return }
                store.jumpToTaskDetail(task)
            }
        )
        .equatable()
    }

    private var reservesPillStrip: Bool {
        guard !store.isSideChatSuppressed, store.sideChatDockVerticalOffset < 1 else { return false }
        return store.sideChatDockSide == .right || isTerminalListHidden
    }

    private var terminalCanvas: some View {
        ZStack {
            if let activeSession = activeFocusedSession {
                LiveRexCanvasBackground(viewState: activeSession.viewState)
            } else {
                K9Surface.panelBackground(colorScheme)
            }

            if isLiveRexActive {
                ForEach(mountedTabIds, id: \.self) { tabId in
                    let isActive = tabId == manager.activeTabId
                    LiveRexSplitView(
                        store: store,
                        manager: manager,
                        tabId: tabId,
                        descriptor: allDescriptors.first { $0.id == tabId },
                        isActiveTab: isActive,
                        bottomInset: reservesPillStrip ? SideChatView.pillStripHeight : 0,
                        onToggleTerminalList: isTerminalListHidden ? toggleTerminalList : nil
                    )
                    .opacity(isActive ? 1 : 0)
                    .allowsHitTesting(isActive)
                }
            }

            if activeFocusedSession == nil {
                ZStack {
                    K9Surface.panelBackground(colorScheme)
                    emptyCanvasState
                }
                .overlay(alignment: .topLeading) {
                    if isTerminalListHidden {
                        K9IconButton(
                            symbolName: "list.bullet",
                            label: String(localized: "Show Terminal List"),
                            shortcut: "⌘B",
                            action: toggleTerminalList
                        )
                        .padding(.leading, 8)
                        .padding(.top, 6)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    private var emptyCanvasState: some View {
        if isLoadingSessions && allDescriptors.isEmpty {
            K9Spinner(size: .area)
        } else {
            K9EmptyState(
                symbolName: "terminal",
                title: allDescriptors.isEmpty
                    ? String(localized: "No Open Terminals")
                    : String(localized: "Select a Terminal"),
                message: allDescriptors.isEmpty
                    ? String(localized: "Open a new tab or a local shell to start.")
                    : String(localized: "Pick a tab in the list, or open a new one.")
            ) {
                K9FlowLayout(spacing: 8, lineSpacing: 8, lineAlignment: .center) {
                    Button(action: createTab) {
                        K9ActionButtonLabel(
                            title: String(localized: "New Tab"),
                            symbolName: "rectangle.badge.plus",
                            isLoading: isCreatingOnActiveHost
                        )
                    }
                    .k9Disabled(isCreatingOnActiveHost ? String(localized: "A tab is being created.") : nil)

                    Button {
                        createSession()
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "New Rex Session"),
                            symbolName: "plus.rectangle.on.rectangle"
                        )
                    }
                    .k9Disabled(manager.isCreating(on: .local) ? String(localized: "A tab is being created.") : nil)

                    Button(action: openLocalShell) {
                        K9ActionButtonLabel(
                            title: String(localized: "New Local Shell"),
                            symbolName: "apple.terminal"
                        )
                    }
                }
            }
        }
    }
}

private struct LiveRexSessionGroupHeader: View {
    let title: String
    let count: Int
    let isExpanded: Bool
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: title)
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(title)
                K9CountBadge(count: count)
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHovered)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, K9Layout.listGutter - K9Layout.listInset)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .accessibilityAddTraits(.isHeader)
    }
}

enum LiveRexTrailingStatus: Equatable {
    case working(app: String?, message: String?, progress: Int?)
    case blocked(app: String?, kind: String?, message: String?)
    case error(app: String?, message: String?)
    case done(app: String?, message: String?)

    static func resolve(
        agentStatus: K9LiveRexAgentStatus?,
        isDoneUnread: Bool,
        linkedTaskIndicator: K9AgentIndicator?
    ) -> LiveRexTrailingStatus? {
        if let status = agentStatus {
            switch status.state {
            case .working:
                return .working(app: status.app, message: status.message, progress: status.progress)
            case .blocked:
                return .blocked(app: status.app, kind: status.kind, message: status.message)
            case .error:
                return .error(app: status.app, message: status.message)
            case .done:
                if isDoneUnread {
                    return .done(app: status.app, message: status.message)
                }
                return nil
            case .idle:
                if case .replied(let repliedStatus) = linkedTaskIndicator {
                    if repliedStatus?.state == .error {
                        return .error(app: repliedStatus?.app, message: repliedStatus?.message)
                    }
                    return .done(app: repliedStatus?.app, message: repliedStatus?.message)
                }
                return nil
            }
        }
        guard let linkedTaskIndicator else { return nil }
        switch linkedTaskIndicator {
        case .working(let status):
            return .working(app: status.app, message: status.message, progress: nil)
        case .blocked(let status):
            return .blocked(app: status.app, kind: status.kind, message: status.message)
        case .replied(let status):
            if status?.state == .error {
                return .error(app: status?.app, message: status?.message)
            }
            return .done(app: status?.app, message: status?.message)
        }
    }
}

extension LiveRexTrailingStatus {
    var mark: K9AgentIndicatorView.Mark {
        switch self {
        case .working(_, _, let progress): return progress.map { K9AgentIndicatorView.Mark.progress($0) } ?? .working
        case .blocked: return .blocked
        case .error: return .failed
        case .done: return .finished
        }
    }

    var label: String {
        switch self {
        case .working(let app, _, let progress):
            let name = K9AgentIndicatorView.agentName(app)
            if let progress {
                return String(localized: "\(name) is working (\(progress)%)")
            }
            return String(localized: "\(name) is working")
        case .blocked(let app, let kind, let message):
            return K9AgentIndicatorView.label(
                .blocked(K9AgentStatus(state: .blocked, kind: kind, app: app, message: message))
            )
        case .error(let app, _):
            let name = K9AgentIndicatorView.agentName(app)
            return String(localized: "\(name) stopped with an error")
        case .done(let app, _):
            let name = K9AgentIndicatorView.agentName(app)
            return String(localized: "\(name) finished")
        }
    }

    var message: String? {
        switch self {
        case .working(_, let message, _),
             .blocked(_, _, let message),
             .error(_, let message),
             .done(_, let message):
            return message
        }
    }
}

struct LiveRexCanvasBackground: View {
    @ObservedObject var viewState: TerminalViewState

    var body: some View {
        Color(viewState.backgroundColor)
    }
}

struct LiveRexSurfaceContainer: View {
    @ObservedObject var session: K9TerminalSession
    let isActive: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            TerminalSurfaceView(context: session.viewState)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if isActive, let message = session.lastError, !message.isEmpty {
                K9Callout(
                    hue: session.retriesAutomatically ? .blue : .red,
                    symbolName: session.retriesAutomatically ? "arrow.clockwise" : "exclamationmark.triangle.fill",
                    message: message
                ) {
                    if !session.retriesAutomatically {
                        Button {
                            session.resync()
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Resync Terminal"),
                                symbolName: "arrow.clockwise"
                            )
                        }
                        .buttonStyle(.k9Filled)
                        .controlSize(.small)
                    }
                }
                .frame(maxWidth: 360)
                .k9FloatingSurface(
                    RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous),
                    border: .clear
                )
                .padding(14)
            }
        }
    }
}

private struct LiveRexSessionGroup: Identifiable {
    let sessionId: String
    let sessionLabel: String
    let descriptors: [K9TerminalDescriptor]

    var id: String { sessionId }
}

private struct LiveRexSessionDestination: Identifiable, Equatable {
    let id: String
    let title: String
}

private struct LiveRexRenameTabSheet: View {
    let onSubmit: (String) -> Void
    let onCancel: () -> Void

    @State private var titleText: String
    @FocusState private var isFieldFocused: Bool

    init(
        initialTitle: String,
        onSubmit: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        _titleText = State(initialValue: initialTitle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: K9Layout.sectionGap) {
            K9SheetHeader(title: String(localized: "Rename Tab"), onClose: onCancel) {
                EmptyView()
            }

            SettingsSheetField(
                title: String(localized: "Tab Name"),
                hint: String(localized: "Leave empty to restore the default title.")
            ) {
                TextField("", text: $titleText)
                    .textFieldStyle(K9FieldStyle())
                    .font(.k9(.body))
                    .focused($isFieldFocused)
                    .onSubmit {
                        onSubmit(titleText)
                    }
            }

            K9SheetFooter(
                primaryTitle: String(localized: "Rename Tab"),
                onCancel: onCancel,
                onPrimary: {
                    onSubmit(titleText)
                }
            )
        }
        .k9SheetFrame(.compact)
        .onAppear {
            DispatchQueue.main.async {
                isFieldFocused = true
            }
        }
    }
}

private struct LiveRexRailRowView: View, Equatable {
    let descriptor: K9TerminalDescriptor
    let title: String
    let subtitle: String?
    let sessionLabel: String?
    let taskStatus: TaskStatus?
    let agentStatus: LiveRexTrailingStatus?
    let unreadHelp: String?
    let paneProgramKeys: [String?]
    let paneCount: Int
    let isMuted: Bool
    let isUnread: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let destinations: [LiveRexSessionDestination]
    let isSelected: Bool
    let colorScheme: ColorScheme
    let onSelect: () -> Void
    let onRename: () -> Void
    let onToggleMute: () -> Void
    let onToggleUnread: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onMoveToSession: (String) -> Void
    let onClose: () -> Void
    let onOpenTask: () -> Void

    @State private var isHovered = false

    static func == (lhs: LiveRexRailRowView, rhs: LiveRexRailRowView) -> Bool {
        lhs.descriptor == rhs.descriptor
            && lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.sessionLabel == rhs.sessionLabel
            && lhs.taskStatus == rhs.taskStatus
            && lhs.agentStatus == rhs.agentStatus
            && lhs.unreadHelp == rhs.unreadHelp
            && lhs.paneProgramKeys == rhs.paneProgramKeys
            && lhs.paneCount == rhs.paneCount
            && lhs.isMuted == rhs.isMuted
            && lhs.isUnread == rhs.isUnread
            && lhs.canMoveUp == rhs.canMoveUp
            && lhs.canMoveDown == rhs.canMoveDown
            && lhs.destinations == rhs.destinations
            && lhs.isSelected == rhs.isSelected
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        Button(action: onSelect) {
            lines
            .padding(.horizontal, K9Layout.listGutter - K9Layout.listInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                unreadDot
                    .padding(.leading, 2)
            }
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
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay(alignment: subtitle == nil ? .trailing : .bottomTrailing) {
            if isHovered {
                K9RowHoverButton(
                    symbolName: "xmark",
                    help: String(localized: "Close Tab"),
                    action: onClose
                )
                .padding(.trailing, 6)
                .padding(.bottom, subtitle == nil ? 0 : 5)
                .transition(.opacity)
            }
        }
        .animation(K9Motion.hoverEase, value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityActions {
            Button(String(localized: "Close Tab"), action: onClose)
        }
        .contextMenu {
            contextMenuItems
        }
    }

    private var secondaryColor: Color {
        K9TextColor.secondary
    }

    @ViewBuilder
    private var lines: some View {
        if let taskStatus {
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        titleLine
                        statusTag(taskStatus)
                    }
                    subtitleLine
                }
                VStack(alignment: .leading, spacing: 2) {
                    titleLine
                    subtitleLine
                    statusTag(taskStatus)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if subtitle == nil, isHovered {
                    titleLine.mask(K9TrailingFadeMask(isActive: true))
                } else {
                    titleLine
                }
                subtitleLine
            }
        }
    }

    private var titleLine: some View {
        HStack(spacing: 6) {
            Text(verbatim: title)
                .font(.k9(.body, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            if subtitle == nil {
                programGlyphs
            }

            Spacer(minLength: 0)

            if isMuted {
                Image(systemName: "speaker.slash")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(secondaryColor)
                    .help(String(localized: "Muted"))
                    .accessibilityLabel(String(localized: "Muted"))
            }

            if let agentStatus {
                K9AgentIndicatorView(
                    mark: agentStatus.mark,
                    label: agentStatus.label,
                    message: agentStatus.message
                )
            }

            if let sessionLabel {
                Text(verbatim: sessionLabel)
                    .font(.k9(.meta))
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var subtitleLine: some View {
        if let subtitle {
            let isLocalShell = descriptor.kind.isLocalShell
            HStack(spacing: 5) {
                programGlyphs
                let text = Text(verbatim: subtitle)
                    .font(.k9(.meta, design: isLocalShell ? .monospaced : nil))
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .truncationMode(isLocalShell ? .middle : .tail)
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                if isHovered {
                    text.mask(K9TrailingFadeMask(isActive: true))
                } else {
                    text
                }
            }
        }
    }

    @ViewBuilder
    private var programGlyphs: some View {
        let panes = (0..<min(max(1, paneCount), 3)).map { $0 < paneProgramKeys.count ? paneProgramKeys[$0] : nil }
        let hasKnownProgram = panes.contains { LiveRexProgramGlyph.isKnown($0) }
        if panes.count > 1, !hasKnownProgram {
            Image(systemName: "rectangle.split.2x1")
                .font(.k9Icon(K9IconSize.mini, weight: .medium))
                .k9IconSlot(12, height: 12)
                .foregroundStyle(secondaryColor)
                .accessibilityHidden(true)
        } else if hasKnownProgram {
            HStack(spacing: 3) {
                ForEach(panes.indices, id: \.self) { index in
                    LiveRexProgramGlyph(programKey: panes[index], size: 12)
                }
            }
            .foregroundStyle(secondaryColor)
        }
    }

    private func statusTag(_ status: TaskStatus) -> some View {
        K9MiniTag(
            text: status.displayLabel,
            symbolName: status.symbolName,
            hue: status.tone.hue
        )
    }

    private var unreadDot: some View {
        Circle()
            .fill(K9Hue.blue.symbolColor)
            .k9IconSlot(6, height: 6)
            .opacity(unreadHelp == nil ? 0 : 1)
            .k9Help(unreadHelp)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "Unread"))
            .accessibilityHidden(unreadHelp == nil)
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        if taskStatus != nil {
            Button("Open Task", action: onOpenTask)

            Divider()
        }

        Button("Rename Tab…", action: onRename)

        if !descriptor.isRemote {
            Button(
                isMuted ? String(localized: "Unmute Tab") : String(localized: "Mute Tab"),
                action: onToggleMute
            )

            Button(
                isUnread ? String(localized: "Mark as Read") : String(localized: "Mark as Unread"),
                action: onToggleUnread
            )
            .keyboardShortcut("u", modifiers: [.option, .command])

            Divider()

            Button("Move Tab Up", action: onMoveUp)
                .keyboardShortcut(.upArrow, modifiers: [.control, .shift])
                .disabled(!canMoveUp)

            Button("Move Tab Down", action: onMoveDown)
                .keyboardShortcut(.downArrow, modifiers: [.control, .shift])
                .disabled(!canMoveDown)

            if !destinations.isEmpty {
                Menu("Move to Session") {
                    ForEach(destinations) { destination in
                        Button {
                            onMoveToSession(destination.id)
                        } label: {
                            Text(verbatim: destination.title)
                        }
                    }
                }
            }
        }

        Divider()

        Button("Close Tab", role: .destructive, action: onClose)
            .keyboardShortcut("w", modifiers: [.option, .command])
    }
}
