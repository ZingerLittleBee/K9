import Darwin
import Foundation

public enum K9SocketError: LocalizedError, Sendable {
    case invalidSocketPath(String)
    case socketNotFound(String)
    case connectionFailed(Int32, String)
    case writeFailed(Int32, String)
    case closedBeforeResponse
    case timedOut(IpcAction)
    case serverError(String)
    case k9ExecutableNotFound
    case processFailed(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .invalidSocketPath(let path):
            return String(localized: "Invalid Unix socket path: \(path)")
        case .socketNotFound:
            return String(localized: "K9 server is not running")
        case .connectionFailed(let code, let message):
            let codeText = String(code)
            return String(localized: "Failed to connect to K9 server (\(codeText)): \(message)")
        case .writeFailed(let code, let message):
            let codeText = String(code)
            return String(localized: "Failed to send IPC request (\(codeText)): \(message)")
        case .closedBeforeResponse:
            return String(localized: "Connection closed before K9 server responded")
        case .timedOut(let action):
            return String(localized: "IPC request \"\(action.rawValue)\" timed out")
        case .serverError(let message):
            return message
        case .k9ExecutableNotFound:
            return String(localized: "Could not locate the k9 CLI executable")
        case .processFailed(let status, let output):
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                let statusText = String(status)
                return String(localized: "k9 command exited with status \(statusText)")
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

public final class K9SocketClient: @unchecked Sendable {
    public let k9HomeURL: URL
    public let socketPath: String
    public let runsDirectoryURL: URL
    public let logFileURL: URL
    public let configFileURL: URL

    private let streamQueue = DispatchQueue(label: "dev.bybee.k9.ipc.stream", qos: .userInitiated)
    private let rpcQueue = DispatchQueue(label: "dev.bybee.k9.ipc.rpc", qos: .userInitiated)
    private let processQueue = DispatchQueue(label: "dev.bybee.k9.ipc.process", qos: .userInitiated)

    private var isSubscribing = false
    private var streamEventHandler: (@Sendable (K9StreamEvent) -> Void)?
    private var streamReadSource: DispatchSourceRead?
    private var streamBuffer = Data()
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
        .runReflect,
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

        return try await withCheckedThrowingContinuation { continuation in
            rpcQueue.async {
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
                var readBuffer = Data()
                var chunk = [UInt8](repeating: 0, count: 16384)
                let decoder = JSONDecoder()

                let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: self.rpcQueue)
                let timer = DispatchSource.makeTimerSource(queue: self.rpcQueue)

                let finish: (Result<IpcEvent, Error>) -> Void = { result in
                    guard !settled else { return }
                    settled = true
                    timer.cancel()
                    readSource.cancel()
                    switch result {
                    case .success(let event):
                        continuation.resume(returning: event)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    }
                }

                readSource.setCancelHandler {
                    Darwin.close(fd)
                }

                readSource.setEventHandler {
                    while true {
                        let bytesRead = Darwin.read(fd, &chunk, chunk.count)
                        if bytesRead > 0 {
                            readBuffer.append(chunk, count: bytesRead)
                            for lineData in Self.extractLines(from: &readBuffer) {
                                if let event = try? decoder.decode(IpcEvent.self, from: lineData),
                                   event.type == .response,
                                   event.id == requestId {
                                    finish(.success(Self.explainingUnknownAction(event)))
                                    return
                                }
                            }
                        } else if bytesRead == 0 {
                            finish(.failure(K9SocketError.closedBeforeResponse))
                            return
                        } else {
                            let err = errno
                            if err == EAGAIN || err == EWOULDBLOCK {
                                break
                            }
                            if err == EINTR {
                                continue
                            }
                            finish(.failure(K9SocketError.closedBeforeResponse))
                            return
                        }
                    }
                }

                timer.schedule(deadline: .now() + effectiveTimeout)
                timer.setEventHandler {
                    finish(.failure(K9SocketError.timedOut(action)))
                }

                readSource.resume()
                timer.resume()
            }
        }
    }

    public func ping() async -> K9ServerInfo? {
        guard let response = try? await send(action: .ping, timeoutSeconds: 1.5), response.ok == true else {
            return nil
        }
        return response.data?.decoded(as: K9ServerInfo.self) ?? K9ServerInfo(version: nil, standalone: nil, executable: nil, actions: nil)
    }

    static func explainingUnknownAction(_ event: IpcEvent) -> IpcEvent {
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
        streamBuffer.removeAll(keepingCapacity: true)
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
        var chunk = [UInt8](repeating: 0, count: 16384)
        let decoder = JSONDecoder()

        source.setCancelHandler {
            Darwin.close(fd)
        }

        source.setEventHandler { [weak self] in
            guard let self else { return }
            while true {
                let bytesRead = Darwin.read(fd, &chunk, chunk.count)
                if bytesRead > 0 {
                    self.streamBuffer.append(chunk, count: bytesRead)
                    for lineData in Self.extractLines(from: &self.streamBuffer) {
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
                } else if bytesRead == 0 {
                    self.handleStreamClosed()
                    return
                } else {
                    let err = errno
                    if err == EAGAIN || err == EWOULDBLOCK {
                        break
                    }
                    if err == EINTR {
                        continue
                    }
                    self.handleStreamClosed()
                    return
                }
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
                emit(.disconnected(String(localized: "Lost connection to K9 server")))
            }
        }
        scheduleReconnect()
    }

    private func teardownStreamSource() {
        if let source = streamReadSource {
            streamReadSource = nil
            source.cancel()
        }
        streamBuffer.removeAll(keepingCapacity: false)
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

    private static func extractLines(from buffer: inout Data) -> [Data] {
        var lines: [Data] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let lineRange = buffer.startIndex..<newlineIndex
            let lineData = buffer.subdata(in: lineRange)
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            if !lineData.isEmpty {
                lines.append(lineData)
            }
        }
        return lines
    }
}
