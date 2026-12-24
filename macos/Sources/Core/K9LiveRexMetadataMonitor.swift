import Foundation

public struct K9LiveRexAgentStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case working
        case blocked
        case error
        case done
        case idle
    }

    public let state: State
    public let kind: String?
    public let app: String?
    public let title: String?
    public let message: String?
    public let progress: Int?

    public var isActive: Bool {
        state == .working || state == .blocked
    }

    static func aggregate(_ records: [RexProgramStatus]) -> K9LiveRexAgentStatus? {
        guard !records.isEmpty else { return nil }
        let ranked = records.max { lhs, rhs in
            let lRank = rank(lhs.state)
            let rRank = rank(rhs.state)
            if lRank != rRank {
                return lRank < rRank
            }
            return lhs.id > rhs.id
        } ?? records[0]
        let app = trimmedNonEmpty(ranked.app)
            ?? records.compactMap { trimmedNonEmpty($0.app) }.first
            ?? trimmedNonEmpty(ranked.owner?.name)
        let title = trimmedNonEmpty(ranked.title)
            ?? records.compactMap { trimmedNonEmpty($0.title) }.first
        let message = trimmedNonEmpty(ranked.message)
        return K9LiveRexAgentStatus(
            state: mapState(ranked.state),
            kind: trimmedNonEmpty(ranked.kind),
            app: app,
            title: title,
            message: message,
            progress: ranked.progress
        )
    }

    static func rank(_ state: RexProgramStatus.State) -> Int {
        switch state {
        case .blocked: return 4
        case .working: return 3
        case .error: return 2
        case .done: return 1
        case .idle: return 0
        }
    }

    private static func mapState(_ state: RexProgramStatus.State) -> State {
        switch state {
        case .blocked: return .blocked
        case .working: return .working
        case .error: return .error
        case .done: return .done
        case .idle: return .idle
        }
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

public struct K9LiveRexPaneMeta: Equatable, Sendable {
    public let name: String?
    public let detail: String?
    public let programKey: String?
    public let agentStatus: K9LiveRexAgentStatus?
}

public struct K9LiveRexWindowMeta: Equatable, Sendable {
    public let displayTitle: String
    public let programKey: String?
    public let paneProgramKeys: [String?]
    public let panesByBlockId: [String: K9LiveRexPaneMeta]
    public let paneCount: Int
    public let agentStatus: K9LiveRexAgentStatus?
    public let isCustomLabel: Bool
    public let isDoneUnread: Bool
}

@MainActor
final class K9LiveRexMetadataMonitor {
    private struct BlockKey: Hashable, Sendable {
        let sessionId: String
        let blockId: String
    }

    private struct WindowSnapshot: Equatable {
        let sessionId: String
        let sessionLabel: String
        let windowId: String
        let label: String
        let focusedBlockId: String?
    }

    private struct LiveWindowState: Equatable {
        let label: String
        let focusedBlockId: String?
        let blockIds: [String]
    }

    private static let shellNames: Set<String> = [
        "fish", "zsh", "bash", "sh", "nu", "tcsh", "dash", "ksh", "csh", "login", "tmux",
    ]

    private let host: RexHostID
    private let control: RexControlClient
    private let onChange: @MainActor ([String: K9LiveRexWindowMeta]) -> Void
    private let onTabsClosed: @MainActor (Set<String>) -> Void
    private let isWindowTransferInFlight: @MainActor (String, String) -> Bool
    private let isTabMuted: @MainActor (String) -> Bool
    private let onWindowLabelChanged: @MainActor (String, String, String) -> Void

    private var isActive = false
    private var activeTabId: String?
    private var snapshotWindowsBySession: [String: [String: WindowSnapshot]] = [:]
    private var liveWindowsBySession: [String: [String: LiveWindowState]] = [:]
    private var watchers: [String: K9LiveRexSessionWatcher] = [:]
    private var viewRevisions: [String: Int] = [:]
    private var viewRefreshTasks: [String: Task<Void, Never>] = [:]
    private var blockFetchTasks: [BlockKey: Task<Void, Never>] = [:]
    private var fetchedBlocks: Set<BlockKey> = []
    private var titlesByBlock: [BlockKey: RexTerminalTitle] = [:]
    private var processesByBlock: [BlockKey: RexTerminalProcess] = [:]
    private var pwdsByBlock: [BlockKey: String] = [:]
    private var programStatusesByBlock: [BlockKey: [String: RexProgramStatus]] = [:]
    private var customLabelsByBlock: [BlockKey: String] = [:]
    private var seenDoneTabIds: Set<String> = []
    private var published: [String: K9LiveRexWindowMeta] = [:]

    init(
        host: RexHostID = .local,
        control: RexControlClient,
        onChange: @escaping @MainActor ([String: K9LiveRexWindowMeta]) -> Void,
        onTabsClosed: @escaping @MainActor (Set<String>) -> Void,
        isWindowTransferInFlight: @escaping @MainActor (String, String) -> Bool = { _, _ in false },
        isTabMuted: @escaping @MainActor (String) -> Bool = { _ in false },
        onWindowLabelChanged: @escaping @MainActor (String, String, String) -> Void = { _, _, _ in }
    ) {
        self.host = host
        self.control = control
        self.onChange = onChange
        self.onTabsClosed = onTabsClosed
        self.isWindowTransferInFlight = isWindowTransferInFlight
        self.isTabMuted = isTabMuted
        self.onWindowLabelChanged = onWindowLabelChanged
    }

    func sync(sessions: [RexSessionInfo], isActive: Bool, activeTabId: String?) {
        self.activeTabId = activeTabId
        self.isActive = isActive

        var nextSnapshots: [String: [String: WindowSnapshot]] = [:]
        var validTabIds: Set<String> = []
        for session in sessions {
            var windows: [String: WindowSnapshot] = [:]
            for window in session.windowList {
                windows[window.windowId] = WindowSnapshot(
                    sessionId: session.sessionId,
                    sessionLabel: session.label,
                    windowId: window.windowId,
                    label: window.label,
                    focusedBlockId: window.focusedBlockId
                )
                validTabIds.insert(tabId(sessionId: session.sessionId, windowId: window.windowId))
            }
            if !windows.isEmpty {
                nextSnapshots[session.sessionId] = windows
            }
        }
        snapshotWindowsBySession = nextSnapshots
        seenDoneTabIds.formIntersection(validTabIds)

        let targetSessionIds = Set(nextSnapshots.keys)
        for sessionId in Array(liveWindowsBySession.keys) where !targetSessionIds.contains(sessionId) {
            forgetSessionData(sessionId)
        }

        if !isActive {
            stopWatchersAndTasks()
            if let activeTabId {
                markDoneSeenIfNeeded(tabId: activeTabId)
            }
            publish()
            return
        }

        for (sessionId, watcher) in watchers where !targetSessionIds.contains(sessionId) {
            watcher.stop()
            watchers.removeValue(forKey: sessionId)
            cancelTasks(for: sessionId)
            forgetSessionData(sessionId)
        }

        for sessionId in targetSessionIds {
            if watchers[sessionId] == nil {
                let watcher = K9LiveRexSessionWatcher(
                    sessionId: sessionId,
                    control: control,
                    handler: { [weak self] event in
                        self?.handle(event, sessionId: sessionId)
                    },
                    onWindowLabelChanged: { [weak self] windowId, label in
                        self?.handleWindowLabelChanged(sessionId: sessionId, windowId: windowId, label: label)
                    },
                    onWindowCreated: { [weak self] windowId in
                        self?.handleWindowCreated(sessionId: sessionId, windowId: windowId)
                    }
                )
                watchers[sessionId] = watcher
                watcher.start()
            } else {
                fetchMissingBlocks(for: sessionId)
            }
        }

        if let activeTabId {
            markDoneSeenIfNeeded(tabId: activeTabId)
        }
        publish()
    }

    func syncSessions(_ sessions: [RexSessionInfo]) {
        sync(sessions: sessions, isActive: isActive, activeTabId: activeTabId)
    }

    func markTabSeen(_ tabId: String?) {
        activeTabId = tabId
        guard let tabId else { return }
        if markDoneSeenIfNeeded(tabId: tabId) {
            publish()
        }
    }

    func markTabDoneSeen(_ tabId: String) {
        if seenDoneTabIds.insert(tabId).inserted {
            publish()
        }
    }

    func refreshPublished() {
        publish()
    }

    func applyOptimisticWindowLabel(sessionId: String, windowId: String, label: String) {
        if let existing = liveWindowsBySession[sessionId]?[windowId] {
            liveWindowsBySession[sessionId]?[windowId] = LiveWindowState(
                label: label,
                focusedBlockId: existing.focusedBlockId,
                blockIds: existing.blockIds
            )
        }
        if let snapshot = snapshotWindowsBySession[sessionId]?[windowId] {
            snapshotWindowsBySession[sessionId]?[windowId] = WindowSnapshot(
                sessionId: snapshot.sessionId,
                sessionLabel: snapshot.sessionLabel,
                windowId: snapshot.windowId,
                label: label,
                focusedBlockId: snapshot.focusedBlockId
            )
        }
        publish()
    }

    func migrateTabState(from oldTabId: String, to newTabId: String) {
        guard oldTabId != newTabId else { return }
        if seenDoneTabIds.remove(oldTabId) != nil {
            seenDoneTabIds.insert(newTabId)
        }
        if activeTabId == oldTabId {
            activeTabId = newTabId
        }
        if let oldParsed = resolveRexTabParts(oldTabId),
           let newParsed = resolveRexTabParts(newTabId),
           oldParsed.sessionId != newParsed.sessionId
        {
            let oldSessionId = oldParsed.sessionId
            let oldWindowId = oldParsed.windowId
            let newSessionId = newParsed.sessionId
            let newWindowId = newParsed.windowId

            var blockIdsToMigrate: Set<String> = []
            if let oldLive = liveWindowsBySession[oldSessionId]?.removeValue(forKey: oldWindowId) {
                liveWindowsBySession[newSessionId, default: [:]][newWindowId] = oldLive
                blockIdsToMigrate.formUnion(oldLive.blockIds)
                if let focused = oldLive.focusedBlockId, !focused.isEmpty {
                    blockIdsToMigrate.insert(focused)
                }
            }
            if let oldSnapshot = snapshotWindowsBySession[oldSessionId]?[oldWindowId],
               let focused = oldSnapshot.focusedBlockId, !focused.isEmpty
            {
                blockIdsToMigrate.insert(focused)
            }

            for blockId in blockIdsToMigrate {
                let oldKey = BlockKey(sessionId: oldSessionId, blockId: blockId)
                let newKey = BlockKey(sessionId: newSessionId, blockId: blockId)
                if fetchedBlocks.remove(oldKey) != nil {
                    fetchedBlocks.insert(newKey)
                }
                if let value = titlesByBlock.removeValue(forKey: oldKey) {
                    titlesByBlock[newKey] = value
                }
                if let value = processesByBlock.removeValue(forKey: oldKey) {
                    processesByBlock[newKey] = value
                }
                if let value = pwdsByBlock.removeValue(forKey: oldKey) {
                    pwdsByBlock[newKey] = value
                }
                if let value = programStatusesByBlock.removeValue(forKey: oldKey) {
                    programStatusesByBlock[newKey] = value
                }
                if let value = customLabelsByBlock.removeValue(forKey: oldKey) {
                    customLabelsByBlock[newKey] = value
                }
            }
        }
        if let oldMeta = published.removeValue(forKey: oldTabId) {
            published[newTabId] = oldMeta
            onChange(published)
        }
    }

    func blockProcess(sessionId: String, blockId: String) -> RexTerminalProcess? {
        processesByBlock[BlockKey(sessionId: sessionId, blockId: blockId)]
    }

    func blockProgramStatuses(sessionId: String, blockId: String) -> [RexProgramStatus]? {
        guard let map = programStatusesByBlock[BlockKey(sessionId: sessionId, blockId: blockId)] else {
            return nil
        }
        return Array(map.values)
    }

    func stop() {
        isActive = false
        activeTabId = nil
        stopWatchersAndTasks()
        snapshotWindowsBySession = [:]
        liveWindowsBySession = [:]
        viewRevisions = [:]
        titlesByBlock = [:]
        processesByBlock = [:]
        pwdsByBlock = [:]
        programStatusesByBlock = [:]
        customLabelsByBlock = [:]
        seenDoneTabIds = []
        publish()
    }

    private func stopWatchersAndTasks() {
        for watcher in watchers.values {
            watcher.stop()
        }
        watchers = [:]
        for task in viewRefreshTasks.values {
            task.cancel()
        }
        viewRefreshTasks = [:]
        for task in blockFetchTasks.values {
            task.cancel()
        }
        blockFetchTasks = [:]
        fetchedBlocks = []
    }

    private func cancelTasks(for sessionId: String) {
        viewRefreshTasks.removeValue(forKey: sessionId)?.cancel()
        for key in Array(blockFetchTasks.keys) where key.sessionId == sessionId {
            blockFetchTasks.removeValue(forKey: key)?.cancel()
        }
        fetchedBlocks = fetchedBlocks.filter { $0.sessionId != sessionId }
    }

    private func forgetSessionData(_ sessionId: String) {
        liveWindowsBySession.removeValue(forKey: sessionId)
        viewRevisions.removeValue(forKey: sessionId)
        fetchedBlocks = fetchedBlocks.filter { $0.sessionId != sessionId }
        titlesByBlock = titlesByBlock.filter { $0.key.sessionId != sessionId }
        processesByBlock = processesByBlock.filter { $0.key.sessionId != sessionId }
        pwdsByBlock = pwdsByBlock.filter { $0.key.sessionId != sessionId }
        programStatusesByBlock = programStatusesByBlock.filter { $0.key.sessionId != sessionId }
        customLabelsByBlock = customLabelsByBlock.filter { $0.key.sessionId != sessionId }
    }

    private func handle(_ event: RexControlEvent, sessionId: String) {
        guard isActive, watchers[sessionId] != nil else { return }
        switch event {
        case .linkUp:
            viewRevisions.removeValue(forKey: sessionId)
            fetchedBlocks = fetchedBlocks.filter { $0.sessionId != sessionId }
            fetchMissingBlocks(for: sessionId)
            scheduleViewRefresh(sessionId, delay: .zero)
        case .linkDown, .incompatible:
            cancelTasks(for: sessionId)
        case .sessionDestroyed:
            cancelTasks(for: sessionId)
            forgetSessionData(sessionId)
            publish()
            reportClosedWindows(snapshotWindowIds(sessionId), sessionId: sessionId)
        case .viewChanged(let revision):
            let current = viewRevisions[sessionId] ?? -1
            guard revision > current else { return }
            scheduleViewRefresh(sessionId, delay: .milliseconds(150))
        case .windowClosed(let windowId):
            if isWindowTransferInFlight(sessionId, windowId) {
                liveWindowsBySession[sessionId]?.removeValue(forKey: windowId)
                scheduleViewRefresh(sessionId, delay: .milliseconds(150))
            } else {
                scheduleViewRefresh(sessionId, delay: .milliseconds(150))
                reportClosedWindows([windowId], sessionId: sessionId)
            }
        case .blockClosed:
            scheduleViewRefresh(sessionId, delay: .milliseconds(150))
        case .titleChanged(let eventSessionId, let blockId, let title):
            let key = BlockKey(sessionId: eventSessionId, blockId: blockId)
            titlesByBlock[key] = title
            publish()
        case .processChanged(let eventSessionId, let blockId, let foreground, let ancestors):
            let key = BlockKey(sessionId: eventSessionId, blockId: blockId)
            let existing = processesByBlock[key]
            processesByBlock[key] = RexTerminalProcess(
                foreground: foreground,
                child: existing?.child,
                ancestors: ancestors,
                home: existing?.home
            )
            publish()
        case .pwdChanged(let eventSessionId, let blockId, let pwd):
            let key = BlockKey(sessionId: eventSessionId, blockId: blockId)
            pwdsByBlock[key] = K9TerminalPathNormalizer.normalizeWorkingDirectory(pwd) ?? pwd
            publish()
        case .programStatusChanged(let blockId, let status):
            let key = BlockKey(sessionId: sessionId, blockId: blockId)
            programStatusesByBlock[key, default: [:]][status.id] = status
            updateSeenStateForBlock(key)
            publish()
        case .programStatusRemoved(let blockId, let ids):
            let key = BlockKey(sessionId: sessionId, blockId: blockId)
            for id in ids {
                programStatusesByBlock[key]?.removeValue(forKey: id)
            }
            updateSeenStateForBlock(key)
            publish()
        case .ownerChanged, .childExited:
            break
        }
    }

    private func handleWindowLabelChanged(sessionId: String, windowId: String, label: String) {
        guard isActive, watchers[sessionId] != nil else { return }
        if let existing = liveWindowsBySession[sessionId]?[windowId] {
            liveWindowsBySession[sessionId]?[windowId] = LiveWindowState(
                label: label,
                focusedBlockId: existing.focusedBlockId,
                blockIds: existing.blockIds
            )
        } else {
            let snapshot = snapshotWindowsBySession[sessionId]?[windowId]
            let fallbackBlockIds = snapshot?.focusedBlockId.map { [$0] } ?? []
            liveWindowsBySession[sessionId, default: [:]][windowId] = LiveWindowState(
                label: label,
                focusedBlockId: snapshot?.focusedBlockId,
                blockIds: fallbackBlockIds
            )
        }
        publish()
        onWindowLabelChanged(sessionId, windowId, label)
    }

    private func handleWindowCreated(sessionId: String, windowId: String) {
        guard isActive, watchers[sessionId] != nil else { return }
        scheduleViewRefresh(sessionId, delay: .milliseconds(50))
    }

    private func scheduleViewRefresh(_ sessionId: String, delay: Duration) {
        viewRefreshTasks[sessionId]?.cancel()
        viewRefreshTasks[sessionId] = Task { @MainActor [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.refreshSessionView(sessionId)
        }
    }

    private func refreshSessionView(_ sessionId: String) async {
        guard isActive, watchers[sessionId] != nil else { return }
        let knownWindowIds = snapshotWindowIds(sessionId)
        let view: [String: Any]
        do {
            view = try await control.fetchSessionView(sessionId: sessionId)
        } catch {
            if (error as? RexCallError)?.isGone == true {
                reportClosedWindows(knownWindowIds, sessionId: sessionId)
            }
            return
        }
        guard isActive, watchers[sessionId] != nil else { return }

        if let revision = RexJSON.int(view["revision"]) {
            viewRevisions[sessionId] = max(revision, viewRevisions[sessionId] ?? -1)
        }

        var nextLive: [String: LiveWindowState] = [:]
        var activeBlockIds: Set<String> = []
        for window in view["windows"] as? [[String: Any]] ?? [] {
            guard let windowId = window["window_id"] as? String else { continue }
            let label = window["label"] as? String ?? ""
            let layoutSnapshot = RexWindowLayoutSnapshot.parse(windowValue: window)
            let focusedBlockId = layoutSnapshot?.focusedBlockId
                ?? RexControlClient.focusedBlock(in: view, windowId: windowId)
            let blockIds = RexWindowLayoutSnapshot.allBlockIds(in: window)
            nextLive[windowId] = LiveWindowState(
                label: label,
                focusedBlockId: focusedBlockId,
                blockIds: blockIds
            )
            for blockId in blockIds where !blockId.isEmpty {
                activeBlockIds.insert(blockId)
            }
            if let focusedBlockId, !focusedBlockId.isEmpty {
                activeBlockIds.insert(focusedBlockId)
            }
        }
        liveWindowsBySession[sessionId] = nextLive

        let viewBlocks = RexControlClient.blocks(in: view)
        customLabelsByBlock = customLabelsByBlock.filter { $0.key.sessionId != sessionId }
        for block in viewBlocks {
            guard let blockId = block["block_id"] as? String,
                  let label = Self.customBlockLabel(block, blockId: blockId)
            else { continue }
            customLabelsByBlock[BlockKey(sessionId: sessionId, blockId: blockId)] = label
        }

        let allLiveBlocks = Set(viewBlocks.compactMap { $0["block_id"] as? String })
        let keepBlocks = allLiveBlocks.union(activeBlockIds)
        for key in Array(titlesByBlock.keys) where key.sessionId == sessionId && !keepBlocks.contains(key.blockId) {
            titlesByBlock.removeValue(forKey: key)
        }
        for key in Array(processesByBlock.keys) where key.sessionId == sessionId && !keepBlocks.contains(key.blockId) {
            processesByBlock.removeValue(forKey: key)
        }
        for key in Array(pwdsByBlock.keys) where key.sessionId == sessionId && !keepBlocks.contains(key.blockId) {
            pwdsByBlock.removeValue(forKey: key)
        }
        for key in Array(programStatusesByBlock.keys) where key.sessionId == sessionId && !keepBlocks.contains(key.blockId) {
            programStatusesByBlock.removeValue(forKey: key)
        }
        fetchedBlocks = fetchedBlocks.filter { $0.sessionId != sessionId || keepBlocks.contains($0.blockId) }

        fetchMissingBlocks(for: sessionId)
        publish()
        reportClosedWindows(knownWindowIds.subtracting(nextLive.keys), sessionId: sessionId)
    }

    private func snapshotWindowIds(_ sessionId: String) -> Set<String> {
        Set(snapshotWindowsBySession[sessionId, default: [:]].keys)
    }

    private func reportClosedWindows(_ windowIds: Set<String>, sessionId: String) {
        let filtered = windowIds.filter { !isWindowTransferInFlight(sessionId, $0) }
        guard !filtered.isEmpty else { return }
        onTabsClosed(Set(filtered.map { tabId(sessionId: sessionId, windowId: $0) }))
    }

    private func tabId(sessionId: String, windowId: String) -> String {
        K9TerminalTabKind.rexTabId(host: host, sessionId: sessionId, windowId: windowId)
    }

    private func resolveRexTabParts(_ tabId: String) -> (sessionId: String, windowId: String)? {
        let prefix = K9TerminalTabKind.rexTabIdPrefix(host: host)
        guard tabId.hasPrefix(prefix) else { return nil }
        let rest = tabId.dropFirst(prefix.count)
        if let range = rest.range(of: ":window:") {
            let sessionId = String(rest[..<range.lowerBound])
            let windowId = String(rest[rest.index(after: range.lowerBound)...])
            if !sessionId.isEmpty && !windowId.isEmpty {
                return (sessionId, windowId)
            }
        }
        for (sessionId, windows) in snapshotWindowsBySession {
            for windowId in windows.keys where self.tabId(sessionId: sessionId, windowId: windowId) == tabId {
                return (sessionId, windowId)
            }
        }
        for (sessionId, windows) in liveWindowsBySession {
            for windowId in windows.keys where self.tabId(sessionId: sessionId, windowId: windowId) == tabId {
                return (sessionId, windowId)
            }
        }
        return nil
    }

    private func fetchMissingBlocks(for sessionId: String) {
        guard isActive, watchers[sessionId] != nil else { return }
        var blockIds: Set<String> = []
        if let windows = snapshotWindowsBySession[sessionId] {
            for (windowId, snapshot) in windows {
                for blockId in resolvedBlockIds(sessionId: sessionId, windowId: windowId, fallbackFocused: snapshot.focusedBlockId) {
                    blockIds.insert(blockId)
                }
            }
        }
        if let liveWindows = liveWindowsBySession[sessionId] {
            for state in liveWindows.values {
                for blockId in state.blockIds where !blockId.isEmpty {
                    blockIds.insert(blockId)
                }
                if let blockId = state.focusedBlockId, !blockId.isEmpty {
                    blockIds.insert(blockId)
                }
            }
        }

        for blockId in blockIds {
            let key = BlockKey(sessionId: sessionId, blockId: blockId)
            guard !fetchedBlocks.contains(key), blockFetchTasks[key] == nil else { continue }
            blockFetchTasks[key] = Task { @MainActor [weak self] in
                await self?.fetchBlockMetadata(sessionId: sessionId, blockId: blockId)
            }
        }
    }

    private func fetchBlockMetadata(sessionId: String, blockId: String) async {
        let key = BlockKey(sessionId: sessionId, blockId: blockId)
        defer {
            blockFetchTasks.removeValue(forKey: key)
        }
        guard isActive, watchers[sessionId] != nil else { return }

        async let titleResult = control.queryTerminalTitle(sessionId: sessionId, blockId: blockId)
        async let processResult = control.queryTerminalProcess(sessionId: sessionId, blockId: blockId)
        async let pwdResult = control.queryTerminalPwd(sessionId: sessionId, blockId: blockId)
        async let statusResult = control.queryTerminalProgramStatus(sessionId: sessionId, blockId: blockId)

        let (title, process, pwd, statuses) = await (titleResult, processResult, pwdResult, statusResult)
        guard !Task.isCancelled, isActive, watchers[sessionId] != nil else { return }

        if let title {
            titlesByBlock[key] = title
        }
        if let process {
            processesByBlock[key] = process
        }
        if let pwd {
            pwdsByBlock[key] = pwd
        }
        var statusMap: [String: RexProgramStatus] = [:]
        for status in statuses {
            statusMap[status.id] = status
        }
        programStatusesByBlock[key] = statusMap
        fetchedBlocks.insert(key)
        updateSeenStateForBlock(key)
        publish()
    }

    private func resolvedFocusedBlockId(sessionId: String, windowId: String, fallback: String?) -> String? {
        if let live = liveWindowsBySession[sessionId]?[windowId]?.focusedBlockId, !live.isEmpty {
            return live
        }
        return fallback
    }

    private func resolvedWindowLabel(sessionId: String, windowId: String, fallback: String) -> String {
        if let live = liveWindowsBySession[sessionId]?[windowId]?.label {
            return live
        }
        return fallback
    }

    private func resolvedBlockIds(sessionId: String, windowId: String, fallbackFocused: String?) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        if let live = liveWindowsBySession[sessionId]?[windowId] {
            for blockId in live.blockIds where !blockId.isEmpty && seen.insert(blockId).inserted {
                result.append(blockId)
            }
            if let focused = live.focusedBlockId, !focused.isEmpty, seen.insert(focused).inserted {
                result.append(focused)
            }
        }
        if result.isEmpty, let fallbackFocused, !fallbackFocused.isEmpty {
            result.append(fallbackFocused)
        }
        return result
    }

    private static func orderedBlockIds(_ blockIds: [String], focusedBlockId: String?) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        if let focusedBlockId, !focusedBlockId.isEmpty, seen.insert(focusedBlockId).inserted {
            result.append(focusedBlockId)
        }
        for blockId in blockIds where !blockId.isEmpty && seen.insert(blockId).inserted {
            result.append(blockId)
        }
        return result
    }

    private func updateSeenStateForBlock(_ blockKey: BlockKey) {
        guard let windows = snapshotWindowsBySession[blockKey.sessionId] else { return }
        for (windowId, snapshot) in windows {
            let windowBlockIds = resolvedBlockIds(
                sessionId: blockKey.sessionId,
                windowId: windowId,
                fallbackFocused: snapshot.focusedBlockId
            )
            guard windowBlockIds.contains(blockKey.blockId) else {
                continue
            }
            let tabId = self.tabId(sessionId: blockKey.sessionId, windowId: windowId)
            let statuses = windowBlockIds.flatMap { bid -> [RexProgramStatus] in
                let key = BlockKey(sessionId: blockKey.sessionId, blockId: bid)
                return programStatusesByBlock[key].map { Array($0.values) } ?? []
            }
            let aggregated = K9LiveRexAgentStatus.aggregate(statuses)
            if aggregated?.state == .done {
                if isTabMuted(tabId) || (isActive && activeTabId == tabId) {
                    seenDoneTabIds.insert(tabId)
                }
            } else {
                seenDoneTabIds.remove(tabId)
            }
        }
    }

    @discardableResult
    private func markDoneSeenIfNeeded(tabId: String) -> Bool {
        guard let current = published[tabId], current.agentStatus?.state == .done else {
            return false
        }
        return seenDoneTabIds.insert(tabId).inserted
    }

    private func publish() {
        var next: [String: K9LiveRexWindowMeta] = [:]
        for (sessionId, windows) in snapshotWindowsBySession {
            for (windowId, snapshot) in windows {
                let tabId = self.tabId(sessionId: sessionId, windowId: windowId)
                let label = resolvedWindowLabel(sessionId: sessionId, windowId: windowId, fallback: snapshot.label)
                let focusedBlockId = resolvedFocusedBlockId(sessionId: sessionId, windowId: windowId, fallback: snapshot.focusedBlockId)
                let allBlockIds = resolvedBlockIds(sessionId: sessionId, windowId: windowId, fallbackFocused: snapshot.focusedBlockId)
                let orderedBlockIds = Self.orderedBlockIds(allBlockIds, focusedBlockId: focusedBlockId)

                var panesByBlockId: [String: K9LiveRexPaneMeta] = [:]
                for blockId in orderedBlockIds {
                    panesByBlockId[blockId] = paneMeta(for: BlockKey(sessionId: sessionId, blockId: blockId))
                }
                let focusedPane = orderedBlockIds.first.flatMap { panesByBlockId[$0] }

                let allRecords = orderedBlockIds.flatMap { bid -> [RexProgramStatus] in
                    let key = BlockKey(sessionId: sessionId, blockId: bid)
                    return programStatusesByBlock[key].map { Array($0.values) } ?? []
                }
                let agentStatus = K9LiveRexAgentStatus.aggregate(allRecords)

                let (displayTitle, isCustomLabel) = Self.resolveDisplayTitle(
                    windowId: windowId,
                    windowLabel: label,
                    sessionLabel: snapshot.sessionLabel,
                    focusedPane: focusedPane
                )

                let paneProgramKeys: [String?] = orderedBlockIds.isEmpty
                    ? [nil]
                    : orderedBlockIds.map { panesByBlockId[$0]?.programKey }
                let paneCount = max(1, orderedBlockIds.count)

                let isDoneUnread: Bool = {
                    guard agentStatus?.state == .done else { return false }
                    if isTabMuted(tabId) {
                        return false
                    }
                    if isActive && activeTabId == tabId {
                        seenDoneTabIds.insert(tabId)
                        return false
                    }
                    return !seenDoneTabIds.contains(tabId)
                }()

                next[tabId] = K9LiveRexWindowMeta(
                    displayTitle: displayTitle,
                    programKey: focusedPane?.programKey,
                    paneProgramKeys: paneProgramKeys,
                    panesByBlockId: panesByBlockId,
                    paneCount: paneCount,
                    agentStatus: agentStatus,
                    isCustomLabel: isCustomLabel,
                    isDoneUnread: isDoneUnread
                )
            }
        }

        guard next != published else { return }
        published = next
        onChange(next)
    }

    private func paneMeta(for key: BlockKey) -> K9LiveRexPaneMeta {
        let terminalTitle = titlesByBlock[key]
        let process = processesByBlock[key]
        let programStatuses = programStatusesByBlock[key].map { Array($0.values) } ?? []
        let title = Self.resolvePaneTitle(
            customLabel: customLabelsByBlock[key],
            terminalTitle: terminalTitle,
            process: process,
            pwd: pwdsByBlock[key],
            programStatuses: programStatuses
        )
        return K9LiveRexPaneMeta(
            name: title?.name,
            detail: title?.detail,
            programKey: Self.resolveProgramKey(
                terminalTitle: terminalTitle,
                process: process,
                programStatuses: programStatuses
            ),
            agentStatus: K9LiveRexAgentStatus.aggregate(programStatuses)
        )
    }

    static func resolveDisplayTitle(
        windowId: String,
        windowLabel: String,
        sessionLabel: String,
        focusedPane: K9LiveRexPaneMeta?
    ) -> (title: String, isCustomLabel: Bool) {
        let trimmedLabel = windowLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLabel.isEmpty && !isDefaultWindowLabel(trimmedLabel, windowId: windowId) {
            return (trimmedLabel, true)
        }
        if let name = focusedPane?.name {
            return ([name, focusedPane?.detail].compactMap { $0 }.joined(separator: " "), false)
        }
        return (trimmedLabel.isEmpty ? sessionLabel : trimmedLabel, false)
    }

    static func resolvePaneTitle(
        customLabel: String?,
        terminalTitle: RexTerminalTitle?,
        process: RexTerminalProcess?,
        pwd: String?,
        programStatuses: [RexProgramStatus]
    ) -> (name: String, detail: String?)? {
        if let customLabel {
            return (customLabel, nil)
        }

        let activeStatusWithTitle = programStatuses
            .filter { $0.state != .idle }
            .sorted { K9LiveRexAgentStatus.rank($0.state) > K9LiveRexAgentStatus.rank($1.state) }
            .compactMap { status -> String? in
                guard let t = status.title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else {
                    return nil
                }
                return t
            }
            .first
        if let activeStatusWithTitle {
            return (activeStatusWithTitle, nil)
        }

        if let rawTitle = terminalTitle?.title.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty {
            let ownerName = terminalTitle?.owner?.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let ownerIsShell = ownerName.map { shellNames.contains($0) } ?? false
            if !ownerIsShell {
                return (rawTitle, nil)
            }
        }

        let procLabel = resolvedProcessLabel(from: process)
        let shortPwd = shortenedPwd(process: process, pwd: pwd)

        if let procLabel {
            return (procLabel, shortPwd)
        }
        return shortPwd.map { ($0, nil) }
    }

    static func resolveProgramKey(
        terminalTitle: RexTerminalTitle?,
        process: RexTerminalProcess?,
        programStatuses: [RexProgramStatus]
    ) -> String? {
        if !programStatuses.isEmpty {
            let sorted = programStatuses.sorted {
                K9LiveRexAgentStatus.rank($0.state) > K9LiveRexAgentStatus.rank($1.state)
            }
            if let app = sorted.compactMap({ $0.app?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) {
                return app
            }
        }

        if let ownerName = terminalTitle?.owner?.name?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ownerName.isEmpty,
           K9HarnessMark.artwork(for: ownerName) != nil
        {
            return ownerName
        }

        if let foreground = process?.foreground {
            for candidate in processCandidates(from: foreground) {
                if K9HarnessMark.artwork(for: candidate) != nil {
                    return candidate
                }
            }
        }

        if let ancestors = process?.ancestors {
            for ancestor in ancestors {
                for candidate in processCandidates(from: ancestor) {
                    if !shellNames.contains(candidate.lowercased()),
                       K9HarnessMark.artwork(for: candidate) != nil
                    {
                        return candidate
                    }
                }
            }
        }

        return resolvedProcessLabel(from: process)
    }

    private static func isDefaultWindowLabel(_ label: String, windowId: String) -> Bool {
        let suffix = String(windowId.suffix(8))
        return label == "Window \(suffix)"
    }

    private static func customBlockLabel(_ block: [String: Any], blockId: String) -> String? {
        guard let label = (block["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !label.isEmpty,
              label != "Block \(blockId.suffix(8))"
        else {
            return nil
        }
        let flavor = block["flavor"] as? String ?? ""
        let flavorName = flavor.split(separator: ".").last.map(String.init)
        return label == flavor || label == flavorName ? nil : label
    }

    private static func resolvedProcessLabel(from process: RexTerminalProcess?) -> String? {
        guard let process else { return nil }
        if let label = processLabel(from: process.foreground) {
            return label
        }
        if let label = processLabel(from: process.child) {
            return label
        }
        for ancestor in process.ancestors {
            if let label = processLabel(from: ancestor) {
                return label
            }
        }
        return nil
    }

    private static func processCandidates(from info: RexProcessInfo) -> [String] {
        var result: [String] = []
        if let script = basename(of: info.script) {
            result.append(script)
        }
        if let argv0 = basename(of: stripLeadingDash(info.argv0)) {
            result.append(argv0)
        }
        if let name = basename(of: info.name) {
            result.append(name)
        }
        return result
    }

    private static func processLabel(from info: RexProcessInfo?) -> String? {
        guard let info else { return nil }
        return processCandidates(from: info).first
    }

    private static func stripLeadingDash(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("-") {
            let stripped = String(trimmed.dropFirst())
            return stripped.isEmpty ? nil : stripped
        }
        return trimmed
    }

    private static func basename(of raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let component = (trimmed as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return component.isEmpty ? nil : component
    }

    private static func shortenedPwd(process: RexTerminalProcess?, pwd: String?) -> String? {
        var rawCandidates: [String?] = [
            process?.foreground?.cwd,
            pwd,
            process?.child?.cwd,
        ]
        if let ancestors = process?.ancestors {
            rawCandidates.append(contentsOf: ancestors.map(\.cwd))
        }
        guard let normalizedPath = rawCandidates.compactMap({ K9TerminalPathNormalizer.normalizeWorkingDirectory($0) }).first else {
            return nil
        }
        return K9TerminalPathNormalizer.abbreviatingHome(in: normalizedPath, home: process?.home)
    }
}

private final class K9LiveRexSessionWatcher: RexControlListener, @unchecked Sendable {
    let sessionId: String
    private let control: RexControlClient
    private let handler: @MainActor (RexControlEvent) -> Void
    private let onWindowLabelChanged: @MainActor (String, String) -> Void
    private let onWindowCreated: @MainActor (String) -> Void
    private var active = false

    init(
        sessionId: String,
        control: RexControlClient,
        handler: @escaping @MainActor (RexControlEvent) -> Void,
        onWindowLabelChanged: @escaping @MainActor (String, String) -> Void,
        onWindowCreated: @escaping @MainActor (String) -> Void
    ) {
        self.sessionId = sessionId
        self.control = control
        self.handler = handler
        self.onWindowLabelChanged = onWindowLabelChanged
        self.onWindowCreated = onWindowCreated
    }

    func start() {
        guard !active else { return }
        active = true
        control.addListener(self, sessionId: sessionId)
        control.retainSession(sessionId)
    }

    func stop() {
        guard active else { return }
        active = false
        control.removeListener(self)
        control.releaseSession(sessionId)
    }

    func rexControl(_ event: RexControlEvent) {
        let handler = handler
        Task { @MainActor in
            handler(event)
        }
    }

    func rexControlWindowLabelChanged(sessionId: String, windowId: String, label: String) {
        let onWindowLabelChanged = onWindowLabelChanged
        Task { @MainActor in
            onWindowLabelChanged(windowId, label)
        }
    }

    func rexControlWindowCreated(sessionId: String, windowId: String) {
        let onWindowCreated = onWindowCreated
        Task { @MainActor in
            onWindowCreated(windowId)
        }
    }
}
