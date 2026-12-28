import AppKit
import Combine
import Foundation
import GhosttyTerminal
import Observation

public enum K9TerminalTabKind: Hashable, Sendable {
    case rex(host: RexHostID, sessionId: String, sessionLabel: String, windowId: String, blockId: String)
    case localShell(id: String, workingDirectory: String)

    private static let hostIdAllowedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._"
    )

    public var id: String {
        switch self {
        case .rex(let host, let sessionId, _, let windowId, _):
            return Self.rexTabId(host: host, sessionId: sessionId, windowId: windowId)
        case .localShell(let id, _):
            return "local:\(id)"
        }
    }

    public var rexHost: RexHostID? {
        if case .rex(let host, _, _, _, _) = self {
            return host
        }
        return nil
    }

    static func rexTabId(host: RexHostID = .local, sessionId: String, windowId: String) -> String {
        rexTabIdPrefix(host: host) + "\(sessionId):\(windowId)"
    }

    static func rexTabIdPrefix(host: RexHostID) -> String {
        switch host {
        case .local:
            return "rex:"
        case .remote(let id):
            let encoded = id.addingPercentEncoding(withAllowedCharacters: hostIdAllowedCharacters) ?? ""
            return "rex@\(encoded):"
        }
    }

    static func rexHost(ofTabId tabId: String) -> RexHostID? {
        if tabId.hasPrefix("rex:") {
            return .local
        }
        guard tabId.hasPrefix("rex@") else { return nil }
        let rest = tabId.dropFirst(4)
        guard let end = rest.firstIndex(of: ":"),
              let decoded = String(rest[..<end]).removingPercentEncoding,
              !decoded.isEmpty
        else {
            return nil
        }
        return .remote(decoded)
    }

    public var isRex: Bool {
        if case .rex = self { return true }
        return false
    }

    public var isLocalShell: Bool {
        if case .localShell = self { return true }
        return false
    }

    public var rexSessionId: String? {
        if case .rex(_, let sessionId, _, _, _) = self {
            return sessionId
        }
        return nil
    }

    public var rexWindowId: String? {
        if case .rex(_, _, _, let windowId, _) = self {
            return windowId
        }
        return nil
    }
}

public struct K9RunningTerminalAgentInfo: Equatable, Sendable {
    public let agentName: String
    public let isActivelyWorking: Bool
    public let statusMessage: String?
    public let isMultiPane: Bool
}

public struct K9TerminalDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: K9TerminalTabKind
    public let title: String
    public let subtitle: String
    public let sessionLabel: String
    public let matchedTaskId: String?
    public let isK9Session: Bool
    public let customTitle: String?

    public init(
        kind: K9TerminalTabKind,
        title: String,
        subtitle: String,
        sessionLabel: String,
        matchedTaskId: String? = nil,
        isK9Session: Bool = false,
        customTitle: String? = nil
    ) {
        self.id = kind.id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.sessionLabel = sessionLabel
        self.matchedTaskId = matchedTaskId
        self.isK9Session = isK9Session
        self.customTitle = customTitle
    }
}

extension K9TerminalDescriptor {
    public var host: RexHostID? {
        kind.rexHost
    }

    public var isRemote: Bool {
        if case .remote = kind.rexHost {
            return true
        }
        return false
    }
}

public enum K9RemoteHostPhase: Equatable, Sendable {
    case connecting
    case sessions
    case empty
    case unreachable(RexUnreachableReason)
    case denied
    case incompatible
    case unsupported
}

public struct K9RemoteHostSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let symbolName: String
    public let phase: K9RemoteHostPhase
    public let isCollapsed: Bool

    public var host: RexHostID {
        .remote(id)
    }

    public var canCreateSession: Bool {
        switch phase {
        case .connecting, .sessions, .empty:
            return true
        case .unreachable, .denied, .incompatible, .unsupported:
            return false
        }
    }
}

public enum RexCLIRunner {
    private static let rexBundleIdentifier = "com.superlogical.rex"

    public static func resolveRexExecutable(searchPath: String?) -> String? {
        var candidates = [
            "\(NSHomeDirectory())/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
        ]
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rexBundleIdentifier) {
            candidates.append(appURL.appendingPathComponent("Contents/Helpers/Rex Server.rex/Contents/MacOS/rex").path)
        }
        candidates += (searchPath ?? "").split(separator: ":").map { "\($0)/rex" }
        candidates += [
            "/opt/homebrew/bin/rex",
            "/usr/local/bin/rex"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func run(
        _ subargs: [String],
        timeoutSeconds: TimeInterval = 8.0
    ) async -> (exitCode: Int32, stdout: Data, stderr: String) {
        let environment = await K9SocketClient.processEnvironment(k9Home: K9SocketClient.resolveK9HomeURL())
        guard let rexPath = resolveRexExecutable(searchPath: environment["PATH"]) else {
            return (-1, Data(), String(localized: "Couldn't find the rex command. Install Rex and open it once."))
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: rexPath)
                process.arguments = subargs
                process.environment = environment

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                let group = DispatchGroup()
                var outData = Data()
                var errData = Data()

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: (-1, Data(), error.localizedDescription))
                    return
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                let deadline = DispatchTime.now() + timeoutSeconds
                let done = DispatchSemaphore(value: 0)
                DispatchQueue.global(qos: .utility).async {
                    process.waitUntilExit()
                    done.signal()
                }
                if done.wait(timeout: deadline) == .timedOut {
                    process.terminate()
                }
                _ = group.wait(timeout: .now() + 1.0)

                let stderrText = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: (process.terminationStatus, outData, stderrText))
            }
        }
    }

    public static func closeWindow(sessionId: String, windowId: String) async -> Bool {
        let res = await run(["window", "close", "-s", sessionId, windowId], timeoutSeconds: 6.0)
        return res.exitCode == 0
    }
}

private final class RexStreamRelay: @unchecked Sendable {
    private let lock = NSLock()
    private weak var session: K9TerminalSession?

    func bind(_ session: K9TerminalSession) {
        lock.lock()
        self.session = session
        lock.unlock()
    }

    func deliver(_ status: RexStreamStatus) {
        let session = currentSession()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                session?.apply(status)
            }
        }
    }

    func surfaceDidReportResize(_ viewport: InMemoryTerminalViewport) {
        let session = currentSession()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                session?.surfaceDidApplyViewport(viewport)
            }
        }
    }

    func quietResyncDue(mark: UInt64) {
        let session = currentSession()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                session?.quietResyncDue(mark: mark)
            }
        }
    }

    func confirmQuietResync(_ completion: @escaping @Sendable (Bool) -> Void) {
        let session = currentSession()
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                completion(session?.canApplyQuietResync ?? false)
            }
        }
    }

    private func currentSession() -> K9TerminalSession? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }
}

final class K9TerminalView: TerminalView {
    var onAttachToWindow: (@MainActor () -> Void)?
    var onMouseDownFocus: (@MainActor () -> Void)?
    var onUserScroll: (@MainActor (NSEvent) -> Void)?
    var onExplicitScrollNavigation: (@MainActor () -> Void)?
    var onNonNavigationInput: (@MainActor () -> Void)?
    var onPointerDragChanged: (@MainActor (Bool) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let onAttachToWindow else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                onAttachToWindow()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDownFocus?()
        onPointerDragChanged?(false)
        if event.modifierFlags.contains(.command), !isMouseCaptured {
            sendMousePos(x: -1, y: -1, modifiers: [])
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        onPointerDragChanged?(true)
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        onPointerDragChanged?(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        onMouseDownFocus?()
        super.rightMouseDown(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        onMouseDownFocus?()
        super.otherMouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onUserScroll?(event)
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if Self.isExplicitScrollNavigationEvent(event) {
            onExplicitScrollNavigation?()
        } else {
            onNonNavigationInput?()
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if Self.isExplicitScrollNavigationEvent(event) {
            onExplicitScrollNavigation?()
        } else if event.type == .keyDown {
            onNonNavigationInput?()
        }
        return super.performKeyEquivalent(with: event)
    }

    override func paste(_ sender: Any?) {
        onNonNavigationInput?()
        super.paste(sender)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        onNonNavigationInput?()
        super.insertText(string, replacementRange: replacementRange)
    }

    private static func isExplicitScrollNavigationEvent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
        switch event.keyCode {
        case 115, 116, 119, 121:
            return modifiers.contains(.shift) || modifiers.contains(.command)
        case 125, 126:
            return modifiers.contains(.command)
        default:
            return false
        }
    }
}

@MainActor
public final class K9TerminalSession: ObservableObject, Identifiable {
    private struct DemoReplay {
        let terminal: InMemoryTerminalSession
        let bytes: Data
    }

    private struct GridDimensions: Equatable {
        let columns: Int
        let rows: Int
    }

    private static let demoReplayPrelude = "\u{1B}c"
    private static let appliedGridFallbackMilliseconds = 180
    private static let userScrollGraceSeconds: TimeInterval = 0.45
    private static let userScrollGestureCapSeconds: TimeInterval = 1.0
    private static let manualResyncGraceSeconds: TimeInterval = 2.0

    public let id: String
    public let kind: K9TerminalTabKind
    public let viewState: TerminalViewState
    public var onMouseDownFocus: (@MainActor () -> Void)?

    @Published public private(set) var lastError: String?
    @Published public private(set) var retriesAutomatically: Bool = false
    @Published public private(set) var isConnected: Bool = false
    @Published public private(set) var hasExited: Bool = false
    @Published public private(set) var isSizeControlledElsewhere: Bool = false
    @Published public private(set) var resolvedBlockId: String?

    public func paneState(isAwaitingInput: Bool, isRunning: Bool) -> K9TerminalPaneState {
        if lastError != nil {
            return retriesAutomatically ? .connecting : .failed
        }
        if isAwaitingInput {
            return .awaitingInput
        }
        if hasExited {
            return .exited
        }
        if isSizeControlledElsewhere {
            return .controlledElsewhere
        }
        return isConnected || isRunning ? .connected : .connecting
    }

    private let stream: RexTerminalStream?
    private let demoReplay: DemoReplay?
    private var demoGrid: RexGrid?
    private var streamStarted = false
    private var targetGrid: RexGrid?
    private var appliedGridDimensions: GridDimensions?
    private var pendingSurfaceReseed = false
    private var appliedGridFallbackTask: Task<Void, Never>?
    private var surfaceSizeObservation: AnyCancellable?
    private var scrollbarObservation: AnyCancellable?
    private var lastScrollbar: TerminalScrollbar?
    private var isUserScrollingGestureActive = false
    private var lastUserScrollAt: TimeInterval = 0
    private var isUserScrollingDownActive = false
    private var lastUserScrollDownAt: TimeInterval = 0
    private var lastExplicitScrollNavigationAt: TimeInterval = 0
    private var isPointerDragging = false
    private var lastPointerDragAt: TimeInterval = 0
    private var lastSurfaceResizeAt: TimeInterval = 0
    private var lastManualResyncAt: TimeInterval = 0
    private weak var knownSurface: TerminalSurface?
    private var hasKnownSurface = false
    private var appearance: K9TerminalAppearance
    private var lastRexTheme: RexTerminalTheme?
    private var prefersDarkColors: Bool
    private var remoteTheme: RexTerminalTheme?
    private var reportedRexTheme: RexTerminalTheme?
    private let onRexTheme: (@MainActor (RexTerminalTheme) -> Void)?
    private let allowsLocalFiles: Bool

    init(
        kind: K9TerminalTabKind,
        paneId: String? = nil,
        pinToBlock: Bool = false,
        appearance: K9TerminalAppearance,
        lastRexTheme: RexTerminalTheme?,
        prefersDarkColors: Bool,
        control: RexControlClient,
        onRexTheme: (@MainActor (RexTerminalTheme) -> Void)? = nil,
        onLocalExit: (@MainActor () -> Void)? = nil
    ) {
        self.id = paneId ?? kind.id
        self.kind = kind
        self.appearance = appearance
        self.lastRexTheme = lastRexTheme
        self.prefersDarkColors = prefersDarkColors
        self.onRexTheme = onRexTheme
        let allowsLocalFiles = kind.rexHost?.isLocal ?? true
        self.allowsLocalFiles = allowsLocalFiles

        if case .rex(_, _, _, _, let blockId) = kind, !blockId.isEmpty {
            self.resolvedBlockId = blockId
        } else {
            self.resolvedBlockId = nil
        }

        let state = TerminalViewState(
            configSource: .none,
            theme: Self.terminalTheme(appearance: appearance, remoteTheme: nil, lastRexTheme: lastRexTheme),
            terminalConfiguration: appearance.terminalConfiguration()
        )
        state.onOpenURL = { url, kind in
            Self.openTerminalURL(url, kind: kind, allowsLocalFiles: allowsLocalFiles)
        }
        self.viewState = state

        switch kind {
        case .rex(_, _, _, let windowId, _) where K9DemoMode.isEnabled:
            let relay = RexStreamRelay()
            let terminal = InMemoryTerminalSession(
                write: { _ in },
                resize: { viewport in
                    relay.surfaceDidReportResize(viewport)
                },
                suppressesPixelOnlyResizes: true
            )
            var replay = Data(Self.demoReplayPrelude.utf8)
            replay.append(K9DemoMode.rexReplay(windowId: windowId) ?? Data())
            self.stream = nil
            self.demoReplay = DemoReplay(terminal: terminal, bytes: replay)
            self.isConnected = true
            attachRexSurface(terminal: terminal, relay: relay)

        case .rex(_, let sessionId, _, let windowId, let blockId):
            let relay = RexStreamRelay()
            let stream = RexTerminalStream(
                sessionId: sessionId,
                windowId: windowId,
                blockId: blockId,
                pinToBlock: pinToBlock,
                control: control,
                statusHandler: { status in
                    relay.deliver(status)
                }
            )
            let terminal = InMemoryTerminalSession(
                write: { [weak stream] data in
                    stream?.enqueueInput(data)
                },
                resize: { viewport in
                    relay.surfaceDidReportResize(viewport)
                },
                suppressesPixelOnlyResizes: true
            )
            stream.attach(terminal: terminal)
            stream.setQuietResyncHandler { mark in
                relay.quietResyncDue(mark: mark)
            }
            stream.setQuietResyncConfirmHandler { completion in
                relay.confirmQuietResync(completion)
            }
            stream.setThemeRequest(appearance.requestedColors(dark: prefersDarkColors))
            self.stream = stream
            self.demoReplay = nil
            attachRexSurface(terminal: terminal, relay: relay)

        case .localShell(_, let workingDirectory):
            self.stream = nil
            self.demoReplay = nil
            self.isConnected = true
            state.configuration = TerminalSurfaceOptions(
                backend: .exec,
                workingDirectory: workingDirectory,
                envVars: ["TERM_PROGRAM": "K9"],
                context: .window,
                scrollBehavior: .restsAnywhere
            )
            state.makePlatformView = { [weak self] in
                self?.makeTerminalView(includeAttachHook: false) ?? K9TerminalView(frame: .zero)
            }
            observeScrollState(includeRexResize: false)
            state.onClose = { [weak self] _ in
                Task { @MainActor in
                    self?.hasExited = true
                    onLocalExit?()
                }
            }
        }
    }

    private func attachRexSurface(terminal: InMemoryTerminalSession, relay: RexStreamRelay) {
        viewState.configuration = TerminalSurfaceOptions(
            backend: .inMemory(terminal),
            context: .window,
            resizeThrottleMilliseconds: 60,
            scrollBehavior: .restsAnywhere
        )
        relay.bind(self)
        viewState.makePlatformView = { [weak self] in
            self?.makeTerminalView(includeAttachHook: true) ?? K9TerminalView(frame: .zero)
        }
        observeScrollState(includeRexResize: true)
    }

    private func makeTerminalView(includeAttachHook: Bool) -> K9TerminalView {
        let view = K9TerminalView(frame: .zero)
        view.acceptsFileDrops = allowsLocalFiles
        if includeAttachHook {
            view.onAttachToWindow = { [weak self] in
                self?.checkSurfaceIdentity()
            }
        }
        view.onMouseDownFocus = { [weak self] in
            self?.onMouseDownFocus?()
        }
        view.onUserScroll = { [weak self] event in
            self?.noteUserScroll(event)
        }
        view.onExplicitScrollNavigation = { [weak self] in
            self?.noteExplicitScrollNavigation()
        }
        view.onNonNavigationInput = { [weak self] in
            self?.noteNonNavigationInput()
        }
        view.onPointerDragChanged = { [weak self] dragging in
            self?.notePointerDragChanged(dragging)
        }
        return view
    }

    private func observeScrollState(includeRexResize: Bool) {
        surfaceSizeObservation = viewState.$surfaceSize.sink { [weak self] size in
            MainActor.assumeIsolated {
                guard let self else { return }
                if size != nil {
                    self.lastSurfaceResizeAt = ProcessInfo.processInfo.systemUptime
                }
                if includeRexResize {
                    self.surfaceSizeDidChange(size)
                }
            }
        }
        scrollbarObservation = viewState.$scrollbar.sink { [weak self] scrollbar in
            MainActor.assumeIsolated {
                self?.handleScrollbarChange(scrollbar)
            }
        }
    }

    func setPinToBlock(_ pinned: Bool) {
        stream?.setPinToBlock(pinned)
    }

    public func apply(appearance: K9TerminalAppearance) {
        self.appearance = appearance
        _ = viewState.setTerminalConfiguration(appearance.terminalConfiguration())
        applyColors()
        stream?.setThemeRequest(appearance.requestedColors(dark: prefersDarkColors))
    }

    func apply(lastRexTheme: RexTerminalTheme?) {
        self.lastRexTheme = lastRexTheme
        applyColors()
    }

    func apply(prefersDarkColors: Bool) {
        guard self.prefersDarkColors != prefersDarkColors else { return }
        self.prefersDarkColors = prefersDarkColors
        stream?.setThemeRequest(appearance.requestedColors(dark: prefersDarkColors))
    }

    private func applyColors() {
        _ = viewState.setTheme(Self.terminalTheme(appearance: appearance, remoteTheme: remoteTheme, lastRexTheme: lastRexTheme))
    }

    private static func terminalTheme(
        appearance: K9TerminalAppearance,
        remoteTheme: RexTerminalTheme?,
        lastRexTheme: RexTerminalTheme?
    ) -> TerminalTheme {
        switch appearance.colorSource {
        case .custom:
            return K9TerminalThemes.customTheme(for: appearance)
        case .rex:
            if let remoteTheme, !remoteTheme.isBuiltIn {
                return remoteTheme.terminalTheme
            }
            if let lastRexTheme, !lastRexTheme.isBuiltIn {
                return lastRexTheme.terminalTheme
            }
            return K9TerminalThemes.builtInTheme
        }
    }

    public func setVisible(_ visible: Bool) {
        viewState.isSurfaceVisible = visible
        stream?.setActive(visible)
    }

    func setAppActive(_ active: Bool) {
        stream?.setAppActive(active)
    }

    public func claimIfNeeded(force: Bool = false) {
        stream?.claimIfNeeded(force: force)
    }

    public func focusTerminal() {
        viewState.requestFocus()
    }

    public func resync() {
        lastManualResyncAt = ProcessInfo.processInfo.systemUptime
        recordSurface()
        stream?.resync()
        feedDemoReplay()
    }

    public func cleanup() {
        cancelAppliedGridFallback()
        surfaceSizeObservation = nil
        scrollbarObservation = nil
        stream?.shutdown()
        viewState.isSurfaceVisible = false
        viewState.attachedPlatformView?.delegate = nil
        viewState.attachedPlatformView?.controller = nil
    }

    func closeForTermination(group: DispatchGroup) {
        stream?.closeForTermination(group: group)
    }

    fileprivate func apply(_ status: RexStreamStatus) {
        if isConnected != status.isLive {
            isConnected = status.isLive
        }
        let message = status.problem.map(Self.message(for:))
        if lastError != message {
            lastError = message
        }
        let retries = status.problem.map { $0 == .serverUnreachable || $0 == .screenLoadFailed } ?? false
        if retriesAutomatically != retries {
            retriesAutomatically = retries
        }
        if hasExited != status.hasExited {
            hasExited = status.hasExited
        }
        if isSizeControlledElsewhere != status.sizeControlledElsewhere {
            isSizeControlledElsewhere = status.sizeControlledElsewhere
        }
        if let blockId = status.resolvedBlockId, !blockId.isEmpty, resolvedBlockId != blockId {
            resolvedBlockId = blockId
        }
        guard let theme = status.theme else { return }
        if remoteTheme != theme {
            remoteTheme = theme
            applyColors()
        }
        if status.themeIsPristine, !theme.isBuiltIn, reportedRexTheme != theme {
            reportedRexTheme = theme
            onRexTheme?(theme)
        }
    }

    fileprivate func checkSurfaceIdentity() {
        guard let current = viewState.surface else { return }
        if hasKnownSurface, knownSurface === current {
            return
        }
        let hadPreviousSurface = hasKnownSurface
        knownSurface = current
        hasKnownSurface = true
        if hadPreviousSurface {
            appliedGridDimensions = nil
            if streamStarted {
                pendingSurfaceReseed = true
            }
            scheduleAppliedGridFallback()
        }
    }

    fileprivate func surfaceDidApplyViewport(_ viewport: InMemoryTerminalViewport) {
        guard stream != nil || demoReplay != nil, viewport.columns > 0, viewport.rows > 0 else { return }
        checkSurfaceIdentity()
        appliedGridDimensions = GridDimensions(columns: Int(viewport.columns), rows: Int(viewport.rows))
        syncAppliedGridIfReady()
    }

    fileprivate func quietResyncDue(mark: UInt64) {
        guard let stream, viewState.isSurfaceVisible else { return }
        if canApplyQuietResync {
            stream.resyncWhileQuiet(mark: mark)
        } else {
            stream.postponeQuietResync(mark: mark)
        }
    }

    fileprivate var canApplyQuietResync: Bool {
        guard viewState.isSurfaceVisible else { return false }
        guard !isUserScrollingRecently else { return false }
        guard isViewportAtBottom else { return false }
        guard viewState.surface?.hasSelection() != true else { return false }
        return true
    }

    private var isViewportAtBottom: Bool {
        guard let scrollbar = viewState.scrollbar else { return true }
        return scrollbar.offset + scrollbar.len >= scrollbar.total
    }

    private var isUserScrollingRecently: Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - lastUserScrollAt
        if isUserScrollingGestureActive, elapsed < Self.userScrollGestureCapSeconds {
            return true
        }
        return elapsed < Self.userScrollGraceSeconds
    }

    private var isUserScrollingDownRecently: Bool {
        let elapsed = ProcessInfo.processInfo.systemUptime - lastUserScrollDownAt
        if isUserScrollingDownActive, elapsed < Self.userScrollGestureCapSeconds {
            return true
        }
        return elapsed < Self.userScrollGraceSeconds
    }

    private var isPointerDraggingRecently: Bool {
        if isPointerDragging, NSEvent.pressedMouseButtons != 0 {
            return true
        }
        return (ProcessInfo.processInfo.systemUptime - lastPointerDragAt) < Self.userScrollGraceSeconds
    }

    private func noteUserScroll(_ event: NSEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        lastUserScrollAt = now
        let activeGesture: NSEvent.Phase = [.mayBegin, .began, .changed, .stationary]
        let activeMomentum: NSEvent.Phase = [.began, .changed]
        let isActive = !event.phase.isDisjoint(with: activeGesture) || !event.momentumPhase.isDisjoint(with: activeMomentum)
        let isEnded = !event.momentumPhase.isDisjoint(with: [.ended, .cancelled])
            || !event.phase.isDisjoint(with: [.ended, .cancelled])
        if isActive {
            isUserScrollingGestureActive = true
        } else if isEnded {
            isUserScrollingGestureActive = false
        }
        if event.scrollingDeltaY < 0 {
            lastUserScrollDownAt = now
            isUserScrollingDownActive = isActive
        } else if event.scrollingDeltaY > 0 {
            isUserScrollingDownActive = false
            lastUserScrollDownAt = 0
        } else if isEnded {
            isUserScrollingDownActive = false
        }
    }

    private func noteExplicitScrollNavigation() {
        lastExplicitScrollNavigationAt = ProcessInfo.processInfo.systemUptime
    }

    private func noteNonNavigationInput() {
        isUserScrollingDownActive = false
        lastUserScrollDownAt = 0
    }

    private func notePointerDragChanged(_ dragging: Bool) {
        isPointerDragging = dragging
        if dragging {
            lastPointerDragAt = ProcessInfo.processInfo.systemUptime
        }
    }

    private func handleScrollbarChange(_ next: TerminalScrollbar?) {
        guard let next else {
            lastScrollbar = nil
            return
        }
        guard let previous = lastScrollbar else {
            lastScrollbar = next
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let recentlyManualResync = (now - lastManualResyncAt) < Self.manualResyncGraceSeconds
        if recentlyManualResync {
            lastScrollbar = next
            return
        }
        let wasScrolledUp = previous.total > previous.len && previous.offset + previous.len < previous.total
        let jumpedToBottom = next.total > next.len && next.offset + next.len >= next.total
        let sameViewportRows = next.len == previous.len
        let recentlyResized = (now - lastSurfaceResizeAt) < Self.userScrollGraceSeconds
        let recentlyNavigated = (now - lastExplicitScrollNavigationAt) < Self.userScrollGraceSeconds
        if wasScrolledUp,
           jumpedToBottom,
           sameViewportRows,
           !isUserScrollingDownRecently,
           !recentlyNavigated,
           !isPointerDraggingRecently,
           !recentlyResized
        {
            let maxOffset = next.total - next.len
            let restoredOffset = min(previous.offset, maxOffset)
            if restoredOffset < maxOffset,
               viewState.scrollToRow(UInt(truncatingIfNeeded: restoredOffset))
            {
                lastScrollbar = TerminalScrollbar(total: next.total, offset: restoredOffset, len: next.len)
                return
            }
        }
        lastScrollbar = next
    }

    private func recordSurface() {
        knownSurface = viewState.surface
        hasKnownSurface = knownSurface != nil
    }

    private func surfaceSizeDidChange(_ size: TerminalGridMetrics?) {
        guard stream != nil || demoReplay != nil, let size, size.columns > 0, size.rows > 0 else { return }
        checkSurfaceIdentity()
        targetGrid = RexGrid(
            columns: Int(size.columns),
            rows: Int(size.rows),
            cellWidth: Int(size.cellWidthPixels),
            cellHeight: Int(size.cellHeightPixels)
        )
        syncAppliedGridIfReady()
    }

    private func syncAppliedGridIfReady() {
        guard let grid = targetGrid else { return }
        guard let applied = appliedGridDimensions,
              applied.columns == grid.columns,
              applied.rows == grid.rows
        else {
            scheduleAppliedGridFallback()
            return
        }
        cancelAppliedGridFallback()
        let shouldReseed = pendingSurfaceReseed
        pendingSurfaceReseed = false
        applyGrid(grid, forceReseed: shouldReseed)
    }

    private func scheduleAppliedGridFallback() {
        guard targetGrid != nil else { return }
        appliedGridFallbackTask?.cancel()
        appliedGridFallbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.appliedGridFallbackMilliseconds))
            guard !Task.isCancelled, let self, let grid = self.targetGrid else { return }
            self.appliedGridFallbackTask = nil
            self.appliedGridDimensions = GridDimensions(columns: grid.columns, rows: grid.rows)
            self.syncAppliedGridIfReady()
        }
    }

    private func cancelAppliedGridFallback() {
        appliedGridFallbackTask?.cancel()
        appliedGridFallbackTask = nil
    }

    private func applyGrid(_ grid: RexGrid, forceReseed: Bool) {
        if demoReplay != nil {
            applyDemoGrid(grid, forceReseed: forceReseed)
            return
        }
        guard let stream else { return }
        if streamStarted {
            stream.updateLocalGrid(grid)
            if forceReseed {
                stream.reseedSurface()
            }
            return
        }
        streamStarted = true
        recordSurface()
        stream.start(grid: grid)
    }

    private func applyDemoGrid(_ grid: RexGrid, forceReseed: Bool) {
        if !streamStarted {
            streamStarted = true
            recordSurface()
        }
        guard forceReseed || grid.columns != demoGrid?.columns || grid.rows != demoGrid?.rows else { return }
        demoGrid = grid
        feedDemoReplay()
    }

    private func feedDemoReplay() {
        guard streamStarted, let demoReplay else { return }
        demoReplay.terminal.discardPendingOutput()
        demoReplay.terminal.receiveReplay(demoReplay.bytes)
    }

    private static func openTerminalURL(_ rawURL: String, kind: TerminalOpenURLKind, allowsLocalFiles: Bool) -> Bool {
        switch kind {
        case .text, .html:
            return false
        case .osc8, .unknown:
            break
        }
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        if trimmed.hasPrefix("~/") || trimmed.hasPrefix("/") {
            guard allowsLocalFiles else { return false }
            return openLocalPath(trimmed)
        }

        let parsed = URL(string: trimmed)
            ?? trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
        guard let url = parsed, let scheme = url.scheme?.lowercased() else {
            return false
        }

        switch scheme {
        case "http", "https", "mailto":
            return NSWorkspace.shared.open(url)
        case "file":
            guard allowsLocalFiles, isLocalHostName(url.host ?? "") else {
                return false
            }
            if url.host?.isEmpty != false, NSWorkspace.shared.open(url) {
                return true
            }
            return openLocalPath(url.path)
        default:
            return false
        }
    }

    private static func openLocalPath(_ rawPath: String) -> Bool {
        let expanded = (rawPath as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: expanded) {
            return NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
        }
        if let stripped = stripLineColumnSuffix(from: expanded),
           FileManager.default.fileExists(atPath: stripped)
        {
            return NSWorkspace.shared.open(URL(fileURLWithPath: stripped))
        }
        return NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
    }

    private static func stripLineColumnSuffix(from path: String) -> String? {
        guard let range = path.range(of: #":\d+(?::\d+)?$"#, options: .regularExpression) else {
            return nil
        }
        return String(path[..<range.lowerBound])
    }

    private static func isLocalHostName(_ host: String) -> Bool {
        let normalized = host.lowercased()
        if normalized.isEmpty || normalized == "localhost" {
            return true
        }
        let localFull = ProcessInfo.processInfo.hostName.lowercased()
        if normalized == localFull {
            return true
        }
        let localShort = localFull.split(separator: ".").first.map(String.init) ?? localFull
        return normalized == localShort || normalized == "\(localShort).local"
    }

    private static func message(for problem: RexStreamProblem) -> String {
        switch problem {
        case .serverUnreachable:
            return String(localized: "Couldn't reach the Rex server. Retrying…")
        case .streamUnavailable:
            return String(localized: "Couldn't show this pane. It has no terminal.")
        case .incompatibleServer:
            return String(localized: "This Rex server uses an incompatible API version. Update Rex or K9.")
        case .connectionFailed:
            return String(localized: "Couldn't keep the terminal connected. Resync it to try again.")
        case .screenLoadFailed:
            return String(localized: "Couldn't load the Rex terminal screen. Retrying…")
        }
    }
}

private final class RexLayoutSessionWatcher: RexControlListener, @unchecked Sendable {
    let sessionId: String
    private let control: RexControlClient
    private let handler: @MainActor (RexControlEvent) -> Void
    private var active = false

    init(
        sessionId: String,
        control: RexControlClient,
        handler: @escaping @MainActor (RexControlEvent) -> Void
    ) {
        self.sessionId = sessionId
        self.control = control
        self.handler = handler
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
}

@Observable
@MainActor
public final class K9TerminalManager {
    private static let lastRexThemeDefaultsKey = "k9.terminal.lastRexTheme"
    private static let collapsedHostIdsDefaultsKey = "k9.liveRex.collapsedHostIds"
    private static let localHostCollapsedDefaultsKey = "k9.liveRex.localHostCollapsed"
    private static let maxKeptAliveRexSessions = 4
    private static let maxRecentTabIds = 64
    private static let idleTeardownSeconds: TimeInterval = 60
    private static let shellProcessNames: Set<String> = [
        "fish", "zsh", "bash", "sh", "nu", "tcsh", "dash", "ksh", "csh", "login", "tmux",
    ]

    private struct DescriptorsCacheKey: Equatable {
        let storeId: ObjectIdentifier
        let tasksVersion: Int
        let rexSessionsVersion: Int
        let localTabsVersion: Int
        let remoteSessionsVersion: Int
    }

    private struct RexTabMetadata: Equatable {
        let host: RexHostID
        let sessionId: String
        let sessionLabel: String
        let windowId: String
    }

    private struct RemoteHostSessions: Equatable {
        let hostId: String
        let sessions: [RexSessionInfo]
    }

    private struct RemoteMonitorInput: Equatable {
        let sessions: [RexSessionInfo]
        let isActive: Bool
    }

    private struct RemoteHost {
        var record: RexHostRecord
        let candidates: [RexEndpoint]
        let control: RexControlClient
        let catalog: RexSessionCatalog
        var monitor: K9LiveRexMetadataMonitor?
        var monitorInput: RemoteMonitorInput?
        var lastSettledPhase: K9RemoteHostPhase?
    }

    private enum TabGroupKey: Hashable {
        case rexSession(String)
        case local
    }

    public var activeTabId: String? {
        didSet {
            recordRecentTab(activeTabId)
            if !suppressActiveTabChangeNotification, oldValue != activeTabId, isLiveRexTabVisible {
                lastStore?.handleLiveRexActiveTabChange(from: oldValue, to: activeTabId)
            }
        }
    }
    public var isRailCollapsed: Bool = false
    public var isFocusSuspendedBySideChat: Bool = false
    public var shouldSuppressTerminalAutoFocus: Bool {
        isFocusSuspendedBySideChat || (lastStore?.isSideChatFocused == true)
    }
    public var appearance: K9TerminalAppearance {
        didSet {
            let clamped = appearance.clamped()
            if clamped != appearance {
                appearance = clamped
                return
            }
            guard appearance != oldValue else { return }
            appearance.save()
            for session in paneSessionsById.values {
                session.apply(appearance: appearance)
            }
        }
    }
    public private(set) var lastRexTheme: RexTerminalTheme?
    public private(set) var localTabs: [K9TerminalDescriptor] = [] {
        didSet {
            localTabsVersion += 1
        }
    }
    public private(set) var sessionsById: [String: K9TerminalSession] = [:]
    public private(set) var paneSessionsById: [String: K9TerminalSession] = [:]
    public private(set) var tabLayouts: [String: K9TerminalTabLayout] = [:]
    public private(set) var pendingFocusPaneId: String? = nil
    public private(set) var focusRequestNonce: Int = 0
    public private(set) var closeActivePaneRequestNonce: Int = 0
    public private(set) var closeTabRequestNonce: Int = 0
    public private(set) var pendingCloseTabDescriptor: K9TerminalDescriptor? = nil
    public private(set) var newTabRequestNonce: Int = 0
    public private(set) var newSessionRequestNonce: Int = 0
    public var renameTabRequest: K9TerminalDescriptor? = nil
    public var isCreatingTab: Bool = false
    public private(set) var remoteHostSections: [K9RemoteHostSection] = []
    public private(set) var isLocalHostCollapsed: Bool
    public var showsHostHeaders: Bool {
        !remoteHostSections.isEmpty
    }

    private(set) var remoteWindowMetaByTabId: [String: K9LiveRexWindowMeta] = [:]
    private var remoteHostSessions: [RemoteHostSessions] = [] {
        didSet {
            remoteSessionsVersion += 1
        }
    }
    private var creatingRemoteHostIds: Set<String> = []

    @ObservationIgnored let rexControl = RexControlClient()
    @ObservationIgnored private lazy var hostDirectory: RexHostDirectory = {
        let directory = RexHostDirectory(control: rexControl)
        directory.onChange = { [weak self] in
            self?.hostDirectoryDidChange()
        }
        return directory
    }()
    @ObservationIgnored private lazy var detachedRemoteControl = RexControlClient(host: .remote(""), candidates: [])
    @ObservationIgnored private var remoteHosts: [String: RemoteHost] = [:]
    @ObservationIgnored private var remoteHostOrder: [String] = []
    @ObservationIgnored private var collapsedHostIds: Set<String>
    @ObservationIgnored private var remoteSessionsVersion = 0
    @ObservationIgnored private var isRefreshingRemoteHosts = false
    @ObservationIgnored private var needsRemoteHostsRefresh = false
    @ObservationIgnored nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var appAppearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var prefersDarkColors = false
    @ObservationIgnored private var isAppForegroundActive = false
    @ObservationIgnored nonisolated(unsafe) private var activationObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var isLiveRexTabVisible: Bool = false
    @ObservationIgnored private var inspectorVisibleTabId: String?
    @ObservationIgnored private var inspectorVisibilityOwner: UUID?
    @ObservationIgnored private var localCounter: Int = 0
    @ObservationIgnored private var localDefaultTitlesByTabId: [String: String] = [:]
    @ObservationIgnored private var recentTabIds: [String] = []
    @ObservationIgnored private var rexSessionLRU: [String] = []
    @ObservationIgnored private var idleTeardownTask: Task<Void, Never>?
    @ObservationIgnored private var localTabsVersion: Int = 0
    @ObservationIgnored private weak var lastStore: K9Store?
    @ObservationIgnored private var cachedDescriptorsKey: DescriptorsCacheKey?
    @ObservationIgnored private var cachedDescriptors: [K9TerminalDescriptor] = []
    @ObservationIgnored private var lastSyncedDescriptors: [K9TerminalDescriptor] = []
    @ObservationIgnored private var tabPaneIds: [String: Set<String>] = [:]
    @ObservationIgnored private var tabIdByPaneId: [String: String] = [:]
    @ObservationIgnored private var rexBlockIdByPaneId: [String: String] = [:]
    @ObservationIgnored private var rexTabMetadataByTabId: [String: RexTabMetadata] = [:]
    @ObservationIgnored private var layoutWatchers: [String: RexLayoutSessionWatcher] = [:]
    @ObservationIgnored private var sessionViewRevisions: [String: Int] = [:]
    @ObservationIgnored private var inFlightViewSyncSessions: Set<String> = []
    @ObservationIgnored private var pendingViewSyncSessions: Set<String> = []
    @ObservationIgnored private var splittingTabIds: Set<String> = []
    @ObservationIgnored private var closingTabIds: Set<String> = []
    @ObservationIgnored private var transferringTabIds: Set<String> = []
    @ObservationIgnored private var inFlightTransferTargetTabIds: Set<String> = []
    @ObservationIgnored private var suppressActiveTabChangeNotification: Bool = false

    public init() {
        self.appearance = K9TerminalAppearance.load()
        self.lastRexTheme = Self.loadLastRexTheme()
        if K9DemoMode.isEnabled {
            self.isLocalHostCollapsed = false
            self.collapsedHostIds = []
        } else {
            let defaults = UserDefaults.standard
            self.isLocalHostCollapsed = defaults.bool(forKey: Self.localHostCollapsedDefaultsKey)
            self.collapsedHostIds = Set(defaults.stringArray(forKey: Self.collapsedHostIdsDefaultsKey) ?? [])
        }
    }

    deinit {
        let center = NotificationCenter.default
        for observer in activationObservers {
            center.removeObserver(observer)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    public var activeSession: K9TerminalSession? {
        guard let activeTabId else { return nil }
        return focusedSession(forTabId: activeTabId)
    }

    public var isAnyRexSurfaceVisible: Bool {
        isLiveRexTabVisible || inspectorVisibleTabId != nil
    }

    public func layout(forTabId tabId: String) -> K9TerminalTabLayout {
        if let existing = tabLayouts[tabId] {
            return existing
        }
        if let session = sessionsById[tabId] {
            return K9TerminalTabLayout(singlePaneId: session.id)
        }
        return K9TerminalTabLayout(singlePaneId: tabId)
    }

    public func paneSession(forPaneId paneId: String) -> K9TerminalSession? {
        paneSessionsById[paneId] ?? sessionsById[paneId]
    }

    public func focusedSession(forTabId tabId: String) -> K9TerminalSession? {
        if let layout = tabLayouts[tabId],
           let focused = paneSessionsById[layout.focusedPaneId]
        {
            return focused
        }
        return sessionsById[tabId]
    }

    public func consumePendingFocus(paneId: String) {
        if pendingFocusPaneId == paneId {
            pendingFocusPaneId = nil
        }
    }

    public func requestCloseActivePane() {
        closeActivePaneRequestNonce += 1
    }

    public func requestCloseTab(_ descriptor: K9TerminalDescriptor) {
        pendingCloseTabDescriptor = descriptor
        closeTabRequestNonce += 1
    }

    public func requestCloseActiveTab() {
        pendingCloseTabDescriptor = nil
        closeTabRequestNonce += 1
    }

    public func consumePendingCloseTabDescriptor() -> K9TerminalDescriptor? {
        let descriptor = pendingCloseTabDescriptor
        pendingCloseTabDescriptor = nil
        return descriptor
    }

    public func requestRenameTab(_ descriptor: K9TerminalDescriptor) {
        renameTabRequest = descriptor
    }

    public func requestNewTab() {
        newTabRequestNonce += 1
    }

    public func requestNewSession() {
        newSessionRequestNonce += 1
    }

    public func activeDescriptor(in store: K9Store) -> K9TerminalDescriptor? {
        guard let activeTabId else { return nil }
        return descriptors(from: store).first(where: { $0.id == activeTabId })
    }

    public func claimActiveRexSessionsIfNeeded(force: Bool = false) {
        guard isAnyRexSurfaceVisible else { return }
        if !force, NSApp?.isActive != true {
            return
        }
        for session in visibleRexSessions() {
            session.claimIfNeeded(force: force)
        }
    }

    public func focusPane(tabId: String, paneId: String) {
        let current = layout(forTabId: tabId)
        guard current.root.contains(paneId: paneId) else { return }
        let didChangeFocus = current.focusedPaneId != paneId
        if didChangeFocus || current.zoomedPaneId != nil {
            let nextZoom: String? = current.zoomedPaneId == paneId ? paneId : nil
            tabLayouts[tabId] = K9TerminalTabLayout(
                root: current.root,
                focusedPaneId: paneId,
                zoomedPaneId: nextZoom
            )
            if let session = paneSessionsById[paneId] {
                sessionsById[tabId] = session
            }
            updateSurfaceVisibility()
        }
        if let session = paneSessionsById[paneId], session.kind.isRex {
            session.claimIfNeeded(force: true)
        }
        if didChangeFocus,
           let meta = rexTabMetadataByTabId[tabId],
           let blockId = resolveRexBlockId(tabId: tabId, paneId: paneId)
        {
            let control = controlClient(for: meta.host)
            Task {
                try? await control.focusBlock(sessionId: meta.sessionId, blockId: blockId)
            }
        }
    }

    public func activatePane(tabId: String, paneId: String) {
        focusPane(tabId: tabId, paneId: paneId)
        requestPaneFocus(paneId)
    }

    public func togglePaneZoom(tabId: String, paneId: String) {
        let current = layout(forTabId: tabId)
        guard current.paneCount > 1, current.root.contains(paneId: paneId) else { return }
        let zooms = current.zoomedPaneId != paneId
        tabLayouts[tabId] = K9TerminalTabLayout(
            root: current.root,
            focusedPaneId: paneId,
            zoomedPaneId: zooms ? paneId : nil
        )
        if let session = paneSessionsById[paneId] {
            sessionsById[tabId] = session
        }
        updateSurfaceVisibility()
        requestPaneFocus(paneId)
        guard let meta = rexTabMetadataByTabId[tabId],
              let blockId = resolveRexBlockId(tabId: tabId, paneId: paneId)
        else {
            return
        }
        let control = controlClient(for: meta.host)
        Task {
            try? await control.zoomBlock(sessionId: meta.sessionId, blockId: blockId, zoom: zooms)
        }
    }

    public func resizeSplit(tabId: String, splitId: String, ratio: Double, commit: Bool) {
        guard let current = tabLayouts[tabId] else { return }
        let clamped = K9TerminalSplitNode.clampRatio(ratio)
        let nextRoot = current.root.updatingRatio(splitId: splitId, ratio: clamped)
        if nextRoot != current.root {
            tabLayouts[tabId] = K9TerminalTabLayout(
                root: nextRoot,
                focusedPaneId: current.focusedPaneId,
                zoomedPaneId: current.zoomedPaneId
            )
        }
        guard commit,
              let meta = rexTabMetadataByTabId[tabId],
              let boundary = nextRoot.boundaryBlockIds(forSplitId: splitId),
              let beforeBlockId = resolveRexBlockId(tabId: tabId, paneId: boundary.beforeBlockId),
              let afterBlockId = resolveRexBlockId(tabId: tabId, paneId: boundary.afterBlockId)
        else {
            return
        }
        let control = controlClient(for: meta.host)
        Task {
            try? await control.resizePane(
                sessionId: meta.sessionId,
                direction: boundary.direction,
                beforeBlockId: beforeBlockId,
                afterBlockId: afterBlockId,
                ratio: clamped
            )
        }
    }

    public func splitActivePane(direction: K9SplitDirection) {
        guard let tabId = activeTabId,
              let focused = focusedSession(forTabId: tabId)
        else {
            return
        }

        switch focused.kind {
        case .localShell(_, let initialWorkingDirectory):
            splitLocalTab(
                tabId: tabId,
                focusedSession: focused,
                initialWorkingDirectory: initialWorkingDirectory,
                direction: direction
            )
        case .rex(let host, let sessionId, _, let windowId, _):
            guard !K9DemoMode.isEnabled else { return }
            guard !splittingTabIds.contains(tabId) else { return }
            splittingTabIds.insert(tabId)
            let focusedPaneId = layout(forTabId: tabId).focusedPaneId
            let knownAnchor = resolveRexBlockId(tabId: tabId, paneId: focusedPaneId)
            let surfaceCwd = host.isLocal
                ? K9TerminalPathNormalizer.normalizeWorkingDirectory(focused.viewState.workingDirectory)
                : nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.splittingTabIds.remove(tabId) }
                await self.performRexSplit(
                    tabId: tabId,
                    host: host,
                    sessionId: sessionId,
                    windowId: windowId,
                    knownAnchorBlockId: knownAnchor,
                    fallbackSurfaceCwd: surfaceCwd,
                    direction: direction
                )
            }
        }
    }

    public func setLiveRexTabVisible(_ visible: Bool) {
        observeAppActivation()
        let wasVisible = isLiveRexTabVisible
        isLiveRexTabVisible = visible
        if wasVisible != visible {
            if visible {
                lastStore?.handleLiveRexActiveTabChange(from: nil, to: activeTabId)
            } else {
                lastStore?.handleLiveRexActiveTabChange(from: activeTabId, to: nil)
            }
        }
        if visible {
            cancelIdleTeardown()
            if !K9DemoMode.isEnabled {
                rexControl.allowAutostart()
            }
            if let activeTabId, sessionsById[activeTabId]?.kind.isRex == true {
                touchRexSession(activeTabId)
            }
            evictExcessRexSessions()
        } else if !isAnyRexSurfaceVisible {
            evictExcessRexSessions()
            scheduleIdleTeardownIfNeeded()
        }
        if !K9DemoMode.isEnabled {
            hostDirectory.setActive(visible)
        }
        syncLayoutWatchers()
        updateSurfaceVisibility()
        if visible {
            if let activeTabId, let meta = rexTabMetadataByTabId[activeTabId] {
                requestRexViewSync(sessionId: meta.sessionId)
            }
            claimActiveRexSessionsIfNeeded()
            if !shouldSuppressTerminalAutoFocus {
                activeSession?.focusTerminal()
            }
        }
    }

    public func setInspectorVisibleTab(_ tabId: String?, owner: UUID) {
        observeAppActivation()
        inspectorVisibleTabId = tabId
        inspectorVisibilityOwner = tabId != nil ? owner : nil
        if let tabId {
            cancelIdleTeardown()
            if !K9DemoMode.isEnabled {
                rexControl.allowAutostart()
            }
            if sessionsById[tabId]?.kind.isRex == true {
                touchRexSession(tabId)
            }
            evictExcessRexSessions()
        } else if !isAnyRexSurfaceVisible {
            evictExcessRexSessions()
            scheduleIdleTeardownIfNeeded()
        }
        updateSurfaceVisibility()
        if let tabId {
            claimActiveRexSessionsIfNeeded()
            if !shouldSuppressTerminalAutoFocus {
                focusedSession(forTabId: tabId)?.focusTerminal()
            }
        }
    }

    public func clearInspectorVisibleTab(owner: UUID) {
        guard inspectorVisibilityOwner == owner else { return }
        inspectorVisibleTabId = nil
        inspectorVisibilityOwner = nil
        if !isAnyRexSurfaceVisible {
            evictExcessRexSessions()
            scheduleIdleTeardownIfNeeded()
        }
        updateSurfaceVisibility()
    }

    public func descriptors(from store: K9Store) -> [K9TerminalDescriptor] {
        lastStore = store
        let tasks = store.allTasks
        let rexSessions = store.rexSessions
        let currentLocalTabs = localTabs
        let currentRemoteSessions = remoteHostSessions
        let key = DescriptorsCacheKey(
            storeId: ObjectIdentifier(store),
            tasksVersion: store.tasksVersion,
            rexSessionsVersion: store.rexSessionsVersion,
            localTabsVersion: localTabsVersion,
            remoteSessionsVersion: remoteSessionsVersion
        )
        if cachedDescriptorsKey == key {
            return cachedDescriptors
        }

        var taskByWindowId: [String: TaskRecord] = [:]
        var taskBySessionWindow: [String: TaskRecord] = [:]
        var taskByLabel: [String: TaskRecord] = [:]
        taskByWindowId.reserveCapacity(tasks.count)
        taskByLabel.reserveCapacity(tasks.count)
        for task in tasks {
            if let wid = task.rexWindowId, !wid.isEmpty {
                if taskByWindowId[wid] == nil {
                    taskByWindowId[wid] = task
                }
                if let sid = task.rexSessionId, !sid.isEmpty {
                    let composite = "\(sid)|\(wid)"
                    if taskBySessionWindow[composite] == nil {
                        taskBySessionWindow[composite] = task
                    }
                }
            }
            let label = task.rexDisplayTabLabel
            if taskByLabel[label] == nil {
                taskByLabel[label] = task
            }
        }

        var result: [K9TerminalDescriptor] = []
        let orderedSessions = rexSessions.filter { $0.label == "k9" } + rexSessions.filter { $0.label != "k9" }

        for session in orderedSessions {
            let isK9 = session.label == "k9"
            for window in session.windowList {
                let matchedTask = matchTask(
                    session: session,
                    window: window,
                    taskByWindowId: taskByWindowId,
                    taskBySessionWindow: taskBySessionWindow,
                    taskByLabel: taskByLabel
                )
                let title = window.label.isEmpty ? session.label : window.label
                let subtitle = matchedTask?.title ?? session.label
                let kind = K9TerminalTabKind.rex(
                    host: .local,
                    sessionId: session.sessionId,
                    sessionLabel: session.label,
                    windowId: window.windowId,
                    blockId: window.focusedBlockId ?? ""
                )
                result.append(
                    K9TerminalDescriptor(
                        kind: kind,
                        title: title,
                        subtitle: subtitle,
                        sessionLabel: session.label,
                        matchedTaskId: matchedTask?.id,
                        isK9Session: isK9
                    )
                )
            }
        }

        for hostSessions in currentRemoteSessions {
            for session in hostSessions.sessions {
                for window in session.windowList {
                    let kind = K9TerminalTabKind.rex(
                        host: .remote(hostSessions.hostId),
                        sessionId: session.sessionId,
                        sessionLabel: session.label,
                        windowId: window.windowId,
                        blockId: window.focusedBlockId ?? ""
                    )
                    result.append(
                        K9TerminalDescriptor(
                            kind: kind,
                            title: window.label.isEmpty ? session.label : window.label,
                            subtitle: session.label,
                            sessionLabel: session.label
                        )
                    )
                }
            }
        }

        result.append(contentsOf: currentLocalTabs)
        let ordered = Self.railOrderedDescriptors(result)
        cachedDescriptorsKey = key
        cachedDescriptors = ordered
        return ordered
    }

    public func syncWithStore(_ store: K9Store) {
        let hadStore = lastStore != nil
        let previousActiveTabId = activeTabId
        lastStore = store
        let previous = lastSyncedDescriptors.isEmpty ? cachedDescriptors : lastSyncedDescriptors
        let current = descriptors(from: store)
        let validIds = Set(current.map(\.id))

        let staleIds = Array(sessionsById.keys).filter { !validIds.contains($0) }
        for id in staleIds {
            cleanupTab(tabId: id)
            if inspectorVisibleTabId == id {
                inspectorVisibleTabId = nil
                inspectorVisibilityOwner = nil
            }
        }

        var successorOnActiveLoss: K9TerminalDescriptor?
        if let activeTabId, !validIds.contains(activeTabId) {
            let successor = Self.successorDescriptor(
                closingTabId: activeTabId,
                previous: previous,
                remaining: autoSelectable(current),
                recentTabIds: recentTabIds
            )
            self.activeTabId = successor?.id
            successorOnActiveLoss = successor
        } else if activeTabId == nil, let first = current.first(where: { !$0.isRemote }) {
            self.activeTabId = first.id
        }

        if !hadStore, isLiveRexTabVisible, activeTabId == previousActiveTabId {
            store.handleLiveRexActiveTabChange(from: nil, to: activeTabId)
        }

        lastSyncedDescriptors = current

        if isLiveRexTabVisible,
           let activeTabId,
           !inFlightTransferTargetTabIds.contains(activeTabId),
           let descriptor = current.first(where: { $0.id == activeTabId })
        {
            _ = ensureSession(for: descriptor)
        }
        if let inspectorVisibleTabId,
           !inFlightTransferTargetTabIds.contains(inspectorVisibleTabId),
           let descriptor = current.first(where: { $0.id == inspectorVisibleTabId })
        {
            _ = ensureSession(for: descriptor)
        }
        syncLayoutWatchers()
        updateSurfaceVisibility()

        if let successor = successorOnActiveLoss, isLiveRexTabVisible {
            focusActivatedTab(successor)
        }
    }

    @discardableResult
    public func ensureSession(for descriptor: K9TerminalDescriptor) -> K9TerminalSession {
        if let existing = sessionsById[descriptor.id] {
            if case .rex(let host, let sessionId, let sessionLabel, let windowId, _) = descriptor.kind {
                rexTabMetadataByTabId[descriptor.id] = RexTabMetadata(
                    host: host,
                    sessionId: sessionId,
                    sessionLabel: sessionLabel,
                    windowId: windowId
                )
                touchRexSession(descriptor.id)
                syncLayoutWatchers()
            }
            if tabLayouts[descriptor.id] == nil {
                tabLayouts[descriptor.id] = K9TerminalTabLayout(singlePaneId: existing.id)
            }
            return existing
        }

        let tabId = descriptor.id
        observeAppAppearance()
        observeAppActivation()

        switch descriptor.kind {
        case .rex(let host, let sessionId, let sessionLabel, let windowId, let blockId):
            let paneId = blockId.isEmpty ? tabId : Self.rexPaneId(tabId: tabId, blockId: blockId)
            let session = K9TerminalSession(
                kind: descriptor.kind,
                paneId: paneId,
                pinToBlock: false,
                appearance: appearance,
                lastRexTheme: lastRexTheme,
                prefersDarkColors: prefersDarkColors,
                control: controlClient(for: host),
                onRexTheme: rexThemeHandler(for: host)
            )
            session.setAppActive(isAppForegroundActive)
            session.onMouseDownFocus = { [weak self] in
                self?.focusPane(tabId: tabId, paneId: paneId)
            }
            rexTabMetadataByTabId[tabId] = RexTabMetadata(
                host: host,
                sessionId: sessionId,
                sessionLabel: sessionLabel,
                windowId: windowId
            )
            paneSessionsById[paneId] = session
            sessionsById[tabId] = session
            tabPaneIds[tabId] = [paneId]
            tabIdByPaneId[paneId] = tabId
            if !blockId.isEmpty {
                rexBlockIdByPaneId[paneId] = blockId
            }
            tabLayouts[tabId] = K9TerminalTabLayout(singlePaneId: paneId)
            touchRexSession(tabId)
            evictExcessRexSessions()
            syncLayoutWatchers()
            if isLiveRexTabVisible, !K9DemoMode.isEnabled {
                requestRexViewSync(sessionId: sessionId)
            }
            return session

        case .localShell:
            let paneId = tabId
            let session = K9TerminalSession(
                kind: descriptor.kind,
                paneId: paneId,
                pinToBlock: false,
                appearance: appearance,
                lastRexTheme: lastRexTheme,
                prefersDarkColors: prefersDarkColors,
                control: rexControl,
                onRexTheme: { [weak self] theme in
                    self?.noteRexTheme(theme)
                },
                onLocalExit: { [weak self] in
                    self?.handleLocalPaneExited(tabId: tabId, paneId: paneId)
                }
            )
            session.onMouseDownFocus = { [weak self] in
                self?.focusPane(tabId: tabId, paneId: paneId)
            }
            paneSessionsById[paneId] = session
            sessionsById[tabId] = session
            tabPaneIds[tabId] = [paneId]
            tabIdByPaneId[paneId] = tabId
            tabLayouts[tabId] = K9TerminalTabLayout(singlePaneId: paneId)
            return session
        }
    }

    public func selectDescriptor(_ descriptor: K9TerminalDescriptor, revealsHost: Bool = true) {
        if revealsHost {
            if case .remote(let hostId) = descriptor.host {
                if collapsedHostIds.contains(hostId) {
                    setHostCollapsed(false, host: .remote(hostId))
                }
            } else if isLocalHostCollapsed {
                setHostCollapsed(false, host: .local)
            }
        }
        _ = ensureSession(for: descriptor)
        activeTabId = descriptor.id
        syncLayoutWatchers()
        updateSurfaceVisibility()
        if case .rex(_, let sessionId, _, _, _) = descriptor.kind,
           isLiveRexTabVisible,
           !K9DemoMode.isEnabled
        {
            requestRexViewSync(sessionId: sessionId)
        }
        if descriptor.kind.isRex, isLiveRexTabVisible {
            claimActiveRexSessionsIfNeeded(force: true)
        }
        if let focused = focusedSession(forTabId: descriptor.id) {
            if focused.kind.isRex, !isLiveRexTabVisible {
                focused.claimIfNeeded(force: true)
            }
            if !shouldSuppressTerminalAutoFocus {
                focused.focusTerminal()
            }
        }
    }

    public func selectRexWindow(
        host: RexHostID = .local,
        sessionId: String,
        sessionLabel: String,
        windowId: String,
        blockId: String,
        label: String,
        matchedTaskId: String? = nil
    ) {
        let descriptor = K9TerminalDescriptor(
            kind: .rex(
                host: host,
                sessionId: sessionId,
                sessionLabel: sessionLabel,
                windowId: windowId,
                blockId: blockId
            ),
            title: label,
            subtitle: sessionLabel,
            sessionLabel: sessionLabel,
            matchedTaskId: matchedTaskId,
            isK9Session: host.isLocal && sessionLabel == "k9"
        )
        selectDescriptor(descriptor)
    }

    @discardableResult
    public func ensureRexWindowSession(
        host: RexHostID = .local,
        sessionId: String,
        sessionLabel: String,
        windowId: String,
        blockId: String,
        label: String,
        matchedTaskId: String? = nil
    ) -> K9TerminalDescriptor {
        let descriptor = K9TerminalDescriptor(
            kind: .rex(
                host: host,
                sessionId: sessionId,
                sessionLabel: sessionLabel,
                windowId: windowId,
                blockId: blockId
            ),
            title: label,
            subtitle: sessionLabel,
            sessionLabel: sessionLabel,
            matchedTaskId: matchedTaskId,
            isK9Session: host.isLocal && sessionLabel == "k9"
        )
        _ = ensureSession(for: descriptor)
        return descriptor
    }

    public func descriptor(forTaskId taskId: String, in store: K9Store) -> K9TerminalDescriptor? {
        let all = descriptors(from: store)
        if let rexMatch = all.first(where: { $0.kind.isRex && $0.matchedTaskId == taskId }) {
            return rexMatch
        }
        return all.first(where: { $0.matchedTaskId == taskId })
    }

    @discardableResult
    public func openLocalShell(title: String? = nil, workingDirectory: String, matchedTaskId: String? = nil) -> K9TerminalDescriptor {
        localCounter += 1
        let tabId = UUID().uuidString
        let resolvedDir = FileManager.default.fileExists(atPath: workingDirectory)
            ? workingDirectory
            : NSHomeDirectory()
        let dirName = URL(fileURLWithPath: resolvedDir).lastPathComponent
        let displayTitle = title ?? (dirName.isEmpty ? String(localized: "Shell \(localCounter)") : dirName)
        let descriptor = K9TerminalDescriptor(
            kind: .localShell(id: tabId, workingDirectory: resolvedDir),
            title: displayTitle,
            subtitle: resolvedDir,
            sessionLabel: String(localized: "Local Shell"),
            matchedTaskId: matchedTaskId,
            isK9Session: false,
            customTitle: nil
        )
        localDefaultTitlesByTabId[descriptor.id] = displayTitle
        localTabs.append(descriptor)
        if !lastSyncedDescriptors.contains(where: { $0.id == descriptor.id }) {
            lastSyncedDescriptors = Self.railOrderedDescriptors(lastSyncedDescriptors + [descriptor])
        }
        selectDescriptor(descriptor)
        return descriptor
    }

    public func closeLocalTab(id: String, store: K9Store? = nil) {
        let effectiveStore = store ?? lastStore
        if let effectiveStore {
            lastStore = effectiveStore
        }
        let previous: [K9TerminalDescriptor]
        if let effectiveStore {
            previous = descriptors(from: effectiveStore)
        } else {
            let base = lastSyncedDescriptors.isEmpty ? cachedDescriptors : lastSyncedDescriptors
            previous = Self.railOrderedDescriptors(
                base.filter { !$0.kind.isLocalShell } + localTabs
            )
        }
        let closesActiveTab = activeTabId == id
        cleanupTab(tabId: id)
        localDefaultTitlesByTabId.removeValue(forKey: id)
        localTabs.removeAll { $0.id == id }
        let remaining: [K9TerminalDescriptor]
        if let effectiveStore {
            remaining = descriptors(from: effectiveStore)
        } else {
            let base = lastSyncedDescriptors.isEmpty ? cachedDescriptors : lastSyncedDescriptors
            remaining = Self.railOrderedDescriptors(
                base.filter { !$0.kind.isLocalShell } + localTabs
            )
            cachedDescriptors = remaining
            cachedDescriptorsKey = nil
        }
        lastSyncedDescriptors = remaining

        guard closesActiveTab else { return }

        let successor = Self.successorDescriptor(
            closingTabId: id,
            previous: previous,
            remaining: autoSelectable(remaining),
            recentTabIds: recentTabIds
        )
        if let successor {
            if isLiveRexTabVisible {
                focusActivatedTab(successor)
            } else {
                activeTabId = successor.id
                syncLayoutWatchers()
                updateSurfaceVisibility()
            }
        } else {
            activeTabId = nil
            syncLayoutWatchers()
            updateSurfaceVisibility()
        }
    }

    public func createNewTabInCurrentSession(
        store: K9Store,
        fallbackLocalWorkingDirectory: String? = nil
    ) async {
        if let tabId = activeTabId {
            if let focused = focusedSession(forTabId: tabId) {
                switch focused.kind {
                case .localShell(_, let initialWorkingDirectory):
                    let resolvedDir = K9TerminalPathNormalizer.normalizeLocalDirectory(focused.viewState.workingDirectory)
                        ?? K9TerminalPathNormalizer.normalizeLocalDirectory(initialWorkingDirectory)
                        ?? fallbackLocalWorkingDirectory
                        ?? Self.defaultLocalWorkingDirectory(from: store)
                    let descriptor = openLocalShell(title: nil, workingDirectory: resolvedDir)
                    requestPaneFocus(descriptor.id)
                    return

                case .rex(let host, let sessionId, let sessionLabel, _, _):
                    guard !K9DemoMode.isEnabled else {
                        store.errorMessage = K9DemoMode.unavailableMessage
                        return
                    }
                    guard beginCreating(on: host) else { return }
                    defer { endCreating(on: host) }

                    let currentLayout = layout(forTabId: tabId)
                    let focusedBlockId = resolveRexBlockId(tabId: tabId, paneId: currentLayout.focusedPaneId)
                    let inheritedCwd = await resolveInheritedWorkingDirectory(
                        host: host,
                        sessionId: sessionId,
                        blockId: focusedBlockId,
                        focusedSession: focused,
                        store: store
                    )
                    let initialSize: RexGrid? = {
                        guard currentLayout.paneCount == 1,
                              let size = focused.viewState.surfaceSize,
                              size.columns > 0,
                              size.rows > 0
                        else {
                            return nil
                        }
                        return RexGrid(
                            columns: Int(size.columns),
                            rows: Int(size.rows),
                            cellWidth: Int(size.cellWidthPixels),
                            cellHeight: Int(size.cellHeightPixels)
                        )
                    }()
                    await createRexWindow(
                        host: host,
                        inSessionId: sessionId,
                        sessionLabel: sessionLabel,
                        cwd: inheritedCwd,
                        size: initialSize,
                        store: store
                    )
                    return
                }
            }

            if let descriptor = descriptors(from: store).first(where: { $0.id == tabId }) {
                switch descriptor.kind {
                case .localShell(_, let workingDirectory):
                    let resolvedDir = K9TerminalPathNormalizer.normalizeLocalDirectory(workingDirectory)
                        ?? fallbackLocalWorkingDirectory
                        ?? Self.defaultLocalWorkingDirectory(from: store)
                    let created = openLocalShell(title: nil, workingDirectory: resolvedDir)
                    requestPaneFocus(created.id)
                    return

                case .rex(let host, let sessionId, let sessionLabel, _, let blockId):
                    guard !K9DemoMode.isEnabled else {
                        store.errorMessage = K9DemoMode.unavailableMessage
                        return
                    }
                    guard beginCreating(on: host) else { return }
                    defer { endCreating(on: host) }

                    let inheritedCwd = await resolveInheritedWorkingDirectory(
                        host: host,
                        sessionId: sessionId,
                        blockId: blockId.isEmpty ? nil : blockId,
                        focusedSession: nil,
                        store: store
                    )
                    await createRexWindow(
                        host: host,
                        inSessionId: sessionId,
                        sessionLabel: sessionLabel,
                        cwd: inheritedCwd,
                        size: nil,
                        store: store
                    )
                    return
                }
            }
        }

        guard !K9DemoMode.isEnabled else {
            store.errorMessage = K9DemoMode.unavailableMessage
            return
        }
        guard !isCreatingTab else { return }
        isCreatingTab = true
        defer { isCreatingTab = false }

        if let existing = store.rexSessions.first(where: { $0.label == "k9" }) ?? store.rexSessions.first {
            await createRexWindow(
                host: .local,
                inSessionId: existing.sessionId,
                sessionLabel: existing.label,
                cwd: nil,
                size: nil,
                store: store
            )
            return
        }

        rexControl.allowAutostart()
        if let listed = try? await rexControl.listSessions(),
           let remote = listed.first(where: { $0.label == "k9" }) ?? listed.first
        {
            await createRexWindow(
                host: .local,
                inSessionId: remote.sessionId,
                sessionLabel: remote.label,
                cwd: nil,
                size: nil,
                store: store
            )
            return
        }

        await performCreateRexSession(host: .local, store: store)
    }

    public func createNewRexSession(host: RexHostID = .local, store: K9Store) async {
        guard !K9DemoMode.isEnabled else {
            store.errorMessage = K9DemoMode.unavailableMessage
            return
        }
        if case .remote(let hostId) = host,
           !remoteHostSections.contains(where: { $0.id == hostId })
        {
            return
        }
        guard beginCreating(on: host) else { return }
        defer { endCreating(on: host) }

        if case .remote(let hostId) = host {
            if collapsedHostIds.remove(hostId) != nil {
                saveCollapsedHostIds()
            }
            controlClient(for: host).retryNow()
            refreshRemoteHosts()
        }
        await performCreateRexSession(host: host, store: store)
    }

    public func isCreating(on host: RexHostID) -> Bool {
        switch host {
        case .local:
            return isCreatingTab
        case .remote(let hostId):
            return creatingRemoteHostIds.contains(hostId)
        }
    }

    private func beginCreating(on host: RexHostID) -> Bool {
        guard !isCreating(on: host) else { return false }
        switch host {
        case .local:
            isCreatingTab = true
        case .remote(let hostId):
            creatingRemoteHostIds.insert(hostId)
        }
        return true
    }

    private func endCreating(on host: RexHostID) {
        switch host {
        case .local:
            isCreatingTab = false
        case .remote(let hostId):
            creatingRemoteHostIds.remove(hostId)
        }
    }

    private func createRexWindow(
        host: RexHostID,
        inSessionId sessionId: String,
        sessionLabel: String,
        cwd: String?,
        size: RexGrid?,
        store: K9Store
    ) async {
        observeAppAppearance()
        let control = controlClient(for: host)
        control.allowAutostart()
        let themeArgs = appearance.requestedColors(dark: prefersDarkColors)?.rexThemeArgs()
        do {
            let created = try await control.newWindow(
                sessionId: sessionId,
                windowLabel: nil,
                cwd: cwd,
                size: size,
                theme: themeArgs,
                focus: true
            )
            guard isCurrent(control, for: host) else { return }
            if !created.blockIds.isEmpty {
                try? await control.ownBlocks(sessionId, blockIds: created.blockIds)
                guard isCurrent(control, for: host) else { return }
            }
            let blockId = created.blockIds.first ?? ""
            let defaultWindowLabel = "Window \(created.windowId.suffix(8))"
            switch host {
            case .local:
                store.upsertRexWindow(
                    sessionId: sessionId,
                    sessionLabel: sessionLabel,
                    windowId: created.windowId,
                    windowLabel: defaultWindowLabel,
                    focusedBlockId: blockId.isEmpty ? nil : blockId
                )
            case .remote(let hostId):
                remoteHosts[hostId]?.catalog.upsertWindow(
                    sessionId: sessionId,
                    sessionLabel: sessionLabel,
                    window: RexWindowInfo(
                        windowId: created.windowId,
                        label: defaultWindowLabel,
                        focusedBlockId: blockId.isEmpty ? nil : blockId
                    ),
                    revision: created.revision
                )
                refreshRemoteHosts()
            }
            selectRexWindow(
                host: host,
                sessionId: sessionId,
                sessionLabel: sessionLabel,
                windowId: created.windowId,
                blockId: blockId,
                label: defaultWindowLabel
            )
            let newTabId = K9TerminalTabKind.rexTabId(host: host, sessionId: sessionId, windowId: created.windowId)
            let newPaneId = blockId.isEmpty ? newTabId : Self.rexPaneId(tabId: newTabId, blockId: blockId)
            requestPaneFocus(newPaneId)
        } catch {
            guard isCurrent(control, for: host) else { return }
            store.errorMessage = errorMessage(
                for: error,
                host: host,
                failure: String(localized: "Couldn't open a new terminal."),
                opensTerminal: true
            )
        }
    }

    private func performCreateRexSession(host: RexHostID, store: K9Store) async {
        observeAppAppearance()
        let control = controlClient(for: host)
        control.allowAutostart()
        let themeArgs = appearance.requestedColors(dark: prefersDarkColors)?.rexThemeArgs()
        do {
            let created = try await control.createSession(
                label: nil,
                windowLabel: nil,
                cwd: nil,
                size: nil,
                theme: themeArgs
            )
            guard isCurrent(control, for: host) else { return }
            guard let firstWindow = created.initialWindows.first else {
                store.errorMessage = String(localized: "Couldn't create the Rex session.")
                return
            }
            let blockId = firstWindow.blockIds.first ?? ""
            let defaultWindowLabel = "Window \(firstWindow.windowId.suffix(8))"
            switch host {
            case .local:
                store.upsertRexWindow(
                    sessionId: created.sessionId,
                    sessionLabel: created.label,
                    windowId: firstWindow.windowId,
                    windowLabel: defaultWindowLabel,
                    focusedBlockId: blockId.isEmpty ? nil : blockId
                )
            case .remote(let hostId):
                remoteHosts[hostId]?.catalog.upsertWindow(
                    sessionId: created.sessionId,
                    sessionLabel: created.label,
                    window: RexWindowInfo(
                        windowId: firstWindow.windowId,
                        label: defaultWindowLabel,
                        focusedBlockId: blockId.isEmpty ? nil : blockId
                    ),
                    revision: firstWindow.revision
                )
                refreshRemoteHosts()
            }
            selectRexWindow(
                host: host,
                sessionId: created.sessionId,
                sessionLabel: created.label,
                windowId: firstWindow.windowId,
                blockId: blockId,
                label: defaultWindowLabel
            )
            let newTabId = K9TerminalTabKind.rexTabId(
                host: host,
                sessionId: created.sessionId,
                windowId: firstWindow.windowId
            )
            let newPaneId = blockId.isEmpty ? newTabId : Self.rexPaneId(tabId: newTabId, blockId: blockId)
            requestPaneFocus(newPaneId)
        } catch {
            guard isCurrent(control, for: host) else { return }
            store.errorMessage = errorMessage(
                for: error,
                host: host,
                failure: String(localized: "Couldn't open a new terminal."),
                opensTerminal: true
            )
        }
    }

    private func isUnreachableError(_ error: Error) -> Bool {
        guard let error = error as? RexCallError else { return false }
        switch error.kind {
        case .notConnected, .connectionLost, .timedOut, .incompatible:
            return true
        case .server, .tooLarge, .invalidResponse:
            return false
        }
    }

    private func wasNeverSent(_ error: Error) -> Bool {
        guard let error = error as? RexCallError else { return false }
        return error.kind == .notConnected || error.kind == .incompatible
    }

    private func errorMessage(
        for error: Error,
        host: RexHostID,
        failure: String,
        opensTerminal: Bool = false
    ) -> String {
        if case .remote(let hostId) = host, isUnreachableError(error) {
            let label = remoteHosts[hostId]?.record.label ?? hostId
            return opensTerminal && wasNeverSent(error)
                ? String(localized: "Couldn't reach \(label), so no terminal was opened.")
                : String(localized: "Couldn't reach \(label).")
        }
        return K9Failure.message(
            failure,
            reason: (error as? RexCallError)?.userMessage ?? error.localizedDescription
        )
    }

    private func resolveInheritedWorkingDirectory(
        host: RexHostID,
        sessionId: String,
        blockId: String?,
        focusedSession: K9TerminalSession?,
        store: K9Store
    ) async -> String? {
        if let blockId, !blockId.isEmpty {
            let control = controlClient(for: host)
            if let livePwd = await control.queryTerminalPwd(
                sessionId: sessionId,
                blockId: blockId,
                timeoutSeconds: 0.5
            ) {
                return livePwd
            }
            if let liveProcessCwd = await control.queryTerminalProcessCwd(
                sessionId: sessionId,
                blockId: blockId,
                timeoutSeconds: 0.4
            ) {
                return liveProcessCwd
            }
        }
        if host.isLocal,
           let surfaceCwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(focusedSession?.viewState.workingDirectory)
        {
            return surfaceCwd
        }
        if let blockId,
           !blockId.isEmpty,
           let cachedProcess = blockProcess(host: host, sessionId: sessionId, blockId: blockId, store: store),
           let cachedCwd = Self.workingDirectory(from: cachedProcess, expandsTilde: host.isLocal)
        {
            return cachedCwd
        }
        return nil
    }

    private static func workingDirectory(from process: RexTerminalProcess, expandsTilde: Bool) -> String? {
        let skippedNames: Set<String> = ["ssh", "mosh-client"]
        if let foreground = process.foreground {
            let name = foreground.name?.lowercased() ?? ""
            if !skippedNames.contains(name),
               let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(foreground.cwd, expandsTilde: expandsTilde)
            {
                return cwd
            }
        }
        for ancestor in process.ancestors {
            let name = ancestor.name?.lowercased() ?? ""
            if skippedNames.contains(name) {
                continue
            }
            if let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(ancestor.cwd, expandsTilde: expandsTilde) {
                return cwd
            }
        }
        if let cwd = K9TerminalPathNormalizer.normalizeWorkingDirectory(process.child?.cwd, expandsTilde: expandsTilde) {
            return cwd
        }
        return nil
    }

    private static func defaultLocalWorkingDirectory(from store: K9Store) -> String {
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

    public func currentEditableTitle(for descriptor: K9TerminalDescriptor, store: K9Store) -> String {
        switch descriptor.kind {
        case .localShell:
            if let live = localTabs.first(where: { $0.id == descriptor.id }) {
                if let custom = live.customTitle, !custom.isEmpty {
                    return custom
                }
                return live.title
            }
            if let custom = descriptor.customTitle, !custom.isEmpty {
                return custom
            }
            return descriptor.title
        case .rex(let host, let sessionId, _, let windowId, _):
            let sessions: [RexSessionInfo]
            switch host {
            case .local:
                sessions = store.rexSessions
            case .remote(let hostId):
                sessions = remoteHostSessions.first(where: { $0.hostId == hostId })?.sessions ?? []
            }
            if let session = sessions.first(where: { $0.sessionId == sessionId }),
               let window = session.windowList.first(where: { $0.windowId == windowId })
            {
                let trimmed = window.label.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, !Self.isDefaultRexWindowLabel(trimmed, windowId: windowId) {
                    return trimmed
                }
            }
            if let meta = store.liveRexWindowMeta(for: descriptor.id), !meta.displayTitle.isEmpty {
                return meta.displayTitle
            }
            return descriptor.title
        }
    }

    public func renameTab(_ descriptor: K9TerminalDescriptor, to newTitle: String, store: K9Store) async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        switch descriptor.kind {
        case .localShell:
            guard let index = localTabs.firstIndex(where: { $0.id == descriptor.id }) else {
                return
            }
            let current = localTabs[index]
            let defaultTitle = localDefaultTitlesByTabId[descriptor.id] ?? current.title
            localDefaultTitlesByTabId[descriptor.id] = defaultTitle
            let customTitle: String? = trimmed.isEmpty ? nil : trimmed
            localTabs[index] = K9TerminalDescriptor(
                kind: current.kind,
                title: customTitle ?? defaultTitle,
                subtitle: current.subtitle,
                sessionLabel: current.sessionLabel,
                matchedTaskId: current.matchedTaskId,
                isK9Session: current.isK9Session,
                customTitle: customTitle
            )
            lastSyncedDescriptors = descriptors(from: store)

        case .rex(let host, let sessionId, _, let windowId, _):
            guard !K9DemoMode.isEnabled else {
                store.errorMessage = K9DemoMode.unavailableMessage
                return
            }
            if case .remote(let hostId) = host {
                let control = controlClient(for: host)
                do {
                    let revision = try await control.setWindowLabel(
                        sessionId: sessionId,
                        windowId: windowId,
                        label: trimmed
                    )
                    guard isCurrent(control, for: host) else { return }
                    remoteHosts[hostId]?.catalog.relabelWindow(
                        sessionId: sessionId,
                        windowId: windowId,
                        label: trimmed,
                        revision: revision
                    )
                    refreshRemoteHosts()
                } catch {
                    guard isCurrent(control, for: host) else { return }
                    store.errorMessage = errorMessage(for: error, host: host, failure: String(localized: "Couldn't rename the tab."))
                }
                return
            }
            let previousLabel = store.rexSessions
                .first(where: { $0.sessionId == sessionId })?
                .windowList
                .first(where: { $0.windowId == windowId })?
                .label ?? descriptor.title
            let rollbackLabel = Self.isDefaultRexWindowLabel(previousLabel, windowId: windowId) ? "" : previousLabel
            store.optimisticRenameRexWindow(sessionId: sessionId, windowId: windowId, label: trimmed)
            do {
                try await rexControl.setWindowLabel(sessionId: sessionId, windowId: windowId, label: trimmed)
                await store.refreshSnapshot()
            } catch {
                store.optimisticRenameRexWindow(sessionId: sessionId, windowId: windowId, label: rollbackLabel)
                store.errorMessage = errorMessage(for: error, host: host, failure: String(localized: "Couldn't rename the tab."))
                await store.refreshSnapshot()
            }
        }
    }

    public func canMoveTabUp(_ descriptor: K9TerminalDescriptor, store: K9Store) -> Bool {
        switch descriptor.kind {
        case .localShell:
            guard localTabs.count > 1,
                  let index = localTabs.firstIndex(where: { $0.id == descriptor.id })
            else {
                return false
            }
            return index > 0
        case .rex(let host, let sessionId, _, let windowId, _):
            guard host.isLocal,
                  let windows = store.rexSessions.first(where: { $0.sessionId == sessionId })?.windowList,
                  windows.count > 1,
                  let index = windows.firstIndex(where: { $0.windowId == windowId })
            else {
                return false
            }
            return index > 0
        }
    }

    public func canMoveTabDown(_ descriptor: K9TerminalDescriptor, store: K9Store) -> Bool {
        switch descriptor.kind {
        case .localShell:
            guard localTabs.count > 1,
                  let index = localTabs.firstIndex(where: { $0.id == descriptor.id })
            else {
                return false
            }
            return index < localTabs.count - 1
        case .rex(let host, let sessionId, _, let windowId, _):
            guard host.isLocal,
                  let windows = store.rexSessions.first(where: { $0.sessionId == sessionId })?.windowList,
                  windows.count > 1,
                  let index = windows.firstIndex(where: { $0.windowId == windowId })
            else {
                return false
            }
            return index < windows.count - 1
        }
    }

    public func moveTabUp(_ descriptor: K9TerminalDescriptor, store: K9Store) async {
        switch descriptor.kind {
        case .localShell:
            guard localTabs.count > 1,
                  let index = localTabs.firstIndex(where: { $0.id == descriptor.id }),
                  index > 0
            else {
                return
            }
            localTabs.swapAt(index, index - 1)
            lastSyncedDescriptors = descriptors(from: store)

        case .rex(let host, let sessionId, _, let windowId, _):
            guard host.isLocal else { return }
            guard !K9DemoMode.isEnabled else {
                store.errorMessage = K9DemoMode.unavailableMessage
                return
            }
            guard let windows = store.rexSessions.first(where: { $0.sessionId == sessionId })?.windowList,
                  windows.count > 1,
                  let index = windows.firstIndex(where: { $0.windowId == windowId }),
                  index > 0
            else {
                return
            }
            let beforeWindowId = windows[index - 1].windowId
            let rollbackBeforeWindowId: String? = index + 1 < windows.count ? windows[index + 1].windowId : nil
            store.optimisticMoveRexWindow(sessionId: sessionId, windowId: windowId, beforeWindowId: beforeWindowId)
            do {
                try await rexControl.moveWindow(sessionId: sessionId, windowId: windowId, beforeWindowId: beforeWindowId)
                await store.refreshSnapshot()
            } catch {
                store.optimisticMoveRexWindow(sessionId: sessionId, windowId: windowId, beforeWindowId: rollbackBeforeWindowId)
                store.errorMessage = errorMessage(for: error, host: host, failure: String(localized: "Couldn't move the tab."))
                await store.refreshSnapshot()
            }
        }
    }

    public func moveTabDown(_ descriptor: K9TerminalDescriptor, store: K9Store) async {
        switch descriptor.kind {
        case .localShell:
            guard localTabs.count > 1,
                  let index = localTabs.firstIndex(where: { $0.id == descriptor.id }),
                  index < localTabs.count - 1
            else {
                return
            }
            localTabs.swapAt(index, index + 1)
            lastSyncedDescriptors = descriptors(from: store)

        case .rex(let host, let sessionId, _, let windowId, _):
            guard host.isLocal else { return }
            guard !K9DemoMode.isEnabled else {
                store.errorMessage = K9DemoMode.unavailableMessage
                return
            }
            guard let windows = store.rexSessions.first(where: { $0.sessionId == sessionId })?.windowList,
                  windows.count > 1,
                  let index = windows.firstIndex(where: { $0.windowId == windowId }),
                  index < windows.count - 1
            else {
                return
            }
            let beforeWindowId: String? = index + 2 < windows.count ? windows[index + 2].windowId : nil
            let rollbackBeforeWindowId = windows[index + 1].windowId
            store.optimisticMoveRexWindow(sessionId: sessionId, windowId: windowId, beforeWindowId: beforeWindowId)
            do {
                try await rexControl.moveWindow(sessionId: sessionId, windowId: windowId, beforeWindowId: beforeWindowId)
                await store.refreshSnapshot()
            } catch {
                store.optimisticMoveRexWindow(sessionId: sessionId, windowId: windowId, beforeWindowId: rollbackBeforeWindowId)
                store.errorMessage = errorMessage(for: error, host: host, failure: String(localized: "Couldn't move the tab."))
                await store.refreshSnapshot()
            }
        }
    }

    public func destinationSessions(for descriptor: K9TerminalDescriptor, store: K9Store) -> [RexSessionInfo] {
        guard case .rex(let host, let currentSessionId, _, _, _) = descriptor.kind, host.isLocal else {
            return []
        }
        let ordered = store.rexSessions.filter { $0.label == "k9" } + store.rexSessions.filter { $0.label != "k9" }
        return ordered.filter { $0.sessionId != currentSessionId }
    }

    public func moveTab(_ descriptor: K9TerminalDescriptor, toSession targetSessionId: String, store: K9Store) async {
        guard case .rex(let host, let sourceSessionId, _, let windowId, _) = descriptor.kind, host.isLocal else {
            return
        }
        guard sourceSessionId != targetSessionId else { return }
        guard !K9DemoMode.isEnabled else {
            store.errorMessage = K9DemoMode.unavailableMessage
            return
        }
        guard let targetSession = store.rexSessions.first(where: { $0.sessionId == targetSessionId }) else {
            return
        }
        let oldTabId = descriptor.id
        let newTabId = K9TerminalTabKind.rexTabId(sessionId: targetSessionId, windowId: windowId)
        guard !transferringTabIds.contains(oldTabId) else { return }

        let sourceWindows = store.rexSessions.first(where: { $0.sessionId == sourceSessionId })?.windowList ?? []
        let rollbackBeforeWindowId: String? = {
            guard let index = sourceWindows.firstIndex(where: { $0.windowId == windowId }),
                  index + 1 < sourceWindows.count
            else {
                return nil
            }
            return sourceWindows[index + 1].windowId
        }()

        let wasActive = activeTabId == oldTabId
        let wasInspectorVisible = inspectorVisibleTabId == oldTabId
        let previousLayout = tabLayouts[oldTabId]

        transferringTabIds.insert(oldTabId)
        inFlightTransferTargetTabIds.insert(newTabId)
        store.beginRexWindowTransfer(fromSessionId: sourceSessionId, windowId: windowId)
        defer {
            store.endRexWindowTransfer(fromSessionId: sourceSessionId, windowId: windowId)
            transferringTabIds.remove(oldTabId)
            inFlightTransferTargetTabIds.remove(newTabId)
        }

        store.optimisticTransferRexWindow(
            fromSessionId: sourceSessionId,
            windowId: windowId,
            toSessionId: targetSessionId
        )
        store.migrateLiveRexTabState(from: oldTabId, to: newTabId)

        cleanupTab(tabId: oldTabId)
        replaceRecentTabId(from: oldTabId, to: newTabId)
        rexTabMetadataByTabId[newTabId] = RexTabMetadata(
            host: .local,
            sessionId: targetSessionId,
            sessionLabel: targetSession.label,
            windowId: windowId
        )
        if let previousLayout {
            tabLayouts[newTabId] = Self.migratedLayout(previousLayout, fromTabId: oldTabId, toTabId: newTabId)
        }
        if wasActive {
            setActiveTabIdWithoutNotification(newTabId)
        }
        if wasInspectorVisible {
            inspectorVisibleTabId = newTabId
        }
        lastSyncedDescriptors = descriptors(from: store)
        syncLayoutWatchers()
        updateSurfaceVisibility()

        do {
            try await rexControl.transferWindow(
                sessionId: sourceSessionId,
                windowId: windowId,
                toSessionId: targetSessionId,
                beforeWindowId: nil,
                focus: wasActive
            )
            inFlightTransferTargetTabIds.remove(newTabId)
            if let movedDescriptor = descriptors(from: store).first(where: { $0.id == newTabId }) {
                if activeTabId == newTabId, isLiveRexTabVisible {
                    _ = ensureSession(for: movedDescriptor)
                    syncLayoutWatchers()
                    updateSurfaceVisibility()
                    if let view = try? await rexControl.fetchSessionView(sessionId: targetSessionId) {
                        applyRexSessionView(view, sessionId: targetSessionId)
                    } else {
                        requestRexViewSync(sessionId: targetSessionId)
                    }
                    claimActiveRexSessionsIfNeeded(force: true)
                    if !shouldSuppressTerminalAutoFocus {
                        focusedSession(forTabId: newTabId)?.focusTerminal()
                    }
                } else if inspectorVisibleTabId == newTabId {
                    _ = ensureSession(for: movedDescriptor)
                    updateSurfaceVisibility()
                }
            }
            if layoutWatchers[sourceSessionId] != nil {
                requestRexViewSync(sessionId: sourceSessionId)
            }
            await store.refreshSnapshot()
        } catch {
            rollbackFailedTransfer(
                descriptor: descriptor,
                sourceSessionId: sourceSessionId,
                targetSessionId: targetSessionId,
                windowId: windowId,
                oldTabId: oldTabId,
                newTabId: newTabId,
                rollbackBeforeWindowId: rollbackBeforeWindowId,
                store: store,
                errorMessage: errorMessage(for: error, host: .local, failure: String(localized: "Couldn't move the tab."))
            )
            await store.refreshSnapshot()
        }
    }

    public func closeConfirmationReason(for descriptor: K9TerminalDescriptor, store: K9Store) -> String? {
        switch descriptor.kind {
        case .localShell:
            let paneIds = tabPaneIds[descriptor.id] ?? [descriptor.id]
            for paneId in paneIds {
                let session = paneSessionsById[paneId] ?? (paneId == descriptor.id ? sessionsById[descriptor.id] : nil)
                if let artwork = Self.detectedAgentArtwork(fromTitle: session?.viewState.title) {
                    return String(localized: "\(artwork.displayName) is still running in this tab.")
                }
            }

        case .rex(let host, let sessionId, _, _, let fallbackBlockId):
            let windowMeta = store.liveRexWindowMeta(for: descriptor.id)
            var statusesToCheck: [K9LiveRexAgentStatus] = []
            if let windowStatus = windowMeta?.agentStatus {
                statusesToCheck.append(windowStatus)
            }
            if let panes = windowMeta?.panesByBlockId.values {
                for pane in panes {
                    if let status = pane.agentStatus {
                        statusesToCheck.append(status)
                    }
                }
            }
            if let blocked = statusesToCheck.first(where: { $0.state == .blocked }) {
                let name = Self.resolvedAgentDisplayName(app: blocked.app, process: nil)
                return String(localized: "\(name) is waiting for a response in this tab.")
            }
            if let working = statusesToCheck.first(where: { $0.state == .working }) {
                let name = Self.resolvedAgentDisplayName(app: working.app, process: nil)
                return String(localized: "\(name) is still working in this tab.")
            }

            var blockIds: Set<String> = Set(windowMeta?.panesByBlockId.keys ?? [:].keys)
            if !fallbackBlockId.isEmpty {
                blockIds.insert(fallbackBlockId)
            }
            for paneId in tabPaneIds[descriptor.id] ?? [] {
                if let resolved = resolveRexBlockId(tabId: descriptor.id, paneId: paneId), !resolved.isEmpty {
                    blockIds.insert(resolved)
                }
            }
            for blockId in blockIds {
                if let cachedStatuses = blockProgramStatuses(
                    host: host,
                    sessionId: sessionId,
                    blockId: blockId,
                    store: store
                ) {
                    let active = cachedStatuses.filter { $0.state == .working || $0.state == .blocked }
                    if let aggregated = K9LiveRexAgentStatus.aggregate(active) {
                        let process = blockProcess(host: host, sessionId: sessionId, blockId: blockId, store: store)
                        let name = Self.resolvedAgentDisplayName(app: aggregated.app, process: process)
                        if aggregated.state == .blocked {
                            return String(localized: "\(name) is waiting for a response in this tab.")
                        }
                        return String(localized: "\(name) is still working in this tab.")
                    }
                }
                if let process = blockProcess(host: host, sessionId: sessionId, blockId: blockId, store: store),
                   let artwork = Self.detectedAgentArtwork(from: process)
                {
                    return String(localized: "\(artwork.displayName) is still running in this tab.")
                }
            }

            if let taskId = descriptor.matchedTaskId,
               let task = store.task(for: taskId)
            {
                let taskStatus = store.agentStatuses[task.id]
                if task.status == .awaitingInput || taskStatus?.state == .blocked {
                    let name = Self.resolvedAgentDisplayName(
                        app: taskStatus?.app ?? task.engine ?? store.defaultEngine(for: task),
                        process: nil
                    )
                    return String(localized: "\(name) is waiting for a response in this tab.")
                }
                if task.isRunningInRex || taskStatus?.isActive == true {
                    let name = Self.resolvedAgentDisplayName(
                        app: taskStatus?.app ?? task.engine ?? store.defaultEngine(for: task),
                        process: nil
                    )
                    return String(localized: "\(name) is still working in this tab.")
                }
            }
        }

        if store.isLiveRexTabUnread(descriptor.id) {
            if store.isLiveRexTabManuallyUnread(descriptor.id) {
                return String(localized: "You marked this tab as unread to come back to it.")
            }
            return String(localized: "This tab has an unread response you haven't seen.")
        }

        return nil
    }

    public func closeTab(_ descriptor: K9TerminalDescriptor, store: K9Store) async {
        switch descriptor.kind {
        case .localShell:
            closeLocalTab(id: descriptor.id, store: store)
        case .rex(let host, let sessionId, _, let windowId, _):
            guard !K9DemoMode.isEnabled else {
                store.errorMessage = K9DemoMode.unavailableMessage
                return
            }
            guard !closingTabIds.contains(descriptor.id) else { return }
            closingTabIds.insert(descriptor.id)
            defer { closingTabIds.remove(descriptor.id) }

            let control = controlClient(for: host)
            var isClosed = false
            do {
                try await control.closeWindow(sessionId: sessionId, windowId: windowId)
                isClosed = true
            } catch let error as RexCallError where error.isGone {
                isClosed = true
            } catch {
                guard isCurrent(control, for: host) else { return }
                if host.isLocal {
                    isClosed = await RexCLIRunner.closeWindow(sessionId: sessionId, windowId: windowId)
                }
                if !isClosed {
                    isClosed = await isRexWindowGone(control: control, sessionId: sessionId, windowId: windowId)
                }
                guard isCurrent(control, for: host) else { return }
                if !isClosed {
                    store.errorMessage = errorMessage(for: error, host: host, failure: String(localized: "Couldn't close the tab."))
                    return
                }
            }
            guard isClosed, isCurrent(control, for: host) else { return }
            removeClosedRexTabs([descriptor.id], store: store)
            if host.isLocal {
                await store.refreshSnapshot()
            }
        }
    }

    private func rollbackFailedTransfer(
        descriptor: K9TerminalDescriptor,
        sourceSessionId: String,
        targetSessionId: String,
        windowId: String,
        oldTabId: String,
        newTabId: String,
        rollbackBeforeWindowId: String?,
        store: K9Store,
        errorMessage: String
    ) {
        inFlightTransferTargetTabIds.remove(newTabId)
        store.optimisticTransferRexWindow(
            fromSessionId: targetSessionId,
            windowId: windowId,
            toSessionId: sourceSessionId
        )
        if let rollbackBeforeWindowId {
            store.optimisticMoveRexWindow(
                sessionId: sourceSessionId,
                windowId: windowId,
                beforeWindowId: rollbackBeforeWindowId
            )
        }
        store.migrateLiveRexTabState(from: newTabId, to: oldTabId)
        cleanupTab(tabId: newTabId)
        replaceRecentTabId(from: newTabId, to: oldTabId)
        if activeTabId == newTabId {
            setActiveTabIdWithoutNotification(oldTabId)
        }
        if inspectorVisibleTabId == newTabId {
            inspectorVisibleTabId = oldTabId
        }
        lastSyncedDescriptors = descriptors(from: store)
        let restored = lastSyncedDescriptors.first(where: { $0.id == oldTabId }) ?? descriptor
        if activeTabId == oldTabId, isLiveRexTabVisible {
            _ = ensureSession(for: restored)
        } else if inspectorVisibleTabId == oldTabId {
            _ = ensureSession(for: restored)
        }
        syncLayoutWatchers()
        updateSurfaceVisibility()
        store.errorMessage = errorMessage
    }

    private func setActiveTabIdWithoutNotification(_ tabId: String?) {
        suppressActiveTabChangeNotification = true
        activeTabId = tabId
        suppressActiveTabChangeNotification = false
    }

    private func replaceRecentTabId(from oldTabId: String, to newTabId: String) {
        var updated: [String] = []
        updated.reserveCapacity(recentTabIds.count)
        var seen: Set<String> = []
        for id in recentTabIds {
            let mapped = id == oldTabId ? newTabId : id
            if seen.insert(mapped).inserted {
                updated.append(mapped)
            }
        }
        recentTabIds = updated
    }

    private static func isDefaultRexWindowLabel(_ label: String, windowId: String) -> Bool {
        label == "Window \(windowId.suffix(8))"
    }

    private static func migratedPaneId(_ paneId: String, fromTabId oldTabId: String, toTabId newTabId: String) -> String {
        if paneId == oldTabId {
            return newTabId
        }
        let prefix = "\(oldTabId)::block::"
        if paneId.hasPrefix(prefix) {
            return "\(newTabId)::block::\(paneId.dropFirst(prefix.count))"
        }
        return paneId
    }

    private static func migratedLayout(
        _ layout: K9TerminalTabLayout,
        fromTabId oldTabId: String,
        toTabId newTabId: String
    ) -> K9TerminalTabLayout {
        K9TerminalTabLayout(
            root: layout.root.mappingLeaves { paneId in
                migratedPaneId(paneId, fromTabId: oldTabId, toTabId: newTabId)
            },
            focusedPaneId: migratedPaneId(layout.focusedPaneId, fromTabId: oldTabId, toTabId: newTabId),
            zoomedPaneId: layout.zoomedPaneId.map { migratedPaneId($0, fromTabId: oldTabId, toTabId: newTabId) }
        )
    }

    func removeClosedRexTabs(_ tabIds: Set<String>, store: K9Store) {
        lastStore = store
        let currentBeforeHide = descriptors(from: store)
        let closesActiveTab = activeTabId.map(tabIds.contains) ?? false
        let closedActiveTabId = closesActiveTab ? activeTabId : nil
        let previous: [K9TerminalDescriptor] = {
            if let closedActiveTabId,
               !currentBeforeHide.contains(where: { $0.id == closedActiveTabId }),
               !lastSyncedDescriptors.isEmpty
            {
                return lastSyncedDescriptors
            }
            return currentBeforeHide
        }()
        var localTabIds: Set<String> = []
        var remoteTabIdsByHostId: [String: Set<String>] = [:]
        for tabId in tabIds {
            if case .remote(let hostId) = K9TerminalTabKind.rexHost(ofTabId: tabId) {
                remoteTabIdsByHostId[hostId, default: []].insert(tabId)
            } else {
                localTabIds.insert(tabId)
            }
        }
        if !localTabIds.isEmpty {
            store.hideClosedRexTabs(localTabIds)
        }
        for (hostId, hostTabIds) in remoteTabIdsByHostId {
            remoteHosts[hostId]?.catalog.removeTabs(hostTabIds)
        }
        if !remoteTabIdsByHostId.isEmpty {
            refreshRemoteHosts(resync: false)
        }
        let remaining = descriptors(from: store)
        let successor = closedActiveTabId.flatMap { closedId in
            Self.successorDescriptor(
                closingTabId: closedId,
                previous: previous,
                remaining: autoSelectable(remaining),
                recentTabIds: recentTabIds
            )
        }
        if closesActiveTab {
            activeTabId = successor?.id
        }
        syncWithStore(store)
        if closesActiveTab, let successor, isLiveRexTabVisible {
            focusActivatedTab(successor)
        }
    }

    private func isRexWindowGone(control: RexControlClient, sessionId: String, windowId: String) async -> Bool {
        do {
            let view = try await control.fetchSessionView(sessionId: sessionId)
            applyRexSessionView(view, sessionId: sessionId)
            return !RexControlClient.windowExists(in: view, windowId: windowId)
        } catch {
            return (error as? RexCallError)?.isGone == true
        }
    }

    public func zoomIn() {
        appearance.fontSize = min(K9TerminalAppearance.fontSizeRange.upperBound, appearance.fontSize + 1)
    }

    public func zoomOut() {
        appearance.fontSize = max(K9TerminalAppearance.fontSizeRange.lowerBound, appearance.fontSize - 1)
    }

    public func resetZoom() {
        appearance.fontSize = K9TerminalAppearance.rexDefaults().fontSize
    }

    public func matchRexApp() {
        appearance = .rexDefaults()
    }

    public func forceTearDownAllRexSessions() {
        cancelIdleTeardown()
        tearDownRexSessions()
    }

    public func shutdownAll() {
        cancelIdleTeardown()
        stopAllLayoutWatchers()
        for session in paneSessionsById.values {
            session.cleanup()
        }
        if !K9DemoMode.isEnabled {
            hostDirectory.stop()
        }
        for entry in remoteHosts.values {
            entry.catalog.stop()
            entry.monitor?.stop()
            entry.control.retire(removingStoredState: false)
        }
        remoteHosts.removeAll()
        remoteHostOrder.removeAll()
        if !remoteHostSessions.isEmpty {
            remoteHostSessions = []
        }
        if !remoteHostSections.isEmpty {
            remoteHostSections = []
        }
        if !remoteWindowMetaByTabId.isEmpty {
            remoteWindowMetaByTabId = [:]
        }
        if !creatingRemoteHostIds.isEmpty {
            creatingRemoteHostIds = []
        }
        paneSessionsById.removeAll()
        sessionsById.removeAll()
        tabLayouts.removeAll()
        tabPaneIds.removeAll()
        tabIdByPaneId.removeAll()
        rexBlockIdByPaneId.removeAll()
        rexTabMetadataByTabId.removeAll()
        sessionViewRevisions.removeAll()
        inFlightViewSyncSessions.removeAll()
        pendingViewSyncSessions.removeAll()
        splittingTabIds.removeAll()
        closingTabIds.removeAll()
        transferringTabIds.removeAll()
        inFlightTransferTargetTabIds.removeAll()
        rexSessionLRU.removeAll()
        recentTabIds.removeAll()
        cachedDescriptors.removeAll()
        lastSyncedDescriptors.removeAll()
        cachedDescriptorsKey = nil
        localDefaultTitlesByTabId.removeAll()
        localTabs.removeAll()
        pendingFocusPaneId = nil
        pendingCloseTabDescriptor = nil
        renameTabRequest = nil
        activeTabId = nil
    }

    public func shutdownForTermination(timeout: TimeInterval) {
        cancelIdleTeardown()
        stopAllLayoutWatchers()
        let group = DispatchGroup()
        for session in paneSessionsById.values {
            session.closeForTermination(group: group)
        }
        rexControl.closeForTermination(group: group)
        for entry in remoteHosts.values {
            entry.control.closeForTermination(group: group)
        }
        _ = group.wait(timeout: .now() + timeout)
    }

    private static func rexPaneId(tabId: String, blockId: String) -> String {
        "\(tabId)::block::\(blockId)"
    }

    private func resolveRexBlockId(tabId: String, paneId: String) -> String? {
        if let mapped = rexBlockIdByPaneId[paneId], !mapped.isEmpty {
            return mapped
        }
        if let session = paneSessionsById[paneId] {
            if let resolved = session.resolvedBlockId, !resolved.isEmpty {
                return resolved
            }
            if case .rex(_, _, _, _, let blockId) = session.kind, !blockId.isEmpty {
                return blockId
            }
        }
        if let session = sessionsById[tabId] {
            if let resolved = session.resolvedBlockId, !resolved.isEmpty {
                return resolved
            }
            if case .rex(_, _, _, _, let blockId) = session.kind, !blockId.isEmpty {
                return blockId
            }
        }
        return nil
    }

    private func requestPaneFocus(_ paneId: String) {
        guard !shouldSuppressTerminalAutoFocus else { return }
        pendingFocusPaneId = paneId
        focusRequestNonce += 1
        paneSessionsById[paneId]?.focusTerminal()
    }

    private func splitLocalTab(
        tabId: String,
        focusedSession: K9TerminalSession,
        initialWorkingDirectory: String,
        direction: K9SplitDirection
    ) {
        let currentLayout = layout(forTabId: tabId)
        let focusedPaneId = currentLayout.focusedPaneId
        let resolvedDir = K9TerminalPathNormalizer.normalizeLocalDirectory(focusedSession.viewState.workingDirectory)
            ?? K9TerminalPathNormalizer.normalizeLocalDirectory(initialWorkingDirectory)
            ?? NSHomeDirectory()

        let newPaneUuid = UUID().uuidString
        let newPaneId = "local:\(newPaneUuid)"
        let kind = K9TerminalTabKind.localShell(id: newPaneUuid, workingDirectory: resolvedDir)
        observeAppAppearance()

        let newSession = K9TerminalSession(
            kind: kind,
            paneId: newPaneId,
            pinToBlock: false,
            appearance: appearance,
            lastRexTheme: lastRexTheme,
            prefersDarkColors: prefersDarkColors,
            control: rexControl,
            onRexTheme: { [weak self] theme in
                self?.noteRexTheme(theme)
            },
            onLocalExit: { [weak self] in
                self?.handleLocalPaneExited(tabId: tabId, paneId: newPaneId)
            }
        )
        newSession.onMouseDownFocus = { [weak self] in
            self?.focusPane(tabId: tabId, paneId: newPaneId)
        }

        paneSessionsById[newPaneId] = newSession
        tabIdByPaneId[newPaneId] = tabId
        var paneSet = tabPaneIds[tabId] ?? [focusedPaneId]
        paneSet.insert(newPaneId)
        tabPaneIds[tabId] = paneSet

        let nextRoot = currentLayout.root.splitting(
            paneId: focusedPaneId,
            newPaneId: newPaneId,
            direction: direction,
            ratio: 0.5
        )
        tabLayouts[tabId] = K9TerminalTabLayout(
            root: nextRoot,
            focusedPaneId: newPaneId,
            zoomedPaneId: nil
        )
        sessionsById[tabId] = newSession
        updateSurfaceVisibility()
        requestPaneFocus(newPaneId)
    }

    public func closeLocalPane(tabId: String, paneId: String, store: K9Store? = nil) {
        guard let currentLayout = tabLayouts[tabId], currentLayout.paneCount > 1 else {
            closeLocalTab(id: tabId, store: store)
            return
        }
        guard currentLayout.root.contains(paneId: paneId) else {
            return
        }
        if let exited = paneSessionsById.removeValue(forKey: paneId) {
            exited.cleanup()
        }
        tabIdByPaneId.removeValue(forKey: paneId)
        tabPaneIds[tabId]?.remove(paneId)

        let removal = currentLayout.root.removing(paneId: paneId)
        guard let nextRoot = removal.node else {
            closeLocalTab(id: tabId, store: store)
            return
        }
        let nextFocused: String
        if currentLayout.focusedPaneId == paneId {
            nextFocused = removal.fallbackFocusPaneId ?? nextRoot.firstLeafPaneId
        } else if nextRoot.contains(paneId: currentLayout.focusedPaneId) {
            nextFocused = currentLayout.focusedPaneId
        } else {
            nextFocused = nextRoot.firstLeafPaneId
        }
        let nextZoomed = currentLayout.zoomedPaneId == paneId ? nil : currentLayout.zoomedPaneId
        tabLayouts[tabId] = K9TerminalTabLayout(
            root: nextRoot,
            focusedPaneId: nextFocused,
            zoomedPaneId: nextZoomed
        )
        if let focusedSession = paneSessionsById[nextFocused] {
            sessionsById[tabId] = focusedSession
        }
        updateSurfaceVisibility()
        if tabId == activeTabId, isLiveRexTabVisible {
            requestPaneFocus(nextFocused)
        }
    }

    public func runningAgentInfoForActivePane(store: K9Store) async -> K9RunningTerminalAgentInfo? {
        guard let tabId = activeTabId,
              let focused = focusedSession(forTabId: tabId)
        else {
            return nil
        }
        let currentLayout = layout(forTabId: tabId)
        let layoutMultiPane = currentLayout.paneCount > 1

        switch focused.kind {
        case .localShell:
            if let artwork = Self.detectedAgentArtwork(fromTitle: focused.viewState.title) {
                return K9RunningTerminalAgentInfo(
                    agentName: artwork.displayName,
                    isActivelyWorking: false,
                    statusMessage: nil,
                    isMultiPane: layoutMultiPane
                )
            }
            return nil

        case .rex(let host, let sessionId, _, let windowId, _):
            guard !K9DemoMode.isEnabled else { return nil }
            let control = controlClient(for: host)
            var blockId = resolveRexBlockId(tabId: tabId, paneId: currentLayout.focusedPaneId)
            if blockId == nil || blockId?.isEmpty == true {
                if let view = try? await control.fetchSessionView(sessionId: sessionId) {
                    guard isCurrent(control, for: host) else { return nil }
                    applyRexSessionView(view, sessionId: sessionId)
                    blockId = RexControlClient.focusedBlock(in: view, windowId: windowId)
                }
            }
            let effectiveIsMultiPane = layout(forTabId: tabId).paneCount > 1
                || (store.liveRexWindowMeta(for: tabId)?.paneCount ?? 1) > 1

            var statuses: [RexProgramStatus] = []
            var process: RexTerminalProcess?
            if let blockId, !blockId.isEmpty {
                let cachedStatuses = blockProgramStatuses(host: host, sessionId: sessionId, blockId: blockId, store: store)
                let cachedProcess = blockProcess(host: host, sessionId: sessionId, blockId: blockId, store: store)
                if let cachedStatuses, let cachedProcess {
                    statuses = cachedStatuses
                    process = cachedProcess
                } else if let cachedStatuses {
                    statuses = cachedStatuses
                    process = await control.queryTerminalProcess(sessionId: sessionId, blockId: blockId)
                } else if let cachedProcess {
                    process = cachedProcess
                    statuses = await control.queryTerminalProgramStatus(sessionId: sessionId, blockId: blockId)
                } else {
                    async let fetchedStatuses = control.queryTerminalProgramStatus(sessionId: sessionId, blockId: blockId)
                    async let fetchedProcess = control.queryTerminalProcess(sessionId: sessionId, blockId: blockId)
                    (statuses, process) = await (fetchedStatuses, fetchedProcess)
                }
                guard isCurrent(control, for: host) else { return nil }
            }

            let activeStatuses = statuses.filter { $0.state == .working || $0.state == .blocked }
            if let aggregated = K9LiveRexAgentStatus.aggregate(activeStatuses) {
                let agentName = Self.resolvedAgentDisplayName(app: aggregated.app, process: process)
                return K9RunningTerminalAgentInfo(
                    agentName: agentName,
                    isActivelyWorking: true,
                    statusMessage: aggregated.message,
                    isMultiPane: effectiveIsMultiPane
                )
            }

            if let artwork = Self.detectedAgentArtwork(from: process) {
                return K9RunningTerminalAgentInfo(
                    agentName: artwork.displayName,
                    isActivelyWorking: false,
                    statusMessage: nil,
                    isMultiPane: effectiveIsMultiPane
                )
            }

            if !effectiveIsMultiPane,
               let descriptor = descriptors(from: store).first(where: { $0.id == tabId }),
               let taskId = descriptor.matchedTaskId,
               let task = store.task(for: taskId),
               task.isRunningInRex || task.status == .awaitingInput
            {
                let taskStatus = store.agentStatuses[task.id]
                let agentName = Self.resolvedAgentDisplayName(
                    app: taskStatus?.app ?? task.engine ?? store.defaultEngine(for: task),
                    process: process
                )
                return K9RunningTerminalAgentInfo(
                    agentName: agentName,
                    isActivelyWorking: task.isRunningInRex || taskStatus?.isActive == true,
                    statusMessage: taskStatus?.message,
                    isMultiPane: false
                )
            }

            return nil
        }
    }

    public func closeActivePane(store: K9Store) async {
        guard let tabId = activeTabId,
              let focused = focusedSession(forTabId: tabId)
        else {
            return
        }
        let currentLayout = layout(forTabId: tabId)

        switch focused.kind {
        case .localShell:
            if currentLayout.paneCount > 1 {
                closeLocalPane(tabId: tabId, paneId: currentLayout.focusedPaneId, store: store)
            } else {
                closeLocalTab(id: tabId, store: store)
            }

        case .rex(let host, let sessionId, _, let windowId, _):
            guard !K9DemoMode.isEnabled else {
                store.errorMessage = K9DemoMode.unavailableMessage
                return
            }
            guard !closingTabIds.contains(tabId) else { return }
            closingTabIds.insert(tabId)
            defer { closingTabIds.remove(tabId) }

            let control = controlClient(for: host)
            var blockId = resolveRexBlockId(tabId: tabId, paneId: currentLayout.focusedPaneId)
            if blockId == nil || blockId?.isEmpty == true {
                if let view = try? await control.fetchSessionView(sessionId: sessionId) {
                    guard isCurrent(control, for: host) else { return }
                    applyRexSessionView(view, sessionId: sessionId)
                    blockId = RexControlClient.focusedBlock(in: view, windowId: windowId)
                }
            }
            if let blockId, !blockId.isEmpty {
                do {
                    try await control.closeBlock(sessionId: sessionId, blockId: blockId)
                } catch {
                    guard isCurrent(control, for: host) else { return }
                    guard (error as? RexCallError)?.isGone == true else {
                        store.errorMessage = errorMessage(
                            for: error,
                            host: host,
                            failure: String(localized: "Couldn't close the pane.")
                        )
                        return
                    }
                }
            }

            guard isCurrent(control, for: host) else { return }
            guard await isRexWindowGone(control: control, sessionId: sessionId, windowId: windowId) else { return }
            guard isCurrent(control, for: host) else { return }
            removeClosedRexTabs([tabId], store: store)
        }
    }

    static func detectedAgentArtwork(fromTitle rawTitle: String?) -> K9HarnessArtwork? {
        guard let trimmed = rawTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if let direct = K9HarnessMark.artwork(for: trimmed) {
            return direct
        }
        let punctuation = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        for rawToken in trimmed.split(whereSeparator: { $0.isWhitespace }) {
            let token = String(rawToken)
            if token.contains("/") || token.hasPrefix("~") {
                continue
            }
            let cleaned = token.trimmingCharacters(in: punctuation.inverted)
            guard !cleaned.isEmpty else { continue }
            if let artwork = K9HarnessMark.artwork(for: cleaned) {
                return artwork
            }
        }
        return nil
    }

    private static func detectedAgentArtwork(from process: RexTerminalProcess?) -> K9HarnessArtwork? {
        guard let process else { return nil }
        if let foreground = process.foreground,
           let artwork = detectedAgentArtwork(from: foreground, skipShells: false)
        {
            return artwork
        }
        for ancestor in process.ancestors {
            if let artwork = detectedAgentArtwork(from: ancestor, skipShells: true) {
                return artwork
            }
        }
        if let child = process.child,
           let artwork = detectedAgentArtwork(from: child, skipShells: true)
        {
            return artwork
        }
        return nil
    }

    private static func detectedAgentArtwork(from info: RexProcessInfo, skipShells: Bool) -> K9HarnessArtwork? {
        let candidates = processCandidates(from: info)
        for candidate in candidates {
            if skipShells && shellProcessNames.contains(candidate.lowercased()) {
                continue
            }
            if let artwork = K9HarnessMark.artwork(for: candidate) {
                return artwork
            }
        }
        return nil
    }

    private static func processCandidates(from info: RexProcessInfo) -> [String] {
        var result: [String] = []
        if let script = processBasename(info.script) {
            result.append(script)
        }
        if let argv0 = processBasename(stripLeadingDash(info.argv0)) {
            result.append(argv0)
        }
        if let name = processBasename(info.name) {
            result.append(name)
        }
        if let invoked = processBasename(info.invokedPath) {
            result.append(invoked)
        }
        if let path = processBasename(info.path) {
            result.append(path)
        }
        return result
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

    private static func processBasename(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let component = (trimmed as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return component.isEmpty ? nil : component
    }

    private static func resolvedAgentDisplayName(app: String?, process: RexTerminalProcess?) -> String {
        if let rawApp = app?.trimmingCharacters(in: .whitespacesAndNewlines), !rawApp.isEmpty {
            if let artwork = K9HarnessMark.artwork(for: rawApp) {
                return artwork.displayName
            }
            return rawApp
                .split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
        if let artwork = detectedAgentArtwork(from: process) {
            return artwork.displayName
        }
        return String(localized: "Agent")
    }

    private func recordRecentTab(_ tabId: String?) {
        guard let tabId else { return }
        if recentTabIds.first == tabId {
            return
        }
        recentTabIds.removeAll { $0 == tabId }
        recentTabIds.insert(tabId, at: 0)
        if recentTabIds.count > Self.maxRecentTabIds {
            recentTabIds.removeLast(recentTabIds.count - Self.maxRecentTabIds)
        }
    }

    private func focusActivatedTab(_ descriptor: K9TerminalDescriptor) {
        selectDescriptor(descriptor, revealsHost: false)
        if let focused = focusedSession(forTabId: descriptor.id) {
            requestPaneFocus(focused.id)
        }
    }

    private static func tabGroupKey(for descriptor: K9TerminalDescriptor) -> TabGroupKey {
        switch descriptor.kind {
        case .rex(_, let sessionId, _, _, _):
            return .rexSession(sessionId)
        case .localShell:
            return .local
        }
    }

    private static func tabGroupKey(
        forTabId tabId: String,
        in remaining: [K9TerminalDescriptor]
    ) -> TabGroupKey? {
        if tabId.hasPrefix("local:") {
            return .local
        }
        guard let host = K9TerminalTabKind.rexHost(ofTabId: tabId) else {
            return nil
        }
        let prefix = K9TerminalTabKind.rexTabIdPrefix(host: host)
        var matchedSessionId: String?
        for descriptor in remaining {
            if case .rex(_, let sessionId, _, _, _) = descriptor.kind,
               !sessionId.isEmpty,
               tabId.hasPrefix("\(prefix)\(sessionId):"),
               sessionId.count > (matchedSessionId?.count ?? 0)
            {
                matchedSessionId = sessionId
            }
        }
        if let matchedSessionId {
            return .rexSession(matchedSessionId)
        }
        let remainder = tabId.dropFirst(prefix.count)
        if let windowRange = remainder.range(of: ":window:") {
            let sessionId = String(remainder[..<windowRange.lowerBound])
            if !sessionId.isEmpty {
                return .rexSession(sessionId)
            }
        }
        return nil
    }

    private static func railOrderedDescriptors(_ descriptors: [K9TerminalDescriptor]) -> [K9TerminalDescriptor] {
        var k9: [K9TerminalDescriptor] = []
        var local: [K9TerminalDescriptor] = []
        var otherSessionOrder: [String] = []
        var otherBySessionId: [String: [K9TerminalDescriptor]] = [:]
        for descriptor in descriptors {
            if descriptor.kind.isLocalShell {
                local.append(descriptor)
            } else if descriptor.isK9Session {
                k9.append(descriptor)
            } else if let sessionId = descriptor.kind.rexSessionId {
                if otherBySessionId[sessionId] == nil {
                    otherSessionOrder.append(sessionId)
                }
                otherBySessionId[sessionId, default: []].append(descriptor)
            }
        }
        var result: [K9TerminalDescriptor] = []
        result.reserveCapacity(descriptors.count)
        result.append(contentsOf: k9)
        result.append(contentsOf: local)
        for sessionId in otherSessionOrder {
            if let group = otherBySessionId[sessionId] {
                result.append(contentsOf: group)
            }
        }
        return result
    }

    private static func successorDescriptor(
        closingTabId: String,
        previous: [K9TerminalDescriptor],
        remaining: [K9TerminalDescriptor],
        recentTabIds: [String]
    ) -> K9TerminalDescriptor? {
        let orderedPrevious = railOrderedDescriptors(previous)
        let orderedRemaining = railOrderedDescriptors(remaining)
        guard !orderedRemaining.isEmpty else { return nil }

        let remainingById = Dictionary(
            orderedRemaining.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let closingIndex = orderedPrevious.firstIndex(where: { $0.id == closingTabId })
        let closingGroup = closingIndex.map { tabGroupKey(for: orderedPrevious[$0]) }
            ?? tabGroupKey(forTabId: closingTabId, in: orderedRemaining)

        if let closingGroup {
            let remainingInGroup = orderedRemaining.filter { tabGroupKey(for: $0) == closingGroup }
            if !remainingInGroup.isEmpty {
                let remainingInGroupById = Dictionary(
                    remainingInGroup.map { ($0.id, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                for tabId in recentTabIds where tabId != closingTabId {
                    if let match = remainingInGroupById[tabId] {
                        return match
                    }
                }
                let previousInGroup = orderedPrevious.filter { tabGroupKey(for: $0) == closingGroup }
                if let groupIndex = previousInGroup.firstIndex(where: { $0.id == closingTabId }) {
                    if let prev = previousInGroup[..<groupIndex]
                        .last(where: { remainingInGroupById[$0.id] != nil })
                        .flatMap({ remainingInGroupById[$0.id] })
                    {
                        return prev
                    }
                    if let next = previousInGroup[groupIndex...]
                        .first(where: { remainingInGroupById[$0.id] != nil })
                        .flatMap({ remainingInGroupById[$0.id] })
                    {
                        return next
                    }
                }
                return remainingInGroup.first
            }
        }

        for tabId in recentTabIds where tabId != closingTabId {
            if let match = remainingById[tabId] {
                return match
            }
        }

        if let closingIndex {
            if let prev = orderedPrevious[..<closingIndex]
                .last(where: { remainingById[$0.id] != nil })
                .flatMap({ remainingById[$0.id] })
            {
                return prev
            }
            if let next = orderedPrevious[closingIndex...]
                .first(where: { remainingById[$0.id] != nil })
                .flatMap({ remainingById[$0.id] })
            {
                return next
            }
        }

        return orderedRemaining.first
    }

    private func handleLocalPaneExited(tabId: String, paneId: String) {
        closeLocalPane(tabId: tabId, paneId: paneId)
    }

    private func performRexSplit(
        tabId: String,
        host: RexHostID,
        sessionId: String,
        windowId: String,
        knownAnchorBlockId: String?,
        fallbackSurfaceCwd: String?,
        direction: K9SplitDirection
    ) async {
        let control = controlClient(for: host)
        var anchorBlockId = knownAnchorBlockId
        if anchorBlockId == nil {
            if let view = try? await control.fetchSessionView(sessionId: sessionId) {
                applyRexSessionView(view, sessionId: sessionId)
                anchorBlockId = RexControlClient.focusedBlock(in: view, windowId: windowId)
            }
        }
        guard let anchorBlockId, !anchorBlockId.isEmpty else { return }

        var resolvedCwd = await control.queryTerminalPwd(sessionId: sessionId, blockId: anchorBlockId)
        if resolvedCwd == nil {
            resolvedCwd = await control.queryTerminalProcessCwd(sessionId: sessionId, blockId: anchorBlockId)
        }
        if resolvedCwd == nil {
            resolvedCwd = fallbackSurfaceCwd
        }

        guard let createdBlockIds = try? await control.newSplit(
            sessionId: sessionId,
            anchorBlockId: anchorBlockId,
            direction: direction,
            ratio: 0.5,
            cwd: resolvedCwd,
            focus: true
        ) else {
            return
        }

        let targetBlockId = createdBlockIds.first
        if let view = try? await control.fetchSessionView(sessionId: sessionId) {
            applyRexSessionView(view, sessionId: sessionId, focusNewlyAppearedBlockId: targetBlockId)
        } else {
            requestRexViewSync(sessionId: sessionId)
        }
    }

    private func controlClient(for host: RexHostID) -> RexControlClient {
        switch host {
        case .local:
            return rexControl
        case .remote(let hostId):
            return remoteHosts[hostId]?.control ?? detachedRemoteControl
        }
    }

    private func host(forSessionId sessionId: String) -> RexHostID? {
        rexTabMetadataByTabId.values.first(where: { $0.sessionId == sessionId })?.host
    }

    private func isCurrent(_ control: RexControlClient, for host: RexHostID) -> Bool {
        switch host {
        case .local:
            return true
        case .remote(let hostId):
            return remoteHosts[hostId]?.control === control
        }
    }

    private func blockProcess(
        host: RexHostID,
        sessionId: String,
        blockId: String,
        store: K9Store
    ) -> RexTerminalProcess? {
        switch host {
        case .local:
            return store.liveRexBlockProcess(sessionId: sessionId, blockId: blockId)
        case .remote(let hostId):
            return remoteHosts[hostId]?.monitor?.blockProcess(sessionId: sessionId, blockId: blockId)
        }
    }

    private func blockProgramStatuses(
        host: RexHostID,
        sessionId: String,
        blockId: String,
        store: K9Store
    ) -> [RexProgramStatus]? {
        switch host {
        case .local:
            return store.liveRexBlockProgramStatuses(sessionId: sessionId, blockId: blockId)
        case .remote(let hostId):
            return remoteHosts[hostId]?.monitor?.blockProgramStatuses(sessionId: sessionId, blockId: blockId)
        }
    }

    private func autoSelectable(_ descriptors: [K9TerminalDescriptor]) -> [K9TerminalDescriptor] {
        descriptors.filter { descriptor in
            guard case .remote(let hostId)? = descriptor.host else { return true }
            guard sessionsById[descriptor.id] != nil,
                  let section = remoteHostSections.first(where: { $0.id == hostId })
            else {
                return false
            }
            return !section.isCollapsed && section.phase == .sessions
        }
    }

    public func setHostCollapsed(_ collapsed: Bool, host: RexHostID) {
        guard !K9DemoMode.isEnabled else { return }
        switch host {
        case .local:
            guard isLocalHostCollapsed != collapsed else { return }
            isLocalHostCollapsed = collapsed
            UserDefaults.standard.set(collapsed, forKey: Self.localHostCollapsedDefaultsKey)
        case .remote(let hostId):
            if collapsed {
                guard collapsedHostIds.insert(hostId).inserted else { return }
            } else {
                guard collapsedHostIds.remove(hostId) != nil else { return }
                remoteHosts[hostId]?.control.retryNow()
            }
            saveCollapsedHostIds()
            refreshRemoteHosts()
        }
    }

    public func retryHost(_ hostId: String) {
        guard let entry = remoteHosts[hostId] else { return }
        entry.control.retryNow()
        if entry.catalog.isRunning {
            entry.catalog.retry()
        }
        refreshRemoteHosts()
    }

    public func reloadHostLists() {
        guard !K9DemoMode.isEnabled else { return }
        hostDirectory.reload()
        for section in remoteHostSections where !section.isCollapsed {
            switch section.phase {
            case .unreachable, .denied, .incompatible:
                retryHost(section.id)
            case .connecting, .sessions, .empty, .unsupported:
                if let entry = remoteHosts[section.id], entry.catalog.isRunning {
                    entry.control.refreshSessionList()
                }
            }
        }
    }

    private func saveCollapsedHostIds() {
        guard !K9DemoMode.isEnabled else { return }
        UserDefaults.standard.set(collapsedHostIds.sorted(), forKey: Self.collapsedHostIdsDefaultsKey)
    }

    private func hostDirectoryDidChange() {
        let records = hostDirectory.hosts
        var candidatesById: [String: [RexEndpoint]] = [:]
        for record in records {
            candidatesById[record.id] = record.candidates
        }

        var retired: [(control: RexControlClient, removesStoredState: Bool)] = []
        for (hostId, entry) in remoteHosts {
            let candidates = candidatesById[hostId]
            guard candidates != entry.candidates else { continue }
            entry.catalog.stop()
            entry.monitor?.stop()
            remoteHosts.removeValue(forKey: hostId)
            applyRemoteWindowMeta([:], hostId: hostId)
            retired.append((entry.control, candidates == nil))
        }

        for record in records {
            let hostId = record.id
            if remoteHosts[hostId] != nil {
                remoteHosts[hostId]?.record = record
                continue
            }
            let candidates = candidatesById[hostId] ?? []
            let control = RexControlClient(host: .remote(hostId), candidates: candidates)
            let catalog = RexSessionCatalog(host: .remote(hostId), control: control)
            catalog.onChange = { [weak self] in
                self?.refreshRemoteHosts()
            }
            remoteHosts[hostId] = RemoteHost(
                record: record,
                candidates: candidates,
                control: control,
                catalog: catalog
            )
        }
        remoteHostOrder = records.map(\.id)

        if hostDirectory.isLoaded {
            let listed = collapsedHostIds.intersection(remoteHostOrder)
            if listed != collapsedHostIds {
                collapsedHostIds = listed
                saveCollapsedHostIds()
            }
        }

        refreshRemoteHosts()

        for item in retired {
            item.control.retire(removingStoredState: item.removesStoredState)
        }
    }

    private func refreshRemoteHosts(resync: Bool = true) {
        guard !remoteHosts.isEmpty || !remoteHostSections.isEmpty else { return }
        if isRefreshingRemoteHosts {
            needsRemoteHostsRefresh = true
            return
        }
        isRefreshingRemoteHosts = true
        defer { isRefreshingRemoteHosts = false }
        repeat {
            needsRemoteHostsRefresh = false
            let mirrorChanged = deriveRemoteHostState()
            if mirrorChanged, resync, let lastStore {
                syncWithStore(lastStore)
            }
        } while needsRemoteHostsRefresh
    }

    private func deriveRemoteHostState() -> Bool {
        let localStatus = hostDirectory.localStatus
        var mountedSessionIdsByHostId: [String: Set<String>] = [:]
        for tabId in sessionsById.keys {
            guard let meta = rexTabMetadataByTabId[tabId], let hostId = meta.host.remoteId else { continue }
            mountedSessionIdsByHostId[hostId, default: []].insert(meta.sessionId)
        }
        var inUseIds = Set(mountedSessionIdsByHostId.keys)
        if let activeTabId, let activeHostId = K9TerminalTabKind.rexHost(ofTabId: activeTabId)?.remoteId {
            inUseIds.insert(activeHostId)
        }
        let visitOrder = remoteHostOrder.filter { inUseIds.contains($0) }
            + remoteHostOrder.filter { !inUseIds.contains($0) }
        var shownStatuses: [RexServerStatus] = []
        var hiddenIds: Set<String> = []
        for hostId in visitOrder {
            guard let entry = remoteHosts[hostId] else { continue }
            let serverStatus = entry.catalog.serverStatus
            var isHidden = false
            if let recordedHostId = entry.record.recordedHostId,
               let localHostId = localStatus?.hostId,
               recordedHostId == localHostId
            {
                isHidden = true
            } else if let serverStatus {
                if let localStatus, serverStatus.isSameServer(as: localStatus) {
                    isHidden = true
                } else if shownStatuses.contains(where: { serverStatus.isSameServer(as: $0) }) {
                    isHidden = true
                }
            }
            if isHidden {
                hiddenIds.insert(hostId)
            } else if let serverStatus {
                shownStatuses.append(serverStatus)
            }
        }
        let shownIds = remoteHostOrder.filter { remoteHosts[$0] != nil && !hiddenIds.contains($0) }

        let mirror = shownIds.compactMap { hostId in
            remoteHosts[hostId].map { RemoteHostSessions(hostId: hostId, sessions: $0.catalog.sessions) }
        }
        var mirrorChanged = false
        if mirror != remoteHostSessions {
            remoteHostSessions = mirror
            mirrorChanged = true
        }

        var demandIds: Set<String> = []
        for hostId in remoteHostOrder {
            guard let entry = remoteHosts[hostId] else { continue }
            let wantsRows = isLiveRexTabVisible && !collapsedHostIds.contains(hostId)
            let isMounted = mountedSessionIdsByHostId[hostId] != nil
            let hasDemand = !K9DemoMode.isEnabled
                && !hiddenIds.contains(hostId)
                && !entry.candidates.isEmpty
                && (wantsRows || isMounted)
            if hasDemand {
                demandIds.insert(hostId)
                if !entry.catalog.isRunning {
                    entry.catalog.start()
                }
            } else if entry.catalog.isRunning {
                entry.catalog.stop()
            }
        }

        var sections: [K9RemoteHostSection] = []
        for hostId in shownIds {
            guard let entry = remoteHosts[hostId] else { continue }
            let resolved = resolvedPhase(for: entry, hasDemand: demandIds.contains(hostId))
            if resolved.isSettled {
                remoteHosts[hostId]?.lastSettledPhase = resolved.phase
            }
            sections.append(
                K9RemoteHostSection(
                    id: hostId,
                    label: entry.record.label,
                    symbolName: entry.record.symbolName,
                    phase: resolved.phase,
                    isCollapsed: collapsedHostIds.contains(hostId)
                )
            )
        }
        if sections != remoteHostSections {
            remoteHostSections = sections
        }

        for hostId in remoteHostOrder {
            guard let entry = remoteHosts[hostId] else { continue }
            var watched: [RexSessionInfo] = []
            if let section = sections.first(where: { $0.id == hostId }) {
                if !section.isCollapsed, section.phase == .sessions {
                    watched = entry.catalog.sessions
                } else if let mountedSessionIds = mountedSessionIdsByHostId[hostId] {
                    watched = entry.catalog.sessions.filter { mountedSessionIds.contains($0.sessionId) }
                }
            }
            guard !watched.isEmpty else {
                if let monitor = entry.monitor {
                    remoteHosts[hostId]?.monitor = nil
                    remoteHosts[hostId]?.monitorInput = nil
                    monitor.stop()
                }
                applyRemoteWindowMeta([:], hostId: hostId)
                continue
            }
            let monitor = entry.monitor ?? makeRemoteMonitor(hostId: hostId, control: entry.control)
            if entry.monitor == nil {
                remoteHosts[hostId]?.monitor = monitor
            }
            let input = RemoteMonitorInput(sessions: watched, isActive: isLiveRexTabVisible)
            if entry.monitorInput != input {
                remoteHosts[hostId]?.monitorInput = input
                monitor.sync(sessions: watched, isActive: isLiveRexTabVisible, activeTabId: nil)
            }
        }

        return mirrorChanged
    }

    private func resolvedPhase(
        for entry: RemoteHost,
        hasDemand: Bool
    ) -> (phase: K9RemoteHostPhase, isSettled: Bool) {
        let status = entry.control.status
        if entry.candidates.isEmpty || status == .unsupported {
            return (.unsupported, true)
        }
        if hasDemand {
            switch status {
            case .denied:
                return (.denied, true)
            case .incompatible:
                return (.incompatible, true)
            case .unreachable(let reason):
                return (.unreachable(reason), true)
            case .online:
                switch entry.catalog.loadState {
                case .failed:
                    return (.unreachable(.sessionsUnavailable), true)
                case .loaded:
                    return (entry.catalog.hasWindows ? .sessions : .empty, true)
                case .idle, .loading:
                    break
                }
            case .idle, .connecting, .unsupported:
                break
            }
        }
        switch entry.lastSettledPhase {
        case .sessions?, .empty?:
            return (entry.catalog.hasWindows ? .sessions : .empty, false)
        default:
            return (.connecting, false)
        }
    }

    private func makeRemoteMonitor(hostId: String, control: RexControlClient) -> K9LiveRexMetadataMonitor {
        K9LiveRexMetadataMonitor(
            host: .remote(hostId),
            control: control,
            onChange: { [weak self] meta in
                self?.applyRemoteWindowMeta(meta, hostId: hostId)
            },
            onTabsClosed: { [weak self] tabIds in
                guard let self, let store = self.lastStore else { return }
                self.removeClosedRexTabs(tabIds, store: store)
            },
            isTabMuted: { _ in true }
        )
    }

    private func applyRemoteWindowMeta(_ meta: [String: K9LiveRexWindowMeta], hostId: String) {
        if meta.isEmpty, remoteWindowMetaByTabId.isEmpty {
            return
        }
        let prefix = K9TerminalTabKind.rexTabIdPrefix(host: .remote(hostId))
        var next = remoteWindowMetaByTabId.filter { !$0.key.hasPrefix(prefix) }
        next.merge(meta) { _, new in new }
        if next != remoteWindowMetaByTabId {
            remoteWindowMetaByTabId = next
        }
    }

    private func syncLayoutWatchers() {
        defer { refreshRemoteHosts() }
        guard isLiveRexTabVisible, !K9DemoMode.isEnabled else {
            stopAllLayoutWatchers()
            return
        }
        var neededSessions: [String: RexHostID] = [:]
        for tabId in sessionsById.keys {
            if let meta = rexTabMetadataByTabId[tabId] {
                neededSessions[meta.sessionId] = meta.host
            }
        }
        for (sessionId, watcher) in layoutWatchers where neededSessions[sessionId] == nil {
            watcher.stop()
            layoutWatchers.removeValue(forKey: sessionId)
            sessionViewRevisions.removeValue(forKey: sessionId)
            pendingViewSyncSessions.remove(sessionId)
        }
        for (sessionId, host) in neededSessions where layoutWatchers[sessionId] == nil {
            let watcher = RexLayoutSessionWatcher(
                sessionId: sessionId,
                control: controlClient(for: host)
            ) { [weak self] event in
                self?.handleLayoutControlEvent(event, sessionId: sessionId)
            }
            layoutWatchers[sessionId] = watcher
            watcher.start()
            requestRexViewSync(sessionId: sessionId)
        }
    }

    private func stopAllLayoutWatchers() {
        for watcher in layoutWatchers.values {
            watcher.stop()
        }
        layoutWatchers.removeAll()
        sessionViewRevisions.removeAll()
        pendingViewSyncSessions.removeAll()
    }

    private func handleLayoutControlEvent(_ event: RexControlEvent, sessionId: String) {
        guard layoutWatchers[sessionId] != nil else { return }
        switch event {
        case .linkUp:
            sessionViewRevisions.removeValue(forKey: sessionId)
            requestRexViewSync(sessionId: sessionId)
        case .viewChanged(let revision):
            let current = sessionViewRevisions[sessionId] ?? -1
            if revision > current {
                requestRexViewSync(sessionId: sessionId)
            }
        case .blockClosed, .windowClosed:
            requestRexViewSync(sessionId: sessionId)
        case .sessionDestroyed:
            sessionViewRevisions.removeValue(forKey: sessionId)
        default:
            break
        }
    }

    private func requestRexViewSync(sessionId: String) {
        guard !K9DemoMode.isEnabled else { return }
        guard let host = host(forSessionId: sessionId) else { return }
        let control = controlClient(for: host)
        if inFlightViewSyncSessions.contains(sessionId) {
            pendingViewSyncSessions.insert(sessionId)
            return
        }
        inFlightViewSyncSessions.insert(sessionId)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.inFlightViewSyncSessions.remove(sessionId)
                if self.pendingViewSyncSessions.remove(sessionId) != nil,
                   self.layoutWatchers[sessionId] != nil
                {
                    self.requestRexViewSync(sessionId: sessionId)
                }
            }
            guard let view = try? await control.fetchSessionView(sessionId: sessionId) else {
                return
            }
            self.applyRexSessionView(view, sessionId: sessionId)
        }
    }

    private func applyRexSessionView(
        _ view: [String: Any],
        sessionId: String,
        focusNewlyAppearedBlockId: String? = nil
    ) {
        if let incomingRevision = RexJSON.int(view["revision"]),
           let currentRevision = sessionViewRevisions[sessionId],
           incomingRevision < currentRevision
        {
            return
        }
        if let incomingRevision = RexJSON.int(view["revision"]) {
            sessionViewRevisions[sessionId] = incomingRevision
        }

        let matchingTabs = rexTabMetadataByTabId.filter { $0.value.sessionId == sessionId }
        guard !matchingTabs.isEmpty else { return }

        var visibilityChanged = false

        for (tabId, meta) in matchingTabs {
            guard sessionsById[tabId] != nil || tabLayouts[tabId] != nil else { continue }
            guard let snapshot = RexControlClient.windowLayout(in: view, windowId: meta.windowId) else {
                continue
            }

            let mappedRoot = snapshot.root.mappingLeaves { blockId in
                Self.rexPaneId(tabId: tabId, blockId: blockId)
            }
            let focusedPaneId = Self.rexPaneId(tabId: tabId, blockId: snapshot.focusedBlockId)
            let zoomedPaneId = snapshot.zoomedBlockId.map { Self.rexPaneId(tabId: tabId, blockId: $0) }
            let newLeafPaneIds = Set(mappedRoot.leafPaneIds)
            let isMultiPane = mappedRoot.paneCount > 1

            if let legacySession = paneSessionsById[tabId] {
                let targetBlockId: String? = {
                    if let resolved = legacySession.resolvedBlockId, snapshot.blockIds.contains(resolved) {
                        return resolved
                    }
                    if snapshot.blockIds.count == 1 {
                        return snapshot.blockIds.first
                    }
                    return snapshot.focusedBlockId
                }()
                if let targetBlockId {
                    let adoptedPaneId = Self.rexPaneId(tabId: tabId, blockId: targetBlockId)
                    if paneSessionsById[adoptedPaneId] == nil {
                        paneSessionsById.removeValue(forKey: tabId)
                        tabIdByPaneId.removeValue(forKey: tabId)
                        tabPaneIds[tabId]?.remove(tabId)
                        legacySession.onMouseDownFocus = { [weak self] in
                            self?.focusPane(tabId: tabId, paneId: adoptedPaneId)
                        }
                        paneSessionsById[adoptedPaneId] = legacySession
                        tabIdByPaneId[adoptedPaneId] = tabId
                        rexBlockIdByPaneId[adoptedPaneId] = targetBlockId
                        tabPaneIds[tabId, default: []].insert(adoptedPaneId)
                    }
                }
            }

            for blockId in snapshot.blockIds {
                let paneId = Self.rexPaneId(tabId: tabId, blockId: blockId)
                rexBlockIdByPaneId[paneId] = blockId
                tabIdByPaneId[paneId] = tabId
                if let existing = paneSessionsById[paneId] {
                    existing.setPinToBlock(isMultiPane)
                    continue
                }
                observeAppAppearance()
                observeAppActivation()
                let paneSession = K9TerminalSession(
                    kind: .rex(
                        host: meta.host,
                        sessionId: sessionId,
                        sessionLabel: meta.sessionLabel,
                        windowId: meta.windowId,
                        blockId: blockId
                    ),
                    paneId: paneId,
                    pinToBlock: isMultiPane,
                    appearance: appearance,
                    lastRexTheme: lastRexTheme,
                    prefersDarkColors: prefersDarkColors,
                    control: controlClient(for: meta.host),
                    onRexTheme: rexThemeHandler(for: meta.host)
                )
                paneSession.setAppActive(isAppForegroundActive)
                paneSession.onMouseDownFocus = { [weak self] in
                    self?.focusPane(tabId: tabId, paneId: paneId)
                }
                paneSessionsById[paneId] = paneSession
                visibilityChanged = true
            }

            let existingPaneIds = tabPaneIds[tabId] ?? []
            for stalePaneId in existingPaneIds where !newLeafPaneIds.contains(stalePaneId) {
                if let staleSession = paneSessionsById.removeValue(forKey: stalePaneId) {
                    staleSession.cleanup()
                }
                rexBlockIdByPaneId.removeValue(forKey: stalePaneId)
                tabIdByPaneId.removeValue(forKey: stalePaneId)
                if pendingFocusPaneId == stalePaneId {
                    pendingFocusPaneId = nil
                }
                visibilityChanged = true
            }
            tabPaneIds[tabId] = newLeafPaneIds

            let previousLayout = tabLayouts[tabId]
            let nextLayout = K9TerminalTabLayout(
                root: mappedRoot,
                focusedPaneId: focusedPaneId,
                zoomedPaneId: zoomedPaneId
            )
            if previousLayout != nextLayout {
                tabLayouts[tabId] = nextLayout
                visibilityChanged = true
            }
            if let focusedSession = paneSessionsById[focusedPaneId] {
                sessionsById[tabId] = focusedSession
            }

            if let targetBlockId = focusNewlyAppearedBlockId {
                let targetPaneId = Self.rexPaneId(tabId: tabId, blockId: targetBlockId)
                if newLeafPaneIds.contains(targetPaneId) {
                    requestPaneFocus(targetPaneId)
                }
            } else if tabId == activeTabId,
                      isLiveRexTabVisible,
                      let previousFocused = previousLayout?.focusedPaneId,
                      previousFocused != focusedPaneId,
                      !newLeafPaneIds.contains(previousFocused)
            {
                requestPaneFocus(focusedPaneId)
            }
        }

        if visibilityChanged {
            updateSurfaceVisibility()
        }
    }

    private func cleanupTab(tabId: String) {
        var paneIds = tabPaneIds.removeValue(forKey: tabId) ?? []
        if let currentSession = sessionsById.removeValue(forKey: tabId) {
            paneIds.insert(currentSession.id)
        }
        paneIds.insert(tabId)

        var cleaned: Set<ObjectIdentifier> = []
        for paneId in paneIds {
            if let session = paneSessionsById.removeValue(forKey: paneId) {
                let oid = ObjectIdentifier(session)
                if cleaned.insert(oid).inserted {
                    session.cleanup()
                }
            }
            tabIdByPaneId.removeValue(forKey: paneId)
            rexBlockIdByPaneId.removeValue(forKey: paneId)
            if pendingFocusPaneId == paneId {
                pendingFocusPaneId = nil
            }
        }
        tabLayouts.removeValue(forKey: tabId)
        rexTabMetadataByTabId.removeValue(forKey: tabId)
        rexSessionLRU.removeAll { $0 == tabId }
    }

    private func rexThemeHandler(for host: RexHostID) -> (@MainActor (RexTerminalTheme) -> Void)? {
        guard host.isLocal else { return nil }
        return { [weak self] theme in
            self?.noteRexTheme(theme)
        }
    }

    private func noteRexTheme(_ theme: RexTerminalTheme) {
        guard !theme.isBuiltIn, theme != lastRexTheme else { return }
        lastRexTheme = theme
        if let data = try? JSONEncoder().encode(theme) {
            UserDefaults.standard.set(data, forKey: Self.lastRexThemeDefaultsKey)
        }
        for session in paneSessionsById.values {
            session.apply(lastRexTheme: theme)
        }
    }

    private static func loadLastRexTheme() -> RexTerminalTheme? {
        guard let data = UserDefaults.standard.data(forKey: lastRexThemeDefaultsKey),
              let theme = try? JSONDecoder().decode(RexTerminalTheme.self, from: data),
              !theme.isBuiltIn
        else { return nil }
        return theme
    }

    private func observeAppActivation() {
        guard activationObservers.isEmpty else { return }
        isAppForegroundActive = NSApp?.isActive == true
        let center = NotificationCenter.default
        let becomeActive = center.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAppActivationChanged(true)
            }
        }
        let resignActive = center.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAppActivationChanged(false)
            }
        }
        let becomeKey = center.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard NSApp?.isActive == true else { return }
                self?.handleAppActivationChanged(true)
            }
        }
        activationObservers = [becomeActive, resignActive, becomeKey]
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.verifyRemoteLinks()
            }
        }
    }

    private func verifyRemoteLinks() {
        for entry in remoteHosts.values {
            entry.control.verifyLink()
        }
    }

    private func handleAppActivationChanged(_ active: Bool) {
        isAppForegroundActive = active
        for session in paneSessionsById.values where session.kind.isRex {
            session.setAppActive(active)
        }
        if active {
            claimActiveRexSessionsIfNeeded()
        }
    }

    private func visibleRexSessions() -> [K9TerminalSession] {
        var result: [K9TerminalSession] = []
        var seen: Set<ObjectIdentifier> = []
        let appendIfRex: (K9TerminalSession?) -> Void = { session in
            guard let session, session.kind.isRex else { return }
            if seen.insert(ObjectIdentifier(session)).inserted {
                result.append(session)
            }
        }
        if isLiveRexTabVisible, let activeTabId {
            let activeLayout = layout(forTabId: activeTabId)
            if let zoomed = activeLayout.zoomedPaneId, activeLayout.root.contains(paneId: zoomed) {
                appendIfRex(paneSessionsById[zoomed])
            } else {
                for paneId in activeLayout.leafPaneIds {
                    appendIfRex(paneSessionsById[paneId])
                }
            }
            if result.isEmpty {
                appendIfRex(sessionsById[activeTabId])
            }
        } else if !isLiveRexTabVisible, let inspectorVisibleTabId {
            appendIfRex(focusedSession(forTabId: inspectorVisibleTabId))
        }
        return result
    }

    private func observeAppAppearance() {
        guard appAppearanceObservation == nil, let app = NSApp else { return }
        prefersDarkColors = Self.isDark(app.effectiveAppearance)
        appAppearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            let manager = self
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    manager?.appAppearanceDidChange()
                }
            }
        }
    }

    private func appAppearanceDidChange() {
        guard let app = NSApp else { return }
        let dark = Self.isDark(app.effectiveAppearance)
        guard dark != prefersDarkColors else { return }
        prefersDarkColors = dark
        for session in paneSessionsById.values {
            session.apply(prefersDarkColors: dark)
        }
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private func touchRexSession(_ id: String) {
        rexSessionLRU.removeAll { $0 == id }
        rexSessionLRU.append(id)
    }

    private func isRexSessionCurrentlyVisible(_ id: String) -> Bool {
        (isLiveRexTabVisible && id == activeTabId) || (!isLiveRexTabVisible && id == inspectorVisibleTabId)
    }

    private func evictExcessRexSessions() {
        var rexCount = sessionsById.values.reduce(0) { $0 + ($1.kind.isRex ? 1 : 0) }
        guard rexCount > Self.maxKeptAliveRexSessions else { return }
        var index = 0
        while rexCount > Self.maxKeptAliveRexSessions && index < rexSessionLRU.count {
            let candidateId = rexSessionLRU[index]
            guard let session = sessionsById[candidateId], session.kind.isRex else {
                rexSessionLRU.remove(at: index)
                continue
            }
            if isRexSessionCurrentlyVisible(candidateId) {
                index += 1
                continue
            }
            cleanupTab(tabId: candidateId)
            rexCount -= 1
        }
        if rexCount > Self.maxKeptAliveRexSessions {
            let candidates = sessionsById.compactMap { id, session -> String? in
                session.kind.isRex && !isRexSessionCurrentlyVisible(id) ? id : nil
            }
            for id in candidates {
                cleanupTab(tabId: id)
                rexCount -= 1
                if rexCount <= Self.maxKeptAliveRexSessions {
                    break
                }
            }
        }
        refreshRemoteHosts()
    }

    private func cancelIdleTeardown() {
        idleTeardownTask?.cancel()
        idleTeardownTask = nil
    }

    private func scheduleIdleTeardownIfNeeded() {
        cancelIdleTeardown()
        guard !isAnyRexSurfaceVisible else { return }
        idleTeardownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.idleTeardownSeconds))
            guard !Task.isCancelled, let self, !self.isAnyRexSurfaceVisible else { return }
            self.idleTeardownTask = nil
            self.tearDownRexSessions()
        }
    }

    private func tearDownRexSessions() {
        stopAllLayoutWatchers()
        let rexTabIds = sessionsById.compactMap { id, session in
            session.kind.isRex ? id : nil
        }
        for id in rexTabIds {
            cleanupTab(tabId: id)
        }
        rexSessionLRU.removeAll()
        refreshRemoteHosts()
    }

    private func updateSurfaceVisibility() {
        var visiblePaneIds: Set<String> = []
        if isLiveRexTabVisible, let activeTabId {
            let activeLayout = layout(forTabId: activeTabId)
            if let zoomed = activeLayout.zoomedPaneId, activeLayout.root.contains(paneId: zoomed) {
                visiblePaneIds.insert(zoomed)
            } else {
                visiblePaneIds.formUnion(activeLayout.leafPaneIds)
            }
        } else if !isLiveRexTabVisible, let inspectorVisibleTabId {
            if let focused = focusedSession(forTabId: inspectorVisibleTabId) {
                visiblePaneIds.insert(focused.id)
            } else {
                visiblePaneIds.insert(inspectorVisibleTabId)
            }
        }
        for (paneId, session) in paneSessionsById {
            session.setVisible(visiblePaneIds.contains(paneId))
        }
    }

    private func matchTask(
        session: RexSessionInfo,
        window: RexWindowInfo,
        taskByWindowId: [String: TaskRecord],
        taskBySessionWindow: [String: TaskRecord],
        taskByLabel: [String: TaskRecord]
    ) -> TaskRecord? {
        if let direct = taskBySessionWindow["\(session.sessionId)|\(window.windowId)"] ?? taskByWindowId[window.windowId] {
            return direct
        }
        let normalized = window.label
            .replacingOccurrences(of: "⚠", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return taskByLabel[normalized]
    }
}
