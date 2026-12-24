import Foundation

@MainActor
final class RexSessionCatalog {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed
    }

    private struct Entry {
        var label: String
        var revision = -1
        var floor = 0
        var activeWindowId: String?
        var windows: [RexWindowInfo] = []
        var removedWindowIds: Set<String> = []
        var isAheadOfList = false
    }

    private let host: RexHostID
    private let control: RexControlClient

    var onChange: (@MainActor () -> Void)?

    private(set) var sessions: [RexSessionInfo] = []
    private(set) var loadState: LoadState = .idle
    private(set) var serverStatus: RexServerStatus?

    private var order: [String] = []
    private var entries: [String: Entry] = [:]
    private var relay: RexServerEventRelay?
    private var runToken = 0
    private var generation = 0
    private var fetchesInFlight: Set<String> = []
    private var fetchesPending: Set<String> = []
    private var pendingInitial: Set<String> = []
    private var isIdentityResolved = false
    private var isListApplied = false

    init(host: RexHostID, control: RexControlClient) {
        self.host = host
        self.control = control
    }

    var isRunning: Bool {
        relay != nil
    }

    var hasWindows: Bool {
        sessions.contains { !$0.windowList.isEmpty }
    }

    func start() {
        guard relay == nil else { return }
        runToken += 1
        let token = runToken
        generation += 1
        resetLinkState()
        loadState = .loading
        let relay = RexServerEventRelay { [weak self] event in
            guard let self, self.runToken == token else { return }
            self.handle(event)
        }
        self.relay = relay
        control.addServerListener(relay)
        control.retainSessionEvents()
    }

    func stop() {
        guard let relay else { return }
        runToken += 1
        control.removeServerListener(relay)
        control.releaseSessionEvents()
        self.relay = nil
        generation += 1
        clearFetchBookkeeping()
        loadState = .idle
    }

    func retry() {
        stop()
        start()
    }

    func upsertWindow(sessionId: String, sessionLabel: String, window: RexWindowInfo, revision: Int) {
        var entry: Entry
        if let existing = entries[sessionId] {
            entry = existing
        } else {
            entry = Entry(label: Self.displayLabel(sessionLabel, sessionId: sessionId))
            entry.isAheadOfList = true
            order.append(sessionId)
        }
        if !entry.windows.contains(where: { $0.windowId == window.windowId }) {
            entry.windows.append(window)
        }
        entry.removedWindowIds.remove(window.windowId)
        entry.floor = max(entry.floor, revision)
        entries[sessionId] = entry
        patchPublished(sessionId)
        refetchAfterMutation(sessionId)
    }

    func removeTabs(_ tabIds: Set<String>) {
        for sessionId in order {
            guard var entry = entries[sessionId] else { continue }
            let removed = Set(entry.windows.map(\.windowId).filter { windowId in
                tabIds.contains(K9TerminalTabKind.rexTabId(host: host, sessionId: sessionId, windowId: windowId))
            })
            guard !removed.isEmpty else { continue }
            entry.windows.removeAll { removed.contains($0.windowId) }
            entry.removedWindowIds.formUnion(removed)
            entries[sessionId] = entry
            refetchAfterMutation(sessionId)
        }
        let published = sessions.map { session -> RexSessionInfo in
            let kept = session.windowList.filter { window in
                !tabIds.contains(
                    K9TerminalTabKind.rexTabId(host: host, sessionId: session.sessionId, windowId: window.windowId)
                )
            }
            guard kept.count != session.windowList.count else { return session }
            return RexSessionInfo(
                sessionId: session.sessionId,
                label: session.label,
                activeWindowId: session.activeWindowId,
                windows: kept
            )
        }
        if published != sessions {
            sessions = published
        }
    }

    func relabelWindow(sessionId: String, windowId: String, label: String, revision: Int) {
        guard var entry = entries[sessionId],
              let index = entry.windows.firstIndex(where: { $0.windowId == windowId })
        else {
            return
        }
        entry.windows[index] = RexWindowInfo(
            windowId: windowId,
            label: label,
            focusedBlockId: entry.windows[index].focusedBlockId
        )
        entry.floor = max(entry.floor, revision)
        entries[sessionId] = entry
        patchPublished(sessionId)
        refetchAfterMutation(sessionId)
    }

    private static func displayLabel(_ label: String, sessionId: String) -> String {
        label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? sessionId : label
    }

    private static func isLostConnection(_ error: Error) -> Bool {
        guard let error = error as? RexCallError else { return false }
        switch error.kind {
        case .connectionLost, .notConnected, .incompatible:
            return true
        case .server, .timedOut, .tooLarge, .invalidResponse:
            return false
        }
    }

    private func clearFetchBookkeeping() {
        fetchesInFlight = []
        fetchesPending = []
        pendingInitial = []
    }

    private func resetLinkState() {
        clearFetchBookkeeping()
        isIdentityResolved = false
        isListApplied = false
    }

    private func handle(_ event: RexServerEvent) {
        switch event {
        case .statusChanged:
            onChange?()
        case .linkUp:
            generation += 1
            resetLinkState()
            resolveIdentity()
        case .sessionList(let list):
            applySessionList(list)
        case .sessionListFailed:
            guard loadState == .loading else { return }
            loadState = .failed
            onChange?()
        case .sessionCreated(let summary):
            guard entries[summary.sessionId] == nil else {
                entries[summary.sessionId]?.isAheadOfList = false
                return
            }
            order.append(summary.sessionId)
            entries[summary.sessionId] = Entry(label: Self.displayLabel(summary.label, sessionId: summary.sessionId))
            requestViewFetch(summary.sessionId)
        case .sessionDestroyed(let sessionId):
            dropSession(sessionId)
        case .sessionMoved(let sessionId, let beforeSessionId):
            guard let index = order.firstIndex(of: sessionId) else { return }
            order.remove(at: index)
            if let beforeSessionId, let target = order.firstIndex(of: beforeSessionId) {
                order.insert(sessionId, at: target)
            } else {
                order.append(sessionId)
            }
            publishIfAllowed()
        case .sessionLabelChanged(let sessionId, let label):
            guard entries[sessionId] != nil else { return }
            entries[sessionId]?.label = Self.displayLabel(label, sessionId: sessionId)
            publishIfAllowed()
        case .sessionViewChanged(let sessionId, let revision):
            guard let entry = entries[sessionId], revision > entry.revision else { return }
            requestViewFetch(sessionId)
        case .eventDropped(let eventType, let sessionId):
            guard eventType != "hosts_changed" else { return }
            if let sessionId, entries[sessionId] != nil {
                requestViewFetch(sessionId)
            } else {
                control.refreshSessionList()
            }
        case .hostsChanged:
            break
        }
    }

    private func resolveIdentity() {
        let generation = generation
        let control = control
        Task { @MainActor [weak self] in
            let result: Result<RexServerStatus, Error>
            do {
                result = .success(try await control.serverStatus())
            } catch {
                result = .failure(error)
            }
            self?.finishIdentity(result, generation: generation)
        }
    }

    private func finishIdentity(_ result: Result<RexServerStatus, Error>, generation: Int) {
        guard generation == self.generation else { return }
        switch result {
        case .success(let status):
            serverStatus = status
            isIdentityResolved = true
            if !publishIfAllowed() {
                onChange?()
            }
        case .failure(let error):
            guard !Self.isLostConnection(error) else { return }
            loadState = .failed
            onChange?()
        }
    }

    private func applySessionList(_ list: [RexSessionSummary]) {
        var nextOrder: [String] = []
        var nextEntries: [String: Entry] = [:]
        for summary in list where nextEntries[summary.sessionId] == nil {
            let label = Self.displayLabel(summary.label, sessionId: summary.sessionId)
            var entry = entries[summary.sessionId] ?? Entry(label: label)
            entry.label = label
            entry.isAheadOfList = false
            nextEntries[summary.sessionId] = entry
            nextOrder.append(summary.sessionId)
        }
        for sessionId in order where nextEntries[sessionId] == nil {
            guard let entry = entries[sessionId], entry.isAheadOfList else { continue }
            nextEntries[sessionId] = entry
            nextOrder.append(sessionId)
        }
        order = nextOrder
        entries = nextEntries
        isListApplied = true
        pendingInitial = Set(nextOrder)
        fetchesPending.formIntersection(pendingInitial)
        for sessionId in nextOrder {
            requestViewFetch(sessionId)
        }
        publishIfAllowed()
    }

    private func dropSession(_ sessionId: String) {
        entries.removeValue(forKey: sessionId)
        order.removeAll { $0 == sessionId }
        pendingInitial.remove(sessionId)
        fetchesPending.remove(sessionId)
        publishIfAllowed()
    }

    private func refetchAfterMutation(_ sessionId: String) {
        guard isRunning else { return }
        requestViewFetch(sessionId)
    }

    private func requestViewFetch(_ sessionId: String) {
        if fetchesInFlight.contains(sessionId) {
            fetchesPending.insert(sessionId)
            return
        }
        fetchesInFlight.insert(sessionId)
        let generation = generation
        let control = control
        Task { @MainActor [weak self] in
            let result: Result<[String: Any], Error>
            do {
                result = .success(try await control.fetchSessionViewUnattached(sessionId: sessionId))
            } catch {
                result = .failure(error)
            }
            self?.finishViewFetch(sessionId, result: result, generation: generation)
        }
    }

    private func finishViewFetch(_ sessionId: String, result: Result<[String: Any], Error>, generation: Int) {
        guard generation == self.generation else { return }
        fetchesInFlight.remove(sessionId)
        switch result {
        case .failure(let error):
            if (error as? RexCallError)?.isGone == true {
                dropSession(sessionId)
                return
            }
            if Self.isLostConnection(error) {
                fetchesPending.remove(sessionId)
                return
            }
            pendingInitial.remove(sessionId)
            publishIfAllowed()
        case .success(let view):
            applyView(view, sessionId: sessionId)
        }
        if fetchesPending.remove(sessionId) != nil, entries[sessionId] != nil {
            requestViewFetch(sessionId)
        }
    }

    private func applyView(_ view: [String: Any], sessionId: String) {
        guard var entry = entries[sessionId] else { return }
        let revision = RexJSON.int(view["revision"]) ?? max(entry.revision, entry.floor)
        if revision < entry.floor {
            fetchesPending.insert(sessionId)
            return
        }
        if revision >= entry.revision {
            entry.revision = revision
            if let label = view["label"] as? String, !label.isEmpty {
                entry.label = label
            }
            entry.activeWindowId = view["active_window_id"] as? String
            var windows: [RexWindowInfo] = []
            var viewWindowIds: Set<String> = []
            for window in view["windows"] as? [[String: Any]] ?? [] {
                guard let windowId = window["window_id"] as? String, !windowId.isEmpty else { continue }
                viewWindowIds.insert(windowId)
                guard !entry.removedWindowIds.contains(windowId) else { continue }
                windows.append(
                    RexWindowInfo(
                        windowId: windowId,
                        label: window["label"] as? String ?? "",
                        focusedBlockId: RexControlClient.focusedBlock(in: view, windowId: windowId)
                    )
                )
            }
            entry.windows = windows
            entry.removedWindowIds.formIntersection(viewWindowIds)
            entries[sessionId] = entry
        }
        pendingInitial.remove(sessionId)
        publishIfAllowed()
    }

    private func sessionInfo(_ sessionId: String, entry: Entry) -> RexSessionInfo {
        RexSessionInfo(
            sessionId: sessionId,
            label: entry.label,
            activeWindowId: entry.activeWindowId,
            windows: entry.windows
        )
    }

    private func patchPublished(_ sessionId: String) {
        guard let entry = entries[sessionId] else { return }
        let info = sessionInfo(sessionId, entry: entry)
        if let index = sessions.firstIndex(where: { $0.sessionId == sessionId }) {
            sessions[index] = info
        } else {
            sessions.append(info)
        }
    }

    @discardableResult
    private func publishIfAllowed() -> Bool {
        guard isIdentityResolved, isListApplied, pendingInitial.isEmpty else { return false }
        let next = order.compactMap { sessionId in
            entries[sessionId].map { sessionInfo(sessionId, entry: $0) }
        }
        var changed = false
        if next != sessions {
            sessions = next
            changed = true
        }
        if loadState != .loaded {
            loadState = .loaded
            changed = true
        }
        if changed {
            onChange?()
        }
        return changed
    }
}
