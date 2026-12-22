import Foundation

struct K9AgentBinding: Hashable, Sendable {
    let sessionId: String
    let windowId: String
}

public struct K9AgentStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case working
        case blocked
        case error
        case idle
    }

    public let state: State
    public let kind: String?
    public let app: String?
    public let message: String?

    public var isActive: Bool {
        state == .working || state == .blocked
    }

    static func aggregate(_ records: [RexProgramStatus]) -> K9AgentStatus? {
        guard !records.isEmpty else { return nil }
        let ranked = records.max { rank($0.state) < rank($1.state) } ?? records[0]
        let app = ranked.app ?? records.first(where: { $0.app != nil })?.app
        let message = [ranked.message, ranked.title]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return K9AgentStatus(state: state(ranked.state), kind: ranked.kind, app: app, message: message)
    }

    private static func rank(_ state: RexProgramStatus.State) -> Int {
        switch state {
        case .blocked: return 4
        case .working: return 3
        case .error: return 2
        case .done: return 1
        case .idle: return 0
        }
    }

    private static func state(_ state: RexProgramStatus.State) -> State {
        switch state {
        case .blocked: return .blocked
        case .working: return .working
        case .error: return .error
        case .done, .idle: return .idle
        }
    }
}

@MainActor
final class K9AgentStatusMonitor {
    private let control: RexControlClient
    private let onChange: @MainActor ([String: K9AgentStatus]) -> Void
    private var bindings: [String: K9AgentBinding] = [:]
    private var watchers: [String: K9AgentSessionWatcher] = [:]
    private var blocksByWindow: [String: [String: String]] = [:]
    private var viewRevisions: [String: Int] = [:]
    private var records: [String: [String: RexProgramStatus]] = [:]
    private var loadedBlocks: Set<String> = []
    private var refreshTasks: [String: Task<Void, Never>] = [:]
    private var published: [String: K9AgentStatus] = [:]

    init(control: RexControlClient, onChange: @escaping @MainActor ([String: K9AgentStatus]) -> Void) {
        self.control = control
        self.onChange = onChange
    }

    func update(bindings newBindings: [String: K9AgentBinding]) {
        guard newBindings != bindings else { return }
        bindings = newBindings
        let sessions = Set(newBindings.values.map(\.sessionId))
        for (sessionId, watcher) in watchers where !sessions.contains(sessionId) {
            watcher.stop()
            watchers[sessionId] = nil
            forgetSession(sessionId)
        }
        for sessionId in sessions {
            if watchers[sessionId] == nil {
                let watcher = K9AgentSessionWatcher(sessionId: sessionId, control: control) { [weak self] event in
                    self?.handle(event, sessionId: sessionId)
                }
                watchers[sessionId] = watcher
                watcher.start()
            } else if newBindings.values.contains(where: { $0.sessionId == sessionId && blocksByWindow[sessionId]?[$0.windowId] == nil }) {
                scheduleRefresh(sessionId)
            }
        }
        publish()
    }

    func stop() {
        for watcher in watchers.values {
            watcher.stop()
        }
        watchers = [:]
        for task in refreshTasks.values {
            task.cancel()
        }
        refreshTasks = [:]
        blocksByWindow = [:]
        records = [:]
        loadedBlocks = []
        bindings = [:]
        publish()
    }

    private func handle(_ event: RexControlEvent, sessionId: String) {
        guard watchers[sessionId] != nil else { return }
        switch event {
        case .linkUp:
            viewRevisions[sessionId] = nil
            scheduleRefresh(sessionId, delay: .zero)
        case .linkDown, .incompatible, .sessionDestroyed:
            forgetSession(sessionId)
            publish()
        case .viewChanged(let revision):
            guard revision > viewRevisions[sessionId] ?? -1 else { return }
            scheduleRefresh(sessionId)
        case .windowClosed, .blockClosed:
            scheduleRefresh(sessionId)
        case .programStatusChanged(let blockId, let status):
            records[blockId, default: [:]][status.id] = status
            publish()
        case .programStatusRemoved(let blockId, let ids):
            for id in ids {
                records[blockId]?.removeValue(forKey: id)
            }
            publish()
        case .ownerChanged, .childExited, .titleChanged, .processChanged, .pwdChanged:
            break
        }
    }

    private func scheduleRefresh(_ sessionId: String, delay: Duration = .milliseconds(250)) {
        refreshTasks[sessionId]?.cancel()
        refreshTasks[sessionId] = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled else { return }
            await self?.refresh(sessionId)
        }
    }

    private func refresh(_ sessionId: String) async {
        guard let result = try? await call(sessionId, "session.view", ["session_id": sessionId]) else { return }
        guard watchers[sessionId] != nil else { return }
        let view = result.object
        if let revision = view["revision"] as? Int {
            viewRevisions[sessionId] = max(revision, viewRevisions[sessionId] ?? -1)
        }
        var windows: [String: String] = [:]
        for window in view["windows"] as? [[String: Any]] ?? [] {
            guard let windowId = window["window_id"] as? String,
                  let blockId = RexControlClient.focusedBlock(in: view, windowId: windowId)
            else { continue }
            windows[windowId] = blockId
        }
        let previousBlocks = Set(blocksByWindow[sessionId].map { Array($0.values) } ?? [])
        blocksByWindow[sessionId] = windows
        let currentBlocks = Set(windows.values)
        for gone in previousBlocks.subtracting(currentBlocks) {
            records.removeValue(forKey: gone)
            loadedBlocks.remove(gone)
        }
        let wanted = bindings.values
            .filter { $0.sessionId == sessionId }
            .compactMap { windows[$0.windowId] }
        for blockId in Set(wanted) where !loadedBlocks.contains(blockId) {
            await loadStatus(sessionId, blockId: blockId)
        }
        publish()
    }

    private func loadStatus(_ sessionId: String, blockId: String) async {
        guard let result = try? await call(
            sessionId,
            "com.superlogical.terminal.program_status",
            ["session_id": sessionId, "block_id": blockId]
        ) else { return }
        guard watchers[sessionId] != nil else { return }
        var loaded: [String: RexProgramStatus] = [:]
        for object in result.object["records"] as? [[String: Any]] ?? [] {
            if let status = RexProgramStatus(object) {
                loaded[status.id] = status
            }
        }
        records[blockId] = loaded
        loadedBlocks.insert(blockId)
    }

    private func call(_ sessionId: String, _ method: String, _ payload: [String: Any]) async throws -> RexResponse {
        let control = control
        return try await withCheckedThrowingContinuation { continuation in
            control.callAttached(sessionId, method, payload) { result in
                continuation.resume(with: result)
            }
        }
    }

    private func forgetSession(_ sessionId: String) {
        refreshTasks[sessionId]?.cancel()
        refreshTasks[sessionId] = nil
        for blockId in blocksByWindow[sessionId].map({ Array($0.values) }) ?? [] {
            records.removeValue(forKey: blockId)
            loadedBlocks.remove(blockId)
        }
        blocksByWindow[sessionId] = nil
        viewRevisions[sessionId] = nil
    }

    private func publish() {
        var statuses: [String: K9AgentStatus] = [:]
        for (taskId, binding) in bindings {
            guard let blockId = blocksByWindow[binding.sessionId]?[binding.windowId],
                  let status = K9AgentStatus.aggregate(records[blockId].map { Array($0.values) } ?? [])
            else { continue }
            statuses[taskId] = status
        }
        guard statuses != published else { return }
        published = statuses
        onChange(statuses)
    }
}

final class K9AgentSessionWatcher: RexControlListener, @unchecked Sendable {
    let sessionId: String
    private let control: RexControlClient
    private let handler: @MainActor (RexControlEvent) -> Void

    init(sessionId: String, control: RexControlClient, handler: @escaping @MainActor (RexControlEvent) -> Void) {
        self.sessionId = sessionId
        self.control = control
        self.handler = handler
    }

    func start() {
        control.addListener(self, sessionId: sessionId)
        control.retainSession(sessionId)
    }

    func stop() {
        control.removeListener(self)
        control.releaseSession(sessionId)
    }

    func rexControl(_ event: RexControlEvent) {
        let handler = handler
        Task { @MainActor in
            handler(event)
        }
    }
}
