import Foundation
import GhosttyTerminal
import os

struct RexGrid: Equatable, Sendable {
    var columns: Int
    var rows: Int
    var cellWidth: Int
    var cellHeight: Int

    var isClaimable: Bool {
        columns >= 20 && rows >= 6
    }
}

enum RexStreamProblem: Equatable, Sendable {
    case serverUnreachable
    case streamUnavailable
    case incompatibleServer
    case connectionFailed
    case screenLoadFailed
}

struct RexStreamStatus: Equatable, Sendable {
    var isLive = false
    var hasExited = false
    var sizeControlledElsewhere = false
    var problem: RexStreamProblem?
    var theme: RexTerminalTheme?
    var themeIsPristine = false
    var resolvedBlockId: String?
}

struct RexAPCDemux {
    enum Segment {
        case output(Data)
        case message(Data)
        case corrupt
    }

    static let messageLimit = 64 * 1024

    private let needle: [UInt8]
    private var held: [UInt8] = []
    private var inMessage = false
    private var body: [UInt8] = []

    init(nonce: UInt64) {
        needle = [0x1B, 0x5F] + Array("rex1;\(nonce);".utf8)
    }

    mutating func feed(_ data: Data) -> [Segment] {
        var input = held
        held = []
        input.append(contentsOf: data)
        let count = input.count
        var segments: [Segment] = []
        var index = 0
        var outputStart = 0

        func flushOutput(upTo end: Int) {
            if end > outputStart {
                segments.append(.output(Data(input[outputStart ..< end])))
            }
        }

        while index < count {
            if inMessage {
                var cursor = index
                var finished = false
                while cursor < count {
                    if input[cursor] == 0x1B {
                        if cursor + 1 >= count {
                            body.append(contentsOf: input[index ..< cursor])
                            held = [0x1B]
                            index = count
                            outputStart = count
                            finished = true
                            break
                        }
                        if input[cursor + 1] == 0x5C {
                            body.append(contentsOf: input[index ..< cursor])
                            segments.append(.message(Data(body)))
                            body = []
                            inMessage = false
                            index = cursor + 2
                            outputStart = index
                            finished = true
                            break
                        }
                    }
                    cursor += 1
                }
                if !finished {
                    body.append(contentsOf: input[index ..< count])
                    index = count
                    outputStart = count
                }
                if body.count > Self.messageLimit {
                    body = []
                    held = []
                    inMessage = false
                    segments.append(.corrupt)
                    return segments
                }
                continue
            }

            guard let escape = input[index...].firstIndex(of: 0x1B) else {
                index = count
                break
            }
            let available = min(count - escape, needle.count)
            var matches = true
            for offset in 0 ..< available where input[escape + offset] != needle[offset] {
                matches = false
                break
            }
            if !matches {
                index = escape + 1
                continue
            }
            flushOutput(upTo: escape)
            if available == needle.count {
                inMessage = true
                body = []
                index = escape + needle.count
                outputStart = index
            } else {
                held = Array(input[escape ..< count])
                index = count
                outputStart = count
            }
        }
        if !inMessage, held.isEmpty {
            flushOutput(upTo: count)
        }
        return segments
    }
}

final class RexTerminalStream: @unchecked Sendable, RexControlListener {
    private enum Phase {
        case idle
        case connecting
        case skippingSnapshot
        case awaitingSize
        case seeding
        case live
        case ended
        case failed
    }

    private enum Handshake {
        case hello
        case resume
    }

    private enum ScreenError: Error {
        case blockGone
        case sessionGone
        case blobExpired
        case unreachable
        case failed
    }

    private static let backlogHighWater = 8 << 20
    private static let backlogLowWater = 2 << 20
    private static let seedBufferLimit = 8 << 20
    private static let inputBufferLimit = 1 << 20
    private static let formatMaxBytes = 983_040
    private static let maxRestartFailures = 8
    private static let maxBusyRejects = 5
    private static let seedRacesAllowed = 3
    private static let sizeWaitSeconds: TimeInterval = 1
    private static let handshakeTimeoutSeconds: TimeInterval = 5
    private static let unreachableGraceSeconds: TimeInterval = 2
    private static let quietResyncDelay: TimeInterval = 1
    private static let quietResyncInterval: TimeInterval = 10
    private static let claimCooldownSeconds: TimeInterval = 0.5
    private static let seedPrelude = "\u{18}\u{1B}c\u{1B}]104\u{1B}\\\u{1B}]110\u{1B}\\\u{1B}]111\u{1B}\\\u{1B}]112\u{1B}\\"
    private static let localOnlyReports: Set<Data> = [
        Data("\u{1B}[?997;1n".utf8),
        Data("\u{1B}[?997;2n".utf8),
        Data("\u{1B}[?999;1n".utf8),
        Data("\u{1B}[?999;2n".utf8),
    ]

    let sessionId: String
    let windowId: String
    private let control: RexControlClient
    private let queue = DispatchQueue(label: "dev.bybee.k9.rex.stream", qos: .userInitiated)
    private let logger = Logger(subsystem: "dev.bybee.k9", category: "rex.stream")
    private let statusHandler: @Sendable (RexStreamStatus) -> Void

    private var terminal: InMemoryTerminalSession?
    private var blockId: String
    private var pinToBlock: Bool
    private var goneBlockId: String?
    private var phase: Phase = .idle
    private var started = false
    private var isShutDown = false
    private var endedPermanently = false

    private var socket: RexWebSocket?
    private var generation = 0
    private var handshake: Handshake = .hello
    private var awaitingHandshakeReply = false
    private var receiveOutstanding = false
    private var token: Data?
    private var nonce: UInt64 = 0
    private var byteCount: UInt64 = 0
    private var hasContinuity = false
    private var resumeTried = false
    private var failureCount = 0
    private var busyRejects = 0
    private var restartWork: DispatchWorkItem?
    private var handshakeWork: DispatchWorkItem?
    private var waitingForControl = false
    private var demux = RexAPCDemux(nonce: 0)

    private var seedBuffer = Data()
    private var seedAttempt = 0
    private var seedRaces = 0
    private var seedFailures = 0
    private var seedWaitingForControl = false
    private var seedAfterHandshake = false
    private var resizedDuringSeed = false
    private var sizeWaitWork: DispatchWorkItem?
    private var seedRetryWork: DispatchWorkItem?
    private var reseedingLive = false
    private var quietResyncInFlight = false

    private var outputSinceSeed = false
    private var outputMark: UInt64 = 0
    private var lastOutputAt = DispatchTime(uptimeNanoseconds: 0)
    private var lastQuietResyncAt: DispatchTime?
    private var quietWork: DispatchWorkItem?
    private var quietResyncHandler: (@Sendable (UInt64) -> Void)?
    private var quietResyncConfirmHandler: (@Sendable (@escaping @Sendable (Bool) -> Void) -> Void)?

    private var localGrid: RexGrid?
    private var remoteColumns = 0
    private var remoteRows = 0
    private var mirrorSizeMismatch = false
    private var owner: RexBlockOwner = .none
    private var isActive = false
    private var isAppActive = false
    private var holdsClaim = false
    private var claimInFlight = false
    private var claimAgain = false
    private var lastAutoClaimAt: DispatchTime?
    private var claimWaiters: [() -> Void] = []
    private var resizeInFlight = false
    private var sentGrid: RexGrid?
    private var sentGridBlock = ""
    private var resizeWaiters: [() -> Void] = []
    private var controlUp = false
    private var clientEpoch: Int?
    private var unreachableWork: DispatchWorkItem?

    private var themeRequest: K9TerminalColors?
    private var themePushPending = false
    private var remoteTheme: RexTerminalTheme?
    private var remoteThemeBlock = ""
    private var remoteThemeSettled = false
    private var remoteThemePristine = false

    private let backlogLock = NSLock()
    private var backlogged = false

    private let inputLock = NSLock()
    private var inputBuffer: [UInt8] = []
    private var inputPumpScheduled = false
    private var acceptsInput = true
    private var linkUpForInput = true
    private var droppingInput = false
    private var writeInFlight = false

    private var status = RexStreamStatus()
    private var publishedStatus: RexStreamStatus?

    init(
        sessionId: String,
        windowId: String,
        blockId: String,
        pinToBlock: Bool = false,
        control: RexControlClient,
        statusHandler: @escaping @Sendable (RexStreamStatus) -> Void
    ) {
        self.sessionId = sessionId
        self.windowId = windowId
        self.blockId = blockId
        self.pinToBlock = pinToBlock
        self.control = control
        self.statusHandler = statusHandler
    }

    func setPinToBlock(_ pinned: Bool) {
        queue.async {
            self.pinToBlock = pinned
        }
    }

    func attach(terminal: InMemoryTerminalSession) {
        terminal.setOutputBacklogHandler(highWater: Self.backlogHighWater, lowWater: Self.backlogLowWater) { [weak self] isBacklogged in
            self?.backlogDidChange(isBacklogged)
        }
        queue.async {
            self.terminal = terminal
        }
    }

    func start(grid: RexGrid) {
        queue.async {
            guard !self.started, !self.isShutDown else { return }
            self.started = true
            self.localGrid = grid
            self.control.addListener(self, sessionId: self.sessionId)
            self.control.retainSession(self.sessionId)
            self.openFresh()
        }
    }

    func setActive(_ active: Bool) {
        queue.async {
            guard self.isActive != active else { return }
            self.isActive = active
            self.scheduleQuietResync(after: Self.quietResyncDelay)
            guard self.started, !self.isShutDown, !self.blockId.isEmpty else { return }
            if active {
                if self.isRunning {
                    self.claim(then: nil)
                }
            } else {
                self.releaseClaim()
            }
        }
    }

    func setAppActive(_ active: Bool) {
        queue.async {
            self.isAppActive = active
        }
    }

    func claimIfNeeded(force: Bool = false) {
        queue.async {
            _ = self.claimIfNeededOnQueue(force: force)
        }
    }

    func setThemeRequest(_ colors: K9TerminalColors?) {
        queue.async {
            guard self.themeRequest != colors else { return }
            self.themeRequest = colors
            self.pushTheme()
        }
    }

    func updateLocalGrid(_ grid: RexGrid) {
        queue.async {
            guard self.localGrid != grid else { return }
            self.localGrid = grid
            guard self.started, !self.isShutDown, self.isRunning else { return }
            if self.isActive, !self.blockId.isEmpty {
                let claimed = self.isAppActive && self.owner == .other && self.claimIfNeededOnQueue(force: false)
                if !claimed {
                    self.sendResize(completion: nil)
                }
            }
            switch self.phase {
            case .awaitingSize:
                if self.remoteMatchesLocal {
                    self.startSeed()
                }
            case .live:
                self.evaluateSizeMatch()
            default:
                break
            }
        }
    }

    func resync() {
        queue.async {
            guard self.started, !self.isShutDown, !self.endedPermanently else { return }
            self.restartWork?.cancel()
            self.restartWork = nil
            self.failureCount = 0
            self.busyRejects = 0
            self.status.problem = nil
            self.invalidateConnectionWork()
            self.phase = .connecting
            self.publish()
            self.control.retryNow()
            self.beginRestart()
        }
    }

    func setQuietResyncHandler(_ handler: @escaping @Sendable (UInt64) -> Void) {
        queue.async {
            self.quietResyncHandler = handler
        }
    }

    func setQuietResyncConfirmHandler(_ handler: @escaping @Sendable (@escaping @Sendable (Bool) -> Void) -> Void) {
        queue.async {
            self.quietResyncConfirmHandler = handler
        }
    }

    func resyncWhileQuiet(mark: UInt64) {
        queue.async {
            guard mark == self.outputMark, self.canResyncWhileQuiet else { return }
            self.lastQuietResyncAt = .now()
            self.startSeed(quiet: true)
        }
    }

    func postponeQuietResync(mark: UInt64) {
        queue.async {
            guard mark == self.outputMark else { return }
            self.scheduleQuietResync(after: Self.quietResyncDelay)
        }
    }

    func reseedSurface() {
        queue.async {
            guard self.started, !self.isShutDown else { return }
            if self.phase == .live || self.phase == .seeding {
                self.startSeed()
            }
        }
    }

    func shutdown() {
        queue.async {
            guard !self.isShutDown else { return }
            self.isShutDown = true
            self.cancelTimers()
            self.generation += 1
            self.seedAttempt += 1
            self.stopInput()
            let key = self.closeKey
            if let socket = self.socket {
                self.socket = nil
                let control = self.control
                control.beginStreamClose(key)
                socket.close(code: 1000, timeout: 1) {
                    control.endStreamClose(key)
                }
            }
            if self.holdsClaim, !self.blockId.isEmpty {
                if !self.endedPermanently {
                    self.restoreThemeBaseline()
                }
                self.control.disownBlock(self.sessionId, blockId: self.blockId)
            }
            self.holdsClaim = false
            self.control.removeListener(self)
            if self.started {
                self.control.releaseSession(self.sessionId)
            }
            self.terminal?.setOutputBacklogHandler(highWater: Self.backlogHighWater, lowWater: Self.backlogLowWater, nil)
            self.terminal = nil
            self.phase = .ended
        }
    }

    func closeForTermination(group: DispatchGroup) {
        group.enter()
        queue.async {
            self.isShutDown = true
            self.cancelTimers()
            self.generation += 1
            guard let socket = self.socket else {
                group.leave()
                return
            }
            self.socket = nil
            socket.close(code: 1000, timeout: 0.4) {
                group.leave()
            }
        }
    }

    func enqueueInput(_ data: Data) {
        guard !data.isEmpty, !Self.isLocalOnlyReport(data) else { return }
        guard String(validating: data, as: UTF8.self) != nil else {
            logger.debug("dropped \(data.count) input bytes that are not valid UTF-8")
            return
        }
        inputLock.lock()
        guard acceptsInput else {
            inputLock.unlock()
            return
        }
        if droppingInput, !inputBuffer.isEmpty {
            inputLock.unlock()
            logger.error("dropped \(data.count) input bytes: earlier input was already dropped")
            return
        }
        droppingInput = false
        if !linkUpForInput, inputBuffer.count + data.count > Self.inputBufferLimit {
            droppingInput = true
            inputLock.unlock()
            logger.error("dropped \(data.count) input bytes: the control link is down and the input buffer is full")
            return
        }
        inputBuffer.append(contentsOf: data)
        let shouldSchedule = !inputPumpScheduled
        inputPumpScheduled = true
        inputLock.unlock()
        if shouldSchedule {
            queue.async { [weak self] in
                self?.pumpInput()
            }
        }
    }

    func rexControl(_ event: RexControlEvent) {
        queue.async { [weak self] in
            self?.handleControlEvent(event)
        }
    }

    static func fitSeedContent(_ content: String, remoteRows: Int, localRows: Int) -> String {
        guard remoteRows > 0, localRows > 0, remoteRows > localRows else {
            return content
        }
        let excess = remoteRows - localRows
        let bytes = Array(content.utf8)
        guard let lastNewline = lastCRLFIndex(in: bytes) else {
            return content
        }
        let footerStart = lastNewline + 2
        guard isPureEscapeSequenceFooter(bytes, from: footerStart) else {
            return content
        }
        var runStart = lastNewline
        var trailingCount = 1
        while runStart >= 2, bytes[runStart - 2] == 0x0D, bytes[runStart - 1] == 0x0A {
            runStart -= 2
            trailingCount += 1
        }
        let removeCount = min(trailingCount, excess)
        guard removeCount > 0 else {
            return content
        }
        let cutEnd = footerStart - (removeCount * 2)
        var fitted = Data()
        fitted.reserveCapacity(bytes.count - (removeCount * 2))
        fitted.append(contentsOf: bytes[0 ..< cutEnd])
        fitted.append(contentsOf: bytes[footerStart ..< bytes.count])
        return String(decoding: fitted, as: UTF8.self)
    }

    private static func lastCRLFIndex(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 2 else { return nil }
        var index = bytes.count - 2
        while true {
            if bytes[index] == 0x0D, bytes[index + 1] == 0x0A {
                return index
            }
            if index == 0 {
                return nil
            }
            index -= 1
        }
    }

    private static func isPureEscapeSequenceFooter(_ bytes: [UInt8], from start: Int) -> Bool {
        var index = start
        let count = bytes.count
        while index < count {
            guard bytes[index] == 0x1B, index + 1 < count else {
                return false
            }
            let next = bytes[index + 1]
            switch next {
            case 0x5B:
                index += 2
                while index < count, (0x30 ... 0x3F).contains(bytes[index]) {
                    index += 1
                }
                while index < count, (0x20 ... 0x2F).contains(bytes[index]) {
                    index += 1
                }
                guard index < count, (0x40 ... 0x7E).contains(bytes[index]) else {
                    return false
                }
                index += 1
            case 0x5D:
                index += 2
                var closed = false
                while index < count {
                    if bytes[index] == 0x07 {
                        index += 1
                        closed = true
                        break
                    }
                    if bytes[index] == 0x1B, index + 1 < count, bytes[index + 1] == 0x5C {
                        index += 2
                        closed = true
                        break
                    }
                    index += 1
                }
                guard closed else { return false }
            case 0x50, 0x58, 0x5E, 0x5F:
                index += 2
                var closed = false
                while index < count {
                    if bytes[index] == 0x1B, index + 1 < count, bytes[index + 1] == 0x5C {
                        index += 2
                        closed = true
                        break
                    }
                    index += 1
                }
                guard closed else { return false }
            default:
                index += 1
                while index < count, (0x20 ... 0x2F).contains(bytes[index]) {
                    index += 1
                }
                guard index < count, (0x30 ... 0x7E).contains(bytes[index]) else {
                    return false
                }
                index += 1
            }
        }
        return true
    }

    static func isLocalOnlyReport(_ data: Data) -> Bool {
        if localOnlyReports.contains(data) {
            return true
        }
        let bytes = [UInt8](data)
        let prefix: [UInt8] = [0x1B, 0x5B, 0x34, 0x38, 0x3B]
        guard bytes.count > prefix.count + 1, bytes.starts(with: prefix), bytes.last == 0x74 else {
            return false
        }
        return bytes[prefix.count ..< bytes.count - 1].allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x3B }
    }

    private var isRunning: Bool {
        switch phase {
        case .connecting, .skippingSnapshot, .awaitingSize, .seeding, .live:
            return true
        case .idle, .ended, .failed:
            return false
        }
    }

    private var closeKey: String {
        "\(sessionId)|\(blockId)"
    }

    private var remoteMatchesLocal: Bool {
        guard let localGrid else { return true }
        return localGrid.columns == remoteColumns && localGrid.rows == remoteRows
    }

    private var isBacklogged: Bool {
        backlogLock.lock()
        defer { backlogLock.unlock() }
        return backlogged
    }

    private func backlogDidChange(_ value: Bool) {
        backlogLock.lock()
        backlogged = value
        backlogLock.unlock()
        if !value {
            queue.async { [weak self] in
                self?.armReceive()
            }
        }
    }

    private func cancelTimers() {
        restartWork?.cancel()
        restartWork = nil
        sizeWaitWork?.cancel()
        sizeWaitWork = nil
        seedRetryWork?.cancel()
        seedRetryWork = nil
        unreachableWork?.cancel()
        unreachableWork = nil
        quietWork?.cancel()
        quietWork = nil
    }

    private func invalidateConnectionWork() {
        generation += 1
        seedAttempt += 1
        awaitingHandshakeReply = false
        receiveOutstanding = false
        waitingForControl = false
        seedWaitingForControl = false
        seedAfterHandshake = false
        handshakeWork?.cancel()
        handshakeWork = nil
        sizeWaitWork?.cancel()
        sizeWaitWork = nil
        seedRetryWork?.cancel()
        seedRetryWork = nil
        reseedingLive = false
        quietResyncInFlight = false
        quietWork?.cancel()
        quietWork = nil
    }

    private func publish() {
        var next = status
        next.isLive = phase == .live || (phase == .seeding && reseedingLive)
        next.sizeControlledElsewhere = owner == .other && phase != .ended
        next.resolvedBlockId = blockId.isEmpty ? nil : blockId
        guard next != publishedStatus else { return }
        publishedStatus = next
        statusHandler(next)
    }

    private func openFresh() {
        restartWork?.cancel()
        restartWork = nil
        invalidateConnectionWork()
        if let socket {
            self.socket = nil
            socket.abort()
        }
        let attempt = generation
        phase = .connecting
        hasContinuity = false
        token = nil
        resumeTried = false
        publish()
        control.ensureAttached(sessionId) { [weak self] result in
            guard let self else { return }
            self.queue.async {
                self.didAttach(result, attempt: attempt)
            }
        }
    }

    private func didAttach(_ result: Result<[String: Any], RexCallError>, attempt: Int) {
        guard attempt == generation, !isShutDown, phase == .connecting else { return }
        switch result {
        case .failure(let error):
            handleOpenFailure(error)
        case .success(let view):
            if blockId.isEmpty, goneBlockId == nil, !pinToBlock, let focused = RexControlClient.focusedBlock(in: view, windowId: windowId) {
                blockId = focused
                control.reportOwner(sessionId, blockId: focused)
            }
            if blockId.isEmpty {
                if pinToBlock {
                    finish(permanently: true)
                } else {
                    resolveBlockFromFreshView(attempt: attempt)
                }
            } else {
                proceedAfterBlock(attempt: attempt)
            }
        }
    }

    private func resolveBlockFromFreshView(attempt: Int) {
        control.callAttached(sessionId, "session.view", ["session_id": sessionId]) { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard attempt == self.generation, !self.isShutDown, self.phase == .connecting else { return }
                switch result {
                case .failure(let error):
                    self.handleOpenFailure(error)
                case .success(let response):
                    guard let focused = RexControlClient.focusedBlock(in: response.object, windowId: self.windowId) else {
                        if !RexControlClient.windowExists(in: response.object, windowId: self.windowId) {
                            self.finish(permanently: true)
                        } else {
                            self.scheduleRestart()
                        }
                        return
                    }
                    self.blockId = focused
                    if let gone = self.goneBlockId {
                        self.goneBlockId = nil
                        if focused != gone {
                            self.reviveForNewBlock()
                        }
                    }
                    self.control.reportOwner(self.sessionId, blockId: focused)
                    self.proceedAfterBlock(attempt: attempt)
                }
            }
        }
    }

    private func handleBlockGone() {
        guard started, !isShutDown, !endedPermanently, !blockId.isEmpty else { return }
        if pinToBlock {
            finish(permanently: true)
            return
        }
        if !isRunning {
            failureCount = 0
            if status.problem != .serverUnreachable {
                status.problem = nil
            }
        }
        failureCount += 1
        guard failureCount <= Self.maxRestartFailures else {
            fail(.connectionFailed)
            return
        }
        goneBlockId = blockId
        blockId = ""
        holdsClaim = false
        claimAgain = false
        owner = .none
        mirrorSizeMismatch = false
        openFresh()
    }

    private func reviveForNewBlock() {
        status.hasExited = false
        inputLock.lock()
        acceptsInput = true
        inputLock.unlock()
        publish()
    }

    private func proceedAfterBlock(attempt: Int) {
        schedulePump()
        if isActive {
            claim { [weak self] in
                self?.requestTicket(attempt: attempt)
            }
        } else {
            requestTicket(attempt: attempt)
        }
    }

    private func requestTicket(attempt: Int) {
        guard attempt == generation, !isShutDown, phase == .connecting else { return }
        let payload: [String: Any] = [
            "session_id": sessionId,
            "block_id": blockId,
            "data_ref_id": "terminal",
            "subprotocol": "rex.data.terminal.v1",
        ]
        let sessionId = sessionId
        let control = control
        control.waitForStreamClose(closeKey, timeout: 1) { [weak self] in
            control.callAttached(sessionId, "data.connect", payload) { result in
                guard let self else { return }
                self.queue.async {
                    self.didReceiveTicket(result, attempt: attempt)
                }
            }
        }
    }

    private func didReceiveTicket(_ result: Result<RexResponse, RexCallError>, attempt: Int) {
        guard attempt == generation, !isShutDown, phase == .connecting else { return }
        switch result {
        case .failure(let error):
            if error.code == "not_found" {
                handleBlockGone()
            } else {
                handleOpenFailure(error)
            }
        case .success(let response):
            guard let ticket = response.object["ticket"] as? String, let hello = RexDataHandshake.hello(ticket: ticket) else {
                scheduleRestart()
                return
            }
            openSocket(handshake: .hello, message: hello, attempt: attempt)
        }
    }

    private func handleOpenFailure(_ error: RexCallError) {
        if error.isGone {
            finish(permanently: true)
            return
        }
        switch error.kind {
        case .incompatible:
            fail(.incompatibleServer)
        case .connectionLost, .notConnected, .timedOut:
            waitForControlThenOpen()
        default:
            scheduleRestart()
        }
    }

    private func waitForControlThenOpen() {
        invalidateConnectionWork()
        phase = .connecting
        publish()
        if controlUp {
            let attempt = generation
            queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, attempt == self.generation, !self.isShutDown, self.phase == .connecting else { return }
                self.openFresh()
            }
        } else {
            waitingForControl = true
            if status.problem == nil {
                status.problem = .serverUnreachable
                publish()
            }
        }
    }

    private func openSocket(handshake: Handshake, message: Data, attempt: Int) {
        guard let endpoint = control.dataEndpoint else {
            socket = nil
            awaitingHandshakeReply = false
            scheduleRestart()
            return
        }
        let webSocket = RexWebSocket(
            endpoint: endpoint,
            path: "/api/data",
            subprotocol: "rex.data.terminal.v1",
            queue: queue,
            maximumMessageSize: 4 << 20
        )
        socket = webSocket
        self.handshake = handshake
        awaitingHandshakeReply = true
        receiveOutstanding = false
        webSocket.open(timeout: 5, onEvent: { [weak self] event in
            self?.handleSocketEvent(event, attempt: attempt)
        }, completion: { [weak self] result in
            self?.didOpenSocket(result, socket: webSocket, message: message, attempt: attempt)
        })
    }

    private func didOpenSocket(_ result: Result<Void, RexTransportError>, socket webSocket: RexWebSocket, message: Data, attempt: Int) {
        guard attempt == generation, socket === webSocket, !isShutDown else {
            webSocket.abort()
            return
        }
        switch result {
        case .success:
            webSocket.send(message, binary: true)
            handshakeWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, attempt == self.generation, self.awaitingHandshakeReply, !self.isShutDown else { return }
                self.handshakeWork = nil
                self.abandonSocket()
                self.scheduleRestart()
            }
            handshakeWork = work
            queue.asyncAfter(deadline: .now() + Self.handshakeTimeoutSeconds, execute: work)
            armReceive()
        case .failure:
            socket = nil
            awaitingHandshakeReply = false
            scheduleRestart()
        }
    }

    private func armReceive() {
        guard let socket, !receiveOutstanding, !isShutDown else { return }
        if !awaitingHandshakeReply {
            if isBacklogged {
                return
            }
            if phase == .awaitingSize || phase == .seeding, seedBuffer.count > Self.seedBufferLimit {
                return
            }
        }
        receiveOutstanding = socket.receiveNext()
    }

    private func handleSocketEvent(_ event: RexWebSocket.Event, attempt: Int) {
        guard attempt == generation, !isShutDown else { return }
        switch event {
        case .binary(let data):
            receiveOutstanding = false
            if awaitingHandshakeReply {
                handleHandshakeReply(data)
            } else {
                consume(data)
            }
            armReceive()
        case .text:
            receiveOutstanding = false
            armReceive()
        case .ended(let code, let reason):
            receiveOutstanding = false
            socket = nil
            handleConnectionEnd(code: code, reason: reason)
        }
    }

    private func handleHandshakeReply(_ data: Data) {
        awaitingHandshakeReply = false
        handshakeWork?.cancel()
        handshakeWork = nil
        switch RexDataHandshake.parse(data) {
        case .welcome(let welcome):
            busyRejects = 0
            if handshake == .resume {
                guard welcome.nonce == nonce else {
                    scheduleRestart()
                    return
                }
                token = welcome.token
                resumeTried = false
                publish()
                if seedAfterHandshake {
                    startSeed()
                }
                return
            }
            token = welcome.token
            nonce = welcome.nonce
            byteCount = 0
            demux = RexAPCDemux(nonce: welcome.nonce)
            hasContinuity = true
            resumeTried = false
            seedBuffer = Data()
            phase = .skippingSnapshot
            publish()
        case .reject(let reason):
            abandonSocket()
            handleReject(reason)
        case .malformed:
            abandonSocket()
            scheduleRestart()
        }
    }

    private func abandonSocket() {
        generation += 1
        awaitingHandshakeReply = false
        receiveOutstanding = false
        handshakeWork?.cancel()
        handshakeWork = nil
        if let socket {
            self.socket = nil
            socket.abort()
        }
    }

    private func handleReject(_ reason: UInt8) {
        if handshake == .resume {
            hasContinuity = false
            token = nil
            scheduleRestart()
            return
        }
        switch reason {
        case 0x02:
            busyRejects += 1
            guard busyRejects <= Self.maxBusyRejects else {
                busyRejects = 0
                scheduleRestart()
                return
            }
            phase = .connecting
            let attempt = generation
            queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, attempt == self.generation, !self.isShutDown, self.phase == .connecting else { return }
                self.openFresh()
            }
        case 0x03:
            handleBlockGone()
        default:
            scheduleRestart()
        }
    }

    private func handleConnectionEnd(code: UInt16?, reason: String) {
        let wasHandshaking = awaitingHandshakeReply
        let attemptedHandshake = handshake
        awaitingHandshakeReply = false
        handshakeWork?.cancel()
        handshakeWork = nil
        generation += 1
        guard isRunning, !isShutDown else { return }
        if endedPermanently {
            finish(permanently: true)
            return
        }
        switch code {
        case 4000:
            handleBlockGone()
        case 1000:
            finish(permanently: false)
        case 1008 where reason.contains("data provider unavailable"):
            fail(.streamUnavailable)
        case 1013:
            scheduleRestart()
        case 1001 where reason.contains("canceled"):
            waitForControlThenOpen()
        case 1011:
            scheduleRestart()
        default:
            if wasHandshaking, attemptedHandshake == .hello {
                scheduleRestart()
            } else if token != nil, hasContinuity, !resumeTried, phase != .connecting {
                if phase == .awaitingSize || phase == .seeding {
                    deferSeedUntilHandshake()
                }
                resume()
            } else {
                scheduleRestart()
            }
        }
    }

    private func resume() {
        guard let token else {
            scheduleRestart()
            return
        }
        resumeTried = true
        let attempt = generation
        openSocket(handshake: .resume, message: RexDataHandshake.resume(token: token, received: byteCount), attempt: attempt)
    }

    private func scheduleRestart() {
        guard !isShutDown, isRunning, restartWork == nil else { return }
        invalidateConnectionWork()
        failureCount += 1
        guard failureCount <= Self.maxRestartFailures else {
            fail(.connectionFailed)
            return
        }
        phase = .connecting
        publish()
        let delay: TimeInterval = failureCount <= 1 ? 0 : min(5, 0.25 * pow(2, Double(failureCount - 2)))
        let work = DispatchWorkItem { [weak self] in
            self?.beginRestart()
        }
        restartWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func beginRestart() {
        restartWork = nil
        guard !isShutDown, phase == .connecting else { return }
        hasContinuity = false
        token = nil
        terminal?.discardPendingOutput()
        let attempt = generation
        guard let current = socket else {
            openFresh()
            return
        }
        socket = nil
        current.close(code: 1000, timeout: 1) { [weak self] in
            guard let self, attempt == self.generation, !self.isShutDown, self.phase == .connecting else { return }
            self.openFresh()
        }
    }

    private func finish(permanently: Bool) {
        if permanently {
            endedPermanently = true
            status.hasExited = true
            stopInput()
        }
        guard phase != .ended else {
            publish()
            return
        }
        cancelTimers()
        invalidateConnectionWork()
        phase = .ended
        if let socket {
            self.socket = nil
            socket.close(code: 1000, timeout: 1)
        }
        publish()
    }

    private func fail(_ problem: RexStreamProblem) {
        cancelTimers()
        invalidateConnectionWork()
        phase = .failed
        status.problem = problem
        if let socket {
            self.socket = nil
            socket.close(code: 1000, timeout: 1)
        }
        publish()
    }

    private func consume(_ data: Data) {
        byteCount &+= UInt64(data.count)
        let current = generation
        for segment in demux.feed(data) {
            guard current == generation, isRunning else { return }
            switch segment {
            case .output(let bytes):
                handleOutput(bytes)
            case .message(let json):
                handleRexMessage(json)
            case .corrupt:
                logger.error("rex stream message exceeded the size limit; restarting")
                scheduleRestart()
                return
            }
        }
    }

    private func handleOutput(_ bytes: Data) {
        switch phase {
        case .awaitingSize, .seeding:
            seedBuffer.append(bytes)
        case .live:
            if remoteColumns > 0, !remoteMatchesLocal {
                mirrorSizeMismatch = true
            }
            terminal?.receiveReplay(bytes)
            noteLiveOutput()
        default:
            break
        }
    }

    private var canResyncWhileQuiet: Bool {
        phase == .live && outputSinceSeed && isActive && remoteMatchesLocal
            && !isShutDown && !endedPermanently && !status.hasExited && !isBacklogged
    }

    private func noteLiveOutput() {
        outputSinceSeed = true
        outputMark &+= 1
        lastOutputAt = .now()
        if quietWork == nil {
            scheduleQuietResync(after: Self.quietResyncDelay)
        }
    }

    private func scheduleQuietResync(after delay: TimeInterval) {
        quietWork?.cancel()
        quietWork = nil
        guard canResyncWhileQuiet, quietResyncHandler != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.quietResyncDue()
        }
        quietWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func quietResyncDue() {
        quietWork = nil
        guard canResyncWhileQuiet, let handler = quietResyncHandler else { return }
        var due = lastOutputAt + Self.quietResyncDelay
        if let last = lastQuietResyncAt {
            due = max(due, last + Self.quietResyncInterval)
        }
        let now = DispatchTime.now()
        if due > now {
            let wait = Double(due.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000
            scheduleQuietResync(after: wait)
            return
        }
        handler(outputMark)
    }

    private func handleRexMessage(_ json: Data) {
        let object = RexJSON.decodeObject(json)
        let type = object?["type"] as? String
        if phase == .skippingSnapshot, type != "resize" {
            reachedSnapshotBoundary()
        }
        switch type {
        case "resize":
            if let columns = RexJSON.int(object?["cols"]), let rows = RexJSON.int(object?["rows"]) {
                remoteColumns = columns
                remoteRows = rows
            }
            switch phase {
            case .skippingSnapshot:
                reachedSnapshotBoundary()
            case .awaitingSize:
                if remoteMatchesLocal {
                    startSeed()
                } else if isActive, isAppActive, owner == .other {
                    _ = claimIfNeededOnQueue(force: false)
                }
            case .seeding:
                resizedDuringSeed = true
            case .live:
                evaluateSizeMatch()
            default:
                break
            }
        case "child_exited":
            markExited()
        case "theme":
            if let object {
                receiveTheme(RexTerminalTheme(apc: object))
            }
        default:
            break
        }
    }

    private func noteRemoteTheme(_ theme: RexTerminalTheme, settled: Bool) {
        remoteTheme = theme
        remoteThemeBlock = blockId
        remoteThemeSettled = settled
        remoteThemePristine = !blockId.isEmpty && !control.hasThemeBaseline(sessionId, blockId: blockId)
    }

    private func receiveTheme(_ theme: RexTerminalTheme) {
        noteRemoteTheme(theme, settled: true)
        if phase == .live {
            status.theme = theme
            status.themeIsPristine = remoteThemePristine
            publish()
        }
        pushThemeIfPending()
    }

    private func pushThemeIfPending() {
        guard themePushPending else { return }
        pushTheme()
    }

    private func pushTheme() {
        themePushPending = false
        guard started, !isShutDown, !endedPermanently, isRunning, holdsClaim, !blockId.isEmpty else { return }
        let observed = remoteThemeSettled && remoteThemeBlock == blockId ? remoteTheme : nil
        let outcome = control.pushTheme(sessionId, blockId: blockId, colors: themeRequest, observed: observed)
        if outcome == .needsBaseline {
            themePushPending = true
        }
    }

    private func reachedSnapshotBoundary() {
        phase = .awaitingSize
        seedBuffer = Data()
        noteRemoteTheme(RexTerminalTheme(), settled: false)
        let shouldWait = isActive && (localGrid?.isClaimable ?? false) && !remoteMatchesLocal
        guard shouldWait else {
            startSeed()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isShutDown, self.phase == .awaitingSize else { return }
            self.startSeed()
        }
        sizeWaitWork = work
        queue.asyncAfter(deadline: .now() + Self.sizeWaitSeconds, execute: work)
    }

    private func deferSeedUntilHandshake() {
        seedAttempt += 1
        sizeWaitWork?.cancel()
        sizeWaitWork = nil
        seedRetryWork?.cancel()
        seedRetryWork = nil
        seedWaitingForControl = false
        seedAfterHandshake = true
    }

    private func startSeed(quiet: Bool = false) {
        guard !awaitingHandshakeReply else {
            deferSeedUntilHandshake()
            return
        }
        sizeWaitWork?.cancel()
        sizeWaitWork = nil
        seedRetryWork?.cancel()
        seedRetryWork = nil
        seedWaitingForControl = false
        seedAfterHandshake = false
        if isBacklogged {
            terminal?.discardPendingOutput()
        }
        if phase == .live {
            reseedingLive = true
        }
        quietResyncInFlight = quiet
        quietWork?.cancel()
        quietWork = nil
        phase = .seeding
        seedAttempt += 1
        let seedId = seedAttempt
        seedBuffer = Data()
        resizedDuringSeed = false
        publish()
        Self.fetchScreen(control: control, sessionId: sessionId, blockId: blockId) { [weak self] result in
            guard let self else { return }
            self.queue.async {
                self.didFetchScreen(result, seedId: seedId)
            }
        }
        armReceive()
    }

    private func didFetchScreen(_ result: Result<String, ScreenError>, seedId: Int) {
        guard seedId == seedAttempt, phase == .seeding, !isShutDown else { return }
        switch result {
        case .success(let content):
            if quietResyncInFlight {
                if !seedBuffer.isEmpty || resizedDuringSeed {
                    abortQuietResync()
                    return
                }
                if let confirm = quietResyncConfirmHandler {
                    armReceive()
                    confirm { [weak self] allowed in
                        guard let self else { return }
                        self.queue.async {
                            guard seedId == self.seedAttempt, self.phase == .seeding, !self.isShutDown else { return }
                            if allowed {
                                self.applySeed(content)
                            } else {
                                self.abortQuietResync()
                            }
                        }
                    }
                    return
                }
                applySeed(content)
                return
            }
            if !seedBuffer.isEmpty || resizedDuringSeed, seedRaces < Self.seedRacesAllowed {
                seedRaces += 1
                startSeed()
                return
            }
            applySeed(content)
        case .failure(.blockGone):
            handleBlockGone()
            return
        case .failure(.sessionGone):
            finish(permanently: true)
            return
        case .failure(let error):
            if quietResyncInFlight {
                abortQuietResync()
                return
            }
            seedFailures += 1
            if seedFailures >= 3 {
                status.problem = .screenLoadFailed
                publish()
            }
            if case .unreachable = error, !controlUp {
                seedWaitingForControl = true
                return
            }
            let delay = min(5, 0.25 * pow(2, Double(seedFailures - 1)))
            let work = DispatchWorkItem { [weak self] in
                guard let self, seedId == self.seedAttempt, self.phase == .seeding else { return }
                self.startSeed()
            }
            seedRetryWork = work
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
        armReceive()
    }

    private func abortQuietResync() {
        let hadResize = resizedDuringSeed
        quietResyncInFlight = false
        reseedingLive = false
        resizedDuringSeed = false
        phase = .live
        seedRaces = 0
        seedFailures = 0
        if !seedBuffer.isEmpty {
            terminal?.receiveReplay(seedBuffer)
            seedBuffer = Data()
            noteLiveOutput()
        }
        publish()
        if hadResize {
            if remoteColumns > 0, !remoteMatchesLocal {
                mirrorSizeMismatch = true
            }
            evaluateSizeMatch()
        }
        if phase == .live {
            scheduleQuietResync(after: Self.quietResyncDelay)
        }
        armReceive()
    }

    private func applySeed(_ content: String) {
        let fitted = Self.fitSeedContent(content, remoteRows: remoteRows, localRows: localGrid?.rows ?? 0)
        var payload = Data(Self.seedPrelude.utf8)
        payload.append(Data(fitted.utf8))
        if let terminal {
            terminal.discardPendingOutput()
            terminal.receiveReplay(payload)
            if !seedBuffer.isEmpty {
                terminal.receiveReplay(seedBuffer)
            }
        }
        outputSinceSeed = !seedBuffer.isEmpty
        lastOutputAt = .now()
        seedBuffer = Data()
        reseedingLive = false
        quietResyncInFlight = false
        phase = .live
        seedRaces = 0
        seedFailures = 0
        failureCount = 0
        if status.problem == .screenLoadFailed || status.problem == .connectionFailed {
            status.problem = nil
        }
        mirrorSizeMismatch = remoteColumns > 0 && !remoteMatchesLocal
        if let remoteTheme, remoteThemeBlock == blockId {
            remoteThemeSettled = true
            status.theme = remoteTheme
            status.themeIsPristine = remoteThemePristine
        }
        publish()
        if isActive, isAppActive, owner == .other, !remoteMatchesLocal {
            _ = claimIfNeededOnQueue(force: false)
        }
        pushThemeIfPending()
        scheduleQuietResync(after: Self.quietResyncDelay)
        armReceive()
    }

    private func evaluateSizeMatch() {
        guard phase == .live, let localGrid, remoteColumns > 0, remoteRows > 0 else { return }
        if remoteMatchesLocal {
            if mirrorSizeMismatch {
                mirrorSizeMismatch = false
                startSeed()
            }
        } else if owner != .me {
            mirrorSizeMismatch = true
        } else if isActive, localGrid.isClaimable, !resizeInFlight {
            sendResize(completion: nil)
        }
    }

    private func markExited() {
        guard !status.hasExited else { return }
        status.hasExited = true
        stopInput()
        publish()
    }

    private func stopInput() {
        inputLock.lock()
        acceptsInput = false
        droppingInput = false
        inputBuffer = []
        inputLock.unlock()
    }

    private func setLinkUpForInput(_ value: Bool) {
        inputLock.lock()
        linkUpForInput = value
        inputLock.unlock()
    }

    private func handleControlEvent(_ event: RexControlEvent) {
        guard !isShutDown else { return }
        switch event {
        case .linkUp(let epoch):
            controlUp = true
            setLinkUpForInput(true)
            unreachableWork?.cancel()
            unreachableWork = nil
            if status.problem == .serverUnreachable {
                status.problem = nil
                publish()
            }
            let previous = clientEpoch
            clientEpoch = epoch
            if let previous, previous != epoch {
                remoteThemeSettled = false
            }
            if let previous, previous != epoch, started, isRunning {
                owner = .none
                holdsClaim = false
                restartWork?.cancel()
                restartWork = nil
                invalidateConnectionWork()
                phase = .connecting
                publish()
                beginRestart()
            } else if waitingForControl, phase == .connecting {
                waitingForControl = false
                openFresh()
            } else if seedWaitingForControl, phase == .seeding {
                startSeed()
            }
            if previous == epoch, holdsClaim {
                pushTheme()
            }
            schedulePump()
        case .linkDown:
            controlUp = false
            setLinkUpForInput(false)
            unreachableWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.controlUp, !self.isShutDown, self.isRunning else { return }
                self.status.problem = .serverUnreachable
                self.publish()
            }
            unreachableWork = work
            queue.asyncAfter(deadline: .now() + Self.unreachableGraceSeconds, execute: work)
        case .incompatible:
            setLinkUpForInput(false)
            if started {
                fail(.incompatibleServer)
            }
        case .ownerChanged(let changedBlock, let newOwner):
            guard changedBlock == blockId else { return }
            let previousOwner = owner
            if newOwner == .me, started, !isActive, !holdsClaim, !endedPermanently {
                control.disownBlock(sessionId, blockId: blockId)
            }
            guard owner != newOwner else { return }
            owner = newOwner
            if previousOwner == .other, newOwner == .me, remoteColumns > 0, !remoteMatchesLocal {
                mirrorSizeMismatch = true
            }
            publish()
            evaluateSizeMatch()
        case .blockClosed(let closedBlock):
            guard closedBlock == blockId else { return }
            handleBlockGone()
        case .windowClosed(let closedWindow):
            guard closedWindow == windowId else { return }
            finish(permanently: true)
        case .sessionDestroyed:
            finish(permanently: true)
        case .childExited(let exitedBlock):
            guard exitedBlock == blockId else { return }
            markExited()
        case .programStatusChanged, .programStatusRemoved, .titleChanged, .processChanged, .pwdChanged, .viewChanged:
            break
        }
    }

    @discardableResult
    private func claimIfNeededOnQueue(force: Bool) -> Bool {
        guard started, !isShutDown, !endedPermanently, isRunning, isActive, !blockId.isEmpty else {
            return false
        }
        guard owner == .other || (owner == .none && !holdsClaim), !claimInFlight else {
            return false
        }
        let now = DispatchTime.now()
        if !force, let last = lastAutoClaimAt, now < last + Self.claimCooldownSeconds {
            return false
        }
        lastAutoClaimAt = now
        claim(then: nil)
        return true
    }

    private func claim(then completion: (() -> Void)?) {
        if let completion {
            claimWaiters.append(completion)
        }
        guard !blockId.isEmpty else {
            flushClaimWaiters()
            return
        }
        guard !claimInFlight else {
            claimAgain = true
            return
        }
        claimInFlight = true
        holdsClaim = true
        let sessionId = sessionId
        let blockId = blockId
        let control = control
        sendResize { [weak self] in
            guard let self else { return }
            guard self.isActive, self.holdsClaim, !self.isShutDown, self.blockId == blockId else {
                self.didClaim(.failure(RexCallError(kind: .notConnected, message: "claim withdrawn")), blockId: blockId)
                return
            }
            self.pushTheme()
            control.ownBlock(sessionId, blockId: blockId) { [weak self] result in
                guard let self else { return }
                self.queue.async {
                    self.didClaim(result, blockId: blockId)
                }
            }
        }
    }

    private func didClaim(_ result: Result<RexBlockOwner, RexCallError>, blockId claimedBlock: String) {
        claimInFlight = false
        if case .success(let state) = result, claimedBlock == blockId {
            let previousOwner = owner
            if owner != state {
                owner = state
                publish()
            }
            if previousOwner == .other, state == .me, remoteColumns > 0, !remoteMatchesLocal {
                mirrorSizeMismatch = true
            }
            evaluateSizeMatch()
        }
        flushClaimWaiters()
        if claimAgain {
            claimAgain = false
            if isActive, !isShutDown {
                claim(then: nil)
            }
        }
    }

    private func flushClaimWaiters() {
        let waiters = claimWaiters
        claimWaiters = []
        for waiter in waiters {
            waiter()
        }
    }

    private func releaseClaim() {
        claimAgain = false
        themePushPending = false
        guard holdsClaim, !blockId.isEmpty else { return }
        holdsClaim = false
        guard !endedPermanently else { return }
        restoreThemeBaseline()
        control.disownBlock(sessionId, blockId: blockId)
    }

    private func restoreThemeBaseline() {
        _ = control.pushTheme(sessionId, blockId: blockId, colors: nil, observed: nil)
    }

    private func sendResize(completion: (() -> Void)?) {
        if let completion {
            resizeWaiters.append(completion)
        }
        guard !resizeInFlight else { return }
        guard let grid = localGrid, grid.isClaimable, !blockId.isEmpty else {
            flushResizeWaiters()
            return
        }
        resizeInFlight = true
        sentGrid = grid
        sentGridBlock = blockId
        var args: [String: Any] = ["columns": grid.columns, "rows": grid.rows]
        if grid.cellWidth > 0, grid.cellHeight > 0, grid.cellWidth <= 65535, grid.cellHeight <= 65535 {
            args["cell_width_px"] = grid.cellWidth
            args["cell_height_px"] = grid.cellHeight
        }
        let payload: [String: Any] = ["session_id": sessionId, "block_id": blockId, "args": args]
        control.callAttached(sessionId, "com.superlogical.terminal.resize", payload) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                self.didResize()
            }
        }
    }

    private func didResize() {
        resizeInFlight = false
        if !isShutDown, isActive, let grid = localGrid, grid.isClaimable, !blockId.isEmpty,
           grid != sentGrid || blockId != sentGridBlock
        {
            sendResize(completion: nil)
            return
        }
        flushResizeWaiters()
    }

    private func flushResizeWaiters() {
        let waiters = resizeWaiters
        resizeWaiters = []
        for waiter in waiters {
            waiter()
        }
    }

    private func schedulePump() {
        inputLock.lock()
        let shouldSchedule = !inputPumpScheduled && !inputBuffer.isEmpty
        if shouldSchedule {
            inputPumpScheduled = true
        }
        inputLock.unlock()
        if shouldSchedule {
            queue.async { [weak self] in
                self?.pumpInput()
            }
        }
    }

    private func pumpInput() {
        inputLock.lock()
        inputPumpScheduled = false
        inputLock.unlock()
        guard !writeInFlight, controlUp, !blockId.isEmpty, !isShutDown else { return }
        let chunk = takeInputChunk()
        guard !chunk.isEmpty else { return }
        if isActive, owner == .other, !claimInFlight {
            claim(then: nil)
        }
        writeInFlight = true
        let payload: [String: Any] = [
            "session_id": sessionId,
            "block_id": blockId,
            "args": ["data": String(decoding: chunk, as: UTF8.self)],
        ]
        let logger = logger
        let logsServerText = control.host.isLocal
        control.callAttached(sessionId, "com.superlogical.terminal.write", payload) { [weak self] result in
            if case .failure(let error) = result {
                let detail = logsServerText ? error.message : error.logLabel
                logger.error("rex terminal write failed: \(detail, privacy: .public)")
            }
            guard let self else { return }
            self.queue.async {
                self.writeInFlight = false
                self.pumpInput()
            }
        }
    }

    private func takeInputChunk() -> [UInt8] {
        let limit = min(65536, max(1024, (control.maxMessageBytes - 1024) / 6))
        inputLock.lock()
        defer { inputLock.unlock() }
        guard !inputBuffer.isEmpty else { return [] }
        if inputBuffer.count <= limit {
            let chunk = inputBuffer
            inputBuffer = []
            return chunk
        }
        var cut = limit
        while cut > 0, inputBuffer[cut] & 0xC0 == 0x80 {
            cut -= 1
        }
        let chunk = Array(inputBuffer[0 ..< cut])
        inputBuffer.removeFirst(cut)
        return chunk
    }

    private static func fetchScreen(
        control: RexControlClient,
        sessionId: String,
        blockId: String,
        completion: @escaping (Result<String, ScreenError>) -> Void
    ) {
        let maxBytes = min(formatMaxBytes, max(16384, control.maxMessageBytes - 16384))
        let args: [String: Any] = [
            "format": "vt",
            "trim": false,
            "extra_cursor": true,
            "extra_style": true,
            "extra_modes": true,
            "extra_keyboard": true,
            "extra_kitty_keyboard": true,
            "extra_charsets": true,
            "extra_scrolling_region": true,
            "extra_tabstops": true,
            "extra_hyperlink": true,
            "extra_protection": true,
            "extra_pwd": true,
            "max_bytes": maxBytes,
        ]
        let payload: [String: Any] = ["session_id": sessionId, "block_id": blockId, "args": args]
        control.callAttached(sessionId, "com.superlogical.terminal.format", payload) { result in
            switch result {
            case .failure(let error):
                completion(.failure(screenError(error, gone: .blockGone)))
            case .success(let response):
                let object = response.object
                guard let content = object["content"] as? String else {
                    completion(.failure(.failed))
                    return
                }
                guard let id = RexJSON.int(object["id"]), id != 0, object["eof"] as? Bool != true else {
                    completion(.success(content))
                    return
                }
                readBlob(
                    control: control,
                    sessionId: sessionId,
                    blockId: blockId,
                    id: id,
                    maxBytes: maxBytes,
                    collected: Data(content.utf8),
                    completion: completion
                )
            }
        }
    }

    private static func readBlob(
        control: RexControlClient,
        sessionId: String,
        blockId: String,
        id: Int,
        maxBytes: Int,
        collected: Data,
        completion: @escaping (Result<String, ScreenError>) -> Void
    ) {
        let payload: [String: Any] = [
            "session_id": sessionId,
            "block_id": blockId,
            "args": ["id": id, "offset": collected.count, "max_bytes": maxBytes],
        ]
        control.callAttached(sessionId, "com.superlogical.terminal.blob_read", payload) { result in
            switch result {
            case .failure(let error):
                completion(.failure(screenError(error, gone: .blobExpired)))
            case .success(let response):
                let object = response.object
                let data = object["data"] as? String ?? ""
                var next = collected
                next.append(Data(data.utf8))
                if object["eof"] as? Bool == true {
                    completion(.success(String(decoding: next, as: UTF8.self)))
                    return
                }
                guard !data.isEmpty else {
                    completion(.failure(.failed))
                    return
                }
                readBlob(
                    control: control,
                    sessionId: sessionId,
                    blockId: blockId,
                    id: id,
                    maxBytes: maxBytes,
                    collected: next,
                    completion: completion
                )
            }
        }
    }

    private static func screenError(_ error: RexCallError, gone: ScreenError) -> ScreenError {
        if error.code == "session_not_found" {
            return .sessionGone
        }
        if error.isGone {
            return gone
        }
        switch error.kind {
        case .connectionLost, .notConnected, .timedOut:
            return .unreachable
        default:
            return .failed
        }
    }
}
