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
        return HStack(spacing: isCompactHeader ? 6 : 8) {
            if let session = activeSession {
                InspectorLiveRexStatusDot(
                    session: session,
                    isAwaitingInput: task.status == .awaitingInput,
                    isRunning: task.isRunningInRex
                )
            } else {
                Circle()
                    .fill(
                        task.status == .awaitingInput
                            ? K9Hue.amber.symbolColor
                            : (task.isRunningInRex ? K9Hue.green.symbolColor : K9TextColor.tertiary)
                    )
                    .frame(width: 7, height: 7)
            }

            conversationHeaderControl

            if !isCompactHeader, let session = activeSession {
                InspectorLiveRexSessionBadges(
                    session: session,
                    viewState: session.viewState
                )
            }

            Spacer(minLength: 6)

            headerControls(compact: isCompactHeader)
        }
        .padding(.horizontal, isCompactHeader ? 10 : 14)
        .frame(height: 38)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - headerWidth) >= 1 {
                headerWidth = width
            }
        }
    }

    @ViewBuilder
    private var conversationHeaderControl: some View {
        if conversations.count > 1 {
            K9PopoverMenu(width: 332) {
                HStack(alignment: .center, spacing: 5) {
                    if let current = activeConversation {
                        Image(systemName: FollowupRunKindLabel.symbolName(for: current.primaryRunKind))
                            .font(.k9Icon(10, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                        Text(FollowupRunKindLabel.title(for: current.primaryRunKind))
                            .font(.k9(.caption, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if current.runCount > 1 {
                            Text("×\(String(current.runCount))")
                                .font(.k9(.micro, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(K9TextColor.tertiary)
                        }
                        if !current.engine.isEmpty {
                            Text(K9HarnessMark.displayTitle(for: current.engine))
                                .font(.k9(.meta, weight: .medium))
                                .foregroundStyle(K9TextColor.tertiary)
                                .lineLimit(1)
                        }
                    } else {
                        Text(boundDescriptor?.title ?? task.rexDisplayTabLabel)
                            .font(.k9(.caption, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    if isSwitching {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.k9Icon(8.5, weight: .semibold))
                            .foregroundStyle(K9TextColor.tertiary)
                    }
                }
            } content: { dismiss in
                K9PopoverMenuSectionHeader(title: String(localized: "Agent Conversations"))
                if hasActiveRun {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.k9Icon(10.5))
                            .foregroundStyle(K9Hue.amber.symbolColor)
                            .padding(.top, 1)
                        Text(String(localized: "An agent run is active. Switching conversations is paused until it finishes."))
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    K9PopoverMenuDivider()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(conversations) { conversation in
                            let isSelected = activeConversation?.runId == conversation.runId
                            let blockedByActive = hasActiveRun && !isSelected
                            let disabled = !conversation.resumable || blockedByActive || isSwitching || K9DemoMode.isEnabled
                            InspectorConversationMenuRow(
                                conversation: conversation,
                                isSelected: isSelected,
                                blockedByActiveRun: blockedByActive,
                                isDisabled: disabled
                            ) {
                                dismiss()
                                guard !isSelected else { return }
                                Task {
                                    await attach(runId: conversation.runId, preferPrimary: false, isExplicitSwitch: true)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
        } else if let single = conversations.first {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: FollowupRunKindLabel.symbolName(for: single.primaryRunKind))
                    .font(.k9Icon(10, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                Text(FollowupRunKindLabel.title(for: single.primaryRunKind))
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if single.runCount > 1 {
                    Text("×\(String(single.runCount))")
                        .font(.k9(.micro, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                }
                if !single.engine.isEmpty {
                    K9MetaTag(
                        text: K9HarnessMark.displayTitle(for: single.engine),
                        symbolName: "cpu",
                        monospaced: false
                    )
                }
                if single.isActive {
                    K9StatusBadge(text: String(localized: "Active"), tone: task.status == .awaitingInput ? .amber : .green)
                }
            }
        } else {
            HStack(alignment: .center, spacing: 6) {
                Text(boundDescriptor?.title ?? task.rexDisplayTabLabel)
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                K9MetaTag(text: "Rex · k9", symbolName: "terminal", monospaced: true)
            }
        }
    }

    private func headerControls(compact: Bool) -> some View {
        HStack(spacing: 6) {
            if !compact, activeSession != nil {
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

            Button {
                Task {
                    if let session = activeSession, !session.hasExited {
                        session.resync()
                        _ = await store.fetchTaskRexConversations(for: task.id)
                    } else {
                        await loadAndAttachDefault()
                    }
                }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.k9Icon(11, weight: .medium))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(isAttaching || isSwitching)
            .accessibilityLabel(String(localized: "Refresh or Reconnect Terminal"))
            .help(String(localized: "Refresh or Reconnect Terminal"))

            Button {
                if let descriptor = boundDescriptor,
                   case .rex(let sessionId, _, let windowId, _) = descriptor.kind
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
            } label: {
                if compact {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.k9Icon(11, weight: .medium))
                        .frame(width: 22, height: 22)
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
            .disabled(!canOpenTerminal && boundDescriptor == nil)
            .help(String(localized: "Open in Rex"))

            Button {
                Task {
                    await store.expandTaskToSidebarLiveRex(descriptor: boundDescriptor, task: task)
                }
            } label: {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.k9Icon(11.5, weight: .medium))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(String(localized: "Open in Live Rex Tab"))
            .help(String(localized: "Open in Live Rex Tab"))
        }
    }

    private var terminalBody: some View {
        let emptyCanvasBg = colorScheme == .dark
            ? Color(red: 0.078, green: 0.086, blue: 0.106)
            : Color(red: 0.973, green: 0.976, blue: 0.984)

        return ZStack {
            if let session = activeSession {
                LiveRexCanvasBackground(viewState: session.viewState)
                if isPaneVisible {
                    LiveRexSurfaceContainer(session: session, isActive: true)
                        .id(session.id)
                }
                if isSwitching {
                    ZStack {
                        Color.black.opacity(0.28)
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(String(localized: "Switching conversation…"))
                                .font(.k9(.caption, weight: .medium))
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                        )
                    }
                }
            } else {
                emptyCanvasBg
                emptyOrLoadingState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var emptyOrLoadingState: some View {
        VStack(spacing: 12) {
            if isAttaching || isSwitching {
                ProgressView()
                    .controlSize(.regular)
                Text(isSwitching ? String(localized: "Switching conversation…") : String(localized: "Connecting to Live Rex…"))
                    .font(.k9(.body, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
            } else if !store.connectionState.isConnected && !K9DemoMode.isEnabled {
                Image(systemName: "bolt.slash")
                    .font(.k9Icon(26, weight: .light))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(String(localized: "K9 Server Disconnected"))
                    .font(.k9(.headline, weight: .semibold))
                Text(String(localized: "Start the K9 server to connect to this task's Live Rex terminal."))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            } else if let attachError {
                Image(systemName: "exclamationmark.triangle")
                    .font(.k9Icon(26, weight: .light))
                    .foregroundStyle(K9Hue.amber.symbolColor)
                Text(String(localized: "Couldn't Open Live Rex"))
                    .font(.k9(.headline, weight: .semibold))
                Text(attachError)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                if canOpenTerminal {
                    Button {
                        Task { await loadAndAttachDefault() }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Retry"),
                            symbolName: "arrow.clockwise",
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            } else if !canOpenTerminal {
                Image(systemName: "terminal")
                    .font(.k9Icon(28, weight: .light))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(String(localized: "No Live Rex Terminal Yet"))
                    .font(.k9(.headline, weight: .semibold))
                Text(
                    task.status == .archived
                        ? String(localized: "This task's worktree and Rex tab have been cleaned up.")
                        : String(localized: "A Rex terminal becomes available once this task has a worktree or an active agent run.")
                )
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            } else {
                Image(systemName: "terminal")
                    .font(.k9Icon(28, weight: .light))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(String(localized: "Terminal Not Attached"))
                    .font(.k9(.headline, weight: .semibold))
                Text(String(localized: "Open or resume this task's primary agent conversation in Live Rex."))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                Button {
                    Task { await loadAndAttachDefault() }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Open Terminal"),
                        symbolName: "terminal",
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(24)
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

private struct InspectorLiveRexStatusDot: View {
    @ObservedObject var session: K9TerminalSession
    let isAwaitingInput: Bool
    let isRunning: Bool

    private var color: Color {
        if session.lastError != nil {
            return K9Hue.red.symbolColor
        }
        if isAwaitingInput {
            return K9Hue.amber.symbolColor
        }
        if session.hasExited {
            return K9TextColor.tertiary
        }
        if session.isSizeControlledElsewhere {
            return K9Hue.indigo.symbolColor
        }
        if session.isConnected || isRunning {
            return K9Hue.green.symbolColor
        }
        return K9TextColor.secondary
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .help(session.isSizeControlledElsewhere ? String(localized: "Size controlled by another Rex client") : "")
    }
}

private struct InspectorLiveRexSessionBadges: View {
    @ObservedObject var session: K9TerminalSession
    @ObservedObject var viewState: TerminalViewState

    var body: some View {
        HStack(spacing: 6) {
            if session.hasExited {
                K9MetaTag(text: String(localized: "Process exited"), symbolName: "stop.circle")
            }
            if let size = viewState.surfaceSize, size.columns > 0, size.rows > 0 {
                Text("\(String(size.columns))×\(String(size.rows))")
                    .font(.k9(.micro, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
    }
}

private struct InspectorConversationMenuRow: View {
    let conversation: TaskRexConversation
    let isSelected: Bool
    let blockedByActiveRun: Bool
    let isDisabled: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var subtitleText: String {
        var parts: [String] = []
        if !conversation.engine.isEmpty {
            parts.append(K9HarnessMark.displayTitle(for: conversation.engine))
        }
        if conversation.runCount > 1 {
            parts.append(String(localized: "\(String(conversation.runCount)) runs"))
        }
        let age = K9Formatter.formatAge(conversation.startedAt)
        if !age.isEmpty, age != "-" {
            parts.append(age)
        }
        if !conversation.resumable {
            parts.append(String(localized: "Not resumable"))
        } else if blockedByActiveRun {
            parts.append(String(localized: "Active run in progress"))
        } else if conversation.status == "failed" {
            parts.append(String(localized: "Failed"))
        } else if conversation.status == "cancelled" {
            parts.append(String(localized: "Cancelled"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: FollowupRunKindLabel.symbolName(for: conversation.primaryRunKind))
                    .font(.k9Icon(11, weight: .medium))
                    .foregroundStyle(isDisabled ? K9TextColor.tertiary : K9TextColor.secondary)
                    .frame(width: 16, height: 16, alignment: .center)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 5) {
                        Text(FollowupRunKindLabel.title(for: conversation.primaryRunKind))
                            .font(.k9(.caption, weight: .medium))
                            .foregroundStyle(isDisabled ? K9TextColor.tertiary : .primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if conversation.isActive {
                            K9StatusBadge(text: String(localized: "Active"), tone: .green)
                        } else if isSelected {
                            K9StatusBadge(text: String(localized: "Current"), tone: .blue)
                        }
                    }

                    if !subtitleText.isEmpty {
                        Text(subtitleText)
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "checkmark")
                    .font(.k9Icon(10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 14, height: 14, alignment: .center)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(!isDisabled && isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
