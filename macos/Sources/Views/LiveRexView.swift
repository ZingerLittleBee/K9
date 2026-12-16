import AppKit
import GhosttyTerminal
import SwiftUI

struct LiveRexView: View {
    @Bindable var store: K9Store

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredTabId: String?
    @State private var otherSessionsExpanded: Bool = false
    @State private var viewWidth: CGFloat = 960
    @State private var isCompactRailPresented: Bool = false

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

    private var activeDescriptor: K9TerminalDescriptor? {
        guard let activeId = manager.activeTabId else { return nil }
        return allDescriptors.first(where: { $0.id == activeId })
    }

    private var worktreeTasks: [TaskRecord] {
        store.allTasks.filter { task in
            task.status != .archived
                && (task.worktreePath.map { FileManager.default.fileExists(atPath: $0) } ?? false)
        }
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
            manager.setLiveRexTabVisible(true)
            manager.syncWithStore(store)
            if k9Descriptors.isEmpty && localDescriptors.isEmpty && !otherRexDescriptors.isEmpty {
                otherSessionsExpanded = true
            }
            manager.activeSession?.focusTerminal()
            Task { await store.refreshSnapshot() }
        }
        .onDisappear {
            manager.setLiveRexTabVisible(false)
        }
        .onChange(of: store.rexSessions) {
            manager.syncWithStore(store)
            if k9Descriptors.isEmpty && localDescriptors.isEmpty && !otherRexDescriptors.isEmpty {
                otherSessionsExpanded = true
            }
        }
        .onChange(of: manager.activeTabId) {
            if let activeId = manager.activeTabId,
               otherRexDescriptors.contains(where: { $0.id == activeId })
            {
                otherSessionsExpanded = true
            }
        }
    }

    private var terminalRail: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("Live Rex")
                        .font(.system(size: 13, weight: .semibold))
                }

                if !allDescriptors.isEmpty {
                    Text(String(allDescriptors.count))
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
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
                        .font(.system(size: K9IconSize.compact, weight: .medium))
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
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(K9TextColor.tertiary)
                    Text("No Open Terminals")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                    Text("Create a Rex tab or launch a local Ghostty shell to start working.")
                        .font(.system(size: 11))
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

                        if !otherRexDescriptors.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Button {
                                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                                        otherSessionsExpanded.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .bold))
                                            .rotationEffect(.degrees(otherSessionsExpanded ? 90 : 0))
                                            .foregroundStyle(K9TextColor.tertiary)
                                            .frame(width: 10)
                                        Text(String(localized: "Other Rex Sessions").uppercased())
                                            .font(.system(size: 10, weight: .semibold))
                                            .tracking(0.5)
                                            .foregroundStyle(K9TextColor.tertiary)
                                        Spacer()
                                        Text(String(otherRexDescriptors.count))
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(K9TextColor.tertiary)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if otherSessionsExpanded {
                                    ForEach(otherRexDescriptors) { descriptor in
                                        railRow(descriptor)
                                    }
                                }
                            }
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
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "New Terminal Tab"))
    }

    private func railSection(
        title: String,
        count: Int,
        descriptors: [K9TerminalDescriptor]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(K9TextColor.tertiary)
                Spacer()
                Text(String(count))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 1)

            ForEach(descriptors) { descriptor in
                railRow(descriptor)
            }
        }
    }

    private func railRow(_ descriptor: K9TerminalDescriptor) -> some View {
        let isSelected = manager.activeTabId == descriptor.id
        let isHovered = hoveredTabId == descriptor.id
        let linkedTask = descriptor.matchedTaskId.flatMap { store.task(for: $0) }
        let isAwaitingInput = linkedTask?.status == .awaitingInput || descriptor.title.hasPrefix("⚠")
        let isRunning = linkedTask?.isRunningInRex == true
        let isClosable = descriptor.kind.isLocalShell || descriptor.isK9Session
        let showsClose = isClosable && isHovered

        let dotColor: Color = {
            if descriptor.kind.isLocalShell {
                return K9Hue.cyan.symbolColor
            }
            if isAwaitingInput {
                return K9Hue.amber.symbolColor
            }
            if isRunning {
                return K9Hue.green.symbolColor
            }
            return K9TextColor.tertiary
        }()

        return Button {
            manager.selectDescriptor(descriptor)
            if usesCompactRail && isCompactRailPresented {
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    isCompactRailPresented = false
                }
            }
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(isSelected ? Color.white : dotColor)
                    .frame(width: 7, height: 7)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(descriptor.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        if let linkedTask {
                            K9StatusBadge(
                                text: linkedTask.status.shortLabel,
                                tone: linkedTask.status.tone,
                                inverted: isSelected
                            )
                        } else if !descriptor.isK9Session {
                            Text(descriptor.sessionLabel)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(isSelected ? Color.white : K9TextColor.secondary)
                                .lineLimit(1)
                        }
                    }

                    Text(descriptor.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(isSelected ? Color.white : K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .mask {
                K9TrailingFadeMask(isActive: showsClose)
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
                    isOnAccent: isSelected
                ) {
                    Task { await manager.closeTab(descriptor, store: store) }
                }
                .padding(.trailing, 6)
                .transition(.opacity)
            }
        }
        .animation(K9Motion.hoverEase, value: isHovered)
        .onHover { hovering in
            hoveredTabId = hovering ? descriptor.id : (hoveredTabId == descriptor.id ? nil : hoveredTabId)
        }
        .accessibilityActions {
            if isClosable {
                Button(String(localized: "Close Terminal Tab")) {
                    Task { await manager.closeTab(descriptor, store: store) }
                }
            }
        }
        .contextMenu {
            if let linkedTask {
                Button {
                    store.jumpToTaskDetail(linkedTask)
                } label: {
                    Label("View Task Details", systemImage: "doc.text")
                }
            }

            if case .rex(let sessionId, _, let windowId, _) = descriptor.kind {
                Button {
                    Task {
                        await store.openRexWindowInExternalApp(
                            sessionId: sessionId,
                            windowId: windowId,
                            label: descriptor.title
                        )
                    }
                } label: {
                    Label("Open in Rex.app", systemImage: "arrow.up.forward.app")
                }
            }

            if isClosable {
                Divider()
                Button(role: .destructive) {
                    Task { await manager.closeTab(descriptor, store: store) }
                } label: {
                    Label("Close Terminal Tab", systemImage: "xmark.circle")
                }
            }
        }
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
        let session = manager.activeSession
        let linkedTask = descriptor?.matchedTaskId.flatMap { store.task(for: $0) }

        return HStack(spacing: isCompactHeader ? 6 : 8) {
            if usesCompactRail {
                Button {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        isCompactRailPresented.toggle()
                    }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 11.5, weight: .medium))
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
                if let session {
                    LiveRexHeaderMetaView(
                        descriptor: descriptor,
                        session: session,
                        viewState: session.viewState,
                        linkedTask: linkedTask,
                        compact: isCompactHeader
                    )
                } else {
                    Text(descriptor.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                }

                if let linkedTask {
                    Button {
                        store.jumpToTaskDetail(linkedTask)
                    } label: {
                        if isCompactHeader {
                            Image(systemName: "arrow.uturn.left")
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(width: 14, height: 14)
                        } else {
                            K9ActionButtonLabel(
                                title: String(localized: "View Task"),
                                symbolName: "arrow.uturn.left",
                                iconSize: 10,
                                fontSize: 11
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
                    .font(.system(size: 12.5, weight: .semibold))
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
                            .font(.system(size: 11, weight: .semibold))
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
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Decrease Terminal Font Size"))

            Button {
                manager.resetZoom()
            } label: {
                Text("\(String(manager.appearance.fontSize))pt")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(minWidth: 30, minHeight: 22)
            }
            .buttonStyle(.borderless)
            .help(String(localized: "Reset Terminal Font Size"))

            Button {
                manager.zoomIn()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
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
        let mountedSessions = Array(manager.sessionsById.values).sorted { $0.id < $1.id }
        let emptyCanvasBg = colorScheme == .dark
            ? Color(red: 0.078, green: 0.086, blue: 0.106)
            : Color(red: 0.973, green: 0.976, blue: 0.984)

        return ZStack {
            if let activeSession = manager.activeSession {
                LiveRexCanvasBackground(viewState: activeSession.viewState)
            } else {
                emptyCanvasBg
            }

            ForEach(mountedSessions) { session in
                let isActive = session.id == manager.activeTabId
                LiveRexSurfaceContainer(session: session, isActive: isActive)
                    .opacity(isActive ? 1 : 0)
                    .allowsHitTesting(isActive)
            }

            if manager.activeSession == nil {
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
                .font(.system(size: 36, weight: .ultraLight))
                .foregroundStyle(K9TextColor.secondary)

            VStack(spacing: 5) {
                Text("Real libghostty Terminal")
                    .font(.system(size: 15, weight: .semibold))
                Text("Select any active Rex agent window on the left, or open a fresh Rex tab / local Ghostty shell.")
                    .font(.system(size: 12))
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

private struct LiveRexHeaderMetaView: View {
    let descriptor: K9TerminalDescriptor
    @ObservedObject var session: K9TerminalSession
    @ObservedObject var viewState: TerminalViewState
    let linkedTask: TaskRecord?
    var compact: Bool = false

    private var dotColor: Color {
        if descriptor.kind.isLocalShell {
            return K9Hue.cyan.symbolColor
        }
        if session.lastError != nil {
            return K9Hue.red.symbolColor
        }
        if linkedTask?.status == .awaitingInput {
            return K9Hue.amber.symbolColor
        }
        if session.hasExited {
            return K9TextColor.tertiary
        }
        if session.isSizeControlledElsewhere {
            return K9Hue.indigo.symbolColor
        }
        return session.isConnected ? K9Hue.green.symbolColor : K9TextColor.secondary
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 7.5, height: 7.5)
                .help(session.isSizeControlledElsewhere ? String(localized: "Size controlled by another Rex client") : "")

            Text(descriptor.title)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)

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
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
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
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 20, height: 22)
                    }
                    .buttonStyle(.borderless)
                    .help(String(localized: "Decrease Terminal Font Size"))

                    Button {
                        manager.resetZoom()
                    } label: {
                        Text("\(String(manager.appearance.fontSize))pt")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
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
                            .font(.system(size: 10, weight: .semibold))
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
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(session.hasExited)
                .accessibilityLabel(String(localized: "Resync Terminal"))
                .help(String(localized: "Resync Terminal"))

                Button {
                    Task {
                        await store.openRexWindowInExternalApp(
                            sessionId: sessionId,
                            windowId: windowId,
                            label: descriptor.title
                        )
                    }
                } label: {
                    if compact {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 10.5, weight: .medium))
                            .frame(width: 14, height: 14)
                    } else {
                        K9ActionButtonLabel(
                            title: String(localized: "Rex.app"),
                            symbolName: "arrow.up.forward.app",
                            iconSize: 10,
                            fontSize: 11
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
                        .font(.system(size: 11, weight: .semibold))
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
                        .font(.system(size: 11))
                        .foregroundStyle(K9Hue.amber.symbolColor)
                    Text(err)
                        .font(.system(size: 11))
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
