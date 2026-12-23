import Foundation
import os

struct RexCallError: Error {
    enum Kind: Equatable {
        case server(code: String, status: Int)
        case connectionLost
        case notConnected
        case timedOut
        case tooLarge
        case invalidResponse
        case incompatible
    }

    let kind: Kind
    let message: String

    var code: String? {
        if case .server(let code, _) = kind { return code }
        return nil
    }

    var isConflict: Bool {
        code == "conflict"
    }

    var isGone: Bool {
        code == "not_found" || code == "session_not_found"
    }
}

struct RexResponse {
    let payload: Any?
    let seq: Int

    var object: [String: Any] {
        payload as? [String: Any] ?? [:]
    }
}

struct RexCreatedWindow: Equatable, Sendable {
    let windowId: String
    let blockIds: [String]
    let revision: Int
}

struct RexCreatedSession: Equatable, Sendable {
    let sessionId: String
    let label: String
    let initialWindows: [RexCreatedWindow]
}

enum RexBlockOwner: Equatable {
    case none
    case me
    case other
}

struct RexProgramOwner: Equatable, Decodable, Sendable {
    let pid: Int?
    let name: String?

    init(pid: Int?, name: String?) {
        self.pid = pid
        self.name = name
    }

    init?(_ object: [String: Any]?) {
        guard let object else { return nil }
        let pid = RexJSON.int(object["pid"])
        let rawName = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = rawName?.isEmpty == false ? rawName : nil
        guard pid != nil || name != nil else { return nil }
        self.pid = pid
        self.name = name
    }
}

struct RexTerminalTitle: Equatable, Decodable, Sendable {
    let title: String
    let owner: RexProgramOwner?

    init(title: String, owner: RexProgramOwner?) {
        self.title = title
        self.owner = owner
    }

    init?(_ object: [String: Any]) {
        guard let title = object["title"] as? String else { return nil }
        self.title = title
        self.owner = RexProgramOwner(object["owner"] as? [String: Any])
    }
}

struct RexProcessInfo: Equatable, Decodable, Sendable {
    let pid: Int?
    let name: String?
    let path: String?
    let invokedPath: String?
    let argv0: String?
    let script: String?
    let cwd: String?

    enum CodingKeys: String, CodingKey {
        case pid
        case name
        case path
        case invokedPath = "invoked_path"
        case argv0
        case script
        case cwd
    }

    init(
        pid: Int?,
        name: String?,
        path: String?,
        invokedPath: String?,
        argv0: String?,
        script: String?,
        cwd: String?
    ) {
        self.pid = pid
        self.name = name
        self.path = path
        self.invokedPath = invokedPath
        self.argv0 = argv0
        self.script = script
        self.cwd = cwd
    }

    init?(_ object: [String: Any]) {
        let pid = RexJSON.int(object["pid"])
        let name = object["name"] as? String
        let path = object["path"] as? String
        let invokedPath = object["invoked_path"] as? String
        let argv0 = object["argv0"] as? String
        let script = object["script"] as? String
        let cwd = object["cwd"] as? String
        guard pid != nil || name != nil || path != nil || invokedPath != nil || argv0 != nil || script != nil || cwd != nil else {
            return nil
        }
        self.pid = pid
        self.name = name
        self.path = path
        self.invokedPath = invokedPath
        self.argv0 = argv0
        self.script = script
        self.cwd = cwd
    }
}

struct RexTerminalProcess: Equatable, Decodable, Sendable {
    let foreground: RexProcessInfo?
    let child: RexProcessInfo?
    let ancestors: [RexProcessInfo]
    let home: String?

    init(
        foreground: RexProcessInfo?,
        child: RexProcessInfo?,
        ancestors: [RexProcessInfo],
        home: String?
    ) {
        self.foreground = foreground
        self.child = child
        self.ancestors = ancestors
        self.home = home
    }

    init(_ object: [String: Any]) {
        self.foreground = (object["foreground"] as? [String: Any]).flatMap(RexProcessInfo.init)
        self.child = (object["child"] as? [String: Any]).flatMap(RexProcessInfo.init)
        self.ancestors = (object["ancestors"] as? [[String: Any]] ?? []).compactMap(RexProcessInfo.init)
        self.home = object["home"] as? String
    }

    enum CodingKeys: String, CodingKey {
        case foreground
        case child
        case ancestors
        case home
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.foreground = try container.decodeIfPresent(RexProcessInfo.self, forKey: .foreground)
        self.child = try container.decodeIfPresent(RexProcessInfo.self, forKey: .child)
        self.ancestors = try container.decodeIfPresent([RexProcessInfo].self, forKey: .ancestors) ?? []
        self.home = try container.decodeIfPresent(String.self, forKey: .home)
    }
}

struct RexTerminalPwd: Equatable, Decodable, Sendable {
    let pwd: String
    let owner: RexProgramOwner?

    init(pwd: String, owner: RexProgramOwner?) {
        self.pwd = pwd
        self.owner = owner
    }

    init?(_ object: [String: Any]) {
        guard let pwd = object["pwd"] as? String else { return nil }
        self.pwd = pwd
        self.owner = RexProgramOwner(object["owner"] as? [String: Any])
    }
}

struct RexProgramStatus: Equatable, Sendable {
    enum State: String, Sendable {
        case idle
        case working
        case done
        case blocked
        case error
    }

    let id: String
    let state: State
    let kind: String?
    let app: String?
    let title: String?
    let message: String?
    let progress: Int?
    let owner: RexProgramOwner?

    init?(_ object: [String: Any], id: String? = nil) {
        guard let rawState = object["state"] as? String else { return nil }
        self.id = id ?? object["id"] as? String ?? ""
        self.state = State(rawValue: rawState) ?? .idle
        self.kind = object["kind"] as? String
        let effectiveApp = (object["effective_app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawApp = (object["app"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.app = (effectiveApp?.isEmpty == false ? effectiveApp : nil)
            ?? (rawApp?.isEmpty == false ? rawApp : nil)
        self.title = object["title"] as? String
        self.message = object["msg"] as? String
        self.progress = RexJSON.int(object["progress"])
        self.owner = RexProgramOwner(object["owner"] as? [String: Any])
    }
}

enum RexControlEvent: Sendable {
    case linkUp(clientEpoch: Int)
    case linkDown
    case incompatible
    case ownerChanged(blockId: String, owner: RexBlockOwner)
    case blockClosed(blockId: String)
    case windowClosed(windowId: String)
    case sessionDestroyed
    case childExited(blockId: String)
    case programStatusChanged(blockId: String, status: RexProgramStatus)
    case programStatusRemoved(blockId: String, ids: [String])
    case titleChanged(sessionId: String, blockId: String, title: RexTerminalTitle)
    case processChanged(sessionId: String, blockId: String, foreground: RexProcessInfo?, ancestors: [RexProcessInfo])
    case pwdChanged(sessionId: String, blockId: String, pwd: String)
    case viewChanged(revision: Int)
}

enum RexThemePushOutcome: Equatable {
    case sent
    case unchanged
    case notNeeded
    case needsBaseline
}

protocol RexControlListener: AnyObject {
    func rexControl(_ event: RexControlEvent)
    func rexControlWindowLabelChanged(sessionId: String, windowId: String, label: String)
    func rexControlWindowCreated(sessionId: String, windowId: String)
}

extension RexControlListener {
    func rexControlWindowLabelChanged(sessionId: String, windowId: String, label: String) {}
    func rexControlWindowCreated(sessionId: String, windowId: String) {}
}

final class RexOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (() -> Void)?

    init(_ action: @escaping () -> Void) {
        self.action = action
    }

    func fire() {
        lock.lock()
        let pending = action
        action = nil
        lock.unlock()
        pending?()
    }
}

final class RexControlClient: @unchecked Sendable {
    private static let apiRevision = 31
    private static let detachGraceSeconds: TimeInterval = 2
    private static let idleCloseSeconds: TimeInterval = 3
    private static let callTimeoutSeconds: TimeInterval = 15
    private static let pingIntervalSeconds: TimeInterval = 30
    private static let pongTimeoutSeconds: TimeInterval = 20
    private static let welcomeTimeoutSeconds: TimeInterval = 5
    private static let themeBaselinesDefaultsKey = "k9.terminal.rexThemeBaselines"
    private static let themeBaselineLimit = 64

    private enum LinkState {
        case idle
        case connecting
        case open
        case waitingToReconnect
        case incompatible
        case shutDown
    }

    private enum AttachPhase {
        case detached
        case attaching
        case attached
        case detaching
    }

    private struct Attachment {
        var phase: AttachPhase = .detached
        var refCount = 0
        var view: [String: Any] = [:]
        var waiters: [(Result<[String: Any], RexCallError>) -> Void] = []
        var detachWork: DispatchWorkItem?
    }

    private struct PendingCall {
        let completion: (Result<RexResponse, RexCallError>) -> Void
        let timeout: DispatchWorkItem
    }

    private struct QueuedCall {
        let id: String
        let body: Data
        let completion: (Result<RexResponse, RexCallError>) -> Void
        let timeout: DispatchWorkItem
    }

    private struct OwnerRecord {
        var owner: String?
        var seq: Int
    }

    private struct ListenerEntry {
        weak var listener: RexControlListener?
        let sessionId: String
    }

    private struct ThemeKey: Hashable, Codable {
        let sessionId: String
        let blockId: String
    }

    private struct ThemeBaseline: Codable {
        let key: ThemeKey
        let theme: RexTerminalTheme
        let recordedAt: Date
    }

    let queue = DispatchQueue(label: "dev.bybee.k9.rex.control", qos: .userInitiated)
    private let logger = Logger(subsystem: "dev.bybee.k9", category: "rex.control")
    private let limitLock = NSLock()
    private var messageLimit = 65536

    private var link: LinkState = .idle
    private var socket: RexWebSocket?
    private var socketGeneration = 0
    private var welcomed = false
    private var closingIntentionally = false
    private var clientId: String?
    private var clientEpoch = 0
    private var reconnectToken: String?
    private var reconnectAttempt = 0
    private var autostartAllowed = false
    private var autostartRunning = false
    private var reconnectWork: DispatchWorkItem?
    private var welcomeTimer: DispatchWorkItem?
    private var pingWork: DispatchWorkItem?
    private var idleCloseWork: DispatchWorkItem?
    private var nextCallId = 0
    private var pending: [String: PendingCall] = [:]
    private var queued: [QueuedCall] = []
    private var attachments: [String: Attachment] = [:]
    private var owners: [String: [String: OwnerRecord]] = [:]
    private var wantedOwned: [String: Set<String>] = [:]
    private var downAnnounced = false
    private var listeners: [ObjectIdentifier: ListenerEntry] = [:]
    private var closingStreams: [String: Int] = [:]
    private var closingStreamWaiters: [String: [() -> Void]] = [:]

    private let themeLock = NSLock()
    private var themeEpoch = 0
    private var themeBaselines: [ThemeKey: ThemeBaseline] = RexControlClient.loadThemeBaselines()
    private var themeSent: [ThemeKey: String] = [:]

    var maxMessageBytes: Int {
        limitLock.lock()
        defer { limitLock.unlock() }
        return messageLimit
    }

    func allowAutostart() {
        queue.async {
            self.autostartAllowed = true
            self.resetIncompatible()
        }
    }

    func retryAfterIncompatible() {
        queue.async {
            self.resetIncompatible()
        }
    }

    func addListener(_ listener: RexControlListener, sessionId: String) {
        queue.async {
            self.listeners[ObjectIdentifier(listener)] = ListenerEntry(listener: listener, sessionId: sessionId)
            if self.link == .open, self.welcomed {
                listener.rexControl(.linkUp(clientEpoch: self.clientEpoch))
            } else if self.link == .incompatible {
                listener.rexControl(.incompatible)
            } else if self.downAnnounced {
                listener.rexControl(.linkDown)
            }
        }
    }

    func removeListener(_ listener: RexControlListener) {
        let key = ObjectIdentifier(listener)
        queue.async {
            self.listeners.removeValue(forKey: key)
        }
    }

    func retainSession(_ sessionId: String) {
        queue.async {
            var attachment = self.attachments[sessionId] ?? Attachment()
            attachment.refCount += 1
            attachment.detachWork?.cancel()
            attachment.detachWork = nil
            self.attachments[sessionId] = attachment
            self.idleCloseWork?.cancel()
            self.idleCloseWork = nil
            self.connectIfNeeded()
        }
    }

    func releaseSession(_ sessionId: String) {
        queue.async {
            guard var attachment = self.attachments[sessionId] else { return }
            attachment.refCount = max(0, attachment.refCount - 1)
            self.attachments[sessionId] = attachment
            if attachment.refCount == 0 {
                self.scheduleDetach(sessionId)
            }
            self.scheduleIdleCloseIfUnused()
        }
    }

    func ensureAttached(_ sessionId: String, completion: @escaping (Result<[String: Any], RexCallError>) -> Void) {
        queue.async {
            self.ensureAttachedOnQueue(sessionId, completion: completion)
        }
    }

    func call(
        _ method: String,
        _ payload: [String: Any]?,
        timeoutSeconds: TimeInterval = RexControlClient.callTimeoutSeconds,
        completion: @escaping (Result<RexResponse, RexCallError>) -> Void
    ) {
        queue.async {
            self.enqueueCall(method, payload, timeoutSeconds: timeoutSeconds, completion: completion)
        }
    }

    func callAsync(
        _ method: String,
        _ payload: [String: Any]?,
        timeoutSeconds: TimeInterval = RexControlClient.callTimeoutSeconds
    ) async throws -> RexResponse {
        try await withCheckedThrowingContinuation { continuation in
            call(method, payload, timeoutSeconds: timeoutSeconds) { result in
                continuation.resume(with: result)
            }
        }
    }

    func ensureAttachedAsync(_ sessionId: String) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { continuation in
            ensureAttached(sessionId) { result in
                continuation.resume(with: result)
            }
        }
    }

    func callAttached(
        _ sessionId: String,
        _ method: String,
        _ payload: [String: Any],
        timeoutSeconds: TimeInterval = RexControlClient.callTimeoutSeconds,
        completion: @escaping (Result<RexResponse, RexCallError>) -> Void
    ) {
        queue.async {
            self.callAttachedOnQueue(
                sessionId,
                method,
                payload,
                timeoutSeconds: timeoutSeconds,
                retryOnConflict: true,
                completion: completion
            )
        }
    }

    func callAttachedAsync(
        _ sessionId: String,
        _ method: String,
        _ payload: [String: Any],
        timeoutSeconds: TimeInterval = RexControlClient.callTimeoutSeconds
    ) async throws -> RexResponse {
        try await withCheckedThrowingContinuation { continuation in
            callAttached(sessionId, method, payload, timeoutSeconds: timeoutSeconds) { result in
                continuation.resume(with: result)
            }
        }
    }

    func fetchSessionView(sessionId: String) async throws -> [String: Any] {
        let response = try await callAttachedAsync(
            sessionId,
            "session.view",
            ["session_id": sessionId]
        )
        return response.object
    }

    func listSessions() async throws -> [(sessionId: String, label: String)] {
        let response = try await callAsync("session.list", [:])
        let rawSessions = response.object["sessions"] as? [[String: Any]] ?? []
        return rawSessions.compactMap { entry in
            guard let sessionId = entry["session_id"] as? String, !sessionId.isEmpty else {
                return nil
            }
            let label = (entry["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (sessionId, label.isEmpty ? sessionId : label)
        }
    }

    private static func shellBlockSpec(
        cwd: String?,
        size: RexGrid? = nil,
        theme: [String: Any]? = nil
    ) -> [String: Any] {
        var blockSpec: [String: Any] = [
            "flavor": "com.superlogical.terminal.shell",
        ]
        var options: [String: Any] = [:]
        if let normalizedCwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(cwd) {
            options["cwd"] = normalizedCwd
        }
        if let size, size.columns > 0, size.rows > 0 {
            var sizePayload: [String: Any] = [
                "columns": size.columns,
                "rows": size.rows,
            ]
            if size.cellWidth > 0, size.cellHeight > 0 {
                sizePayload["cell_width_px"] = size.cellWidth
                sizePayload["cell_height_px"] = size.cellHeight
            }
            options["size"] = sizePayload
        }
        if let theme, !theme.isEmpty {
            options["theme"] = theme
        }
        if !options.isEmpty {
            blockSpec["options"] = options
        }
        return blockSpec
    }

    func newWindow(
        sessionId: String,
        windowLabel: String? = nil,
        cwd: String? = nil,
        size: RexGrid? = nil,
        theme: [String: Any]? = nil,
        focus: Bool = true
    ) async throws -> RexCreatedWindow {
        let blockSpec = Self.shellBlockSpec(cwd: cwd, size: size, theme: theme)
        var payload: [String: Any] = [
            "session_id": sessionId,
            "focus": focus,
            "layout": ["block": blockSpec],
        ]
        if let windowLabel, !windowLabel.isEmpty {
            payload["window_label"] = windowLabel
        }
        let response = try await callAttachedAsync(sessionId, "session.new_window", payload)
        let object = response.object
        guard let windowId = object["window_id"] as? String, !windowId.isEmpty else {
            throw RexCallError(kind: .invalidResponse, message: "missing window_id in session.new_window response")
        }
        let blockIds = (object["block_ids"] as? [Any] ?? [])
            .compactMap { $0 as? String }
            .filter { !$0.isEmpty }
        let revision = RexJSON.int(object["revision"]) ?? 0
        return RexCreatedWindow(windowId: windowId, blockIds: blockIds, revision: revision)
    }

    func createSession(
        label: String? = nil,
        windowLabel: String? = nil,
        cwd: String? = nil,
        size: RexGrid? = nil,
        theme: [String: Any]? = nil
    ) async throws -> RexCreatedSession {
        let blockSpec = Self.shellBlockSpec(cwd: cwd, size: size, theme: theme)
        var initialWindow: [String: Any] = [
            "layout": ["block": blockSpec],
        ]
        if let windowLabel, !windowLabel.isEmpty {
            initialWindow["window_label"] = windowLabel
        }
        var payload: [String: Any] = [
            "initial_windows": [initialWindow],
        ]
        if let label, !label.isEmpty {
            payload["label"] = label
        }
        let response = try await callAsync("session.create", payload)
        let object = response.object
        guard let sessionId = object["session_id"] as? String, !sessionId.isEmpty else {
            throw RexCallError(kind: .invalidResponse, message: "missing session_id in session.create response")
        }
        var createdWindows: [RexCreatedWindow] = (object["initial_windows"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let windowId = entry["window_id"] as? String, !windowId.isEmpty else {
                return nil
            }
            let blockIds = (entry["block_ids"] as? [Any] ?? [])
                .compactMap { $0 as? String }
                .filter { !$0.isEmpty }
            let revision = RexJSON.int(entry["revision"]) ?? 0
            return RexCreatedWindow(windowId: windowId, blockIds: blockIds, revision: revision)
        }

        let attachedView = try? await ensureAttachedAsync(sessionId)

        if createdWindows.isEmpty, let attachedView {
            let viewRevision = RexJSON.int(attachedView["revision"]) ?? 0
            for win in attachedView["windows"] as? [[String: Any]] ?? [] {
                guard let wid = win["window_id"] as? String, !wid.isEmpty else { continue }
                let blockIds = RexWindowLayoutSnapshot.allBlockIds(in: win)
                createdWindows.append(RexCreatedWindow(windowId: wid, blockIds: blockIds, revision: viewRevision))
            }
        }

        var resolvedLabel = (attachedView?["label"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if resolvedLabel.isEmpty {
            if let sessions = try? await listSessions(),
               let matched = sessions.first(where: { $0.sessionId == sessionId })
            {
                resolvedLabel = matched.label
            }
        }
        if resolvedLabel.isEmpty, let label, !label.isEmpty {
            resolvedLabel = label
        }
        if resolvedLabel.isEmpty {
            resolvedLabel = sessionId
        }

        var allBlockIds = createdWindows.flatMap(\.blockIds)
        if allBlockIds.isEmpty, let attachedView {
            allBlockIds = Self.blocks(in: attachedView).compactMap { $0["block_id"] as? String }
        }
        if !allBlockIds.isEmpty {
            try? await ownBlocks(sessionId, blockIds: allBlockIds)
        }

        return RexCreatedSession(
            sessionId: sessionId,
            label: resolvedLabel,
            initialWindows: createdWindows
        )
    }

    func ownBlocks(_ sessionId: String, blockIds: [String]) async throws {
        let uniqueIds = Array(Set(blockIds.filter { !$0.isEmpty }))
        guard !uniqueIds.isEmpty else { return }
        let payload: [String: Any] = ["session_id": sessionId, "block_ids": uniqueIds, "mode": "take"]
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                self.wantedOwned[sessionId, default: []].formUnion(uniqueIds)
                self.callAttachedOnQueue(sessionId, "session.own_block", payload, retryOnConflict: true) { result in
                    switch result {
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    case .success:
                        for blockId in uniqueIds {
                            _ = self.applyOwnershipResult(result, sessionId: sessionId, blockId: blockId)
                        }
                        continuation.resume(returning: ())
                    }
                }
            }
        }
    }

    func newSplit(
        sessionId: String,
        anchorBlockId: String,
        direction: K9SplitDirection,
        ratio: Double = 0.5,
        cwd: String?,
        focus: Bool = true
    ) async throws -> [String] {
        var blockSpec: [String: Any] = [
            "flavor": "com.superlogical.terminal.shell",
        ]
        if let normalizedCwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(cwd) {
            blockSpec["options"] = ["cwd": normalizedCwd]
        }
        let payload: [String: Any] = [
            "session_id": sessionId,
            "anchor_id": anchorBlockId,
            "direction": direction.rawValue,
            "side": "after",
            "ratio": K9TerminalSplitNode.clampRatio(ratio),
            "focus": focus,
            "layout": ["block": blockSpec],
        ]
        let response = try await callAttachedAsync(sessionId, "session.new_split", payload)
        return response.object["block_ids"] as? [String] ?? []
    }

    func focusBlock(sessionId: String, blockId: String) async throws {
        _ = try await callAttachedAsync(
            sessionId,
            "session.focus_block",
            ["session_id": sessionId, "block_id": blockId]
        )
    }

    func zoomBlock(sessionId: String, blockId: String, zoom: Bool) async throws {
        _ = try await callAttachedAsync(
            sessionId,
            "session.zoom_block",
            ["session_id": sessionId, "block_id": blockId, "zoom": zoom]
        )
    }

    func closeBlock(sessionId: String, blockId: String) async throws {
        _ = try await callAttachedAsync(
            sessionId,
            "block.close",
            ["session_id": sessionId, "block_id": blockId]
        )
    }

    func setWindowLabel(sessionId: String, windowId: String, label: String) async throws {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "window_id": windowId,
            "label": label,
        ]
        _ = try await callAttachedAsync(sessionId, "session.set_window_label", payload)
    }

    func moveWindow(sessionId: String, windowId: String, beforeWindowId: String?) async throws {
        var payload: [String: Any] = [
            "session_id": sessionId,
            "window_id": windowId,
        ]
        if let beforeWindowId, !beforeWindowId.isEmpty {
            payload["before_window_id"] = beforeWindowId
        }
        _ = try await callAttachedAsync(sessionId, "session.move_window", payload)
    }

    func transferWindow(
        sessionId: String,
        windowId: String,
        toSessionId: String,
        beforeWindowId: String? = nil,
        focus: Bool = false
    ) async throws {
        var payload: [String: Any] = [
            "session_id": sessionId,
            "window_id": windowId,
            "to_session_id": toSessionId,
            "focus": focus,
        ]
        if let beforeWindowId, !beforeWindowId.isEmpty {
            payload["before_window_id"] = beforeWindowId
        }
        _ = try await callAttachedAsync(sessionId, "session.transfer_window", payload)
    }

    func closeWindow(sessionId: String, windowId: String, undoable: Bool = false) async throws {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "window_id": windowId,
            "undoable": undoable,
        ]
        _ = try await callAttachedAsync(sessionId, "session.close_window", payload)
    }

    func resizePane(
        sessionId: String,
        direction: K9SplitDirection,
        beforeBlockId: String,
        afterBlockId: String,
        ratio: Double
    ) async throws {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "direction": direction.rawValue,
            "before_block_id": beforeBlockId,
            "after_block_id": afterBlockId,
            "ratio": K9TerminalSplitNode.clampRatio(ratio),
        ]
        _ = try await callAttachedAsync(sessionId, "session.resize_pane", payload)
    }

    func queryTerminalTitle(sessionId: String, blockId: String) async -> RexTerminalTitle? {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "block_id": blockId,
            "args": [:],
        ]
        guard let response = try? await callAttachedAsync(sessionId, "com.superlogical.terminal.title", payload) else {
            return nil
        }
        return RexTerminalTitle(response.object)
    }

    func queryTerminalProcess(sessionId: String, blockId: String) async -> RexTerminalProcess? {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "block_id": blockId,
            "args": [:],
        ]
        guard let response = try? await callAttachedAsync(sessionId, "com.superlogical.terminal.process", payload) else {
            return nil
        }
        return RexTerminalProcess(response.object)
    }

    func queryTerminalProgramStatus(sessionId: String, blockId: String) async -> [RexProgramStatus] {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "block_id": blockId,
            "args": [:],
        ]
        guard let response = try? await callAttachedAsync(sessionId, "com.superlogical.terminal.program_status", payload) else {
            return []
        }
        return (response.object["records"] as? [[String: Any]] ?? []).compactMap { RexProgramStatus($0) }
    }

    func queryTerminalPwd(
        sessionId: String,
        blockId: String,
        timeoutSeconds: TimeInterval = RexControlClient.callTimeoutSeconds
    ) async -> String? {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "block_id": blockId,
            "args": [:],
        ]
        guard let response = try? await callAttachedAsync(
            sessionId,
            "com.superlogical.terminal.pwd",
            payload,
            timeoutSeconds: timeoutSeconds
        ) else {
            return nil
        }
        return K9TerminalPathNormalizer.normalizeWorkingDirectory(response.object["pwd"] as? String)
    }

    func queryTerminalProcessCwd(
        sessionId: String,
        blockId: String,
        timeoutSeconds: TimeInterval = RexControlClient.callTimeoutSeconds
    ) async -> String? {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "block_id": blockId,
            "args": [:],
        ]
        guard let response = try? await callAttachedAsync(
            sessionId,
            "com.superlogical.terminal.process",
            payload,
            timeoutSeconds: timeoutSeconds
        ) else {
            return nil
        }
        let object = response.object
        let skippedNames: Set<String> = ["ssh", "mosh-client"]

        if let foreground = object["foreground"] as? [String: Any] {
            let name = (foreground["name"] as? String)?.lowercased() ?? ""
            if !skippedNames.contains(name),
               let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(foreground["cwd"] as? String)
            {
                return cwd
            }
        }
        if let ancestors = object["ancestors"] as? [[String: Any]] {
            for ancestor in ancestors {
                let name = (ancestor["name"] as? String)?.lowercased() ?? ""
                if skippedNames.contains(name) {
                    continue
                }
                if let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(ancestor["cwd"] as? String) {
                    return cwd
                }
            }
        }
        if let child = object["child"] as? [String: Any],
           let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(child["cwd"] as? String)
        {
            return cwd
        }
        return nil
    }

    func ownBlock(_ sessionId: String, blockId: String, completion: @escaping (Result<RexBlockOwner, RexCallError>) -> Void) {
        let payload: [String: Any] = ["session_id": sessionId, "block_ids": [blockId], "mode": "take"]
        queue.async {
            self.wantedOwned[sessionId, default: []].insert(blockId)
            self.callAttachedOnQueue(sessionId, "session.own_block", payload, retryOnConflict: true) { result in
                completion(self.applyOwnershipResult(result, sessionId: sessionId, blockId: blockId))
            }
        }
    }

    func disownBlock(_ sessionId: String, blockId: String) {
        let payload: [String: Any] = ["session_id": sessionId, "block_ids": [blockId]]
        queue.async {
            self.wantedOwned[sessionId]?.remove(blockId)
            self.callAttachedOnQueue(sessionId, "session.disown_block", payload, retryOnConflict: true) { result in
                _ = self.applyOwnershipResult(result, sessionId: sessionId, blockId: blockId)
            }
        }
    }

    func hasThemeBaseline(_ sessionId: String, blockId: String) -> Bool {
        themeLock.lock()
        defer { themeLock.unlock() }
        return themeBaselines[ThemeKey(sessionId: sessionId, blockId: blockId)] != nil
    }

    func pushTheme(_ sessionId: String, blockId: String, colors: K9TerminalColors?, observed: RexTerminalTheme?) -> RexThemePushOutcome {
        let key = ThemeKey(sessionId: sessionId, blockId: blockId)
        themeLock.lock()
        let args: [String: Any]
        if let colors {
            if themeBaselines[key] == nil {
                guard let observed else {
                    themeLock.unlock()
                    return .needsBaseline
                }
                recordThemeBaselineLocked(observed, key: key)
            }
            args = colors.rexThemeArgs()
        } else {
            guard let baseline = themeBaselines[key] else {
                themeLock.unlock()
                return .notNeeded
            }
            args = baseline.theme.rexThemeArgs()
        }
        let signature = Self.themeSignature(args)
        guard themeSent[key] != signature else {
            themeLock.unlock()
            return .unchanged
        }
        themeSent[key] = signature
        let epoch = themeEpoch
        themeLock.unlock()
        let payload: [String: Any] = ["session_id": sessionId, "block_id": blockId, "args": args]
        queue.async {
            self.sendThemeOnQueue(payload, key: key, signature: signature, epoch: epoch, retryOnConflict: true)
        }
        return .sent
    }

    func reportOwner(_ sessionId: String, blockId: String) {
        queue.async {
            guard let record = self.owners[sessionId]?[blockId] else { return }
            self.dispatch(.ownerChanged(blockId: blockId, owner: self.ownerState(record.owner)), sessionId: sessionId)
        }
    }

    func beginStreamClose(_ key: String) {
        queue.async {
            self.closingStreams[key, default: 0] += 1
        }
    }

    func endStreamClose(_ key: String) {
        queue.async {
            let remaining = max(0, (self.closingStreams[key] ?? 0) - 1)
            if remaining == 0 {
                self.closingStreams.removeValue(forKey: key)
                let waiters = self.closingStreamWaiters.removeValue(forKey: key) ?? []
                for waiter in waiters {
                    waiter()
                }
            } else {
                self.closingStreams[key] = remaining
            }
        }
    }

    func waitForStreamClose(_ key: String, timeout: TimeInterval, completion: @escaping () -> Void) {
        queue.async {
            guard self.closingStreams[key] != nil else {
                completion()
                return
            }
            let once = RexOnce(completion)
            self.closingStreamWaiters[key, default: []].append { once.fire() }
            self.queue.asyncAfter(deadline: .now() + timeout) {
                once.fire()
            }
        }
    }

    func closeForTermination(group: DispatchGroup) {
        group.enter()
        queue.async {
            self.link = .shutDown
            self.cancelTimers()
            self.failAllCalls(RexCallError(kind: .connectionLost, message: "shutting down"))
            guard let socket = self.socket else {
                group.leave()
                return
            }
            self.socket = nil
            self.socketGeneration += 1
            socket.close(code: 1000, timeout: 0.4) {
                group.leave()
            }
        }
    }

    private func connectIfNeeded() {
        if link == .idle {
            connectNow()
        }
    }

    private func resetIncompatible() {
        guard link == .incompatible else { return }
        link = .idle
        downAnnounced = false
        reconnectToken = nil
    }

    private func announceDown() {
        guard !downAnnounced else { return }
        downAnnounced = true
        broadcast(.linkDown)
    }

    private func connectNow() {
        guard link == .idle || link == .waitingToReconnect else { return }
        reconnectWork?.cancel()
        reconnectWork = nil
        link = .connecting
        welcomed = false
        closingIntentionally = false
        socketGeneration += 1
        let generation = socketGeneration
        let webSocket = RexWebSocket(
            socketPath: RexServerEndpoint.socketPath(),
            path: "/api/control",
            subprotocol: "rex.control.v1",
            queue: queue,
            maximumMessageSize: 16 << 20
        )
        socket = webSocket
        webSocket.open(timeout: 5, onEvent: { [weak self] event in
            self?.handleSocketEvent(event, generation: generation)
        }, completion: { [weak self] result in
            self?.handleOpen(result, socket: webSocket, generation: generation)
        })
    }

    private func handleOpen(_ result: Result<Void, RexTransportError>, socket webSocket: RexWebSocket, generation: Int) {
        guard generation == socketGeneration else {
            webSocket.abort()
            return
        }
        switch result {
        case .success:
            sendHello(on: webSocket)
            webSocket.receiveNext()
            let timer = DispatchWorkItem { [weak self] in
                guard let self, generation == self.socketGeneration, !self.welcomed else { return }
                self.socket?.abort()
                self.handleLinkEnded(code: nil, reason: "no welcome", generation: generation)
            }
            welcomeTimer = timer
            queue.asyncAfter(deadline: .now() + Self.welcomeTimeoutSeconds, execute: timer)
        case .failure(let error):
            socket = nil
            link = .waitingToReconnect
            announceDown()
            if error == .socketUnavailable, autostartAllowed, !autostartRunning {
                autostartAllowed = false
                autostartRunning = true
                Task.detached(priority: .userInitiated) { [weak self] in
                    _ = await RexCLIRunner.run(["server", "status"], timeoutSeconds: 10)
                    self?.queue.async {
                        guard let self else { return }
                        self.autostartRunning = false
                        if self.link == .waitingToReconnect, self.hasDemand {
                            self.connectNow()
                        } else if self.link == .waitingToReconnect {
                            self.becomeIdle()
                        }
                    }
                }
                return
            }
            scheduleReconnectOrIdle()
        }
    }

    private func sendHello(on webSocket: RexWebSocket) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        var hello: [String: Any] = [
            "type": "hello",
            "api_revision": Self.apiRevision,
            "api_min_revision": Self.apiRevision,
            "client": [
                "kind": "other",
                "platform": "macos",
                "name": "K9",
                "version": String(version.prefix(32)),
            ],
        ]
        if let reconnectToken {
            hello["reconnect_token"] = reconnectToken
        }
        guard let body = RexJSON.encode(hello) else { return }
        webSocket.send(body, binary: false)
    }

    private func handleSocketEvent(_ event: RexWebSocket.Event, generation: Int) {
        guard generation == socketGeneration else { return }
        switch event {
        case .text(let data):
            handleMessage(data, generation: generation)
            if generation == socketGeneration {
                socket?.receiveNext()
            }
        case .binary:
            socket?.receiveNext()
        case .ended(let code, let reason):
            handleLinkEnded(code: code, reason: reason, generation: generation)
        }
    }

    private func handleMessage(_ data: Data, generation: Int) {
        guard let object = RexJSON.decodeObject(data), let type = object["type"] as? String else { return }
        switch type {
        case "welcome":
            handleWelcome(object, generation: generation)
        case "response":
            handleResponse(object)
        case "event":
            if let payload = object["payload"] as? [String: Any] {
                handleEvent(payload, seq: RexJSON.int(object["seq"]) ?? 0)
            }
        default:
            break
        }
    }

    private func handleWelcome(_ object: [String: Any], generation: Int) {
        guard !welcomed else { return }
        welcomeTimer?.cancel()
        welcomeTimer = nil
        let revision = RexJSON.int(object["api_revision"]) ?? 0
        guard object["protocol"] as? String == "rex.control.v1", revision == Self.apiRevision else {
            logger.error("rex control welcome rejected: protocol or revision mismatch")
            enterIncompatible()
            return
        }
        let client = object["client"] as? [String: Any] ?? [:]
        let newClientId = client["id"] as? String
        let resumed = client["resumed"] as? Bool ?? false
        if let token = client["reconnect_token"] as? String {
            reconnectToken = token
        }
        if let limits = object["limits"] as? [String: Any], let limit = RexJSON.int(limits["max_message_bytes"]), limit > 0 {
            limitLock.lock()
            messageLimit = limit
            limitLock.unlock()
        }
        if !resumed || newClientId != clientId || clientEpoch == 0 {
            clientEpoch += 1
            resetThemeRequests(epoch: clientEpoch)
        }
        clientId = newClientId
        welcomed = true
        downAnnounced = false
        link = .open
        reconnectAttempt = 0
        for key in owners.keys {
            owners[key] = [:]
        }
        schedulePing(generation: generation)
        broadcast(.linkUp(clientEpoch: clientEpoch))
        flushQueuedCalls()
        for (sessionId, attachment) in attachments {
            if attachment.refCount > 0 || !attachment.waiters.isEmpty {
                if attachment.phase == .detached {
                    startAttach(sessionId)
                }
            } else if attachment.phase == .detached {
                attachments.removeValue(forKey: sessionId)
            }
        }
        scheduleIdleCloseIfUnused()
    }

    private func enterIncompatible() {
        link = .incompatible
        cancelTimers()
        socketGeneration += 1
        socket?.close(code: 1000, timeout: 0.5)
        socket = nil
        failAllCalls(RexCallError(kind: .incompatible, message: "incompatible Rex server"))
        broadcast(.incompatible)
    }

    private func handleLinkEnded(code: UInt16?, reason: String, generation: Int) {
        guard generation == socketGeneration else { return }
        socketGeneration += 1
        socket = nil
        welcomed = false
        welcomeTimer?.cancel()
        welcomeTimer = nil
        pingWork?.cancel()
        pingWork = nil
        for (sessionId, var attachment) in attachments {
            if attachment.phase == .attached {
                attachment.phase = .detached
            }
            attachments[sessionId] = attachment
        }
        announceDown()
        failPendingCalls(RexCallError(kind: .connectionLost, message: "control connection lost"))
        if code == 1008, reason.hasPrefix("no common API revision") {
            logger.error("rex control closed: no common API revision")
            enterIncompatible()
            return
        }
        if closingIntentionally || link == .shutDown {
            if link != .shutDown {
                becomeIdle()
            }
            return
        }
        link = .waitingToReconnect
        scheduleReconnectOrIdle()
    }

    private var hasDemand: Bool {
        attachments.values.contains { $0.refCount > 0 } || !queued.isEmpty
    }

    private func scheduleReconnectOrIdle() {
        guard hasDemand else {
            becomeIdle()
            return
        }
        let delay: TimeInterval = reconnectAttempt == 0 ? 0 : min(5, 0.25 * pow(2, Double(reconnectAttempt - 1)))
        reconnectAttempt += 1
        link = .waitingToReconnect
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.link == .waitingToReconnect else { return }
            if self.hasDemand {
                self.connectNow()
            } else {
                self.becomeIdle()
            }
        }
        reconnectWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func becomeIdle() {
        link = .idle
        downAnnounced = false
        reconnectAttempt = 0
        reconnectWork?.cancel()
        reconnectWork = nil
        let error = RexCallError(kind: .notConnected, message: "Rex control connection is idle")
        let calls = queued
        queued = []
        for call in calls {
            call.timeout.cancel()
            call.completion(.failure(error))
        }
        for (sessionId, var attachment) in attachments {
            attachment.phase = .detached
            let waiters = attachment.waiters
            attachment.waiters = []
            attachments[sessionId] = attachment
            for waiter in waiters {
                waiter(.failure(error))
            }
        }
    }

    private func schedulePing(generation: Int) {
        pingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, generation == self.socketGeneration, let socket = self.socket else { return }
            socket.ping(timeout: Self.pongTimeoutSeconds) { [weak self] in
                guard let self, generation == self.socketGeneration else { return }
                self.logger.error("rex control keepalive timed out")
                self.socket?.abort()
                self.handleLinkEnded(code: nil, reason: "keepalive timeout", generation: generation)
            }
            self.schedulePing(generation: generation)
        }
        pingWork = work
        queue.asyncAfter(deadline: .now() + Self.pingIntervalSeconds, execute: work)
    }

    private func scheduleIdleCloseIfUnused() {
        guard !hasDemand, link == .open || link == .connecting || link == .waitingToReconnect else { return }
        idleCloseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.hasDemand else { return }
            guard self.pending.isEmpty else {
                self.idleCloseWork = nil
                self.scheduleIdleCloseIfUnused()
                return
            }
            self.closeIdleLink()
        }
        idleCloseWork = work
        queue.asyncAfter(deadline: .now() + Self.detachGraceSeconds + Self.idleCloseSeconds, execute: work)
    }

    private func closeIdleLink() {
        idleCloseWork = nil
        closingIntentionally = true
        reconnectToken = nil
        pingWork?.cancel()
        pingWork = nil
        socketGeneration += 1
        if let socket {
            self.socket = nil
            socket.close(code: 1000, timeout: 1)
        }
        welcomed = false
        attachments = attachments.filter { $0.value.refCount > 0 }
        becomeIdle()
    }

    private func cancelTimers() {
        reconnectWork?.cancel()
        reconnectWork = nil
        welcomeTimer?.cancel()
        welcomeTimer = nil
        pingWork?.cancel()
        pingWork = nil
        idleCloseWork?.cancel()
        idleCloseWork = nil
    }

    private func enqueueCall(
        _ method: String,
        _ payload: [String: Any]?,
        timeoutSeconds: TimeInterval = RexControlClient.callTimeoutSeconds,
        completion: @escaping (Result<RexResponse, RexCallError>) -> Void
    ) {
        guard link != .incompatible else {
            completion(.failure(RexCallError(kind: .incompatible, message: "incompatible Rex server")))
            return
        }
        guard link != .shutDown else {
            completion(.failure(RexCallError(kind: .notConnected, message: "Rex control connection unavailable")))
            return
        }
        nextCallId += 1
        let id = "k9-\(nextCallId)"
        var request: [String: Any] = ["type": "request", "id": id, "method": method]
        if let payload {
            request["payload"] = payload
        }
        guard let body = RexJSON.encode(request) else {
            completion(.failure(RexCallError(kind: .invalidResponse, message: "request could not be encoded")))
            return
        }
        guard body.count <= maxMessageBytes else {
            completion(.failure(RexCallError(kind: .tooLarge, message: "request exceeds the message limit")))
            return
        }
        let timeout = DispatchWorkItem { [weak self] in
            self?.expireCall(id)
        }
        queue.asyncAfter(deadline: .now() + timeoutSeconds, execute: timeout)
        if link == .open, welcomed, let socket {
            pending[id] = PendingCall(completion: completion, timeout: timeout)
            socket.send(body, binary: false)
        } else {
            queued.append(QueuedCall(id: id, body: body, completion: completion, timeout: timeout))
            connectIfNeeded()
        }
    }

    private func flushQueuedCalls() {
        guard let socket else { return }
        let calls = queued
        queued = []
        for call in calls {
            pending[call.id] = PendingCall(completion: call.completion, timeout: call.timeout)
            socket.send(call.body, binary: false)
        }
    }

    private func expireCall(_ id: String) {
        let error = RexCallError(kind: .timedOut, message: "request timed out")
        if let call = pending.removeValue(forKey: id) {
            call.completion(.failure(error))
            return
        }
        if let index = queued.firstIndex(where: { $0.id == id }) {
            let call = queued.remove(at: index)
            call.completion(.failure(error))
        }
    }

    private func handleResponse(_ object: [String: Any]) {
        guard let id = object["id"] as? String, let call = pending.removeValue(forKey: id) else { return }
        call.timeout.cancel()
        let seq = RexJSON.int(object["seq"]) ?? 0
        if let error = object["error"] as? [String: Any] {
            let code = error["code"] as? String ?? "internal"
            let status = RexJSON.int(error["status"]) ?? 500
            let message = error["message"] as? String ?? code
            call.completion(.failure(RexCallError(kind: .server(code: code, status: status), message: message)))
        } else {
            call.completion(.success(RexResponse(payload: object["payload"], seq: seq)))
        }
    }

    private func failPendingCalls(_ error: RexCallError) {
        let calls = pending
        pending = [:]
        for call in calls.values {
            call.timeout.cancel()
            call.completion(.failure(error))
        }
    }

    private func failAllCalls(_ error: RexCallError) {
        failPendingCalls(error)
        let calls = queued
        queued = []
        for call in calls {
            call.timeout.cancel()
            call.completion(.failure(error))
        }
    }

    private func ensureAttachedOnQueue(_ sessionId: String, completion: @escaping (Result<[String: Any], RexCallError>) -> Void) {
        var attachment = attachments[sessionId] ?? Attachment()
        switch attachment.phase {
        case .attached:
            attachments[sessionId] = attachment
            completion(.success(attachment.view))
        case .attaching, .detaching:
            attachment.waiters.append(completion)
            attachments[sessionId] = attachment
        case .detached:
            attachment.waiters.append(completion)
            attachments[sessionId] = attachment
            startAttach(sessionId)
        }
    }

    private func startAttach(_ sessionId: String) {
        guard var attachment = attachments[sessionId] else { return }
        attachment.phase = .attaching
        attachments[sessionId] = attachment
        enqueueCall("session.attach", ["session_id": sessionId]) { [weak self] result in
            self?.finishAttach(sessionId, result: result)
        }
    }

    private func finishAttach(_ sessionId: String, result: Result<RexResponse, RexCallError>) {
        guard var attachment = attachments[sessionId], attachment.phase == .attaching else { return }
        let waiters = attachment.waiters
        attachment.waiters = []
        switch result {
        case .success(let response):
            attachment.phase = .attached
            let view = response.object["view"] as? [String: Any] ?? [:]
            attachment.view = view
            attachments[sessionId] = attachment
            applyView(view, sessionId: sessionId, seq: response.seq)
            disownUnwantedBlocks(in: view, sessionId: sessionId)
            pruneThemes(sessionId: sessionId, view: view)
            for waiter in waiters {
                waiter(.success(view))
            }
            if attachment.refCount == 0 {
                scheduleDetach(sessionId)
            }
        case .failure(let error):
            attachment.phase = .detached
            attachments[sessionId] = attachment
            if error.isGone {
                forgetThemes(sessionId: sessionId, blockId: nil)
            }
            for waiter in waiters {
                waiter(.failure(error))
            }
        }
    }

    private func scheduleDetach(_ sessionId: String) {
        guard var attachment = attachments[sessionId] else { return }
        attachment.detachWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.detachIfUnused(sessionId)
        }
        attachment.detachWork = work
        attachments[sessionId] = attachment
        queue.asyncAfter(deadline: .now() + Self.detachGraceSeconds, execute: work)
    }

    private func detachIfUnused(_ sessionId: String) {
        guard var attachment = attachments[sessionId] else { return }
        attachment.detachWork = nil
        guard attachment.refCount == 0, attachment.waiters.isEmpty else {
            attachments[sessionId] = attachment
            return
        }
        guard attachment.phase == .attached else {
            if attachment.phase == .detached {
                attachments.removeValue(forKey: sessionId)
                owners.removeValue(forKey: sessionId)
                wantedOwned.removeValue(forKey: sessionId)
            } else {
                attachments[sessionId] = attachment
            }
            return
        }
        attachment.phase = .detaching
        attachments[sessionId] = attachment
        enqueueCall("session.detach", ["session_id": sessionId]) { [weak self] _ in
            self?.finishDetach(sessionId)
        }
    }

    private func finishDetach(_ sessionId: String) {
        guard var attachment = attachments[sessionId], attachment.phase == .detaching else { return }
        attachment.phase = .detached
        if attachment.refCount > 0 || !attachment.waiters.isEmpty {
            attachments[sessionId] = attachment
            startAttach(sessionId)
        } else {
            attachments.removeValue(forKey: sessionId)
            owners.removeValue(forKey: sessionId)
            wantedOwned.removeValue(forKey: sessionId)
        }
    }

    private func markDetached(_ sessionId: String) {
        guard var attachment = attachments[sessionId], attachment.phase == .attached else { return }
        attachment.phase = .detached
        attachments[sessionId] = attachment
    }

    private func callAttachedOnQueue(
        _ sessionId: String,
        _ method: String,
        _ payload: [String: Any],
        timeoutSeconds: TimeInterval = RexControlClient.callTimeoutSeconds,
        retryOnConflict: Bool,
        completion: @escaping (Result<RexResponse, RexCallError>) -> Void
    ) {
        ensureAttachedOnQueue(sessionId) { [weak self] attachResult in
            guard let self else { return }
            if case .failure(let error) = attachResult {
                completion(.failure(error))
                return
            }
            self.enqueueCall(method, payload, timeoutSeconds: timeoutSeconds) { [weak self] result in
                guard let self else { return }
                if case .failure(let error) = result, error.isConflict, retryOnConflict {
                    self.markDetached(sessionId)
                    self.callAttachedOnQueue(
                        sessionId,
                        method,
                        payload,
                        timeoutSeconds: timeoutSeconds,
                        retryOnConflict: false,
                        completion: completion
                    )
                    return
                }
                completion(result)
            }
        }
    }

    private func sendThemeOnQueue(
        _ payload: [String: Any],
        key: ThemeKey,
        signature: String,
        epoch: Int,
        retryOnConflict: Bool
    ) {
        ensureAttachedOnQueue(key.sessionId) { [weak self] attachResult in
            guard let self else { return }
            guard case .success = attachResult, self.link == .open, self.welcomed, self.clientEpoch == epoch else {
                self.forgetThemeSent(key, signature: signature, epoch: epoch)
                return
            }
            self.enqueueCall("com.superlogical.terminal.set_theme", payload) { [weak self] result in
                guard let self, case .failure(let error) = result else { return }
                if error.isConflict, retryOnConflict {
                    self.markDetached(key.sessionId)
                    self.sendThemeOnQueue(payload, key: key, signature: signature, epoch: epoch, retryOnConflict: false)
                    return
                }
                self.logger.error("rex set_theme failed: \(error.message, privacy: .public)")
                self.forgetThemeSent(key, signature: signature, epoch: epoch)
            }
        }
    }

    private func forgetThemeSent(_ key: ThemeKey, signature: String, epoch: Int) {
        themeLock.lock()
        if themeEpoch == epoch, themeSent[key] == signature {
            themeSent.removeValue(forKey: key)
        }
        themeLock.unlock()
    }

    private func resetThemeRequests(epoch: Int) {
        themeLock.lock()
        themeEpoch = epoch
        themeSent = [:]
        themeLock.unlock()
    }

    private func forgetThemes(sessionId: String, blockId: String?) {
        themeLock.lock()
        let count = themeBaselines.count
        if let blockId {
            let key = ThemeKey(sessionId: sessionId, blockId: blockId)
            themeBaselines.removeValue(forKey: key)
            themeSent.removeValue(forKey: key)
        } else {
            themeBaselines = themeBaselines.filter { $0.key.sessionId != sessionId }
            themeSent = themeSent.filter { $0.key.sessionId != sessionId }
        }
        if themeBaselines.count != count {
            saveThemeBaselinesLocked()
        }
        themeLock.unlock()
    }

    private func pruneThemes(sessionId: String, view: [String: Any]) {
        guard view["windows"] is [[String: Any]] else { return }
        let liveBlocks = Set(Self.blocks(in: view).compactMap { $0["block_id"] as? String })
        themeLock.lock()
        let count = themeBaselines.count
        themeBaselines = themeBaselines.filter { $0.key.sessionId != sessionId || liveBlocks.contains($0.key.blockId) }
        if themeBaselines.count != count {
            saveThemeBaselinesLocked()
        }
        themeLock.unlock()
    }

    private func recordThemeBaselineLocked(_ theme: RexTerminalTheme, key: ThemeKey) {
        themeBaselines[key] = ThemeBaseline(key: key, theme: theme, recordedAt: Date())
        let excess = themeBaselines.count - Self.themeBaselineLimit
        if excess > 0 {
            let oldest = themeBaselines.values.sorted { $0.recordedAt < $1.recordedAt }.prefix(excess)
            for entry in oldest {
                themeBaselines.removeValue(forKey: entry.key)
            }
        }
        saveThemeBaselinesLocked()
    }

    private func saveThemeBaselinesLocked() {
        let defaults = UserDefaults.standard
        guard !themeBaselines.isEmpty else {
            defaults.removeObject(forKey: Self.themeBaselinesDefaultsKey)
            return
        }
        guard let data = try? JSONEncoder().encode(Array(themeBaselines.values)) else { return }
        defaults.set(data, forKey: Self.themeBaselinesDefaultsKey)
    }

    private static func loadThemeBaselines() -> [ThemeKey: ThemeBaseline] {
        guard let data = UserDefaults.standard.data(forKey: themeBaselinesDefaultsKey),
              let entries = try? JSONDecoder().decode([ThemeBaseline].self, from: data)
        else { return [:] }
        return Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { $0.recordedAt >= $1.recordedAt ? $0 : $1 })
    }

    private static func themeSignature(_ args: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private func ownerState(_ owner: String?) -> RexBlockOwner {
        guard let owner else { return .none }
        return owner == clientId ? .me : .other
    }

    private func recordOwner(_ owner: String?, sessionId: String, blockId: String, seq: Int, force: Bool) {
        var records = owners[sessionId] ?? [:]
        if !force, let existing = records[blockId], existing.seq > seq {
            return
        }
        let previous = records[blockId]
        records[blockId] = OwnerRecord(owner: owner, seq: max(seq, previous?.seq ?? 0))
        owners[sessionId] = records
        dispatch(.ownerChanged(blockId: blockId, owner: ownerState(owner)), sessionId: sessionId)
    }

    private func applyView(_ view: [String: Any], sessionId: String, seq: Int) {
        for block in Self.blocks(in: view) {
            guard let blockId = block["block_id"] as? String else { continue }
            recordOwner(block["owner"] as? String, sessionId: sessionId, blockId: blockId, seq: seq, force: false)
        }
    }

    private func disownUnwantedBlocks(in view: [String: Any], sessionId: String) {
        guard let clientId else { return }
        let wanted = wantedOwned[sessionId] ?? []
        let unwanted = Self.blocks(in: view).compactMap { block -> String? in
            guard let blockId = block["block_id"] as? String, block["owner"] as? String == clientId, !wanted.contains(blockId) else {
                return nil
            }
            return blockId
        }
        guard !unwanted.isEmpty else { return }
        enqueueCall("session.disown_block", ["session_id": sessionId, "block_ids": unwanted]) { result in
            for blockId in unwanted {
                _ = self.applyOwnershipResult(result, sessionId: sessionId, blockId: blockId)
            }
        }
    }

    private func applyOwnershipResult(
        _ result: Result<RexResponse, RexCallError>,
        sessionId: String,
        blockId: String
    ) -> Result<RexBlockOwner, RexCallError> {
        switch result {
        case .failure(let error):
            return .failure(error)
        case .success(let response):
            let blocks = response.object["blocks"] as? [[String: Any]] ?? []
            guard let entry = blocks.first(where: { $0["block_id"] as? String == blockId }) else {
                return .success(.none)
            }
            recordOwner(entry["owner"] as? String, sessionId: sessionId, blockId: blockId, seq: response.seq, force: false)
            return .success(ownerState(owners[sessionId]?[blockId]?.owner))
        }
    }

    private func handleEvent(_ event: [String: Any], seq: Int) {
        guard let type = event["type"] as? String else { return }
        let fields = event["payload"] as? [String: Any] ?? [:]
        switch type {
        case "session_event":
            guard let sessionId = fields["session_id"] as? String,
                  let inner = fields["event"] as? [String: Any],
                  let innerType = inner["type"] as? String
            else { return }
            handleSessionEvent(innerType, fields: inner["payload"] as? [String: Any] ?? [:], sessionId: sessionId, seq: seq)
        case "session_destroyed":
            if let sessionId = fields["session_id"] as? String {
                handleSessionEvent(type, fields: fields, sessionId: sessionId, seq: seq)
            }
        default:
            break
        }
    }

    private func handleSessionEvent(_ type: String, fields: [String: Any], sessionId: String, seq: Int) {
        switch type {
        case "block_owner_changed":
            guard let blockId = fields["block_id"] as? String else { return }
            recordOwner(fields["owner"] as? String, sessionId: sessionId, blockId: blockId, seq: seq, force: true)
        case "block_closed":
            guard let blockId = fields["block_id"] as? String else { return }
            owners[sessionId]?.removeValue(forKey: blockId)
            forgetThemes(sessionId: sessionId, blockId: blockId)
            dispatch(.blockClosed(blockId: blockId), sessionId: sessionId)
        case "window_closed":
            guard let windowId = fields["window_id"] as? String else { return }
            dispatch(.windowClosed(windowId: windowId), sessionId: sessionId)
        case "window_label_changed":
            guard let windowId = fields["window_id"] as? String else { return }
            let label = fields["label"] as? String ?? ""
            dispatchWindowLabelChanged(sessionId: sessionId, windowId: windowId, label: label)
        case "window_created":
            guard let windowId = fields["window_id"] as? String else { return }
            dispatchWindowCreated(sessionId: sessionId, windowId: windowId)
        case "session_destroyed":
            owners.removeValue(forKey: sessionId)
            wantedOwned.removeValue(forKey: sessionId)
            forgetThemes(sessionId: sessionId, blockId: nil)
            if var attachment = attachments[sessionId], attachment.phase == .attached {
                attachment.phase = .detached
                attachments[sessionId] = attachment
            }
            dispatch(.sessionDestroyed, sessionId: sessionId)
        case "block_event":
            guard let blockId = fields["block_id"] as? String, let name = fields["name"] as? String else { return }
            let payload = fields["payload"] as? [String: Any] ?? [:]
            switch name {
            case "child_exited":
                dispatch(.childExited(blockId: blockId), sessionId: sessionId)
            case "program_status_changed":
                guard let record = payload["record"] as? [String: Any],
                      let status = RexProgramStatus(record, id: payload["id"] as? String)
                else { return }
                dispatch(.programStatusChanged(blockId: blockId, status: status), sessionId: sessionId)
            case "program_status_removed":
                dispatch(.programStatusRemoved(blockId: blockId, ids: payload["ids"] as? [String] ?? []), sessionId: sessionId)
            case "title_changed":
                guard let title = RexTerminalTitle(payload) else { return }
                dispatch(.titleChanged(sessionId: sessionId, blockId: blockId, title: title), sessionId: sessionId)
            case "process_changed":
                let foreground = (payload["foreground"] as? [String: Any]).flatMap(RexProcessInfo.init)
                let ancestors = (payload["ancestors"] as? [[String: Any]] ?? []).compactMap(RexProcessInfo.init)
                dispatch(
                    .processChanged(sessionId: sessionId, blockId: blockId, foreground: foreground, ancestors: ancestors),
                    sessionId: sessionId
                )
            case "pwd_changed":
                guard let pwd = payload["pwd"] as? String else { return }
                dispatch(.pwdChanged(sessionId: sessionId, blockId: blockId, pwd: pwd), sessionId: sessionId)
            default:
                break
            }
        case "session_view_changed":
            dispatch(.viewChanged(revision: RexJSON.int(fields["revision"]) ?? 0), sessionId: sessionId)
        default:
            break
        }
    }

    private func dispatch(_ event: RexControlEvent, sessionId: String) {
        for (key, entry) in listeners {
            guard let listener = entry.listener else {
                listeners.removeValue(forKey: key)
                continue
            }
            if entry.sessionId == sessionId {
                listener.rexControl(event)
            }
        }
    }

    private func dispatchWindowLabelChanged(sessionId: String, windowId: String, label: String) {
        for (key, entry) in listeners {
            guard let listener = entry.listener else {
                listeners.removeValue(forKey: key)
                continue
            }
            if entry.sessionId == sessionId {
                listener.rexControlWindowLabelChanged(sessionId: sessionId, windowId: windowId, label: label)
            }
        }
    }

    private func dispatchWindowCreated(sessionId: String, windowId: String) {
        for (key, entry) in listeners {
            guard let listener = entry.listener else {
                listeners.removeValue(forKey: key)
                continue
            }
            if entry.sessionId == sessionId {
                listener.rexControlWindowCreated(sessionId: sessionId, windowId: windowId)
            }
        }
    }

    private func broadcast(_ event: RexControlEvent) {
        for (key, entry) in listeners {
            guard let listener = entry.listener else {
                listeners.removeValue(forKey: key)
                continue
            }
            listener.rexControl(event)
        }
    }

    static func blocks(in view: [String: Any]) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for window in view["windows"] as? [[String: Any]] ?? [] {
            for layer in window["layers"] as? [[String: Any]] ?? [] {
                result.append(contentsOf: layer["blocks"] as? [[String: Any]] ?? [])
            }
        }
        return result
    }

    static func focusedBlock(in view: [String: Any], windowId: String) -> String? {
        let windows = view["windows"] as? [[String: Any]] ?? []
        guard let window = windows.first(where: { $0["window_id"] as? String == windowId }) else { return nil }
        if let focused = window["focused_block_id"] as? String, !focused.isEmpty {
            return focused
        }
        for layer in window["layers"] as? [[String: Any]] ?? [] {
            for block in layer["blocks"] as? [[String: Any]] ?? [] {
                if let blockId = block["block_id"] as? String {
                    return blockId
                }
            }
        }
        return nil
    }

    static func windowExists(in view: [String: Any], windowId: String) -> Bool {
        let windows = view["windows"] as? [[String: Any]] ?? []
        return windows.contains { $0["window_id"] as? String == windowId }
    }

    static func windowLayout(in view: [String: Any], windowId: String) -> RexWindowLayoutSnapshot? {
        RexWindowLayoutSnapshot.parse(from: view, windowId: windowId)
    }
}
