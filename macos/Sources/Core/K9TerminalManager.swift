import AppKit
import Foundation
import GhosttyTerminal
import Observation

public enum K9TerminalTabKind: Hashable, Sendable {
    case rex(sessionId: String, sessionLabel: String, windowId: String, blockId: String)
    case localShell(id: String, workingDirectory: String)

    public var id: String {
        switch self {
        case .rex(let sessionId, _, let windowId, _):
            return "rex:\(sessionId):\(windowId)"
        case .localShell(let id, _):
            return "local:\(id)"
        }
    }

    public var isRex: Bool {
        if case .rex = self { return true }
        return false
    }

    public var isLocalShell: Bool {
        if case .localShell = self { return true }
        return false
    }
}

public struct K9TerminalDescriptor: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: K9TerminalTabKind
    public let title: String
    public let subtitle: String
    public let sessionLabel: String
    public let matchedTaskId: String?
    public let isK9Session: Bool

    public init(
        kind: K9TerminalTabKind,
        title: String,
        subtitle: String,
        sessionLabel: String,
        matchedTaskId: String? = nil,
        isK9Session: Bool = false
    ) {
        self.id = kind.id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.sessionLabel = sessionLabel
        self.matchedTaskId = matchedTaskId
        self.isK9Session = isK9Session
    }
}

private final class ReplayWritebackGate: @unchecked Sendable {
    private let lock = NSLock()
    private var suppressUntil: TimeInterval = 0

    func markReplay(windowSeconds: TimeInterval = 0.14) {
        lock.lock()
        suppressUntil = ProcessInfo.processInfo.systemUptime + windowSeconds
        lock.unlock()
    }

    func shouldIgnoreAsTerminalQueryReply(_ data: Data) -> Bool {
        lock.lock()
        let active = ProcessInfo.processInfo.systemUptime < suppressUntil
        lock.unlock()
        guard active, data.count >= 3, data[data.startIndex] == 0x1B else {
            return false
        }
        let second = data[data.index(after: data.startIndex)]
        if second == 0x5B {
            let third = data[data.index(data.startIndex, offsetBy: 2)]
            if third == 0x3F || third == 0x3E {
                return true
            }
            if let last = data.last, last == 0x52 || last == 0x63 || last == 0x6E {
                return true
            }
        }
        if second == 0x5D || second == 0x50 {
            return true
        }
        return false
    }
}

private actor RexInputSerialQueue {
    private let rexPath: String
    private let sessionId: String
    private let windowId: String
    private var blockId: String
    private var pendingData = Data()
    private var isFlushing = false

    init(rexPath: String, sessionId: String, windowId: String, blockId: String) {
        self.rexPath = rexPath
        self.sessionId = sessionId
        self.windowId = windowId
        self.blockId = blockId
    }

    func setBlockId(_ nextBlockId: String) {
        if !nextBlockId.isEmpty {
            blockId = nextBlockId
        }
    }

    func enqueue(_ data: Data, onSent: @escaping @Sendable () -> Void) {
        pendingData.append(data)
        guard !isFlushing else { return }
        isFlushing = true
        Task.detached(priority: .userInitiated) {
            await self.drain(onSent: onSent)
        }
    }

    private func drain(onSent: @escaping @Sendable () -> Void) async {
        while !pendingData.isEmpty {
            if blockId.isEmpty,
               let resolved = await RexCLIRunner.inspectSessionFirstBlock(sessionId: sessionId, windowId: windowId)
            {
                blockId = resolved
            }
            guard !blockId.isEmpty else {
                pendingData = Data()
                break
            }
            let batch = pendingData
            pendingData = Data()
            _ = await RexCLIRunner.sendRawInput(
                rexPath: rexPath,
                sessionId: sessionId,
                blockId: blockId,
                data: batch
            )
            onSent()
        }
        isFlushing = false
    }
}

public enum RexCLIRunner {
    public static let resolvedRexPath: String = {
        let candidates = [
            "/Users/zingerbee/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
            "\(NSHomeDirectory())/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
            "/opt/homebrew/bin/rex",
            "/usr/local/bin/rex",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return "/usr/bin/env"
    }()

    private static func makeArguments(_ subargs: [String]) -> (executable: String, arguments: [String]) {
        if resolvedRexPath == "/usr/bin/env" {
            return ("/usr/bin/env", ["rex"] + subargs)
        }
        return (resolvedRexPath, subargs)
    }

    public static func run(
        _ subargs: [String],
        stdinData: Data? = nil,
        timeoutSeconds: TimeInterval = 8.0
    ) async -> (exitCode: Int32, stdout: Data, stderr: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let (execPath, args) = makeArguments(subargs)
                let process = Process()
                process.executableURL = URL(fileURLWithPath: execPath)
                process.arguments = args

                var env = ProcessInfo.processInfo.environment
                let basePath = env["PATH"] ?? "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(basePath)"
                process.environment = env

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                var inPipe: Pipe?
                if stdinData != nil {
                    let pipe = Pipe()
                    process.standardInput = pipe
                    inPipe = pipe
                }

                let group = DispatchGroup()
                var outData = Data()
                var errData = Data()

                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: (-1, Data(), error.localizedDescription))
                    return
                }

                if let stdinData, let inPipe {
                    inPipe.fileHandleForWriting.write(stdinData)
                    try? inPipe.fileHandleForWriting.close()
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

    public static func fetchTerminalVT(
        sessionId: String,
        blockId: String
    ) async -> Result<String, Error> {
        let payload: [String: Any] = [
            "block_id": blockId,
            "args": [
                "format": "vt",
                "trim": true,
                "extra_cursor": true,
                "extra_style": true,
                "max_bytes": 786_432,
            ],
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let jsonText = String(data: jsonData, encoding: .utf8)
        else {
            return .failure(NSError(domain: "K9Rex", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON payload"]))
        }

        let res = await run(["api", "call", "-s", sessionId, "com.superlogical.terminal.format", jsonText], timeoutSeconds: 6.0)
        if res.exitCode == 0,
           let obj = try? JSONSerialization.jsonObject(with: res.stdout) as? [String: Any],
           let content = obj["content"] as? String
        {
            return .success(content)
        }

        let fallback = await run(["capture", "-s", sessionId, "-b", blockId, "--format=vt", "--trim"], timeoutSeconds: 6.0)
        if fallback.exitCode == 0, let text = String(data: fallback.stdout, encoding: .utf8) {
            return .success(text)
        }

        let errMsg = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(
            NSError(
                domain: "K9Rex",
                code: Int(res.exitCode),
                userInfo: [NSLocalizedDescriptionKey: errMsg.isEmpty ? "Failed to read Rex terminal output" : errMsg]
            )
        )
    }

    public static func sendRawInput(
        rexPath: String,
        sessionId: String,
        blockId: String,
        data: Data
    ) async -> Bool {
        _ = rexPath
        let res = await run(["block", "send", "-s", sessionId, "-b", blockId], stdinData: data, timeoutSeconds: 4.0)
        return res.exitCode == 0
    }

    public static func resizeTerminal(
        sessionId: String,
        blockId: String,
        columns: UInt16,
        rows: UInt16,
        cellWidthPx: UInt32,
        cellHeightPx: UInt32
    ) async {
        guard columns >= 20, rows >= 6 else { return }
        var argsDict: [String: Any] = [
            "columns": Int(columns),
            "rows": Int(rows),
        ]
        if cellWidthPx > 0 && cellHeightPx > 0 {
            argsDict["cell_width_px"] = Int(cellWidthPx)
            argsDict["cell_height_px"] = Int(cellHeightPx)
        }
        let payload: [String: Any] = [
            "block_id": blockId,
            "args": argsDict,
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let jsonText = String(data: jsonData, encoding: .utf8)
        else {
            return
        }
        _ = await run(["api", "call", "-s", sessionId, "com.superlogical.terminal.resize", jsonText], timeoutSeconds: 4.0)
    }

    public static func inspectSessionFirstBlock(
        sessionId: String,
        windowId: String
    ) async -> String? {
        let res = await run(["session", "inspect", sessionId, "--json"], timeoutSeconds: 6.0)
        guard res.exitCode == 0,
              let obj = try? JSONSerialization.jsonObject(with: res.stdout) as? [String: Any],
              let windows = obj["windows"] as? [[String: Any]]
        else {
            return nil
        }
        for win in windows {
            if let wid = win["window_id"] as? String, wid == windowId {
                return win["focused_block_id"] as? String
            }
        }
        return nil
    }

    public static func createK9Window(
        label: String,
        workingDirectory: String
    ) async -> (sessionId: String, windowId: String, blockId: String)? {
        let lsRes = await run(["session", "ls", "--json"], timeoutSeconds: 6.0)
        var k9SessionId: String?
        if lsRes.exitCode == 0,
           let obj = try? JSONSerialization.jsonObject(with: lsRes.stdout) as? [String: Any],
           let sessions = obj["sessions"] as? [[String: Any]]
        {
            for item in sessions {
                if (item["label"] as? String) == "k9", let sid = item["session_id"] as? String {
                    k9SessionId = sid
                    break
                }
            }
        }

        if let k9SessionId {
            let res = await run(
                ["window", "new", "-s", k9SessionId, label, "--cwd", workingDirectory, "--json"],
                timeoutSeconds: 10.0
            )
            if res.exitCode == 0,
               let parsed = try? JSONSerialization.jsonObject(with: res.stdout) as? [String: Any],
               let wid = (parsed["window_id"] as? String) ?? (parsed["id"] as? String)
            {
                var bid = (parsed["focused_block_id"] as? String)
                    ?? (parsed["block_id"] as? String)
                if bid == nil {
                    bid = await inspectSessionFirstBlock(sessionId: k9SessionId, windowId: wid)
                }
                if let bid {
                    return (k9SessionId, wid, bid)
                }
            }
            return nil
        }

        let res = await run(
            ["new", "k9", "--cwd", workingDirectory, "--json"],
            timeoutSeconds: 10.0
        )
        if res.exitCode == 0,
           let parsed = try? JSONSerialization.jsonObject(with: res.stdout) as? [String: Any],
           let sid = (parsed["session_id"] as? String) ?? (parsed["id"] as? String)
        {
            let wid = (parsed["window_id"] as? String) ?? (parsed["active_window_id"] as? String)
            let inspectRes = await run(["session", "inspect", sid, "--json"], timeoutSeconds: 6.0)
            if inspectRes.exitCode == 0,
               let inspected = try? JSONSerialization.jsonObject(with: inspectRes.stdout) as? [String: Any],
               let windows = inspected["windows"] as? [[String: Any]],
               let first = windows.first,
               let finalWid = wid ?? (first["window_id"] as? String),
               let finalBid = (first["focused_block_id"] as? String)
            {
                _ = await run(["window", "rename", "-s", sid, finalWid, label], timeoutSeconds: 4.0)
                return (sid, finalWid, finalBid)
            }
        }
        return nil
    }

    public static func closeWindow(sessionId: String, windowId: String) async -> Bool {
        let res = await run(["window", "close", "-s", sessionId, windowId], timeoutSeconds: 6.0)
        return res.exitCode == 0
    }
}

@MainActor
public final class K9TerminalSession: ObservableObject, Identifiable {
    public let id: String
    public let kind: K9TerminalTabKind
    public let viewState: TerminalViewState
    public let inMemorySession: InMemoryTerminalSession?

    @Published public var isSyncPaused: Bool = false
    @Published public var hasPendingUpdate: Bool = false
    @Published public var lastError: String?
    @Published public var lastSyncedAt: Date?
    @Published public var isConnected: Bool = false
    @Published public var hasExited: Bool = false

    private let replayGate = ReplayWritebackGate()
    private let inputQueue: RexInputSerialQueue?
    private var lastRenderedVT: String = ""
    private var pendingVT: String?
    private var pollTask: Task<Void, Never>?
    private var burstTask: Task<Void, Never>?
    private var resizeTask: Task<Void, Never>?
    private var isFetching: Bool = false
    private var resolvedBlockId: String?
    private var hasReceivedInitialSurfaceSize: Bool = false

    public var isScrolledUp: Bool {
        guard let sb = viewState.scrollbar else { return false }
        return sb.total > sb.len && (sb.offset + sb.len) < sb.total
    }

    public init(
        kind: K9TerminalTabKind,
        fontSize: Float,
        onLocalExit: (@MainActor () -> Void)? = nil
    ) {
        self.id = kind.id
        self.kind = kind

        let config = Self.makeTerminalConfiguration(fontSize: fontSize)
        let theme = Self.makeTerminalTheme()
        let state = TerminalViewState(
            configSource: .none,
            theme: theme,
            terminalConfiguration: config
        )
        self.viewState = state

        switch kind {
        case .rex(let sessionId, _, let windowId, let blockId):
            self.resolvedBlockId = blockId.isEmpty ? nil : blockId
            let queue = RexInputSerialQueue(
                rexPath: RexCLIRunner.resolvedRexPath,
                sessionId: sessionId,
                windowId: windowId,
                blockId: blockId
            )
            self.inputQueue = queue

            let gate = self.replayGate
            var weakHolder: (() -> K9TerminalSession?)?

            let session = InMemoryTerminalSession(
                write: { data in
                    guard !data.isEmpty else { return }
                    if gate.shouldIgnoreAsTerminalQueryReply(data) {
                        return
                    }
                    Task {
                        await queue.enqueue(data) {
                            Task { @MainActor in
                                weakHolder?()?.scheduleInputBurstRefresh()
                            }
                        }
                    }
                },
                resize: { viewport in
                    Task { @MainActor in
                        weakHolder?()?.handleResize(viewport)
                    }
                },
                suppressesPixelOnlyResizes: true
            )
            self.inMemorySession = session
            state.configuration = TerminalSurfaceOptions(
                backend: .inMemory(session),
                fontSize: fontSize,
                context: .window,
                resizeThrottleMilliseconds: 60
            )
            weakHolder = { [weak self] in self }

        case .localShell(_, let workingDirectory):
            self.inputQueue = nil
            self.inMemorySession = nil
            self.isConnected = true
            state.configuration = TerminalSurfaceOptions(
                backend: .exec,
                fontSize: fontSize,
                workingDirectory: workingDirectory,
                envVars: ["TERM_PROGRAM": "K9"],
                context: .window
            )
            state.onClose = { [weak self] _ in
                Task { @MainActor in
                    self?.hasExited = true
                    onLocalExit?()
                }
            }
        }
    }

    public static func makeTerminalConfiguration(fontSize: Float) -> TerminalConfiguration {
        TerminalConfiguration(startingFrom: .default) { builder in
            builder.withFontFamily("Menlo")
            builder.withFontSize(fontSize)
            builder.withFontThicken(true)
            builder.withCursorStyle(.bar)
            builder.withCursorStyleBlink(true)
            builder.withWindowPaddingX(12)
            builder.withWindowPaddingY(10)
            builder.withCustom("scrollback-limit", "10000000")
            builder.withCustom("copy-on-select", "false")
            builder.withCustom("macos-option-as-alt", "true")
        }
    }

    public static func makeTerminalTheme() -> TerminalTheme {
        let dark = TerminalConfiguration { builder in
            builder.withBackground("14161B")
            builder.withForeground("E4E7EE")
            builder.withCursorColor("60A5FA")
            builder.withSelectionBackground("2B4C7E")
            builder.withSelectionForeground("FFFFFF")
            builder.withPalette(0, color: "#1C1F26")
            builder.withPalette(1, color: "#F87171")
            builder.withPalette(2, color: "#4ADE80")
            builder.withPalette(3, color: "#FBBF24")
            builder.withPalette(4, color: "#60A5FA")
            builder.withPalette(5, color: "#C084FC")
            builder.withPalette(6, color: "#22D3EE")
            builder.withPalette(7, color: "#D1D5DB")
            builder.withPalette(8, color: "#6B7280")
            builder.withPalette(9, color: "#FCA5A5")
            builder.withPalette(10, color: "#86EFAC")
            builder.withPalette(11, color: "#FDE68A")
            builder.withPalette(12, color: "#93C5FD")
            builder.withPalette(13, color: "#D8B4FE")
            builder.withPalette(14, color: "#67E8F9")
            builder.withPalette(15, color: "#F9FAFB")
        }

        let light = TerminalConfiguration { builder in
            builder.withBackground("F8F9FB")
            builder.withForeground("1F2329")
            builder.withCursorColor("007AFF")
            builder.withSelectionBackground("C7DFFB")
            builder.withSelectionForeground("111827")
            builder.withPalette(0, color: "#1F2329")
            builder.withPalette(1, color: "#CF222E")
            builder.withPalette(2, color: "#1A7F37")
            builder.withPalette(3, color: "#9A6700")
            builder.withPalette(4, color: "#0969DA")
            builder.withPalette(5, color: "#8250DF")
            builder.withPalette(6, color: "#1B7C83")
            builder.withPalette(7, color: "#6E7781")
            builder.withPalette(8, color: "#57606A")
            builder.withPalette(9, color: "#D1242F")
            builder.withPalette(10, color: "#2DA44E")
            builder.withPalette(11, color: "#BF8700")
            builder.withPalette(12, color: "#218BFF")
            builder.withPalette(13, color: "#A475F9")
            builder.withPalette(14, color: "#3192AA")
            builder.withPalette(15, color: "#111827")
        }

        return TerminalTheme(light: light, dark: dark)
    }

    public func updateFontSize(_ fontSize: Float) {
        _ = viewState.setTerminalConfiguration(Self.makeTerminalConfiguration(fontSize: fontSize))
    }

    public func setVisible(_ visible: Bool) {
        viewState.isSurfaceVisible = visible
        if visible {
            startStreamingIfNeeded()
        } else {
            stopStreaming()
        }
    }

    public func startStreamingIfNeeded() {
        guard case .rex = kind else { return }
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshOnce(force: false)
                try? await Task.sleep(for: .milliseconds(420))
            }
        }
    }

    public func stopStreaming() {
        pollTask?.cancel()
        pollTask = nil
        burstTask?.cancel()
        burstTask = nil
    }

    public func forceRefresh() {
        isSyncPaused = false
        hasPendingUpdate = false
        if let pendingVT {
            self.pendingVT = nil
            applyVTFrame(pendingVT, force: true)
        }
        Task { [weak self] in
            await self?.refreshOnce(force: true)
        }
    }

    public func resumeAndScrollToBottom() {
        isSyncPaused = false
        hasPendingUpdate = false
        if let sb = viewState.scrollbar, sb.total > 0 {
            viewState.scrollToRow(UInt(sb.total))
        }
        if let pendingVT {
            self.pendingVT = nil
            applyVTFrame(pendingVT, force: true)
        }
        Task { [weak self] in
            await self?.refreshOnce(force: true)
        }
    }

    public func sendInterrupt() {
        viewState.sendKey(.c, modifiers: .ctrl)
    }

    public func focusTerminal() {
        viewState.requestFocus()
    }

    private func scheduleInputBurstRefresh() {
        guard case .rex = kind else { return }
        if isSyncPaused {
            isSyncPaused = false
        }
        burstTask?.cancel()
        burstTask = Task { [weak self] in
            for delayMs in [55, 160, 380] {
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled, let self else { return }
                await self.refreshOnce(force: false)
            }
        }
    }

    private func handleResize(_ viewport: InMemoryTerminalViewport) {
        guard case .rex(let sessionId, _, let windowId, let initialBlockId) = kind else { return }
        if !hasReceivedInitialSurfaceSize && viewport.columns > 0 && viewport.rows > 0 {
            hasReceivedInitialSurfaceSize = true
            if !lastRenderedVT.isEmpty {
                applyVTFrame(lastRenderedVT, force: true)
            }
        }
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self else { return }
            let blockId: String
            if let existing = self.resolvedBlockId, !existing.isEmpty {
                blockId = existing
            } else if !initialBlockId.isEmpty {
                blockId = initialBlockId
            } else if let found = await RexCLIRunner.inspectSessionFirstBlock(sessionId: sessionId, windowId: windowId) {
                self.resolvedBlockId = found
                blockId = found
            } else {
                return
            }
            await RexCLIRunner.resizeTerminal(
                sessionId: sessionId,
                blockId: blockId,
                columns: viewport.columns,
                rows: viewport.rows,
                cellWidthPx: viewport.cellWidthPixels,
                cellHeightPx: viewport.cellHeightPixels
            )
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            await self.refreshOnce(force: true)
        }
    }

    private func refreshOnce(force: Bool) async {
        guard case .rex(let sessionId, _, let windowId, let initialBlockId) = kind else { return }
        guard !isFetching else { return }
        isFetching = true
        defer { isFetching = false }

        let blockId: String
        if let existing = resolvedBlockId, !existing.isEmpty {
            blockId = existing
        } else if !initialBlockId.isEmpty {
            resolvedBlockId = initialBlockId
            blockId = initialBlockId
        } else if let found = await RexCLIRunner.inspectSessionFirstBlock(sessionId: sessionId, windowId: windowId) {
            resolvedBlockId = found
            blockId = found
            if let inputQueue {
                await inputQueue.setBlockId(found)
            }
        } else {
            lastError = String(localized: "Waiting for Rex terminal block...")
            return
        }

        let result = await RexCLIRunner.fetchTerminalVT(sessionId: sessionId, blockId: blockId)
        switch result {
        case .success(let content):
            isConnected = true
            lastError = nil
            lastSyncedAt = Date()

            if !force && content == lastRenderedVT {
                return
            }

            if !force && (isSyncPaused || isScrolledUp) {
                pendingVT = content
                hasPendingUpdate = true
                return
            }

            applyVTFrame(content, force: force)

        case .failure(let error):
            lastError = error.localizedDescription
        }
    }

    private func applyVTFrame(_ content: String, force: Bool) {
        guard let inMemorySession else { return }
        guard force || content != lastRenderedVT else { return }
        lastRenderedVT = content
        pendingVT = nil
        hasPendingUpdate = false

        var frame = "\u{1B}[?2026h\u{1B}[?1049l\u{1B}[0m\u{1B}[3J\u{1B}[2J\u{1B}[H"
        frame.append(content)
        frame.append("\u{1B}[?2026l")

        replayGate.markReplay()
        inMemorySession.receive(Data(frame.utf8))
    }

    public func cleanup() {
        stopStreaming()
        resizeTask?.cancel()
        resizeTask = nil
        viewState.isSurfaceVisible = false
        viewState.attachedPlatformView?.delegate = nil
        viewState.attachedPlatformView?.controller = nil
    }
}

@Observable
@MainActor
public final class K9TerminalManager {
    private static let fontSizeDefaultsKey = "k9.terminal.fontSize"

    public var activeTabId: String?
    public var isRailCollapsed: Bool = false
    public var fontSize: Float {
        didSet {
            let clamped = min(20, max(11, fontSize))
            if clamped != fontSize {
                fontSize = clamped
                return
            }
            UserDefaults.standard.set(Double(clamped), forKey: Self.fontSizeDefaultsKey)
            for session in sessionsById.values {
                session.updateFontSize(clamped)
            }
        }
    }
    public private(set) var localTabs: [K9TerminalDescriptor] = []
    public private(set) var sessionsById: [String: K9TerminalSession] = [:]
    public var isCreatingTab: Bool = false

    private var isLiveRexTabVisible: Bool = false
    private var localCounter: Int = 0

    public init() {
        let saved = UserDefaults.standard.double(forKey: Self.fontSizeDefaultsKey)
        if saved >= 11 && saved <= 20 {
            self.fontSize = Float(saved)
        } else {
            self.fontSize = 13
        }
    }

    public var activeSession: K9TerminalSession? {
        guard let activeTabId else { return nil }
        return sessionsById[activeTabId]
    }

    public func setLiveRexTabVisible(_ visible: Bool) {
        isLiveRexTabVisible = visible
        updateSurfaceVisibility()
        if visible {
            activeSession?.focusTerminal()
        }
    }

    public func descriptors(from store: K9Store) -> [K9TerminalDescriptor] {
        var result: [K9TerminalDescriptor] = []
        let tasks = store.allTasks

        let sortedSessions = store.rexSessions.sorted { lhs, rhs in
            if lhs.label == "k9" && rhs.label != "k9" { return true }
            if lhs.label != "k9" && rhs.label == "k9" { return false }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }

        for session in sortedSessions {
            let isK9 = session.label == "k9"
            for window in session.windowList {
                let matchedTask = matchTask(
                    session: session,
                    window: window,
                    tasks: tasks
                )
                let title = window.label.isEmpty ? session.label : window.label
                let subtitle: String = {
                    if let task = matchedTask {
                        return task.title
                    }
                    return session.label
                }()
                let kind = K9TerminalTabKind.rex(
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

        result.append(contentsOf: localTabs)
        return result
    }

    public func syncWithStore(_ store: K9Store) {
        let current = descriptors(from: store)
        let validIds = Set(current.map(\.id))

        for (id, session) in sessionsById where !validIds.contains(id) {
            session.cleanup()
            sessionsById.removeValue(forKey: id)
        }

        if let activeTabId, !validIds.contains(activeTabId) {
            self.activeTabId = current.first?.id
        } else if activeTabId == nil, let first = current.first {
            self.activeTabId = first.id
        }

        if let activeTabId, let descriptor = current.first(where: { $0.id == activeTabId }) {
            _ = ensureSession(for: descriptor)
        }
        updateSurfaceVisibility()
    }

    @discardableResult
    public func ensureSession(for descriptor: K9TerminalDescriptor) -> K9TerminalSession {
        if let existing = sessionsById[descriptor.id] {
            return existing
        }
        let tabId = descriptor.id
        var localExitHandler: (@MainActor () -> Void)?
        if descriptor.kind.isLocalShell {
            localExitHandler = { [weak self] in
                self?.closeLocalTab(id: tabId)
            }
        }
        let session = K9TerminalSession(
            kind: descriptor.kind,
            fontSize: fontSize,
            onLocalExit: localExitHandler
        )
        sessionsById[descriptor.id] = session
        return session
    }

    public func selectDescriptor(_ descriptor: K9TerminalDescriptor) {
        let session = ensureSession(for: descriptor)
        activeTabId = descriptor.id
        updateSurfaceVisibility()
        session.focusTerminal()
    }

    public func selectRexWindow(
        sessionId: String,
        sessionLabel: String,
        windowId: String,
        blockId: String,
        label: String,
        matchedTaskId: String? = nil
    ) {
        let descriptor = K9TerminalDescriptor(
            kind: .rex(
                sessionId: sessionId,
                sessionLabel: sessionLabel,
                windowId: windowId,
                blockId: blockId
            ),
            title: label,
            subtitle: sessionLabel,
            sessionLabel: sessionLabel,
            matchedTaskId: matchedTaskId,
            isK9Session: sessionLabel == "k9"
        )
        selectDescriptor(descriptor)
    }

    @discardableResult
    public func openLocalShell(title: String? = nil, workingDirectory: String, matchedTaskId: String? = nil) -> K9TerminalDescriptor {
        localCounter += 1
        let tabId = UUID().uuidString
        let resolvedDir = FileManager.default.fileExists(atPath: workingDirectory)
            ? workingDirectory
            : NSHomeDirectory()
        let dirName = URL(fileURLWithPath: resolvedDir).lastPathComponent
        let displayTitle = title ?? (dirName.isEmpty ? "Shell \(localCounter)" : dirName)
        let descriptor = K9TerminalDescriptor(
            kind: .localShell(id: tabId, workingDirectory: resolvedDir),
            title: displayTitle,
            subtitle: resolvedDir,
            sessionLabel: String(localized: "Local PTY"),
            matchedTaskId: matchedTaskId,
            isK9Session: false
        )
        localTabs.append(descriptor)
        selectDescriptor(descriptor)
        return descriptor
    }

    public func closeLocalTab(id: String) {
        if let session = sessionsById.removeValue(forKey: id) {
            session.cleanup()
        }
        localTabs.removeAll { $0.id == id }
        if activeTabId == id {
            activeTabId = sessionsById.keys.first ?? localTabs.first?.id
            updateSurfaceVisibility()
        }
    }

    public func createNewRexTab(
        label: String,
        workingDirectory: String,
        store: K9Store,
        matchedTaskId: String? = nil
    ) async {
        guard !isCreatingTab else { return }
        isCreatingTab = true
        defer { isCreatingTab = false }

        let dir = FileManager.default.fileExists(atPath: workingDirectory)
            ? workingDirectory
            : NSHomeDirectory()

        if let created = await RexCLIRunner.createK9Window(label: label, workingDirectory: dir) {
            selectRexWindow(
                sessionId: created.sessionId,
                sessionLabel: "k9",
                windowId: created.windowId,
                blockId: created.blockId,
                label: label,
                matchedTaskId: matchedTaskId
            )
            await store.refreshSnapshot()
        } else {
            store.errorMessage = String(localized: "Failed to create Rex terminal tab")
        }
    }

    public func closeTab(_ descriptor: K9TerminalDescriptor, store: K9Store) async {
        switch descriptor.kind {
        case .localShell:
            closeLocalTab(id: descriptor.id)
        case .rex(let sessionId, _, let windowId, _):
            if let session = sessionsById.removeValue(forKey: descriptor.id) {
                session.cleanup()
            }
            if activeTabId == descriptor.id {
                activeTabId = nil
            }
            _ = await RexCLIRunner.closeWindow(sessionId: sessionId, windowId: windowId)
            await store.refreshSnapshot()
            syncWithStore(store)
        }
    }

    public func zoomIn() {
        fontSize = min(20, fontSize + 1)
    }

    public func zoomOut() {
        fontSize = max(11, fontSize - 1)
    }

    public func resetZoom() {
        fontSize = 13
    }

    public func shutdownAll() {
        for session in sessionsById.values {
            session.cleanup()
        }
        sessionsById.removeAll()
        localTabs.removeAll()
        activeTabId = nil
    }

    private func updateSurfaceVisibility() {
        for (id, session) in sessionsById {
            let shouldBeVisible = isLiveRexTabVisible && (id == activeTabId)
            session.setVisible(shouldBeVisible)
        }
    }

    private func matchTask(
        session: RexSessionInfo,
        window: RexWindowInfo,
        tasks: [TaskRecord]
    ) -> TaskRecord? {
        if let direct = tasks.first(where: {
            $0.rexWindowId == window.windowId
                || ($0.rexSessionId == session.sessionId && $0.rexWindowId == window.windowId)
        }) {
            return direct
        }
        let normalized = window.label
            .replacingOccurrences(of: "⚠", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let byLabel = tasks.first(where: { $0.rexDisplayTabLabel == normalized }) {
            return byLabel
        }
        return nil
    }
}
