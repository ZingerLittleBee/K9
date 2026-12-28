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

    var userMessage: String {
        switch kind {
        case .server:
            return message
        case .connectionLost, .notConnected:
            return String(localized: "The Rex server isn't reachable.")
        case .timedOut:
            return String(localized: "The Rex server didn't answer in time.")
        case .tooLarge:
            return String(localized: "The request is too large.")
        case .invalidResponse:
            return String(localized: "The Rex server sent an unexpected reply.")
        case .incompatible:
            return String(localized: "This Rex server uses an incompatible API version. Update Rex or K9.")
        }
    }

    var logLabel: String {
        switch kind {
        case .server(_, let status):
            return "server error \(status)"
        case .connectionLost:
            return "connection lost"
        case .notConnected:
            return "not connected"
        case .timedOut:
            return "timed out"
        case .tooLarge:
            return "too large"
        case .invalidResponse:
            return "invalid response"
        case .incompatible:
            return "incompatible"
        }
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

enum RexServerEvent: Sendable {
    case statusChanged(RexConnectionStatus)
    case linkUp
    case sessionList([RexSessionSummary])
    case sessionListFailed
    case sessionCreated(RexSessionSummary)
    case sessionDestroyed(sessionId: String)
    case sessionMoved(sessionId: String, beforeSessionId: String?)
    case sessionLabelChanged(sessionId: String, label: String)
    case sessionViewChanged(sessionId: String, revision: Int)
    case hostsChanged(hash: String)
    case eventDropped(eventType: String, sessionId: String?)
}

protocol RexServerListener: AnyObject {
    func rexServer(_ event: RexServerEvent)
}

final class RexServerEventRelay: RexServerListener, @unchecked Sendable {
    private let handler: @MainActor (RexServerEvent) -> Void

    init(handler: @escaping @MainActor (RexServerEvent) -> Void) {
        self.handler = handler
    }

    func rexServer(_ event: RexServerEvent) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.handler(event)
            }
        }
    }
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
    private static let openTimeoutSeconds: TimeInterval = 5
    private static let sweepDeadlineSeconds: TimeInterval = 10
    private static let stableLinkSeconds: TimeInterval = 10
    private static let themeBaselinesDefaultsKey = "k9.terminal.rexThemeBaselines"
    private static let themeBaselineLimit = 64

    private enum LinkState {
        case idle
        case connecting
        case open
        case waitingToReconnect
        case incompatible
        case denied
        case shutDown
    }

    private enum SweepFailure: Equatable {
        case denied
        case unreachable(RexUnreachableReason)

        init(_ error: RexTransportError) {
            switch error {
            case .accessDenied:
                self = .denied
            case .localNetworkDenied:
                self = .unreachable(.localNetworkDenied)
            case .handshakeFailed:
                self = .unreachable(.notRex)
            case .hostNotFound:
                self = .unreachable(.hostNotFound)
            default:
                self = .unreachable(error.isCertificateFailure ? .untrustedCertificate : .noAnswer)
            }
        }

        var rank: Int {
            switch self {
            case .denied:
                return 5
            case .unreachable(.localNetworkDenied):
                return 4
            case .unreachable(.untrustedCertificate):
                return 3
            case .unreachable(.notRex):
                return 2
            case .unreachable(.hostNotFound):
                return 1
            case .unreachable:
                return 0
            }
        }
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

    private struct ServerListenerEntry {
        weak var listener: RexServerListener?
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
    let host: RexHostID
    private let candidates: [RexEndpoint]
    private let themeBaselinesKey: String
    private let logger = Logger(subsystem: "dev.bybee.k9", category: "rex.control")
    private let limitLock = NSLock()
    private var messageLimit = 65536

    private let stateLock = NSLock()
    private var publishedStatus: RexConnectionStatus
    private var publishedDataEndpoint: RexEndpoint?

    private var preferred: RexEndpoint?
    private var sweep: [RexEndpoint] = []
    private var sweepIndex = 0
    private var sweepWorst: SweepFailure?
    private var sweepUntrustedAddresses: Set<String> = []
    private var tlsWelcomedHosts: Set<String> = []
    private var sweepDeadline: DispatchWorkItem?
    private var currentEndpoint: RexEndpoint?
    private var reconnectTokenEndpoint: RexEndpoint?
    private var welcomedAt: DispatchTime?
    private var linkRefCount = 0
    private var sessionEventsRefCount = 0
    private var attachAllActive = false
    private var attachAllPending = false
    private var attachAllAgain = false
    private var heldServerEvents: [(seq: Int, event: RexServerEvent)] = []
    private var serverListeners: [ObjectIdentifier: ServerListenerEntry] = [:]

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
    private var themeBaselines: [ThemeKey: ThemeBaseline]
    private var themeSent: [ThemeKey: String] = [:]
    private var storesBaselines = true

    init(host: RexHostID = .local, candidates: [RexEndpoint] = [RexEndpoint.local()]) {
        self.host = host
        self.candidates = candidates
        let baselinesKey = host.remoteId.map { Self.themeBaselinesDefaultsKey + "." + $0 } ?? Self.themeBaselinesDefaultsKey
        themeBaselinesKey = baselinesKey
        themeBaselines = Self.loadThemeBaselines(key: baselinesKey)
        let localEndpoint = host.isLocal ? candidates.first : nil
        preferred = localEndpoint
        publishedDataEndpoint = localEndpoint
        publishedStatus = candidates.isEmpty ? .unsupported : .idle
    }

    var maxMessageBytes: Int {
        limitLock.lock()
        defer { limitLock.unlock() }
        return messageLimit
    }

    var status: RexConnectionStatus {
        stateLock.lock()
        defer { stateLock.unlock() }
        return publishedStatus
    }

    var dataEndpoint: RexEndpoint? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return publishedDataEndpoint
    }

    func allowAutostart() {
        guard host.isLocal else { return }
        queue.async {
            self.autostartAllowed = true
            self.resetParked()
            if self.link == .waitingToReconnect, !self.autostartRunning {
                self.reconnectWork?.cancel()
                self.reconnectWork = nil
                self.reconnectAttempt = 0
                self.scheduleReconnectOrIdle()
            }
        }
    }

    func retryNow() {
        queue.async {
            self.resetParked()
            guard !self.host.isLocal, !self.restartSweepIfWaiting() else { return }
            if self.link == .idle, self.hasDemand {
                self.connectNow()
            }
        }
    }

    func verifyLink() {
        guard !host.isLocal else { return }
        queue.async {
            guard self.link == .open, self.welcomed, let socket = self.socket else {
                self.restartSweepIfWaiting()
                return
            }
            let generation = self.socketGeneration
            socket.ping(timeout: 3) {
                guard generation == self.socketGeneration else { return }
                self.logger.error("rex control wake check timed out")
                self.socket?.abort()
                self.reconnectToken = nil
                self.reconnectTokenEndpoint = nil
                self.handleLinkEnded(code: nil, reason: "wake check", generation: generation)
            }
        }
    }

    func retire(removingStoredState: Bool) {
        themeLock.lock()
        storesBaselines = false
        if removingStoredState {
            UserDefaults.standard.removeObject(forKey: themeBaselinesKey)
        }
        themeLock.unlock()
        queue.asyncAfter(deadline: .now() + 3) {
            self.shutDown(completion: nil)
            self.publishStatus(self.restingStatus)
        }
    }

    func addServerListener(_ listener: RexServerListener) {
        queue.async {
            self.serverListeners[ObjectIdentifier(listener)] = ServerListenerEntry(listener: listener)
            listener.rexServer(.statusChanged(self.status))
            if self.link == .open, self.welcomed {
                listener.rexServer(.linkUp)
            }
        }
    }

    func removeServerListener(_ listener: RexServerListener) {
        let key = ObjectIdentifier(listener)
        queue.async {
            self.serverListeners.removeValue(forKey: key)
        }
    }

    func retainLink() {
        queue.async {
            self.linkRefCount += 1
            self.idleCloseWork?.cancel()
            self.idleCloseWork = nil
            self.connectIfNeeded()
        }
    }

    func releaseLink() {
        queue.async {
            self.linkRefCount = max(0, self.linkRefCount - 1)
            self.scheduleIdleCloseIfUnused()
        }
    }

    func retainSessionEvents() {
        queue.async {
            self.sessionEventsRefCount += 1
            self.idleCloseWork?.cancel()
            self.idleCloseWork = nil
            if self.link == .open, self.welcomed {
                self.sendAttachAll()
            } else {
                self.connectIfNeeded()
            }
        }
    }

    func releaseSessionEvents() {
        queue.async {
            self.sessionEventsRefCount = max(0, self.sessionEventsRefCount - 1)
            self.scheduleIdleCloseIfUnused()
        }
    }

    func refreshSessionList() {
        queue.async {
            guard self.sessionEventsRefCount > 0, self.link == .open, self.welcomed else { return }
            self.sendAttachAll()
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

    func fetchSessionViewUnattached(sessionId: String) async throws -> [String: Any] {
        let response = try await callAsync("session.view", ["session_id": sessionId])
        return response.object
    }

    func hostsList() async throws -> RexHostsList {
        let response = try await callAsync("hosts.list", [:])
        let object = response.object
        var seenIds: Set<String> = []
        let hosts = (object["hosts"] as? [[String: Any]] ?? [])
            .compactMap { RexHostRecord($0) }
            .filter { seenIds.insert($0.id).inserted }
        return RexHostsList(hosts: hosts, hash: object["hash"] as? String ?? "")
    }

    func serverStatus() async throws -> RexServerStatus {
        let response = try await callAsync("server.status", [:])
        let object = response.object
        guard let instanceId = object["instance_id"] as? String, !instanceId.isEmpty else {
            throw RexCallError(kind: .invalidResponse, message: "missing instance_id in server.status response")
        }
        let hostId = object["host_id"] as? String ?? ""
        return RexServerStatus(hostId: hostId.isEmpty ? nil : hostId, instanceId: instanceId)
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
        expandsTilde: Bool,
        size: RexGrid? = nil,
        theme: [String: Any]? = nil
    ) -> [String: Any] {
        var blockSpec: [String: Any] = [
            "flavor": "com.superlogical.terminal.shell",
        ]
        var options: [String: Any] = [:]
        if let normalizedCwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(cwd, expandsTilde: expandsTilde) {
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
        let blockSpec = Self.shellBlockSpec(cwd: cwd, expandsTilde: host.isLocal, size: size, theme: theme)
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
        let blockSpec = Self.shellBlockSpec(cwd: cwd, expandsTilde: host.isLocal, size: size, theme: theme)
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
        if let normalizedCwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(cwd, expandsTilde: host.isLocal) {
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

    @discardableResult
    func setWindowLabel(sessionId: String, windowId: String, label: String) async throws -> Int {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "window_id": windowId,
            "label": label,
        ]
        let response = try await callAttachedAsync(sessionId, "session.set_window_label", payload)
        return RexJSON.int(response.object["revision"]) ?? 0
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
        return K9TerminalPathNormalizer.normalizeWorkingDirectory(response.object["pwd"] as? String, expandsTilde: host.isLocal)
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
               let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(foreground["cwd"] as? String, expandsTilde: host.isLocal)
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
                if let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(ancestor["cwd"] as? String, expandsTilde: host.isLocal) {
                    return cwd
                }
            }
        }
        if let child = object["child"] as? [String: Any],
           let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(child["cwd"] as? String, expandsTilde: host.isLocal)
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
            self.shutDown {
                group.leave()
            }
        }
    }

    private func shutDown(completion: (() -> Void)?) {
        link = .shutDown
        cancelTimers()
        failAllCalls(RexCallError(kind: .connectionLost, message: "shutting down"))
        guard let socket else {
            completion?()
            return
        }
        self.socket = nil
        socketGeneration += 1
        socket.close(code: 1000, timeout: 0.4, completion: completion)
    }

    private var restingStatus: RexConnectionStatus {
        candidates.isEmpty ? .unsupported : .idle
    }

    private var isStatusUnreachable: Bool {
        if case .unreachable = status { return true }
        return false
    }

    private func publishStatus(_ next: RexConnectionStatus) {
        stateLock.lock()
        let changed = publishedStatus != next
        publishedStatus = next
        stateLock.unlock()
        if changed {
            deliverServer(.statusChanged(next))
        }
    }

    private func connectIfNeeded() {
        if link == .idle {
            connectNow()
        }
    }

    private func resetParked() {
        guard link == .incompatible || link == .denied else { return }
        link = .idle
        downAnnounced = false
        reconnectToken = nil
        reconnectTokenEndpoint = nil
        if !host.isLocal {
            reconnectAttempt = 0
        }
        publishStatus(restingStatus)
    }

    @discardableResult
    private func restartSweepIfWaiting() -> Bool {
        if link == .connecting, !welcomed, isStatusUnreachable {
            socketGeneration += 1
            socket?.abort()
            socket = nil
            welcomeTimer?.cancel()
            welcomeTimer = nil
            link = .waitingToReconnect
        }
        guard link == .waitingToReconnect else { return false }
        reconnectWork?.cancel()
        reconnectWork = nil
        reconnectAttempt = 0
        clearSweepState()
        publishStatus(.connecting)
        connectNow()
        return true
    }

    private func announceDown() {
        guard !downAnnounced else { return }
        downAnnounced = true
        broadcast(.linkDown)
    }

    private func clearSweepState() {
        sweep = []
        sweepIndex = 0
        sweepWorst = nil
        sweepUntrustedAddresses = []
        sweepDeadline?.cancel()
        sweepDeadline = nil
    }

    private func recordSweepFailure(_ failure: SweepFailure) {
        if let worst = sweepWorst, worst.rank >= failure.rank {
            return
        }
        sweepWorst = failure
    }

    private func armSweepDeadline() {
        sweepDeadline?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.sweep.isEmpty, !self.welcomed else { return }
            self.sweepDeadline = nil
            var reason = RexUnreachableReason.noAnswer
            if case .unreachable(let worst) = self.sweepWorst {
                reason = worst
            }
            self.announceDown()
            self.failWaitingWork(RexCallError(kind: .notConnected, message: "Rex host did not answer in time"))
            self.publishStatus(.unreachable(reason))
        }
        sweepDeadline = work
        queue.asyncAfter(deadline: .now() + Self.sweepDeadlineSeconds, execute: work)
    }

    private func connectNow() {
        guard link == .idle || link == .waitingToReconnect else { return }
        guard !candidates.isEmpty else {
            failWaitingWork(RexCallError(kind: .notConnected, message: "Rex host has no supported address"))
            return
        }
        reconnectWork?.cancel()
        reconnectWork = nil
        if sweepIndex >= sweep.count {
            let usable = candidates.filter { !isDowngrade($0) }
            let ordered = (preferred.map { [$0] } ?? []) + usable.filter { $0 != preferred }
            sweep = ordered.isEmpty ? candidates : ordered
            sweepIndex = 0
            sweepWorst = nil
            sweepUntrustedAddresses = []
            if !host.isLocal, !isStatusUnreachable {
                armSweepDeadline()
            }
        }
        let endpoint = sweep[sweepIndex]
        currentEndpoint = endpoint
        if status == .idle {
            publishStatus(.connecting)
        }
        link = .connecting
        welcomed = false
        closingIntentionally = false
        socketGeneration += 1
        let generation = socketGeneration
        let webSocket = RexWebSocket(
            endpoint: endpoint,
            path: "/api/control",
            subprotocol: "rex.control.v1",
            queue: queue,
            maximumMessageSize: 16 << 20
        )
        socket = webSocket
        webSocket.open(timeout: Self.openTimeoutSeconds, onEvent: { [weak self] event in
            self?.handleSocketEvent(event, generation: generation)
        }, completion: { [weak self] result in
            self?.handleOpen(result, socket: webSocket, generation: generation)
        })
    }

    private func isDowngrade(_ endpoint: RexEndpoint) -> Bool {
        guard endpoint.isPlainTCP, let host = endpoint.tcpHost else { return false }
        return tlsWelcomedHosts.contains(host)
    }

    private func isRefusedAfterUntrustedCertificate(_ endpoint: RexEndpoint) -> Bool {
        guard endpoint.isPlainTCP, let address = endpoint.tcpAddress else { return false }
        return sweepUntrustedAddresses.contains(address)
    }

    private func hasTLSCandidate(forHostOf endpoint: RexEndpoint) -> Bool {
        guard let host = endpoint.tcpHost else { return false }
        return candidates.contains { $0.usesTLS && $0.tcpHost == host }
    }

    private func advanceSweep() {
        sweepIndex += 1
        while sweepIndex < sweep.count, isRefusedAfterUntrustedCertificate(sweep[sweepIndex]) {
            sweepIndex += 1
        }
        if sweepIndex < sweep.count {
            connectNow()
        } else {
            finishFailedSweep()
        }
    }

    private func finishFailedSweep() {
        let worst = sweepWorst
        clearSweepState()
        announceDown()
        failWaitingWork(RexCallError(kind: .notConnected, message: "Rex host is unreachable"))
        if worst == .denied {
            link = .denied
            cancelTimers()
            publishStatus(.denied)
            return
        }
        var reason = RexUnreachableReason.noAnswer
        if case .unreachable(let worstReason) = worst {
            reason = worstReason
        }
        publishStatus(.unreachable(reason))
        reconnectAttempt = max(reconnectAttempt, 1)
        link = .waitingToReconnect
        scheduleReconnectOrIdle()
    }

    private func failWaitingWork(_ error: RexCallError) {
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
            guard host.isLocal else {
                if error.isCertificateFailure, let address = currentEndpoint?.tcpAddress {
                    sweepUntrustedAddresses.insert(address)
                }
                recordSweepFailure(SweepFailure(error))
                advanceSweep()
                return
            }
            publishStatus(.unreachable(.noAnswer))
            clearSweepState()
            if error == .socketUnavailable, hasActiveDemand, autostartAllowed, !autostartRunning {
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
        if let reconnectToken, reconnectTokenEndpoint == currentEndpoint {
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
            reconnectTokenEndpoint = currentEndpoint
        }
        if let limits = object["limits"] as? [String: Any], let limit = RexJSON.int(limits["max_message_bytes"]), limit > 0 {
            limitLock.lock()
            messageLimit = limit
            limitLock.unlock()
        }
        if !resumed || newClientId != clientId || clientEpoch == 0 {
            clientEpoch += 1
            attachAllActive = false
            resetThemeRequests(epoch: clientEpoch)
        }
        clientId = newClientId
        welcomed = true
        downAnnounced = false
        link = .open
        if let endpoint = currentEndpoint, endpoint.usesTLS, let host = endpoint.tcpHost {
            tlsWelcomedHosts.insert(host)
        }
        if let endpoint = currentEndpoint, endpoint.isPlainTCP, hasTLSCandidate(forHostOf: endpoint) {
            preferred = nil
        } else {
            preferred = currentEndpoint
        }
        stateLock.lock()
        publishedDataEndpoint = currentEndpoint
        stateLock.unlock()
        clearSweepState()
        publishStatus(.online)
        if host.isLocal {
            reconnectAttempt = 0
        } else {
            welcomedAt = .now()
        }
        for key in owners.keys {
            owners[key] = [:]
        }
        schedulePing(generation: generation)
        broadcast(.linkUp(clientEpoch: clientEpoch))
        deliverServer(.linkUp)
        flushQueuedCalls()
        if sessionEventsRefCount > 0 {
            sendAttachAll()
        }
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
        clearSweepState()
        socketGeneration += 1
        socket?.close(code: 1000, timeout: 0.5)
        socket = nil
        publishStatus(.incompatible)
        failAllCalls(RexCallError(kind: .incompatible, message: "incompatible Rex server"))
        broadcast(.incompatible)
    }

    private func handleLinkEnded(code: UInt16?, reason: String, generation: Int) {
        guard generation == socketGeneration else { return }
        socketGeneration += 1
        socket = nil
        let wasWelcomed = welcomed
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
        if !host.isLocal {
            guard wasWelcomed else {
                recordSweepFailure(.unreachable(reason == "no welcome" ? .noAnswer : .notRex))
                link = .waitingToReconnect
                advanceSweep()
                return
            }
            clearSweepState()
            if let welcomedAt, DispatchTime.now() >= welcomedAt + Self.stableLinkSeconds {
                reconnectAttempt = 0
            }
            if reconnectAttempt > 0 {
                failWaitingWork(RexCallError(kind: .notConnected, message: "Rex host connection was lost"))
                publishStatus(.unreachable(.noAnswer))
            }
        }
        link = .waitingToReconnect
        scheduleReconnectOrIdle()
    }

    private var hasActiveDemand: Bool {
        attachments.values.contains { $0.refCount > 0 } || !queued.isEmpty || sessionEventsRefCount > 0
    }

    private var hasDemand: Bool {
        hasActiveDemand || linkRefCount > 0
    }

    private func scheduleReconnectOrIdle() {
        guard hasDemand else {
            becomeIdle()
            return
        }
        let delay: TimeInterval
        if reconnectAttempt == 0 {
            delay = 0
        } else if host.isLocal {
            delay = min(5, 0.25 * pow(2, Double(reconnectAttempt - 1)))
        } else {
            delay = min(30, 2 * pow(2, Double(reconnectAttempt - 1)))
        }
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
        clearSweepState()
        publishStatus(restingStatus)
        failWaitingWork(RexCallError(kind: .notConnected, message: "Rex control connection is idle"))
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
        reconnectTokenEndpoint = nil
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
        sweepDeadline?.cancel()
        sweepDeadline = nil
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
        guard link != .denied else {
            completion(.failure(RexCallError(kind: .notConnected, message: "access denied")))
            return
        }
        guard link != .shutDown else {
            completion(.failure(RexCallError(kind: .notConnected, message: "Rex control connection unavailable")))
            return
        }
        guard !candidates.isEmpty else {
            completion(.failure(RexCallError(kind: .notConnected, message: "Rex host has no supported address")))
            return
        }
        guard host.isLocal || !isStatusUnreachable else {
            completion(.failure(RexCallError(kind: .notConnected, message: "Rex host is unreachable")))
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
                if case .failure(let error) = result, retryOnConflict,
                   error.isConflict || (method == "session.own_block" && self.attachAllActive && error.code == "bad_request")
                {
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
                let detail = self.host.isLocal ? error.message : error.logLabel
                self.logger.error("rex set_theme failed: \(detail, privacy: .public)")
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
        guard storesBaselines else { return }
        let defaults = UserDefaults.standard
        guard !themeBaselines.isEmpty else {
            defaults.removeObject(forKey: themeBaselinesKey)
            return
        }
        guard let data = try? JSONEncoder().encode(Array(themeBaselines.values)) else { return }
        defaults.set(data, forKey: themeBaselinesKey)
    }

    private static func loadThemeBaselines(key: String) -> [ThemeKey: ThemeBaseline] {
        guard let data = UserDefaults.standard.data(forKey: key),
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
                emitServer(.sessionDestroyed(sessionId: sessionId), seq: seq)
            }
        default:
            handleServerEvent(type, fields: fields, seq: seq)
        }
    }

    private func handleServerEvent(_ type: String, fields: [String: Any], seq: Int) {
        guard !serverListeners.isEmpty else { return }
        switch type {
        case "session_created":
            guard let session = fields["session"] as? [String: Any],
                  let sessionId = session["session_id"] as? String, !sessionId.isEmpty
            else { return }
            let summary = RexSessionSummary(sessionId: sessionId, label: session["label"] as? String ?? "")
            emitServer(.sessionCreated(summary), seq: seq)
        case "session_moved":
            guard let sessionId = fields["session_id"] as? String else { return }
            emitServer(
                .sessionMoved(sessionId: sessionId, beforeSessionId: fields["before_session_id"] as? String),
                seq: seq
            )
        case "hosts_changed":
            emitServer(.hostsChanged(hash: fields["hash"] as? String ?? ""), seq: seq)
        case "event_dropped":
            guard let eventType = fields["event_type"] as? String else { return }
            emitServer(.eventDropped(eventType: eventType, sessionId: fields["session_id"] as? String), seq: seq)
        default:
            break
        }
    }

    private func emitServer(_ event: RexServerEvent, seq: Int) {
        guard !serverListeners.isEmpty else { return }
        if attachAllPending {
            switch event {
            case .sessionCreated, .sessionDestroyed, .sessionMoved, .sessionLabelChanged:
                heldServerEvents.append((seq: seq, event: event))
                return
            default:
                break
            }
        }
        deliverServer(event)
    }

    private func deliverServer(_ event: RexServerEvent) {
        for (key, entry) in serverListeners {
            guard let listener = entry.listener else {
                serverListeners.removeValue(forKey: key)
                continue
            }
            listener.rexServer(event)
        }
    }

    private func sendAttachAll() {
        guard !attachAllPending else {
            attachAllAgain = true
            return
        }
        attachAllPending = true
        attachAllAgain = false
        attachAllActive = true
        heldServerEvents = []
        enqueueCall("session.attach_all", ["event_scope": "session"]) { [weak self] result in
            self?.finishAttachAll(result)
        }
    }

    private func finishAttachAll(_ result: Result<RexResponse, RexCallError>) {
        let held = heldServerEvents
        heldServerEvents = []
        attachAllPending = false
        switch result {
        case .success(let response):
            let sessions = (response.object["sessions"] as? [[String: Any]] ?? []).compactMap { entry -> RexSessionSummary? in
                guard let sessionId = entry["session_id"] as? String, !sessionId.isEmpty else { return nil }
                return RexSessionSummary(sessionId: sessionId, label: entry["label"] as? String ?? "")
            }
            deliverServer(.sessionList(sessions))
            for entry in held where entry.seq > response.seq {
                deliverServer(entry.event)
            }
        case .failure(let error):
            switch error.kind {
            case .connectionLost, .notConnected, .incompatible:
                break
            default:
                logger.error("rex session.attach_all failed: \(error.logLabel, privacy: .public)")
                for entry in held {
                    deliverServer(entry.event)
                }
                deliverServer(.sessionListFailed)
            }
        }
        if attachAllAgain {
            attachAllAgain = false
            if link == .open, welcomed, sessionEventsRefCount > 0 {
                sendAttachAll()
            }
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
            let revision = RexJSON.int(fields["revision"]) ?? 0
            dispatch(.viewChanged(revision: revision), sessionId: sessionId)
            emitServer(.sessionViewChanged(sessionId: sessionId, revision: revision), seq: seq)
        case "session_label_changed":
            guard let label = fields["label"] as? String else { return }
            emitServer(.sessionLabelChanged(sessionId: sessionId, label: label), seq: seq)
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
