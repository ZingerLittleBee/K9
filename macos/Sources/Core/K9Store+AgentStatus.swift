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
                  !isWatchingAgent(taskId)
            else { continue }
            unreadAgentTaskIds.insert(taskId)
        }
        agentStatuses = statuses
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
        return unreadAgentTaskIds.contains(taskId) ? .replied(status) : nil
    }

    var hasBlockedAgentInScope: Bool {
        agentStatuses.contains { $0.value.state == .blocked && scopedTasksById[$0.key] != nil }
    }

    var hasWorkingAgentInScope: Bool {
        agentStatuses.contains { $0.value.state == .working && scopedTasksById[$0.key] != nil }
    }

    var hasAgentReplyInScope: Bool {
        unreadAgentTaskIds.contains { scopedTasksById[$0] != nil }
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
        liveRexMetadataMonitor?.markTabSeen(tabId)
    }

    func liveRexWindowMeta(for tabId: String) -> K9LiveRexWindowMeta? {
        liveRexWindowMetaByTabId[tabId]
    }

    func liveRexBlockProcess(sessionId: String, blockId: String) -> RexTerminalProcess? {
        liveRexMetadataMonitor?.blockProcess(sessionId: sessionId, blockId: blockId)
    }

    func liveRexBlockProgramStatuses(sessionId: String, blockId: String) -> [RexProgramStatus]? {
        liveRexMetadataMonitor?.blockProgramStatuses(sessionId: sessionId, blockId: blockId)
    }
}
