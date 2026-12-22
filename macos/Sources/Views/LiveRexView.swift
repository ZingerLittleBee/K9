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

    private var isLiveRexActive: Bool {
        store.selectedTab == .liveRex
    }

    private var usesCompactRail: Bool {
        viewWidth < 700
    }

    private var isCompactHeader: Bool {
        viewWidth < 560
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
        allDescriptors.filter { $0.kind.isRex && !$0.isK9Session }
    }

    private var otherRexSessionGroups: [LiveRexSessionGroup] {
        var order: [String] = []
        var labelsBySessionId: [String: String] = [:]
        var descriptorsBySessionId: [String: [K9TerminalDescriptor]] = [:]

        for descriptor in otherRexDescriptors {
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

    private var activeDescriptor: K9TerminalDescriptor? {
        guard let activeId = manager.activeTabId else { return nil }
        return allDescriptors.first(where: { $0.id == activeId })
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
                        .frame(width: 248)
                        .background(K9Surface.listBackground(colorScheme))
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .leading).combined(with: .opacity)
                        )
                    Rectangle()
                        .fill(K9Surface.columnSeam(colorScheme))
                        .frame(width: 0.5)
                }

                terminalWorkspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if usesCompactRail && isCompactRailPresented {
                ZStack(alignment: .leading) {
                    Color.black.opacity(colorScheme == .dark ? 0.42 : 0.20)
                        .onTapGesture {
                            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                isCompactRailPresented = false
                            }
                        }
                        .transition(.opacity)

                    HStack(spacing: 0) {
                        terminalRail
                            .frame(width: min(260, max(220, viewWidth - 48)))
                            .background(K9Surface.listBackground(colorScheme))
                        Rectangle()
                            .fill(K9Surface.columnSeam(colorScheme))
                            .frame(width: 0.5)
                    }
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 18, x: 4, y: 0)
                    .transition(.move(edge: .leading))
                }
                .zIndex(15)
            }
        }
        .clipped()
        .background(K9Surface.canvasBackground(colorScheme))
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
            store.syncLiveRexMetadata(isActive: true, activeTabId: manager.activeTabId)
        }
        .onChange(of: isLiveRexActive ? activeDescriptor?.matchedTaskId : nil, initial: true) { _, taskId in
            if let taskId {
                store.markAgentSeen(taskId)
            }
        }
        .onChange(of: manager.activeTabId, initial: true) { _, nextTabId in
            ensureActiveRexSessionExpanded()
            if isLiveRexActive {
                store.markLiveRexTabSeen(nextTabId)
            }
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

    private func handleVisibilityChanged(_ visible: Bool) {
        manager.setLiveRexTabVisible(visible)
        store.syncLiveRexMetadata(isActive: visible, activeTabId: visible ? manager.activeTabId : nil)
        guard visible else { return }
        manager.syncWithStore(store)
        activeFocusedSession?.focusTerminal()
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
                HStack(spacing: 6) {
                    Image(systemName: "terminal.fill")
                        .font(.k9Icon(12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("Live Rex")
                        .font(.k9(.body, weight: .semibold))
                }

                if !allDescriptors.isEmpty {
                    Text(String(allDescriptors.count))
                        .font(.k9(.meta, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }

                Spacer()

                Button {
                    Task { await store.refreshSnapshot() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.k9Icon(K9IconSize.compact, weight: .medium))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Refresh Rex Sessions"))
                .help(String(localized: "Refresh Rex Sessions"))

                newTerminalMenu
            }
            .padding(.horizontal, 12)
            .frame(height: 40)

            Divider()

            if allDescriptors.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "terminal")
                        .font(.k9Icon(24, weight: .light))
                        .foregroundStyle(K9TextColor.tertiary)
                    Text("No Open Terminals")
                        .font(.k9(.body, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                    Text("Create a Rex tab or launch a local Ghostty shell to start working.")
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if !k9Descriptors.isEmpty {
                            railSection(
                                title: String(localized: "K9 Rex Session"),
                                count: k9Descriptors.count,
                                descriptors: k9Descriptors
                            )
                        }

                        if !localDescriptors.isEmpty {
                            railSection(
                                title: String(localized: "Local Ghostty Shells"),
                                count: localDescriptors.count,
                                descriptors: localDescriptors
                            )
                        }

                        ForEach(otherRexSessionGroups) { group in
                            rexSessionSection(group)
                        }
                    }
                    .padding(8)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var newTerminalMenu: some View {
        Menu {
            Button {
                Task {
                    let label = "Shell \(k9Descriptors.count + 1)"
                    await manager.createNewRexTab(
                        label: label,
                        workingDirectory: defaultWorkingDirectory,
                        store: store
                    )
                }
            } label: {
                Label("New Rex Tab (k9)", systemImage: "rectangle.badge.plus")
            }

            Button {
                manager.openLocalShell(
                    title: nil,
                    workingDirectory: defaultWorkingDirectory
                )
            } label: {
                Label("New Local Ghostty Shell", systemImage: "terminal")
            }

            if !worktreeTasks.isEmpty {
                Divider()
                Menu("Open Task Worktree") {
                    ForEach(worktreeTasks.prefix(12)) { task in
                        if let wt = task.worktreePath {
                            Menu("\(task.rexDisplayTabLabel) · \(task.title)") {
                                Button {
                                    Task {
                                        await store.openTaskInLiveRex(task)
                                    }
                                } label: {
                                    Label("Open in Rex (k9)", systemImage: "rectangle.badge.plus")
                                }
                                Button {
                                    manager.openLocalShell(
                                        title: task.rexDisplayTabLabel,
                                        workingDirectory: wt,
                                        matchedTaskId: task.id
                                    )
                                } label: {
                                    Label("Open Local Ghostty Shell", systemImage: "terminal")
                                }
                            }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.k9Icon(12, weight: .semibold))
                .frame(width: 22, height: 22)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "New Terminal Tab"))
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
              let descriptor = otherRexDescriptors.first(where: { $0.id == activeId }),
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
            Button {
                toggleRexSessionGroup(group.sessionId)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.k9Icon(9, weight: .bold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(K9TextColor.tertiary)
                        .frame(width: 10)
                    Text(group.sessionLabel)
                        .font(.k9(.micro, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(String(group.descriptors.count))
                        .font(.k9(.micro, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                ForEach(group.descriptors) { descriptor in
                    railRow(descriptor, showsSessionLabel: false)
                }
            }
        }
    }

    private func railSection(
        title: String,
        count: Int,
        descriptors: [K9TerminalDescriptor]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title.uppercased())
                    .font(.k9(.micro, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(K9TextColor.tertiary)
                Spacer()
                Text(String(count))
                    .font(.k9(.micro, weight: .semibold, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 1)

            ForEach(descriptors) { descriptor in
                railRow(descriptor)
            }
        }
    }

    private func railRow(
        _ descriptor: K9TerminalDescriptor,
        showsSessionLabel: Bool = true
    ) -> some View {
        let isSelected = manager.activeTabId == descriptor.id
        let linkedTask = descriptor.matchedTaskId.flatMap { store.task(for: $0) }
        let linkedTaskIndicator = descriptor.matchedTaskId.flatMap { store.agentIndicator(for: $0) }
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
        return LiveRexRailRowView(
            descriptor: descriptor,
            windowMeta: windowMeta,
            paneProgramKeys: paneProgramKeys,
            paneCount: paneCount,
            linkedTaskIndicator: linkedTaskIndicator,
            isSelected: isSelected,
            linkedTask: linkedTask,
            showsSessionLabel: showsSessionLabel,
            onSelect: {
                manager.selectDescriptor(descriptor)
                store.markLiveRexTabSeen(descriptor.id)
                if usesCompactRail && isCompactRailPresented {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        isCompactRailPresented = false
                    }
                }
            },
            onClose: {
                Task { await manager.closeTab(descriptor, store: store) }
            },
            onViewTask: { task in
                store.jumpToTaskDetail(task)
            },
            onOpenExternal: { sessionId, windowId, label in
                Task {
                    await store.openRexWindowInExternalApp(
                        sessionId: sessionId,
                        windowId: windowId,
                        label: label
                    )
                }
            }
        )
    }

    private var terminalWorkspace: some View {
        VStack(spacing: 0) {
            workspaceHeader
            Divider()
            terminalCanvas
        }
    }

    private var workspaceHeader: some View {
        let descriptor = activeDescriptor
        let session = activeFocusedSession
        let linkedTask = descriptor?.matchedTaskId.flatMap { store.task(for: $0) }

        return HStack(spacing: isCompactHeader ? 6 : 8) {
            if usesCompactRail {
                Button {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        isCompactRailPresented.toggle()
                    }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.k9Icon(11.5, weight: .medium))
                        .foregroundStyle(isCompactRailPresented ? Color.primary : K9TextColor.secondary)
                        .frame(width: 26, height: 24, alignment: .center)
                        .background(
                            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                                .fill(K9Surface.subtleFill(colorScheme))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Show Terminal List (⌘B)"))
                .accessibilityLabel(String(localized: "Show Terminal List"))
            }

            if let descriptor {
                let windowMeta = store.liveRexWindowMeta(for: descriptor.id)
                let linkedTaskIndicator = descriptor.matchedTaskId.flatMap { store.agentIndicator(for: $0) }
                let headerPaneCount: Int = {
                    if descriptor.kind.isLocalShell {
                        return max(1, manager.layout(forTabId: descriptor.id).paneCount)
                    }
                    return max(1, windowMeta?.paneCount ?? manager.layout(forTabId: descriptor.id).paneCount)
                }()
                if let session {
                    LiveRexHeaderMetaView(
                        descriptor: descriptor,
                        windowMeta: windowMeta,
                        paneCount: headerPaneCount,
                        linkedTaskIndicator: linkedTaskIndicator,
                        session: session,
                        viewState: session.viewState,
                        compact: isCompactHeader
                    )
                } else {
                    HStack(spacing: 6) {
                        LiveRexProgramBadge(
                            programKey: windowMeta?.programKey,
                            isLocalShell: descriptor.kind.isLocalShell,
                            isSelected: false,
                            size: 18
                        )
                        Text(windowMeta?.displayTitle ?? descriptor.title)
                            .font(.k9(.body, weight: .semibold))
                            .lineLimit(1)
                    }
                }

                if let linkedTask {
                    Button {
                        store.jumpToTaskDetail(linkedTask)
                    } label: {
                        if isCompactHeader {
                            Image(systemName: "arrow.uturn.left")
                                .font(.k9Icon(10.5, weight: .semibold))
                                .frame(width: 14, height: 14)
                        } else {
                            K9ActionButtonLabel(
                                title: String(localized: "View Task"),
                                symbolName: "arrow.uturn.left",
                                iconSize: 10,
                                textStyle: .meta
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(String(localized: "View Task"))
                }
            } else {
                Text("Live Rex Terminal")
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if let session, let descriptor {
                if descriptor.kind.isRex {
                    LiveRexSessionControls(
                        session: session,
                        descriptor: descriptor,
                        manager: manager,
                        store: store,
                        compact: isCompactHeader
                    )
                } else {
                    if !isCompactHeader {
                        fontZoomControls
                    }

                    Button {
                        Task { await manager.closeTab(descriptor, store: store) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.k9Icon(11, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help(String(localized: "Close Terminal Tab"))
                }
            }

            if !usesCompactRail {
                K9FocusExpandButton(
                    isCollapsed: manager.isRailCollapsed,
                    expandHelp: String(localized: "Expand Terminal (⌘B)"),
                    restoreHelp: String(localized: "Show Terminal List (⌘B)"),
                    expandAccessibilityLabel: String(localized: "Expand Terminal"),
                    restoreAccessibilityLabel: String(localized: "Show Terminal List")
                ) {
                    store.toggleSecondarySidebar()
                }
            }
        }
        .padding(.horizontal, isCompactHeader ? 10 : 12)
        .frame(height: 40)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
    }

    private var fontZoomControls: some View {
        HStack(spacing: 1) {
            Button {
                manager.zoomOut()
            } label: {
                Image(systemName: "minus")
                    .font(.k9Icon(10, weight: .semibold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Decrease Terminal Font Size"))

            Button {
                manager.resetZoom()
            } label: {
                Text("\(String(manager.appearance.fontSize))pt")
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(minWidth: 30, minHeight: 22)
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Reset Terminal Font Size"))

            Button {
                manager.zoomIn()
            } label: {
                Image(systemName: "plus")
                    .font(.k9Icon(10, weight: .semibold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Increase Terminal Font Size"))
        }
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }

    private var terminalCanvas: some View {
        let emptyCanvasBg = colorScheme == .dark
            ? Color(red: 0.078, green: 0.086, blue: 0.106)
            : Color(red: 0.973, green: 0.976, blue: 0.984)

        return ZStack {
            if let activeSession = activeFocusedSession {
                LiveRexCanvasBackground(viewState: activeSession.viewState)
            } else {
                emptyCanvasBg
            }

            if isLiveRexActive {
                ForEach(mountedTabIds, id: \.self) { tabId in
                    let isActive = tabId == manager.activeTabId
                    LiveRexSplitView(
                        manager: manager,
                        tabId: tabId,
                        isActiveTab: isActive
                    )
                    .opacity(isActive ? 1 : 0)
                    .allowsHitTesting(isActive)
                }
            }

            if activeFocusedSession == nil {
                ZStack {
                    emptyCanvasBg
                    emptyCanvasState
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var emptyCanvasState: some View {
        VStack(spacing: 14) {
            Image(systemName: "terminal.fill")
                .font(.k9Icon(36, weight: .ultraLight))
                .foregroundStyle(K9TextColor.secondary)

            VStack(spacing: 5) {
                Text("Real libghostty Terminal")
                    .font(.k9(.title, weight: .semibold))
                Text("Select any active Rex agent window on the left, or open a fresh Rex tab / local Ghostty shell.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            K9FlowLayout(spacing: 10, lineSpacing: 8) {
                Button {
                    Task {
                        await manager.createNewRexTab(
                            label: "Shell 1",
                            workingDirectory: defaultWorkingDirectory,
                            store: store
                        )
                    }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "New Rex Tab (k9)"),
                        symbolName: "rectangle.badge.plus",
                        weight: .semibold,
                        isLoading: manager.isCreatingTab
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(manager.isCreatingTab)

                Button {
                    manager.openLocalShell(
                        title: nil,
                        workingDirectory: defaultWorkingDirectory
                    )
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "New Local Ghostty Shell"),
                        symbolName: "terminal"
                    )
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(24)
    }
}

private enum LiveRexTrailingStatus: Equatable {
    case working(app: String?, message: String?, progress: Int?)
    case blocked(app: String?, kind: String?, message: String?)
    case error(app: String?, message: String?)
    case done(app: String?, message: String?)

    static func resolve(
        meta: K9LiveRexWindowMeta?,
        linkedTaskIndicator: K9AgentIndicator?
    ) -> LiveRexTrailingStatus? {
        if let status = meta?.agentStatus {
            switch status.state {
            case .working:
                return .working(app: status.app, message: status.message, progress: status.progress)
            case .blocked:
                return .blocked(app: status.app, kind: status.kind, message: status.message)
            case .error:
                return .error(app: status.app, message: status.message)
            case .done:
                if meta?.isDoneUnread == true {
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

private struct LiveRexAgentStatusIndicatorView: View {
    let status: LiveRexTrailingStatus
    let inverted: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let label = Self.label(status)
        let side = K9TextScale.shared.scaled(12)
        mark(side: side)
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .help(Self.help(status, label: label))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private func mark(side: CGFloat) -> some View {
        let dot = side * 0.68
        switch status {
        case .working:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(side / 16)
                .tint(inverted ? Color.white : nil)
                .environment(\.colorScheme, inverted ? .dark : colorScheme)
        case .blocked:
            Circle()
                .fill(K9Hue.amber.symbolColor)
                .frame(width: dot, height: dot)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(inverted ? 1 : 0), lineWidth: 1.5)
                        .frame(width: dot + 2, height: dot + 2)
                )
        case .error:
            Circle()
                .fill(K9Hue.red.symbolColor)
                .frame(width: dot, height: dot)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(inverted ? 1 : 0), lineWidth: 1.5)
                        .frame(width: dot + 2, height: dot + 2)
                )
        case .done:
            Circle()
                .fill(inverted ? Color.white : K9Hue.green.symbolColor)
                .frame(width: dot, height: dot)
        }
    }

    private static func label(_ status: LiveRexTrailingStatus) -> String {
        switch status {
        case .working(let app, _, let progress):
            let name = agentName(app)
            if let progress {
                return String(localized: "\(name) is working (\(progress)%)")
            }
            return String(localized: "\(name) is working")
        case .blocked(let app, let kind, _):
            let name = agentName(app)
            switch kind {
            case "permission":
                return String(localized: "\(name) needs your permission")
            case "question":
                return String(localized: "\(name) has a question for you")
            case "auth":
                return String(localized: "\(name) needs you to sign in")
            default:
                return String(localized: "\(name) is waiting for you")
            }
        case .error(let app, _):
            let name = agentName(app)
            return String(localized: "\(name) stopped with an error")
        case .done(let app, _):
            let name = agentName(app)
            return String(localized: "\(name) finished")
        }
    }

    private static func help(_ status: LiveRexTrailingStatus, label: String) -> String {
        let message: String? = {
            switch status {
            case .working(_, let msg, _),
                 .blocked(_, _, let msg),
                 .error(_, let msg),
                 .done(_, let msg):
                return msg
            }
        }()
        guard let message, !message.isEmpty else { return label }
        return "\(label)\n\(message)"
    }

    private static func agentName(_ rawApp: String?) -> String {
        guard let app = rawApp?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty else {
            return String(localized: "Agent")
        }
        if let artwork = K9HarnessMark.artwork(for: app) {
            return artwork.displayName
        }
        return app
            .split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

private struct LiveRexProgramBadge: View {
    let programKey: String?
    let isLocalShell: Bool
    let isSelected: Bool
    var size: CGFloat = 18

    @Environment(\.colorScheme) private var colorScheme

    private enum ToolStyle {
        case packageManager
        case tool(symbol: String, hue: K9Hue)
        case shell
    }

    var body: some View {
        let corner = (size * 0.27).rounded()
        if let artwork = K9HarnessMark.artwork(for: programKey) {
            if isSelected {
                if artwork.artName != nil {
                    ZStack {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor).opacity(0.94))
                            .overlay(
                                RoundedRectangle(cornerRadius: corner, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                            )
                        K9HarnessIcon(name: programKey, size: (size * 0.66).rounded())
                    }
                    .frame(width: size, height: size)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .fill(Color.white.opacity(0.22))
                        Image(artwork.templateName)
                            .renderingMode(.template)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: (size * 0.64).rounded(), height: (size * 0.64).rounded())
                            .foregroundStyle(Color.white)
                    }
                    .frame(width: size, height: size)
                }
            } else {
                K9HarnessBadge(name: programKey, size: size)
            }
        } else {
            nonAgentBadge(corner: corner)
        }
    }

    @ViewBuilder
    private func nonAgentBadge(corner: CGFloat) -> some View {
        switch classify(programKey) {
        case .packageManager:
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color(red: 0.95, green: 0.64, blue: 0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .strokeBorder(Color.white.opacity(isSelected ? 0.38 : 0.14), lineWidth: 0.5)
                    )
                Image(systemName: "shippingbox.fill")
                    .font(.system(size: (size * 0.54).rounded(), weight: .semibold))
                    .foregroundStyle(Color(red: 0.17, green: 0.11, blue: 0.02))
            }
            .frame(width: size, height: size)
        case .tool(let symbol, let hue):
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.white.opacity(0.22)
                            : hue.baseColor.opacity(colorScheme == .dark ? 0.20 : 0.13)
                    )
                Image(systemName: symbol)
                    .font(.system(size: (size * 0.52).rounded(), weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : hue.symbolColor)
            }
            .frame(width: size, height: size)
        case .shell:
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(shellBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .strokeBorder(
                                Color.white.opacity(isSelected ? 0.20 : (colorScheme == .dark ? 0.10 : 0)),
                                lineWidth: 0.5
                            )
                    )
                Image(systemName: "terminal")
                    .font(.system(size: (size * 0.52).rounded(), weight: .semibold))
                    .foregroundStyle(shellForeground)
            }
            .frame(width: size, height: size)
        }
    }

    private var shellBackground: Color {
        if isSelected {
            return Color.white.opacity(0.22)
        }
        if isLocalShell {
            return K9Hue.cyan.baseColor.opacity(colorScheme == .dark ? 0.20 : 0.14)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color(red: 0.15, green: 0.17, blue: 0.21)
    }

    private var shellForeground: Color {
        if isSelected {
            return Color.white
        }
        if isLocalShell {
            return K9Hue.cyan.symbolColor
        }
        return Color.white
    }

    private func classify(_ raw: String?) -> ToolStyle {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty
        else {
            return .shell
        }
        switch normalized {
        case "pnpm", "npm", "yarn", "bun", "npx", "pnpx", "corepack", "vite", "next", "turbo":
            return .packageManager
        case "node", "nodejs", "deno", "tsx", "ts-node":
            return .tool(symbol: "chevron.left.forwardslash.chevron.right", hue: .green)
        case "python", "python3", "uv", "pytest", "ipython", "pip", "pip3":
            return .tool(symbol: "chevron.left.forwardslash.chevron.right", hue: .blue)
        case "cargo", "rustc", "rustup":
            return .tool(symbol: "hammer.fill", hue: .amber)
        case "go":
            return .tool(symbol: "chevron.left.forwardslash.chevron.right", hue: .cyan)
        case "docker", "orb", "orbstack", "podman", "kubectl", "k9s":
            return .tool(symbol: "cube.fill", hue: .blue)
        case "nvim", "vim", "vi", "hx", "helix", "nano", "emacs":
            return .tool(symbol: "doc.text.fill", hue: .green)
        case "git", "lazygit", "gh", "tig", "jj":
            return .tool(symbol: "arrow.triangle.branch", hue: .red)
        case "ssh", "mosh", "mosh-client":
            return .tool(symbol: "network", hue: .indigo)
        case "make", "cmake", "xcodebuild", "swift", "gradle", "mvn":
            return .tool(symbol: "wrench.and.screwdriver.fill", hue: .indigo)
        case "sqlite3", "psql", "mysql", "redis-cli", "mongosh":
            return .tool(symbol: "cylinder.fill", hue: .cyan)
        default:
            return .shell
        }
    }
}

private struct LiveRexStackedProgramBadge: View {
    let programKeys: [String?]
    let paneCount: Int
    let isLocalShell: Bool
    let isSelected: Bool
    var size: CGFloat = 18

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let clampedCount = max(1, paneCount)
        let slotWidth = size + 4
        if clampedCount <= 1 {
            LiveRexProgramBadge(
                programKey: programKeys.first ?? nil,
                isLocalShell: isLocalShell,
                isSelected: isSelected,
                size: size
            )
            .frame(width: slotWidth, height: size, alignment: .center)
        } else {
            let visibleCount = min(clampedCount, 3)
            let cardSize = max(12, size - 2)
            let corner = (cardSize * 0.27).rounded()

            ZStack {
                ForEach((0..<visibleCount).reversed(), id: \.self) { depth in
                    let key: String? = depth < programKeys.count ? programKeys[depth] : nil
                    ZStack {
                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .fill(cardBackingColor(depth: depth))

                        LiveRexProgramBadge(
                            programKey: key,
                            isLocalShell: isLocalShell,
                            isSelected: isSelected,
                            size: cardSize
                        )
                        .opacity(depth == 0 ? 1 : (depth == 1 ? 0.94 : 0.88))

                        RoundedRectangle(cornerRadius: corner, style: .continuous)
                            .strokeBorder(cardRimColor(depth: depth), lineWidth: depth == 0 ? 0.85 : 0.7)
                    }
                    .frame(width: cardSize, height: cardSize)
                    .scaleEffect(cardScale(forDepth: depth))
                    .rotationEffect(.degrees(cardRotation(forDepth: depth, total: visibleCount)))
                    .offset(
                        x: cardXOffset(forDepth: depth, total: visibleCount),
                        y: cardYOffset(forDepth: depth, total: visibleCount)
                    )
                    .shadow(
                        color: cardShadowColor(depth: depth),
                        radius: depth == 0 ? 1.5 : 0.8,
                        x: depth == 0 ? 0 : 0.3,
                        y: 0.6
                    )
                }
            }
            .frame(width: slotWidth, height: size, alignment: .center)
        }
    }

    private func cardScale(forDepth depth: Int) -> CGFloat {
        switch depth {
        case 0: return 1.0
        case 1: return 0.88
        default: return 0.78
        }
    }

    private func cardRotation(forDepth depth: Int, total: Int) -> Double {
        if total == 2 {
            return depth == 0 ? 0 : 7.0
        }
        switch depth {
        case 0: return 0
        case 1: return 5.5
        default: return 11.0
        }
    }

    private func cardXOffset(forDepth depth: Int, total: Int) -> CGFloat {
        if total == 2 {
            return depth == 0 ? -2.2 : 2.6
        }
        switch depth {
        case 0: return -2.8
        case 1: return 0.8
        default: return 3.6
        }
    }

    private func cardYOffset(forDepth depth: Int, total: Int) -> CGFloat {
        if total == 2 {
            return depth == 0 ? 0.8 : -1.0
        }
        switch depth {
        case 0: return 1.0
        case 1: return -0.3
        default: return -1.5
        }
    }

    private func cardBackingColor(depth: Int) -> Color {
        if isSelected {
            if depth == 0 {
                return K9Hue.blue.solidFillColor
            }
            return K9Hue.blue.solidFillColor.opacity(depth == 1 ? 0.88 : 0.76)
        }
        return Color(nsColor: .windowBackgroundColor)
    }

    private func cardRimColor(depth: Int) -> Color {
        if isSelected {
            return Color.white.opacity(depth == 0 ? 0.42 : 0.24)
        }
        if colorScheme == .dark {
            return Color.white.opacity(depth == 0 ? 0.22 : 0.14)
        }
        return Color.black.opacity(depth == 0 ? 0.14 : 0.10)
    }

    private func cardShadowColor(depth: Int) -> Color {
        if isSelected {
            return Color.black.opacity(depth == 0 ? 0.30 : 0.18)
        }
        if colorScheme == .dark {
            return Color.black.opacity(depth == 0 ? 0.46 : 0.28)
        }
        return Color.black.opacity(depth == 0 ? 0.18 : 0.10)
    }
}

private struct LiveRexHeaderMetaView: View {
    let descriptor: K9TerminalDescriptor
    let windowMeta: K9LiveRexWindowMeta?
    let paneCount: Int
    let linkedTaskIndicator: K9AgentIndicator?
    @ObservedObject var session: K9TerminalSession
    @ObservedObject var viewState: TerminalViewState
    var compact: Bool = false

    private var displayTitle: String {
        windowMeta?.displayTitle ?? descriptor.title
    }

    private var trailingStatus: LiveRexTrailingStatus? {
        LiveRexTrailingStatus.resolve(meta: windowMeta, linkedTaskIndicator: linkedTaskIndicator)
    }

    var body: some View {
        HStack(spacing: 6) {
            LiveRexProgramBadge(
                programKey: windowMeta?.programKey,
                isLocalShell: descriptor.kind.isLocalShell,
                isSelected: false,
                size: 18
            )

            Text(displayTitle)
                .font(.k9(.body, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)

            if let trailingStatus {
                LiveRexAgentStatusIndicatorView(
                    status: trailingStatus,
                    inverted: false
                )
            }

            if paneCount > 1 && !compact {
                K9MetaTag(
                    text: String(paneCount),
                    symbolName: "rectangle.split.2x1",
                    monospaced: true
                )
            }

            if descriptor.kind.isRex, session.isSizeControlledElsewhere {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.k9Icon(10.5, weight: .medium))
                    .foregroundStyle(K9Hue.indigo.symbolColor)
                    .help(String(localized: "Size controlled by another Rex client"))
            }

            if !compact {
                K9MetaTag(
                    text: descriptor.kind.isLocalShell
                        ? String(localized: "Ghostty PTY")
                        : "Rex · \(descriptor.sessionLabel)",
                    symbolName: descriptor.kind.isLocalShell ? "bolt.fill" : "terminal",
                    monospaced: true
                )
            }

            if descriptor.kind.isRex, session.hasExited {
                K9MetaTag(text: String(localized: "Process exited"), symbolName: "stop.circle")
            }

            if !compact, let size = viewState.surfaceSize, size.columns > 0, size.rows > 0 {
                Text("\(String(size.columns))×\(String(size.rows))")
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
    }
}

private struct LiveRexSessionControls: View {
    @ObservedObject var session: K9TerminalSession
    let descriptor: K9TerminalDescriptor
    @Bindable var manager: K9TerminalManager
    @Bindable var store: K9Store
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            if !compact {
                HStack(spacing: 1) {
                    Button {
                        manager.zoomOut()
                    } label: {
                        Image(systemName: "minus")
                            .font(.k9Icon(10, weight: .semibold))
                            .frame(width: 20, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help(String(localized: "Decrease Terminal Font Size"))

                    Button {
                        manager.resetZoom()
                    } label: {
                        Text("\(String(manager.appearance.fontSize))pt")
                            .font(.k9(.meta, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(K9TextColor.secondary)
                            .frame(width: 34, height: 22, alignment: .center)
                    }
                    .buttonStyle(.borderless)
                    .help(String(localized: "Reset Terminal Font Size"))

                    Button {
                        manager.zoomIn()
                    } label: {
                        Image(systemName: "plus")
                            .font(.k9Icon(10, weight: .semibold))
                            .frame(width: 20, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help(String(localized: "Increase Terminal Font Size"))
                }
                .padding(.horizontal, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }

            if case .rex(let sessionId, _, let windowId, _) = descriptor.kind {
                Button {
                    session.resync()
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.k9Icon(11, weight: .medium))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(session.hasExited)
                .accessibilityLabel(String(localized: "Resync Terminal"))
                .help(String(localized: "Resync Terminal"))

                Button {
                    Task {
                        let resolvedLabel = store.liveRexWindowMeta(for: descriptor.id)?.displayTitle ?? descriptor.title
                        await store.openRexWindowInExternalApp(
                            sessionId: sessionId,
                            windowId: windowId,
                            label: resolvedLabel
                        )
                    }
                } label: {
                    if compact {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.k9Icon(10.5, weight: .medium))
                            .frame(width: 14, height: 14)
                    } else {
                        K9ActionButtonLabel(
                            title: String(localized: "Rex.app"),
                            symbolName: "arrow.up.forward.app",
                            iconSize: 10,
                            textStyle: .meta
                        )
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help(String(localized: "Focus this tab in external Rex.app"))
            }

            if descriptor.isK9Session {
                Button {
                    Task { await manager.closeTab(descriptor, store: store) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.k9Icon(11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help(String(localized: "Close Rex Window"))
            }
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

            if isActive, let err = session.lastError, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.k9Icon(11))
                        .foregroundStyle(K9Hue.amber.symbolColor)
                    Text(err)
                        .font(.k9(.meta))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.92))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .systemOrange).opacity(0.4), lineWidth: 0.75)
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

private struct LiveRexRailRowView: View {
    let descriptor: K9TerminalDescriptor
    let windowMeta: K9LiveRexWindowMeta?
    let paneProgramKeys: [String?]
    let paneCount: Int
    let linkedTaskIndicator: K9AgentIndicator?
    let isSelected: Bool
    let linkedTask: TaskRecord?
    var showsSessionLabel: Bool = true
    let onSelect: () -> Void
    let onClose: () -> Void
    let onViewTask: (TaskRecord) -> Void
    let onOpenExternal: (String, String, String) -> Void

    @State private var isHovered = false

    private var displayTitle: String {
        windowMeta?.displayTitle ?? descriptor.title
    }

    private var trailingStatus: LiveRexTrailingStatus? {
        LiveRexTrailingStatus.resolve(meta: windowMeta, linkedTaskIndicator: linkedTaskIndicator)
    }

    private var rowSubtitle: String? {
        if !showsSessionLabel {
            return linkedTask?.title
        }
        return descriptor.subtitle.isEmpty ? nil : descriptor.subtitle
    }

    var body: some View {
        let isClosable = descriptor.kind.isLocalShell || descriptor.isK9Session
        let showsClose = isClosable && isHovered

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 7) {
                LiveRexStackedProgramBadge(
                    programKeys: paneProgramKeys,
                    paneCount: paneCount,
                    isLocalShell: descriptor.kind.isLocalShell,
                    isSelected: isSelected,
                    size: 18
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(displayTitle)
                            .font(.k9(.caption, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        if let trailingStatus {
                            LiveRexAgentStatusIndicatorView(
                                status: trailingStatus,
                                inverted: isSelected
                            )
                        }

                        if let linkedTask {
                            K9StatusBadge(
                                text: linkedTask.status.shortLabel,
                                tone: linkedTask.status.tone,
                                inverted: isSelected
                            )
                        } else if showsSessionLabel && !descriptor.isK9Session {
                            Text(descriptor.sessionLabel)
                                .font(.k9(.micro, weight: .medium, design: .monospaced))
                                .foregroundStyle(isSelected ? Color.white : K9TextColor.secondary)
                                .lineLimit(1)
                        }
                    }

                    if let rowSubtitle, !rowSubtitle.isEmpty {
                        Text(rowSubtitle)
                            .font(.k9(.meta))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.85) : K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .mask {
                    K9TrailingFadeMask(isActive: showsClose)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(
                        isSelected
                            ? K9Hue.blue.solidFillColor
                            : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if showsClose {
                K9RowHoverButton(
                    symbolName: "xmark",
                    help: String(localized: "Close Terminal Tab"),
                    isOnAccent: isSelected,
                    action: onClose
                )
                .padding(.trailing, 6)
                .transition(.opacity)
            }
        }
        .animation(K9Motion.hoverEase, value: isHovered)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityActions {
            if isClosable {
                Button(String(localized: "Close Terminal Tab"), action: onClose)
            }
        }
        .contextMenu {
            if let linkedTask {
                Button {
                    onViewTask(linkedTask)
                } label: {
                    Label("View Task Details", systemImage: "doc.text")
                }
            }

            if case .rex(let sessionId, _, let windowId, _) = descriptor.kind {
                Button {
                    onOpenExternal(sessionId, windowId, displayTitle)
                } label: {
                    Label("Open in Rex.app", systemImage: "arrow.up.forward.app")
                }
            }

            if isClosable {
                Divider()
                Button(role: .destructive, action: onClose) {
                    Label("Close Terminal Tab", systemImage: "xmark.circle")
                }
            }
        }
    }
}
