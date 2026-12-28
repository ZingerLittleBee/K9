import AppKit
import GhosttyTerminal
import SwiftUI

struct InspectorLiveRexPane: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.colorScheme) private var colorScheme
    @State private var ownerId = UUID()
    @State private var boundDescriptor: K9TerminalDescriptor?
    @State private var attachedRunId: Int?
    @State private var isAttaching = false
    @State private var isSwitching = false
    @State private var attachError: String?
    @State private var loadedTaskId: String?
    @State private var requestGeneration = 0
    @State private var headerWidth: CGFloat = 680

    private var manager: K9TerminalManager {
        store.terminalManager
    }

    private var conversationsResponse: TaskRexConversationsResponse? {
        store.rexConversations(for: task.id)
    }

    private var conversations: [TaskRexConversation] {
        conversationsResponse?.conversations ?? []
    }

    private var hasActiveRun: Bool {
        task.isRunningInRex || conversations.contains(where: \.isActive)
    }

    private var canOpenTerminal: Bool {
        if K9DemoMode.isEnabled {
            return manager.descriptor(forTaskId: task.id, in: store) != nil
        }
        return conversationsResponse?.canOpenTerminal ?? task.canOpenInRex
    }

    private var offlineReason: String? {
        K9DemoMode.isEnabled ? nil : store.offlineReason
    }

    private var activeStatus: TaskStatus {
        task.status == .awaitingInput ? .awaitingInput : .running
    }

    private var activeConversation: TaskRexConversation? {
        if let attachedRunId, let matched = conversations.first(where: { $0.runId == attachedRunId }) {
            return matched
        }
        if let current = conversations.first(where: \.isCurrentRex) {
            return current
        }
        if let currentId = conversationsResponse?.currentRexRunId,
           let matched = conversations.first(where: { $0.runId == currentId })
        {
            return matched
        }
        if let defaultConv = conversations.first(where: \.isDefault) {
            return defaultConv
        }
        return conversations.first
    }

    private var isPaneVisible: Bool {
        store.selectedTab.showsTaskList
    }

    private var activeSession: K9TerminalSession? {
        guard let boundDescriptor else { return nil }
        return manager.sessionsById[boundDescriptor.id]
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            terminalBody
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: isPaneVisible) { _, visible in
            if !visible {
                requestGeneration += 1
                isAttaching = false
                isSwitching = false
                manager.clearInspectorVisibleTab(owner: ownerId)
            } else {
                manager.syncWithStore(store)
                if let existing = manager.descriptor(forTaskId: task.id, in: store),
                   manager.sessionsById[existing.id] != nil
                {
                    boundDescriptor = existing
                    manager.setInspectorVisibleTab(existing.id, owner: ownerId)
                }
            }
        }
        .onChange(of: task.id) { _, newTaskId in
            requestGeneration += 1
            isAttaching = false
            isSwitching = false
            attachError = nil
            attachedRunId = store.rexConversations(for: newTaskId)?.currentRexRunId
            guard isPaneVisible else {
                boundDescriptor = nil
                return
            }
            if let existing = manager.descriptor(forTaskId: newTaskId, in: store),
               manager.sessionsById[existing.id] != nil
            {
                boundDescriptor = existing
                manager.setInspectorVisibleTab(existing.id, owner: ownerId)
            } else {
                boundDescriptor = nil
            }
        }
        .task(id: isPaneVisible ? task.id : "") {
            guard isPaneVisible else { return }
            await loadAndAttachDefault()
        }
        .onChange(of: store.connectionState.isConnected) { _, isConnected in
            guard isConnected, isPaneVisible, loadedTaskId != task.id else { return }
            Task { await loadAndAttachDefault() }
        }
        .onDisappear {
            requestGeneration += 1
            manager.clearInspectorVisibleTab(owner: ownerId)
        }
        .onChange(of: store.rexSessions) {
            guard isPaneVisible else { return }
            handleRexSessionsChanged()
        }
        .onChange(of: task.rexWindowId) {
            guard isPaneVisible else { return }
            handleTaskRexPointerChanged()
        }
        .onChange(of: task.status) {
            guard isPaneVisible else { return }
            Task {
                _ = await store.fetchTaskRexConversations(for: task.id)
                guard isPaneVisible else { return }
                if task.isRunningInRex && boundDescriptor == nil && !isAttaching && !isSwitching {
                    await attach(runId: nil, preferPrimary: true, isExplicitSwitch: false)
                }
            }
        }
    }

    private var headerBar: some View {
        let isCompactHeader = headerWidth < 520
        return HStack(spacing: 8) {
            statusMark
                .k9IconSlot(12)

            conversationHeaderControl

            if !isCompactHeader, let session = activeSession {
                InspectorLiveRexSessionBadges(
                    session: session,
                    viewState: session.viewState
                )
            }

            Spacer(minLength: 0)

            headerControls(compact: isCompactHeader)
        }
        .padding(.horizontal, K9Layout.pageGutter(for: headerWidth))
        .frame(height: K9TextScale.shared.scaled(36))
        .background(K9Surface.canvasBackground(colorScheme))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - headerWidth) >= 1 {
                headerWidth = width
            }
        }
    }

    @ViewBuilder
    private var statusMark: some View {
        if let session = activeSession {
            InspectorLiveRexStatusMark(
                session: session,
                isAwaitingInput: task.status == .awaitingInput,
                isRunning: task.isRunningInRex
            )
        } else if isAttaching || isSwitching {
            K9Spinner()
                .help(K9TerminalPaneState.connecting.displayLabel)
                .accessibilityLabel(K9TerminalPaneState.connecting.displayLabel)
        } else if task.status == .awaitingInput || task.isRunningInRex {
            InspectorLiveRexStatusDot(tone: activeStatus.tone, label: activeStatus.displayLabel)
        } else {
            InspectorLiveRexStatusDot(tone: .gray, label: String(localized: "Terminal Not Attached"))
        }
    }

    @ViewBuilder
    private var conversationHeaderControl: some View {
        if conversations.count > 1 {
            K9PopoverMenu(width: 332) {
                HStack(alignment: .center, spacing: 6) {
                    if let current = activeConversation {
                        conversationTitle(current)
                        if !current.engine.isEmpty {
                            Text(K9HarnessMark.displayTitle(for: current.engine))
                                .font(.k9(.meta, weight: .medium))
                                .foregroundStyle(K9TextColor.secondary)
                                .lineLimit(1)
                        }
                    } else {
                        terminalTitle
                    }
                    if isSwitching {
                        K9Spinner()
                    } else {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                            .foregroundStyle(K9TextColor.tertiary)
                            .accessibilityHidden(true)
                    }
                }
            } content: { dismiss in
                if hasActiveRun {
                    K9Callout(
                        hue: nil,
                        symbolName: "info.circle",
                        message: String(localized: "You can switch conversations once the current run finishes.")
                    )
                    .padding(4)
                }
                K9PopoverMenuSectionHeader(title: String(localized: "Agent Conversations"))
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(conversations) { conversation in
                            conversationRow(conversation, dismiss: dismiss)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        } else if let single = conversations.first {
            HStack(alignment: .center, spacing: 6) {
                conversationTitle(single)
                if !single.engine.isEmpty {
                    K9HarnessMetaTag(name: single.engine)
                }
                if single.isActive {
                    K9StatusBadge(
                        text: activeStatus.displayLabel,
                        tone: activeStatus.tone,
                        symbolName: activeStatus.symbolName
                    )
                }
            }
        } else {
            terminalTitle
        }
    }

    private var terminalTitle: some View {
        Text(verbatim: boundDescriptor?.title ?? task.displayTag)
            .font(.k9(.caption, weight: .semibold))
            .foregroundStyle(K9TextColor.primary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func conversationTitle(_ conversation: TaskRexConversation) -> some View {
        let kind = RunKind(conversation.primaryRunKind)
        Image(systemName: kind.symbolName)
            .font(.k9Icon(K9IconSize.compact, weight: .medium))
            .foregroundStyle(K9TextColor.secondary)
            .accessibilityHidden(true)
        Text(kind.displayLabel)
            .font(.k9(.caption, weight: .semibold))
            .foregroundStyle(K9TextColor.primary)
            .lineLimit(1)
        if conversation.runCount > 1 {
            let runs = String(localized: "\(conversation.runCount) runs")
            K9CountBadge(count: conversation.runCount)
                .help(runs)
                .accessibilityLabel(runs)
        }
    }

    private func conversationRow(
        _ conversation: TaskRexConversation,
        dismiss: @escaping () -> Void
    ) -> some View {
        let kind = RunKind(conversation.primaryRunKind)
        let isSelected = activeConversation?.runId == conversation.runId
        let disabledReason: String? = {
            if K9DemoMode.isEnabled {
                return K9DemoMode.unavailableMessage
            }
            if !conversation.resumable {
                return String(localized: "Not resumable")
            }
            if hasActiveRun, !isSelected {
                return String(localized: "You can switch conversations once the current run finishes.")
            }
            return nil
        }()
        return K9PopoverMenuRow(
            title: kind.displayLabel,
            subtitle: conversationSubtitle(conversation),
            symbolName: kind.symbolName,
            isSelected: isSelected
        ) {
            dismiss()
            guard !isSelected else { return }
            Task {
                await attach(runId: conversation.runId, preferPrimary: false, isExplicitSwitch: true)
            }
        }
        .k9Disabled(disabledReason, when: isSwitching)
    }

    private func conversationSubtitle(_ conversation: TaskRexConversation) -> String? {
        var parts: [String] = []
        if conversation.isActive {
            parts.append(activeStatus.displayLabel)
        } else if !conversation.resumable {
            parts.append(String(localized: "Not resumable"))
        } else if let status = FollowupMessageStatus(rawValue: conversation.status),
                  status == .failed || status == .cancelled
        {
            parts.append(status.displayLabel)
        }
        if !conversation.engine.isEmpty {
            parts.append(K9HarnessMark.displayTitle(for: conversation.engine))
        }
        if conversation.runCount > 1 {
            parts.append(String(localized: "\(conversation.runCount) runs"))
        }
        let age = K9Formatter.formatAge(conversation.startedAt)
        if !age.isEmpty, age != "-" {
            parts.append(age)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func headerControls(compact: Bool) -> some View {
        let rexAppReason = canOpenTerminal || boundDescriptor != nil
            ? offlineReason
            : String(localized: "No Live Rex Terminal Yet")
        let resyncReason = activeSession == nil ? offlineReason : nil
        return HStack(spacing: 4) {
            K9IconButton(
                symbolName: "arrow.clockwise",
                label: String(localized: "Resync Terminal"),
                size: .compact,
                isLoading: isAttaching || isSwitching,
                disabledReason: resyncReason,
                action: resyncTerminal
            )
            .disabled(resyncReason != nil)

            K9IconButton(
                symbolName: "terminal",
                label: String(localized: "Open in Live Rex"),
                size: .compact
            ) {
                Task {
                    await store.expandTaskToSidebarLiveRex(descriptor: boundDescriptor, task: task)
                }
            }

            if compact {
                K9IconButton(
                    symbolName: "arrow.up.forward.app",
                    label: String(localized: "Open in Rex.app"),
                    size: .compact,
                    disabledReason: rexAppReason,
                    action: openInRexApp
                )
                .disabled(rexAppReason != nil)
            } else {
                Button(action: openInRexApp) {
                    K9ActionButtonLabel(
                        title: String(localized: "Open in Rex.app"),
                        symbolName: "arrow.up.forward.app"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .k9Disabled(rexAppReason)
                .padding(.leading, 4)
            }
        }
    }

    private func resyncTerminal() {
        Task {
            if let session = activeSession, !session.hasExited {
                session.resync()
                _ = await store.fetchTaskRexConversations(for: task.id)
            } else {
                await loadAndAttachDefault()
            }
        }
    }

    private func openInRexApp() {
        if let descriptor = boundDescriptor,
           case .rex(_, let sessionId, _, let windowId, _) = descriptor.kind
        {
            Task {
                await store.openRexWindowInExternalApp(
                    sessionId: sessionId,
                    windowId: windowId,
                    label: descriptor.title
                )
            }
        } else {
            store.openInRex(for: task)
        }
    }

    private var terminalBody: some View {
        ZStack {
            if let session = activeSession {
                LiveRexCanvasBackground(viewState: session.viewState)
                if isPaneVisible {
                    LiveRexSurfaceContainer(session: session, isActive: true)
                        .id(session.id)
                }
                if isSwitching {
                    ZStack {
                        K9Surface.scrim(colorScheme)
                        K9LoadingRow(message: String(localized: "Switching conversation…"))
                            .padding(12)
                            .k9FloatingSurface(RoundedRectangle(cornerRadius: K9Radius.panel, style: .continuous))
                    }
                }
            } else {
                K9Surface.canvasBackground(colorScheme)
                emptyOrLoadingState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    @ViewBuilder
    private var emptyOrLoadingState: some View {
        if isSwitching {
            K9LoadingRow(message: String(localized: "Switching conversation…"))
        } else if isAttaching {
            K9LoadingRow(message: String(localized: "Connecting to Live Rex…"))
        } else if let offlineReason, store.connectionState != .serverStopped {
            K9LoadingRow(message: offlineReason)
        } else if offlineReason != nil {
            K9EmptyState(
                symbolName: "terminal",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "This task's terminal opens here once the K9 server is running.")
            )
        } else if let attachError {
            K9EmptyState(
                symbolName: "exclamationmark.triangle.fill",
                title: String(localized: "Couldn't open Live Rex"),
                message: attachError
            ) {
                if canOpenTerminal {
                    Button {
                        Task { await loadAndAttachDefault() }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
                    }
                }
            }
        } else if loadedTaskId != task.id {
            K9Spinner(size: .area)
        } else if !canOpenTerminal {
            K9EmptyState(
                symbolName: "terminal",
                title: String(localized: "No Live Rex Terminal Yet"),
                message: task.status == .archived
                    ? String(localized: "This task's worktree and Rex tab have been cleaned up.")
                    : String(localized: "A terminal opens here once this task has a worktree or a run in progress.")
            )
        } else {
            K9EmptyState(
                symbolName: "terminal",
                title: String(localized: "Terminal Not Attached"),
                message: String(localized: "Open or resume this task's primary agent conversation in Live Rex.")
            ) {
                Button {
                    Task { await loadAndAttachDefault() }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Open Terminal"), symbolName: "terminal")
                }
            }
        }
    }

    private func loadAndAttachDefault() async {
        attachError = nil
        if boundDescriptor == nil,
           let existing = manager.descriptor(forTaskId: task.id, in: store),
           manager.sessionsById[existing.id] != nil
        {
            boundDescriptor = existing
            attachedRunId = store.rexConversations(for: task.id)?.currentRexRunId
            manager.setInspectorVisibleTab(existing.id, owner: ownerId)
        }
        let response = await store.fetchTaskRexConversations(for: task.id)
        guard !Task.isCancelled else { return }
        if offlineReason == nil {
            loadedTaskId = task.id
        }
        if K9DemoMode.isEnabled {
            await attach(runId: nil, preferPrimary: true, isExplicitSwitch: false)
            return
        }
        let canOpen = response?.canOpenTerminal ?? task.canOpenInRex
        guard canOpen else {
            boundDescriptor = nil
            attachedRunId = nil
            manager.clearInspectorVisibleTab(owner: ownerId)
            return
        }
        if let boundDescriptor,
           let session = manager.sessionsById[boundDescriptor.id],
           !session.hasExited,
           manager.descriptor(forTaskId: task.id, in: store)?.id == boundDescriptor.id
        {
            attachedRunId = response?.currentRexRunId ?? attachedRunId
            manager.setInspectorVisibleTab(boundDescriptor.id, owner: ownerId)
            return
        }
        await attach(runId: nil, preferPrimary: true, isExplicitSwitch: false)
    }

    private func attach(runId: Int?, preferPrimary: Bool, isExplicitSwitch: Bool) async {
        requestGeneration += 1
        let gen = requestGeneration
        if isExplicitSwitch {
            isSwitching = true
        } else {
            isAttaching = true
        }
        attachError = nil
        defer {
            if requestGeneration == gen {
                isAttaching = false
                isSwitching = false
            }
        }

        let outcome = await store.attachTaskRexInInspector(
            task,
            runId: runId,
            preferPrimary: preferPrimary
        )
        guard !Task.isCancelled, requestGeneration == gen else { return }

        if let descriptor = outcome.descriptor {
            boundDescriptor = descriptor
            attachedRunId = outcome.runId ?? store.rexConversations(for: task.id)?.currentRexRunId
            manager.setInspectorVisibleTab(descriptor.id, owner: ownerId)
        } else if let error = outcome.error {
            if isExplicitSwitch {
                store.errorMessage = error
            } else {
                attachError = error
                boundDescriptor = nil
                manager.clearInspectorVisibleTab(owner: ownerId)
            }
        }
    }

    private func handleRexSessionsChanged() {
        manager.syncWithStore(store)
        guard !isAttaching, !isSwitching else { return }
        let latest = manager.descriptor(forTaskId: task.id, in: store)
        if let latest, latest.id != boundDescriptor?.id {
            _ = manager.ensureSession(for: latest)
            boundDescriptor = latest
            manager.setInspectorVisibleTab(latest.id, owner: ownerId)
            Task {
                let updated = await store.fetchTaskRexConversations(for: task.id)
                attachedRunId = updated?.currentRexRunId
            }
            return
        }
        if let boundDescriptor, manager.sessionsById[boundDescriptor.id] == nil {
            self.boundDescriptor = nil
            self.attachedRunId = nil
            manager.clearInspectorVisibleTab(owner: ownerId)
            Task {
                _ = await store.fetchTaskRexConversations(for: task.id)
            }
        }
    }

    private func handleTaskRexPointerChanged() {
        Task {
            let updated = await store.fetchTaskRexConversations(for: task.id)
            if let currentId = updated?.currentRexRunId {
                attachedRunId = currentId
            }
            if task.rexWindowId != nil, !isAttaching, !isSwitching {
                manager.syncWithStore(store)
                if let latest = manager.descriptor(forTaskId: task.id, in: store),
                   latest.id != boundDescriptor?.id
                {
                    _ = manager.ensureSession(for: latest)
                    boundDescriptor = latest
                    manager.setInspectorVisibleTab(latest.id, owner: ownerId)
                }
            }
        }
    }
}

private struct InspectorLiveRexStatusMark: View {
    @ObservedObject var session: K9TerminalSession
    let isAwaitingInput: Bool
    let isRunning: Bool

    var body: some View {
        let state = session.paneState(isAwaitingInput: isAwaitingInput, isRunning: isRunning)
        if state == .connecting {
            K9Spinner()
                .help(state.displayLabel)
                .accessibilityLabel(state.displayLabel)
        } else {
            InspectorLiveRexStatusDot(tone: state.tone, label: state.displayLabel)
        }
    }
}

private struct InspectorLiveRexStatusDot: View {
    let tone: K9StatusTone
    let label: String

    var body: some View {
        Circle()
            .fill(tone.symbolColor)
            .frame(width: 7, height: 7)
            .help(label)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }
}

private struct InspectorLiveRexSessionBadges: View {
    @ObservedObject var session: K9TerminalSession
    @ObservedObject var viewState: TerminalViewState

    var body: some View {
        HStack(spacing: 6) {
            if session.hasExited {
                let exited = K9TerminalPaneState.exited
                K9StatusBadge(text: exited.displayLabel, tone: exited.tone, symbolName: exited.symbolName)
            }
            if let size = viewState.surfaceSize, size.columns > 0, size.rows > 0 {
                Text(verbatim: "\(size.columns)×\(size.rows)")
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
    }
}
