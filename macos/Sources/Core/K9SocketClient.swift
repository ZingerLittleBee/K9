import Darwin
import Foundation

public enum K9SocketError: LocalizedError, Sendable {
    case invalidSocketPath(String)
    case socketNotFound(String)
    case connectionFailed(Int32, String)
    case writeFailed(Int32, String)
    case closedBeforeResponse
    case timedOut
    case serverError(String)
    case k9ExecutableNotFound
    case processFailed(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .invalidSocketPath(let path):
            return String(localized: "The path of the K9 server socket is too long: \(path).")
        case .socketNotFound:
            return String(localized: "The K9 server isn't running.")
        case .connectionFailed(let code, let message):
            let codeText = String(code)
            return String(localized: "Couldn't connect to the K9 server (\(codeText)): \(message)")
        case .writeFailed(let code, let message):
            let codeText = String(code)
            return String(localized: "Couldn't reach the K9 server (\(codeText)): \(message)")
        case .closedBeforeResponse:
            return String(localized: "The K9 server closed the connection before it answered.")
        case .timedOut:
            return String(localized: "The K9 server didn't answer in time.")
        case .serverError(let message):
            return message
        case .k9ExecutableNotFound:
            return String(localized: "Couldn't find the k9 command.")
        case .processFailed(let status, let output):
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                let statusText = String(status)
                return String(localized: "The k9 command stopped with exit code \(statusText).")
            }
            return trimmed
        }
    }
}

public struct K9ServerInfo: Decodable, Sendable {
    public let version: String?
    public let standalone: Bool?
    public let executable: String?
    public let actions: [String]?

    public var missingActions: [IpcAction] {
        guard let actions else { return IpcAction.allCases }
        let supported = Set(actions)
        return IpcAction.allCases.filter { !supported.contains($0.rawValue) }
    }
}

public enum K9StreamEvent: Sendable {
    case connecting
    case connected
    case snapshot(ServerSnapshot)
    case log(String)
    case settingsUpdated
    case workbenchStream(WorkbenchStreamEvent)
    case serverShutdown(String)
    case serverStopped
    case disconnected(String)
}

private struct IpcResponseHeader: Decodable {
    let type: IpcEventType
    let id: String?
}

private struct IpcStreamTypeHeader: Decodable {
    let type: IpcEventType
}

private struct IpcStrictEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
    let type: IpcEventType
    let id: String?
    let ok: Bool?
    let error: String?
    let data: T?
    let snapshot: ServerSnapshot?

    private enum CodingKeys: String, CodingKey {
        case type
        case id
        case ok
        case error
        case data
        case snapshot
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(IpcEventType.self, forKey: .type)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        snapshot = try? container.decodeIfPresent(ServerSnapshot.self, forKey: .snapshot)
        if ok == true {
            data = try container.decode(T.self, forKey: .data)
        } else {
            data = nil
        }
    }
}

public struct IpcStrictResponse<T: Decodable & Sendable>: Sendable {
    public let ok: Bool
    public let error: String?
    public let data: T?
    public let snapshot: ServerSnapshot?
}

private struct K9LineFramer {
    private static let maxRetainedCapacity = 4 * 1024 * 1024
    private var buffer = Data()
    private var scanOffset = 0

    mutating func append(_ bytes: UnsafePointer<UInt8>, count: Int) {
        buffer.append(bytes, count: count)
    }

    mutating func extractLines() -> [Data] {
        let totalCount = buffer.count
        guard scanOffset < totalCount else { return [] }
        var lines: [Data] = []
        var lineStart = 0
        var searchFrom = scanOffset
        buffer.withUnsafeBytes { raw in
            guard let baseRaw = raw.baseAddress else { return }
            while searchFrom < totalCount {
                guard let found = Darwin.memchr(baseRaw.advanced(by: searchFrom), 0x0A, totalCount - searchFrom) else {
                    break
                }
                let newlineOffset = baseRaw.distance(to: UnsafeRawPointer(found))
                if newlineOffset > lineStart {
                    lines.append(Data(bytes: baseRaw.advanced(by: lineStart), count: newlineOffset - lineStart))
                }
                lineStart = newlineOffset + 1
                searchFrom = lineStart
            }
        }
        if lineStart > 0 {
            if lineStart >= totalCount {
                buffer.removeAll(keepingCapacity: buffer.count <= Self.maxRetainedCapacity)
                scanOffset = 0
            } else {
                buffer.removeFirst(lineStart)
                scanOffset = buffer.count
            }
        } else {
            scanOffset = totalCount
        }
        return lines
    }

    mutating func reset(keepingCapacity: Bool = false) {
        buffer.removeAll(keepingCapacity: keepingCapacity)
        scanOffset = 0
    }
}

public final class K9SocketClient: @unchecked Sendable {
    public let k9HomeURL: URL
    public let socketPath: String
    public let runsDirectoryURL: URL
    public let logFileURL: URL
    public let configFileURL: URL

    private let streamQueue = DispatchQueue(label: "dev.bybee.k9.ipc.stream", qos: .userInitiated)
    private let rpcQueue = DispatchQueue(label: "dev.bybee.k9.ipc.rpc", qos: .userInitiated, attributes: .concurrent)
    private let processQueue = DispatchQueue(label: "dev.bybee.k9.ipc.process", qos: .userInitiated)

    private var isSubscribing = false
    private var streamEventHandler: (@Sendable (K9StreamEvent) -> Void)?
    private var streamReadSource: DispatchSourceRead?
    private var streamFramer = K9LineFramer()
    private var streamReceivedShutdown = false
    private var reconnectWorkItem: DispatchWorkItem?
    private var reconnectAttempt = 0

    private static let longActions: Set<IpcAction> = [
        .enqueuePr,
        .enqueueIssue,
        .enqueueLocalBranch,
        .dispatchAdhoc,
        .dispatchTask,
        .rerunTask,
        .gc,
        .approveDraft,
        .refreshDecisionSummary,
        .implementIssue,
        .createPrFromIssue,
        .createFeatureEval,
        .approveEvaluation,
        .rejectEvaluation,
        .testEvaluation,
        .followupTask,
        .mergePr,
        .mergeLocalTask,
        .closeTask,
        .triageReviewThreads,
        .runIndependentVerify,
        .runInterrogate,
        .restackStack,
        .shipStack,
        .auditDisk,
        .cleanDisk,
        .scanCommentSlop,
        .workbenchCompact,
        .providerTest,
        .environmentCheck
    ]

    public init(k9Home: String? = nil) {
        let resolvedHome = Self.resolveK9HomeURL(override: k9Home)
        self.k9HomeURL = resolvedHome
        let runtimeDir = resolvedHome.appendingPathComponent("runtime", isDirectory: true)
        self.socketPath = runtimeDir.appendingPathComponent("k9.sock").path
        self.runsDirectoryURL = resolvedHome.appendingPathComponent("runs", isDirectory: true)
        self.logFileURL = runtimeDir.appendingPathComponent("server.log")
        self.configFileURL = resolvedHome.appendingPathComponent("config.toml")
    }

    public static func resolveK9HomeURL(override: String? = nil) -> URL {
        let raw = override ?? ProcessInfo.processInfo.environment["K9_HOME"] ?? "~/.k9"
        let home = FileManager.default.homeDirectoryForCurrentUser
        if raw == "~" {
            return home
        }
        if raw.hasPrefix("~/") {
            let suffix = String(raw.dropFirst(2))
            return home.appendingPathComponent(suffix, isDirectory: true)
        }
        return URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL
    }

    public func startSubscription(onEvent: @escaping @Sendable (K9StreamEvent) -> Void) {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.teardownStreamSource()
            self.reconnectWorkItem?.cancel()
            self.reconnectWorkItem = nil
            self.isSubscribing = true
            self.streamEventHandler = onEvent
            self.reconnectAttempt = 0
            self.connectStream()
        }
    }

    public func stopSubscription() {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.isSubscribing = false
            self.reconnectWorkItem?.cancel()
            self.reconnectWorkItem = nil
            self.teardownStreamSource()
            self.streamEventHandler = nil
        }
    }

    public func reconnectNow() {
        streamQueue.async { [weak self] in
            guard let self, self.isSubscribing else { return }
            self.reconnectWorkItem?.cancel()
            self.reconnectWorkItem = nil
            if self.streamReadSource == nil {
                self.reconnectAttempt = 0
                self.connectStream()
            }
        }
    }

    public func send(
        action: IpcAction,
        payload: [String: JSONValue]? = nil,
        timeoutSeconds: TimeInterval? = nil
    ) async throws -> IpcEvent {
        try await sendAndDecode(action: action, payload: payload, timeoutSeconds: timeoutSeconds) { lineData, decoder in
            let event = try decoder.decode(IpcEvent.self, from: lineData)
            return Self.explainingUnknownAction(event)
        }
    }

    public func send<T: Decodable & Sendable>(
        action: IpcAction,
        payload: [String: JSONValue]? = nil,
        timeoutSeconds: TimeInterval? = nil,
        decoding type: T.Type
    ) async throws -> IpcTypedEvent<T> {
        try await sendAndDecode(action: action, payload: payload, timeoutSeconds: timeoutSeconds) { lineData, decoder in
            let event = try decoder.decode(IpcTypedEvent<T>.self, from: lineData)
            return Self.explainingUnknownAction(event)
        }
    }

    public func sendStrict<T: Decodable & Sendable>(
        action: IpcAction,
        payload: [String: JSONValue]? = nil,
        timeoutSeconds: TimeInterval? = nil,
        decoding type: T.Type
    ) async throws -> IpcStrictResponse<T> {
        try await sendAndDecode(action: action, payload: payload, timeoutSeconds: timeoutSeconds) { lineData, decoder in
            let envelope = try decoder.decode(IpcStrictEnvelope<T>.self, from: lineData)
            let rawError = envelope.error
            let explainedError: String?
            if envelope.ok == false, let rawError, rawError.hasPrefix("Unknown action: ") {
                explainedError = String(localized: "The K9 server is older than this app and can't do this yet. Restart the K9 server to load the current version.")
            } else {
                explainedError = rawError
            }
            return IpcStrictResponse(
                ok: envelope.ok == true,
                error: explainedError,
                data: envelope.data,
                snapshot: envelope.snapshot
            )
        }
    }

    private func sendAndDecode<ResultType: Sendable>(
        action: IpcAction,
        payload: [String: JSONValue]? = nil,
        timeoutSeconds: TimeInterval? = nil,
        decode: @escaping @Sendable (Data, JSONDecoder) throws -> ResultType
    ) async throws -> ResultType {
        let defaultTimeout: TimeInterval = action == .installOnDevice
            ? 250.0
            : action == .regenerateDraft
                ? 45.0
                : (Self.longActions.contains(action) ? 60.0 : 15.0)
        let effectiveTimeout = timeoutSeconds ?? defaultTimeout
        let requestId = Self.makeRequestId()
        let request = IpcRequest(id: requestId, action: action, payload: payload)
        let encoded = try Self.encodeNDJSON(request)
        let path = self.socketPath
        let requestQueue = DispatchQueue(label: "dev.bybee.k9.ipc.rpc.req", qos: .userInitiated, target: self.rpcQueue)

        return try await withCheckedThrowingContinuation { continuation in
            requestQueue.async {
                if !FileManager.default.fileExists(atPath: path) {
                    continuation.resume(throwing: K9SocketError.socketNotFound(path))
                    return
                }

                let fd: Int32
                do {
                    fd = try Self.openUnixSocket(path: path)
                    try Self.writeAll(fd: fd, data: encoded)
                    Self.setNonBlocking(fd: fd)
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                var settled = false
                var framer = K9LineFramer()
                var chunk = [UInt8](repeating: 0, count: 65536)
                let decoder = JSONDecoder()

                let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: requestQueue)
                let timer = DispatchSource.makeTimerSource(queue: requestQueue)

                let finish: (Result<ResultType, Error>) -> Void = { result in
                    guard !settled else { return }
                    settled = true
                    timer.cancel()
                    readSource.cancel()
                    switch result {
                    case .success(let value):
                        continuation.resume(returning: value)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }

                readSource.setCancelHandler {
                    Darwin.close(fd)
                }

                readSource.setEventHandler {
                    var closed = false
                    while true {
                        let bytesRead = Darwin.read(fd, &chunk, chunk.count)
                        if bytesRead > 0 {
                            framer.append(chunk, count: bytesRead)
                        } else if bytesRead == 0 {
                            closed = true
                            break
                        } else {
                            let err = errno
                            if err == EAGAIN || err == EWOULDBLOCK {
                                break
                            }
                            if err == EINTR {
                                continue
                            }
                            closed = true
                            break
                        }
                    }

                    for lineData in framer.extractLines() {
                        guard let header = try? decoder.decode(IpcResponseHeader.self, from: lineData),
                              header.type == .response,
                              header.id == requestId
                        else {
                            continue
                        }
                        do {
                            let decoded = try decode(lineData, decoder)
                            finish(.success(decoded))
                        } catch {
                            finish(.failure(error))
                        }
                        return
                    }

                    if closed {
                        finish(.failure(K9SocketError.closedBeforeResponse))
                    }
                }

                timer.schedule(deadline: .now() + effectiveTimeout)
                timer.setEventHandler {
                    finish(.failure(K9SocketError.timedOut))
                }

                readSource.resume()
                timer.resume()
            }
        }
    }

    public func ping() async -> K9ServerInfo? {
        guard let response = try? await send(action: .ping, timeoutSeconds: 1.5, decoding: K9ServerInfo.self),
              response.ok == true
        else {
            return nil
        }
        return response.data ?? K9ServerInfo(version: nil, standalone: nil, executable: nil, actions: nil)
    }

    static func explainingUnknownAction(_ event: IpcEvent) -> IpcEvent {
        guard event.ok == false, let error = event.error, error.hasPrefix("Unknown action: ") else {
            return event
        }
        return event.replacingError(String(localized: "The K9 server is older than this app and can't do this yet. Restart the K9 server to load the current version."))
    }

    static func explainingUnknownAction<T: Decodable & Sendable>(_ event: IpcTypedEvent<T>) -> IpcTypedEvent<T> {
        guard event.ok == false, let error = event.error, error.hasPrefix("Unknown action: ") else {
            return event
        }
        return event.replacingError(String(localized: "The K9 server is older than this app and can't do this yet. Restart the K9 server to load the current version."))
    }

    public func isServerAlive() async -> Bool {
        await ping() != nil
    }

    public func startServer() async throws {
        if await isServerAlive() {
            return
        }
        _ = try await runK9Command(["server", "start"])
        for _ in 0..<25 {
            if await isServerAlive() {
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    public func stopServer() async throws {
        if await isServerAlive() {
            _ = try? await send(action: .shutdown, timeoutSeconds: 5.0)
            for _ in 0..<20 {
                if !(await isServerAlive()) {
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        _ = try? await runK9Command(["server", "stop"])
    }

    public static var bundledK9Executable: String? {
        let path = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/k9").path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    public static func resolveK9Executable(searchPath: String?) -> String? {
        if let bundled = bundledK9Executable {
            return bundled
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates = (searchPath ?? "").split(separator: ":").map { "\($0)/k9" }
        candidates += [
            "\(home)/.local/bin/k9",
            "/opt/homebrew/bin/k9",
            "/usr/local/bin/k9"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static let bunRuntimeVariablePrefixes = [
        "BUN_OPTIONS",
        "BUN_BE_BUN",
        "BUN_INSPECT",
        "BUN_JSC_",
        "BUN_FEATURE_FLAG_",
        "BUN_INTERNAL_",
        "BUN_CONFIG_VERBOSE_FETCH",
        "BUN_GARBAGE_COLLECTOR_LEVEL",
        "BUN_GC_",
        "BUN_IDLE_GC_SECONDS"
    ]

    public static func processEnvironment(k9Home: URL) async -> [String: String] {
        let shell = await K9ShellEnvironment.shared.snapshot()
        var env = shell.variables.filter { key, _ in
            !bunRuntimeVariablePrefixes.contains { key.hasPrefix($0) }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let rexDirectories = RexCLIRunner.resolveRexExecutable(searchPath: env["PATH"]).map {
            [URL(fileURLWithPath: $0).deletingLastPathComponent().path]
        } ?? []
        let fallbackPaths = [
            "\(home)/.local/bin",
            "\(home)/.local/share/mise/shims",
            "\(home)/.local/share/mise/installs/bun/latest/bin",
            "\(home)/.bun/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        let existing = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        let ordered = rexDirectories + (shell.isImported ? existing + fallbackPaths : fallbackPaths + existing)
        var merged: [String] = []
        var seen = Set<String>()
        for entry in ordered where !entry.isEmpty && !seen.contains(entry) {
            seen.insert(entry)
            merged.append(entry)
        }
        env["PATH"] = merged.joined(separator: ":")
        env["HOME"] = home
        env["K9_HOME"] = k9Home.path
        if (env["LANG"] ?? "").isEmpty {
            env["LANG"] = "en_US.UTF-8"
        }
        return env
    }

    private func runK9Command(_ arguments: [String]) async throws -> String {
        let environment = await Self.processEnvironment(k9Home: k9HomeURL)
        guard let executable = Self.resolveK9Executable(searchPath: environment["PATH"]) else {
            throw K9SocketError.k9ExecutableNotFound
        }

        return try await withCheckedThrowingContinuation { continuation in
            processQueue.async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.environment = environment

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                    process.waitUntilExit()
                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    if process.terminationStatus == 0 {
                        continuation.resume(returning: outStr)
                    } else {
                        let combined = errStr.isEmpty ? outStr : errStr
                        continuation.resume(throwing: K9SocketError.processFailed(process.terminationStatus, combined))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func connectStream() {
        guard isSubscribing else { return }
        teardownStreamSource()
        streamFramer.reset(keepingCapacity: true)
        streamReceivedShutdown = false

        if !FileManager.default.fileExists(atPath: socketPath) {
            emit(.serverStopped)
            scheduleReconnect()
            return
        }

        emit(.connecting)

        let fd: Int32
        do {
            fd = try Self.openUnixSocket(path: socketPath)
            let req = IpcRequest(id: Self.makeRequestId(), action: .subscribe)
            let encoded = try Self.encodeNDJSON(req)
            try Self.writeAll(fd: fd, data: encoded)
            Self.setNonBlocking(fd: fd)
        } catch let error as K9SocketError {
            if case .connectionFailed(let code, _) = error, code == ENOENT || code == ECONNREFUSED {
                emit(.serverStopped)
            } else {
                emit(.disconnected(error.localizedDescription))
            }
            scheduleReconnect()
            return
        } catch {
            emit(.disconnected(error.localizedDescription))
            scheduleReconnect()
            return
        }

        reconnectAttempt = 0
        emit(.connected)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: streamQueue)
        var chunk = [UInt8](repeating: 0, count: 65536)
        let decoder = JSONDecoder()

        source.setCancelHandler {
            Darwin.close(fd)
        }

        source.setEventHandler { [weak self] in
            guard let self else { return }
            var closed = false
            while true {
                let bytesRead = Darwin.read(fd, &chunk, chunk.count)
                if bytesRead > 0 {
                    self.streamFramer.append(chunk, count: bytesRead)
                } else if bytesRead == 0 {
                    closed = true
                    break
                } else {
                    let err = errno
                    if err == EAGAIN || err == EWOULDBLOCK {
                        break
                    }
                    if err == EINTR {
                        continue
                    }
                    closed = true
                    break
                }
            }

            let lines = self.streamFramer.extractLines()
            var lastSnapshotIndex: Int?
            var headers: [IpcEventType?] = []
            if lines.count > 1 {
                headers.reserveCapacity(lines.count)
                for (idx, lineData) in lines.enumerated() {
                    let header = try? decoder.decode(IpcStreamTypeHeader.self, from: lineData)
                    headers.append(header?.type)
                    if header?.type == .snapshot {
                        lastSnapshotIndex = idx
                    }
                }
            }

            for (idx, lineData) in lines.enumerated() {
                if let lastSnapshotIndex, headers[idx] == .snapshot, idx != lastSnapshotIndex {
                    continue
                }
                guard let event = try? decoder.decode(IpcEvent.self, from: lineData) else {
                    continue
                }
                switch event.type {
                case .snapshot:
                    if let snapshot = event.snapshot {
                        self.emit(.snapshot(snapshot))
                    }
                case .log:
                    if let message = event.message {
                        self.emit(.log(message))
                    }
                case .settingsUpdated:
                    self.emit(.settingsUpdated)
                case .workbenchStream:
                    if let stream = event.stream {
                        self.emit(.workbenchStream(stream))
                    }
                case .shutdown:
                    self.streamReceivedShutdown = true
                    self.emit(.serverShutdown(event.message ?? String(localized: "K9 server stopped")))
                case .response:
                    break
                }
            }

            if closed {
                self.handleStreamClosed()
            }
        }

        streamReadSource = source
        source.resume()
    }

    private func handleStreamClosed() {
        let wasShutdown = streamReceivedShutdown
        teardownStreamSource()
        guard isSubscribing else { return }
        if !wasShutdown {
            if !FileManager.default.fileExists(atPath: socketPath) {
                emit(.serverStopped)
            } else {
                emit(.disconnected(String(localized: "Lost the connection to the K9 server.")))
            }
        }
        scheduleReconnect()
    }

    private func teardownStreamSource() {
        if let source = streamReadSource {
            streamReadSource = nil
            source.cancel()
        }
        streamFramer.reset(keepingCapacity: false)
    }

    private func scheduleReconnect() {
        guard isSubscribing else { return }
        reconnectWorkItem?.cancel()
        reconnectAttempt += 1
        let delay = min(3.0, 1.0 + Double(min(reconnectAttempt, 4)) * 0.4)
        let item = DispatchWorkItem { [weak self] in
            self?.connectStream()
        }
        reconnectWorkItem = item
        streamQueue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func emit(_ event: K9StreamEvent) {
        streamEventHandler?(event)
    }

    private static func makeRequestId() -> String {
        "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8).lowercased())"
    }

    private static func encodeNDJSON<T: Encodable>(_ value: T) throws -> Data {
        var data = try JSONEncoder().encode(value)
        data.append(0x0A)
        return data
    }

    private static func openUnixSocket(path: String) throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            let err = errno
            throw K9SocketError.connectionFailed(err, String(cString: strerror(err)))
        }

        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(
            fd,
            SOL_SOCKET,
            SO_NOSIGPIPE,
            &noSigPipe,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)

        let pathBytes = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count < maxLen else {
            Darwin.close(fd)
            throw K9SocketError.invalidSocketPath(path)
        }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxLen) { dest in
                for index in 0..<pathBytes.count {
                    dest[index] = pathBytes[index]
                }
                dest[pathBytes.count] = 0
            }
        }

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        if result < 0 {
            let err = errno
            Darwin.close(fd)
            throw K9SocketError.connectionFailed(err, String(cString: strerror(err)))
        }

        return fd
    }

    private static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < data.count {
                let written = Darwin.write(fd, base.advanced(by: totalWritten), data.count - totalWritten)
                if written > 0 {
                    totalWritten += written
                } else if written < 0 {
                    let err = errno
                    if err == EINTR {
                        continue
                    }
                    Darwin.close(fd)
                    throw K9SocketError.writeFailed(err, String(cString: strerror(err)))
                } else {
                    Darwin.close(fd)
                    throw K9SocketError.writeFailed(EPIPE, "Socket write returned 0")
                }
            }
        }
    }

    private static func setNonBlocking(fd: Int32) {
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
    }
}
