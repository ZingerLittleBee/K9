import Foundation

public enum K9AgentIndicator: Equatable, Sendable {
    case working(K9AgentStatus)
    case blocked(K9AgentStatus)
    case replied(K9AgentStatus?)
}

extension K9Store {
    private static let agentRunStatuses: Set<TaskStatus> = [.queued, .triaging, .running, .awaitingInput]

    func syncAgentBindings() {
        guard !K9DemoMode.isEnabled else { return }
        var bindings: [String: K9AgentBinding] = [:]
        for task in allTasks where task.status != .archived {
            guard let sessionId = task.rexSessionId, !sessionId.isEmpty,
                  let windowId = task.rexWindowId, !windowId.isEmpty
            else { continue }
            bindings[task.id] = K9AgentBinding(sessionId: sessionId, windowId: windowId)
        }
        let known = Set(allTasks.lazy.filter { $0.status != .archived }.map(\.id))
        if !unreadAgentTaskIds.isSubset(of: known) {
            unreadAgentTaskIds.formIntersection(known)
        }
        if agentStatusMonitor == nil {
            guard !bindings.isEmpty else { return }
            agentStatusMonitor = K9AgentStatusMonitor(control: terminalManager.rexControl) { [weak self] statuses in
                self?.applyAgentStatuses(statuses)
            }
        }
        agentStatusMonitor?.update(bindings: bindings)
    }

    private func applyAgentStatuses(_ statuses: [String: K9AgentStatus]) {
        for (taskId, status) in statuses where !status.isActive {
            guard agentStatuses[taskId]?.isActive == true,
                  let task = tasksById[taskId],
                  !Self.agentRunStatuses.contains(task.status),
                  !isWatchingAgent(taskId),
                  !isTaskLiveRexTabMuted(taskId)
            else { continue }
            unreadAgentTaskIds.insert(taskId)
        }
        agentStatuses = statuses
    }

    private func liveRexTabId(forTaskId taskId: String) -> String? {
        guard let task = tasksById[taskId],
              let sessionId = task.rexSessionId, !sessionId.isEmpty,
              let windowId = task.rexWindowId, !windowId.isEmpty
        else { return nil }
        return K9TerminalTabKind.rexTabId(sessionId: sessionId, windowId: windowId)
    }

    private func isTaskLiveRexTabMuted(_ taskId: String) -> Bool {
        guard let tabId = liveRexTabId(forTaskId: taskId) else { return false }
        return mutedLiveRexTabIds.contains(tabId)
    }

    private func isWatchingAgent(_ taskId: String) -> Bool {
        if selectedTab.showsTaskList, userOpenedTaskId == taskId {
            return true
        }
        guard selectedTab == .liveRex, let activeTabId = terminalManager.activeTabId else { return false }
        return terminalManager.descriptors(from: self).first(where: { $0.id == activeTabId })?.matchedTaskId == taskId
    }

    func markAgentSeen(_ taskId: String) {
        if unreadAgentTaskIds.contains(taskId) {
            unreadAgentTaskIds.remove(taskId)
        }
    }

    func agentIndicator(for taskId: String) -> K9AgentIndicator? {
        let status = agentStatuses[taskId]
        if let status, status.state == .blocked {
            return .blocked(status)
        }
        if let status, status.state == .working {
            return .working(status)
        }
        if unreadAgentTaskIds.contains(taskId), !isTaskLiveRexTabMuted(taskId) {
            return .replied(status)
        }
        return nil
    }

    var hasBlockedAgentInScope: Bool {
        agentStatuses.contains {
            $0.value.state == .blocked
                && scopedTasksById[$0.key] != nil
                && !isTaskLiveRexTabMuted($0.key)
        }
    }

    var hasWorkingAgentInScope: Bool {
        agentStatuses.contains { $0.value.state == .working && scopedTasksById[$0.key] != nil }
    }

    var hasAgentReplyInScope: Bool {
        unreadAgentTaskIds.contains {
            scopedTasksById[$0] != nil && !isTaskLiveRexTabMuted($0)
        }
    }

    func syncLiveRexMetadata(isActive: Bool, activeTabId: String?) {
        guard !K9DemoMode.isEnabled else { return }
        if liveRexMetadataMonitor == nil {
            guard isActive else { return }
            liveRexMetadataMonitor = K9LiveRexMetadataMonitor(
                control: terminalManager.rexControl,
                onChange: { [weak self] metaByTabId in
                    self?.liveRexWindowMetaByTabId = metaByTabId
                },
                onTabsClosed: { [weak self] tabIds in
                    guard let self else { return }
                    terminalManager.removeClosedRexTabs(tabIds, store: self)
                },
                isWindowTransferInFlight: { [weak self] sessionId, windowId in
                    self?.isRexWindowTransferInFlight(fromSessionId: sessionId, windowId: windowId) ?? false
                },
                isTabMuted: { [weak self] tabId in
                    self?.isLiveRexTabMuted(tabId) ?? false
                },
                onWindowLabelChanged: { [weak self] sessionId, windowId, label in
                    self?.applyLiveRexWindowLabel(sessionId: sessionId, windowId: windowId, label: label)
                }
            )
        }
        liveRexMetadataMonitor?.sync(
            sessions: rexSessions,
            isActive: isActive,
            activeTabId: activeTabId
        )
    }

    func markLiveRexTabSeen(_ tabId: String?) {
        if let tabId,
           manualUnreadLiveRexTabIds.contains(tabId),
           !heldUnreadLiveRexTabIds.contains(tabId)
        {
            manualUnreadLiveRexTabIds.remove(tabId)
            persistLiveRexUnreadTabIds()
        }
        liveRexMetadataMonitor?.markTabSeen(tabId)
    }

    public func isLiveRexTabMuted(_ tabId: String) -> Bool {
        mutedLiveRexTabIds.contains(tabId)
    }

    public func toggleLiveRexTabMute(_ tabId: String) {
        if case .remote = K9TerminalTabKind.rexHost(ofTabId: tabId) { return }
        if mutedLiveRexTabIds.contains(tabId) {
            mutedLiveRexTabIds.remove(tabId)
        } else {
            mutedLiveRexTabIds.insert(tabId)
        }
        persistLiveRexMutedTabIds()
        liveRexMetadataMonitor?.refreshPublished()
    }

    public func isLiveRexTabManuallyUnread(_ tabId: String) -> Bool {
        manualUnreadLiveRexTabIds.contains(tabId)
    }

    public func isLiveRexTabUnread(_ tabId: String) -> Bool {
        if manualUnreadLiveRexTabIds.contains(tabId) {
            return true
        }
        if mutedLiveRexTabIds.contains(tabId) {
            return false
        }
        return liveRexWindowMetaByTabId[tabId]?.isDoneUnread == true
    }

    public func toggleLiveRexTabUnread(_ tabId: String, isActiveTab: Bool) {
        if case .remote = K9TerminalTabKind.rexHost(ofTabId: tabId) { return }
        if isLiveRexTabUnread(tabId) {
            manualUnreadLiveRexTabIds.remove(tabId)
            heldUnreadLiveRexTabIds.remove(tabId)
            liveRexMetadataMonitor?.markTabDoneSeen(tabId)
        } else {
            manualUnreadLiveRexTabIds.insert(tabId)
            if isActiveTab {
                heldUnreadLiveRexTabIds.insert(tabId)
            } else {
                heldUnreadLiveRexTabIds.remove(tabId)
            }
        }
        persistLiveRexUnreadTabIds()
    }

    public func handleLiveRexActiveTabChange(from previousTabId: String?, to nextTabId: String?) {
        var unreadChanged = false
        if previousTabId != nextTabId,
           let previousTabId,
           heldUnreadLiveRexTabIds.remove(previousTabId) != nil
        {
            unreadChanged = true
        }
        if let nextTabId,
           manualUnreadLiveRexTabIds.contains(nextTabId),
           !heldUnreadLiveRexTabIds.contains(nextTabId)
        {
            manualUnreadLiveRexTabIds.remove(nextTabId)
            unreadChanged = true
        }
        if unreadChanged {
            persistLiveRexUnreadTabIds()
        }
        liveRexMetadataMonitor?.markTabSeen(nextTabId)
    }

    public func migrateLiveRexTabState(from oldTabId: String, to newTabId: String) {
        guard oldTabId != newTabId else { return }
        var muteChanged = false
        if mutedLiveRexTabIds.remove(oldTabId) != nil {
            mutedLiveRexTabIds.insert(newTabId)
            muteChanged = true
        }
        var unreadChanged = false
        if manualUnreadLiveRexTabIds.remove(oldTabId) != nil {
            manualUnreadLiveRexTabIds.insert(newTabId)
            unreadChanged = true
        }
        if heldUnreadLiveRexTabIds.remove(oldTabId) != nil {
            heldUnreadLiveRexTabIds.insert(newTabId)
            unreadChanged = true
        }
        if muteChanged {
            persistLiveRexMutedTabIds()
        }
        if unreadChanged {
            persistLiveRexUnreadTabIds()
        }
        if let oldMeta = liveRexWindowMetaByTabId.removeValue(forKey: oldTabId) {
            liveRexWindowMetaByTabId[newTabId] = oldMeta
        }
        liveRexMetadataMonitor?.migrateTabState(from: oldTabId, to: newTabId)
    }

    func persistLiveRexMutedTabIds() {
        guard !K9DemoMode.isEnabled else { return }
        UserDefaults.standard.set(
            Array(mutedLiveRexTabIds).sorted(),
            forKey: Self.liveRexMutedTabIdsDefaultsKey
        )
    }

    func persistLiveRexUnreadTabIds() {
        guard !K9DemoMode.isEnabled else { return }
        UserDefaults.standard.set(
            Array(manualUnreadLiveRexTabIds).sorted(),
            forKey: Self.liveRexManualUnreadTabIdsDefaultsKey
        )
        UserDefaults.standard.set(
            Array(heldUnreadLiveRexTabIds).sorted(),
            forKey: Self.liveRexHeldUnreadTabIdsDefaultsKey
        )
    }

    func liveRexWindowMeta(for tabId: String) -> K9LiveRexWindowMeta? {
        liveRexWindowMetaByTabId[tabId] ?? terminalManager.remoteWindowMetaByTabId[tabId]
    }

    func liveRexBlockProcess(sessionId: String, blockId: String) -> RexTerminalProcess? {
        liveRexMetadataMonitor?.blockProcess(sessionId: sessionId, blockId: blockId)
    }

    func liveRexBlockProgramStatuses(sessionId: String, blockId: String) -> [RexProgramStatus]? {
        liveRexMetadataMonitor?.blockProgramStatuses(sessionId: sessionId, blockId: blockId)
    }
}
