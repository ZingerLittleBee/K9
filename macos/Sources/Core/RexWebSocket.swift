import CryptoKit
import Foundation
import Network

enum RexEndpoint: Hashable, Sendable {
    case unix(path: String)
    case tcp(host: String, port: UInt16, tls: Bool, pathPrefix: String)

    static let defaultPort: UInt16 = 7297

    var tcpHost: String? {
        if case .tcp(let host, _, _, _) = self { return host.lowercased() }
        return nil
    }

    var tcpAddress: String? {
        if case .tcp(let host, let port, _, _) = self { return "\(host.lowercased()) \(port)" }
        return nil
    }

    var usesTLS: Bool {
        if case .tcp(_, _, true, _) = self { return true }
        return false
    }

    var isPlainTCP: Bool {
        if case .tcp(_, _, false, _) = self { return true }
        return false
    }

    static func local(environment: [String: String] = ProcessInfo.processInfo.environment) -> RexEndpoint {
        if let raw = environment["REX_SERVER"], raw.hasPrefix("unix://"),
           let url = URL(string: raw), !url.path.isEmpty
        {
            return .unix(path: url.path)
        }
        return .unix(path: NSHomeDirectory() + "/Library/Application Support/rex/server.sock")
    }

    static func candidates(parsing raw: String) -> [RexEndpoint]? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("/") {
            return [.unix(path: text)]
        }
        let hasScheme = text.contains("://")
        if !hasScheme {
            guard !text.contains("/") else { return nil }
            let hasBrackets = text.contains("[") || text.contains("]")
            if !hasBrackets, text.filter({ $0 == ":" }).count >= 2 {
                guard IPv6Address(text) != nil, isHeaderSafe(text) else { return nil }
                return [
                    .tcp(host: text, port: 443, tls: true, pathPrefix: ""),
                    .tcp(host: text, port: defaultPort, tls: true, pathPrefix: ""),
                    .tcp(host: text, port: defaultPort, tls: false, pathPrefix: ""),
                ]
            }
        }
        guard let components = URLComponents(string: hasScheme ? text : "https://" + text),
              let scheme = components.scheme?.lowercased(),
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil
        else { return nil }
        if scheme == "unix" {
            guard (components.host ?? "").isEmpty, components.port == nil, components.path.hasPrefix("/") else {
                return nil
            }
            return [.unix(path: components.path)]
        }
        guard scheme == "https" || scheme == "http", var host = components.host else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        guard !host.isEmpty, !host.hasPrefix("["), !host.hasSuffix("]"), isHeaderSafe(host) else { return nil }
        var pathPrefix = components.percentEncodedPath
        while pathPrefix.hasSuffix("/") {
            pathPrefix.removeLast()
        }
        guard pathPrefix.isEmpty || pathPrefix.hasPrefix("/") else { return nil }
        let tls = scheme == "https"
        if let rawPort = components.port {
            guard rawPort >= 1, let port = UInt16(exactly: rawPort) else { return nil }
            if hasScheme {
                return [.tcp(host: host, port: port, tls: tls, pathPrefix: pathPrefix)]
            }
            return [
                .tcp(host: host, port: port, tls: true, pathPrefix: pathPrefix),
                .tcp(host: host, port: port, tls: false, pathPrefix: pathPrefix),
            ]
        }
        if hasScheme {
            return [
                .tcp(host: host, port: tls ? 443 : 80, tls: tls, pathPrefix: pathPrefix),
                .tcp(host: host, port: defaultPort, tls: tls, pathPrefix: pathPrefix),
            ]
        }
        return [
            .tcp(host: host, port: 443, tls: true, pathPrefix: pathPrefix),
            .tcp(host: host, port: defaultPort, tls: true, pathPrefix: pathPrefix),
            .tcp(host: host, port: defaultPort, tls: false, pathPrefix: pathPrefix),
        ]
    }

    private static func isHeaderSafe(_ host: String) -> Bool {
        !host.unicodeScalars.contains { $0.properties.isWhitespace || $0.properties.generalCategory == .control }
    }

    static func candidates(forHostEndpoints endpoints: [String]) -> [RexEndpoint] {
        var seen: Set<RexEndpoint> = []
        var result: [RexEndpoint] = []
        for endpoint in endpoints {
            for candidate in candidates(parsing: endpoint) ?? [] where seen.insert(candidate).inserted {
                result.append(candidate)
            }
        }
        return result
    }

    struct Route {
        let endpoint: NWEndpoint
        let parameters: NWParameters
        let hostHeader: String
        let requestPath: String
    }

    func route(path: String) -> Route {
        switch self {
        case .unix(let socketPath):
            return Route(endpoint: .unix(path: socketPath), parameters: .tcp, hostHeader: "localhost", requestPath: path)
        case .tcp(let host, let port, let tls, let pathPrefix):
            let options = NWProtocolTCP.Options()
            options.noDelay = true
            options.enableKeepalive = true
            options.keepaliveIdle = 30
            options.keepaliveInterval = 10
            options.keepaliveCount = 3
            let authority = host.contains(":") ? "[\(host)]" : host
            return Route(
                endpoint: .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: port)),
                parameters: NWParameters(tls: tls ? NWProtocolTLS.Options() : nil, tcp: options),
                hostHeader: port == (tls ? 443 : 80) ? authority : "\(authority):\(port)",
                requestPath: pathPrefix + path
            )
        }
    }
}

enum RexJSON {
    static func encode(_ object: Any) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    }

    static func decodeObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return nil
    }
}

enum RexTransportError: Error, Equatable {
    case socketUnavailable
    case handshakeFailed
    case accessDenied
    case hostNotFound
    case localNetworkDenied
    case tlsFailed(Int32)
    case timedOut
    case failed(String)

    private static let certificateFailureStatuses: Set<Int32> = [-9807, -9808, -9812, -9813, -9814, -9815, -9843]

    static func classify(_ error: NWError) -> RexTransportError {
        switch error {
        case .posix(let code):
            switch code {
            case .ENOENT, .ECONNREFUSED, .ENOTDIR:
                return .socketUnavailable
            case .EPROTO:
                return .handshakeFailed
            case .EACCES:
                return .accessDenied
            default:
                break
            }
        case .dns:
            return .hostNotFound
        case .tls(let status):
            return .tlsFailed(status)
        default:
            break
        }
        return .failed("\(error)")
    }

    var isCertificateFailure: Bool {
        guard case .tlsFailed(let status) = self else { return false }
        return Self.certificateFailureStatuses.contains(status)
    }
}

final class RexHTTPUpgradeFramer: NWProtocolFramerImplementation {
    static let label = "RexHTTPUpgrade"
    static let definition = NWProtocolFramer.Definition(implementation: RexHTTPUpgradeFramer.self)
    private static let acceptGUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

    static func options(path: String, host: String, subprotocol: String) -> NWProtocolFramer.Options {
        let options = NWProtocolFramer.Options(definition: definition)
        options["path"] = path
        options["host"] = host
        options["subprotocol"] = subprotocol
        return options
    }

    private static let headLimit = 16384

    private var key = ""
    private var subprotocol = ""
    private var upgraded = false
    private var needed = 4

    required init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        let path = framer.options["path"] as? String ?? "/"
        let host = framer.options["host"] as? String ?? "localhost"
        subprotocol = framer.options["subprotocol"] as? String ?? ""
        key = Data((0 ..< 16).map { _ in UInt8.random(in: 0 ... 255) }).base64EncodedString()
        let request = "GET \(path) HTTP/1.1\r\n"
            + "Host: \(host)\r\n"
            + "Upgrade: websocket\r\n"
            + "Connection: Upgrade\r\n"
            + "Sec-WebSocket-Version: 13\r\n"
            + "Sec-WebSocket-Key: \(key)\r\n"
            + "Sec-WebSocket-Protocol: \(subprotocol)\r\n\r\n"
        framer.writeOutput(data: Data(request.utf8))
        return .willMarkReady
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        guard !upgraded else { return 0 }
        var head: String?
        while head == nil, needed <= Self.headLimit {
            let minimum = needed
            var grew = false
            let parsed = framer.parseInput(minimumIncompleteLength: minimum, maximumLength: Self.headLimit) { buffer, _ in
                guard let buffer, buffer.count >= minimum else { return 0 }
                for index in 0 ... (buffer.count - 4)
                    where buffer[index] == 13 && buffer[index + 1] == 10 && buffer[index + 2] == 13 && buffer[index + 3] == 10
                {
                    head = String(decoding: UnsafeRawBufferPointer(rebasing: buffer[0 ..< index]), as: UTF8.self)
                    return index + 4
                }
                self.needed = buffer.count + 1
                grew = true
                return 0
            }
            if !parsed || !grew {
                break
            }
        }
        guard let head else {
            if needed > Self.headLimit {
                framer.markFailed(error: .posix(.EPROTO))
                return 0
            }
            return needed
        }
        let lines = head.components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let digest = Insecure.SHA1.hash(data: Data((key + Self.acceptGUID).utf8))
        let expectedAccept = Data(digest).base64EncodedString()
        let statusParts = lines.first?.split(separator: " ", maxSplits: 2) ?? []
        if statusParts.count >= 2, statusParts[1] == "401" || statusParts[1] == "403" {
            framer.markFailed(error: .posix(.EACCES))
            return 0
        }
        guard statusParts.count >= 2, statusParts[0].hasPrefix("HTTP/1.1"), statusParts[1] == "101",
              headers["sec-websocket-accept"] == expectedAccept,
              headers["sec-websocket-protocol"] == subprotocol
        else {
            framer.markFailed(error: .posix(.EPROTO))
            return 0
        }
        upgraded = true
        var remaining = 0
        _ = framer.parseInput(minimumIncompleteLength: 0, maximumLength: 1 << 20) { buffer, _ in
            remaining = buffer?.count ?? 0
            return 0
        }
        if remaining > 0 {
            _ = framer.deliverInputNoCopy(length: remaining, message: NWProtocolFramer.Message(definition: Self.definition), isComplete: false)
        }
        framer.passThroughInput()
        framer.passThroughOutput()
        framer.markReady()
        return 0
    }

    func handleOutput(
        framer: NWProtocolFramer.Instance,
        message _: NWProtocolFramer.Message,
        messageLength: Int,
        isComplete _: Bool
    ) {
        try? framer.writeOutputNoCopy(length: messageLength)
    }

    func wakeup(framer _: NWProtocolFramer.Instance) {}

    func stop(framer _: NWProtocolFramer.Instance) -> Bool {
        true
    }

    func cleanup(framer _: NWProtocolFramer.Instance) {}
}

private extension NWProtocolWebSocket.CloseCode {
    var numericValue: UInt16 {
        switch self {
        case .protocolCode(let defined):
            return defined.rawValue
        case .applicationCode(let code):
            return code
        case .privateCode(let code):
            return code
        @unknown default:
            return 0
        }
    }
}

final class RexWebSocket: @unchecked Sendable {
    enum Event {
        case text(Data)
        case binary(Data)
        case ended(code: UInt16?, reason: String)
    }

    let queue: DispatchQueue
    private let connection: NWConnection
    private var eventHandler: ((Event) -> Void)?
    private var openCompletion: ((Result<Void, RexTransportError>) -> Void)?
    private var openTimer: DispatchWorkItem?
    private var closeTimer: DispatchWorkItem?
    private var closeCompletions: [() -> Void] = []
    private var retainedWhileClosing: RexWebSocket?
    private var isReady = false
    private var isEnded = false
    private var isClosing = false
    private var outstandingReceives = 0

    init(endpoint: RexEndpoint, path: String, subprotocol: String, queue: DispatchQueue, maximumMessageSize: Int) {
        self.queue = queue
        let webSocket = NWProtocolWebSocket.Options()
        webSocket.skipHandshake = true
        webSocket.autoReplyPing = true
        webSocket.maximumMessageSize = maximumMessageSize
        let route = endpoint.route(path: path)
        route.parameters.defaultProtocolStack.applicationProtocols.insert(contentsOf: [
            webSocket,
            RexHTTPUpgradeFramer.options(path: route.requestPath, host: route.hostHeader, subprotocol: subprotocol),
        ], at: 0)
        connection = NWConnection(to: route.endpoint, using: route.parameters)
    }

    deinit {
        connection.forceCancel()
    }

    func open(
        timeout: TimeInterval,
        onEvent: @escaping (Event) -> Void,
        completion: @escaping (Result<Void, RexTransportError>) -> Void
    ) {
        eventHandler = onEvent
        openCompletion = completion
        connection.stateUpdateHandler = { [weak self] state in
            self?.handleState(state)
        }
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.openCompletion != nil else { return }
            self.finishOpen(.failure(self.isLocalNetworkDenied ? .localNetworkDenied : .timedOut))
            self.connection.forceCancel()
        }
        openTimer = timer
        queue.asyncAfter(deadline: .now() + timeout, execute: timer)
        connection.start(queue: queue)
    }

    private var isLocalNetworkDenied: Bool {
        connection.currentPath?.unsatisfiedReason == .localNetworkDenied
    }

    private func openFailure(_ error: NWError) -> RexTransportError {
        isLocalNetworkDenied ? .localNetworkDenied : RexTransportError.classify(error)
    }

    private func handleState(_ state: NWConnection.State) {
        switch state {
        case .ready:
            isReady = true
            finishOpen(.success(()))
        case .waiting(let error):
            if isReady {
                end(code: nil, reason: "\(error)")
            } else {
                finishOpen(.failure(openFailure(error)))
            }
            connection.cancel()
        case .failed(let error):
            if isReady {
                end(code: nil, reason: "\(error)")
            } else {
                finishOpen(.failure(openFailure(error)))
            }
            connection.cancel()
        case .cancelled:
            if !isReady {
                finishOpen(.failure(.failed("cancelled")))
            }
            end(code: nil, reason: "cancelled")
        default:
            break
        }
    }

    private func finishOpen(_ result: Result<Void, RexTransportError>) {
        openTimer?.cancel()
        openTimer = nil
        guard let completion = openCompletion else { return }
        openCompletion = nil
        if case .failure = result {
            isEnded = true
            eventHandler = nil
        }
        completion(result)
    }

    @discardableResult
    func receiveNext() -> Bool {
        guard isReady, !isEnded else { return false }
        outstandingReceives += 1
        connection.receiveMessage { [weak self] data, context, _, error in
            self?.handleReceive(data: data, context: context, error: error)
        }
        return true
    }

    private func handleReceive(data: Data?, context: NWConnection.ContentContext?, error: NWError?) {
        outstandingReceives -= 1
        if let error {
            end(code: nil, reason: "\(error)")
            connection.cancel()
            return
        }
        guard let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata else {
            end(code: nil, reason: "eof")
            connection.cancel()
            return
        }
        switch metadata.opcode {
        case .text:
            deliver(.text(data ?? Data()))
        case .binary:
            deliver(.binary(data ?? Data()))
        case .close:
            end(code: metadata.closeCode.numericValue, reason: String(decoding: data ?? Data(), as: UTF8.self))
            connection.cancel()
        default:
            receiveNext()
        }
    }

    private func deliver(_ event: Event) {
        if isClosing {
            if outstandingReceives == 0 {
                receiveNext()
            }
            return
        }
        eventHandler?(event)
    }

    private func end(code: UInt16?, reason: String) {
        guard !isEnded else { return }
        isEnded = true
        if isClosing {
            finishClose()
            return
        }
        let handler = eventHandler
        eventHandler = nil
        handler?(.ended(code: code, reason: reason))
    }

    func send(_ data: Data, binary: Bool, completion: ((NWError?) -> Void)? = nil) {
        guard isReady, !isEnded, !isClosing else {
            completion?(NWError.posix(.ENOTCONN))
            return
        }
        let metadata = NWProtocolWebSocket.Metadata(opcode: binary ? .binary : .text)
        let context = NWConnection.ContentContext(identifier: "rex", metadata: [metadata])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { error in
            completion?(error)
        })
    }

    func ping(timeout: TimeInterval, onTimeout: @escaping () -> Void) {
        guard isReady, !isEnded, !isClosing else { return }
        let timer = DispatchWorkItem(block: onTimeout)
        let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
        metadata.setPongHandler(queue) { _ in
            timer.cancel()
        }
        let context = NWConnection.ContentContext(identifier: "ping", metadata: [metadata])
        connection.send(content: Data(), contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
        queue.asyncAfter(deadline: .now() + timeout, execute: timer)
    }

    func close(code: UInt16, timeout: TimeInterval, completion: (() -> Void)? = nil) {
        if let completion {
            closeCompletions.append(completion)
        }
        guard !isClosing else { return }
        isClosing = true
        retainedWhileClosing = self
        guard isReady, !isEnded else {
            finishClose()
            return
        }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
        metadata.closeCode = (try? NWProtocolWebSocket.CloseCode(rawValue: code)) ?? .protocolCode(.normalClosure)
        let context = NWConnection.ContentContext(identifier: "close", metadata: [metadata])
        connection.send(content: nil, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self] _ in
            guard let self, !self.isEnded, self.outstandingReceives == 0 else { return }
            self.receiveNext()
        })
        let timer = DispatchWorkItem { [weak self] in
            self?.finishClose()
        }
        closeTimer = timer
        queue.asyncAfter(deadline: .now() + timeout, execute: timer)
    }

    private func finishClose() {
        closeTimer?.cancel()
        closeTimer = nil
        isEnded = true
        eventHandler = nil
        connection.cancel()
        let completions = closeCompletions
        closeCompletions = []
        retainedWhileClosing = nil
        for completion in completions {
            completion()
        }
    }

    func abort() {
        openTimer?.cancel()
        openTimer = nil
        openCompletion = nil
        isEnded = true
        eventHandler = nil
        connection.forceCancel()
        if isClosing {
            finishClose()
        }
    }
}

enum RexDataHandshake {
    struct Welcome {
        let token: Data
        let retentionMilliseconds: UInt32
        let nonce: UInt64
    }

    enum Reply {
        case welcome(Welcome)
        case reject(UInt8)
        case malformed
    }

    static func hello(ticket: String) -> Data? {
        var base64 = ticket.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 {
            base64 += "="
        }
        guard let raw = Data(base64Encoded: base64), raw.count == 16 else { return nil }
        return Data([0x01]) + raw
    }

    static func resume(token: Data, received: UInt64) -> Data {
        var bytes: [UInt8] = [0x02]
        bytes.append(contentsOf: token)
        for shift in stride(from: 0, to: 64, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: received >> UInt64(shift)))
        }
        return Data(bytes)
    }

    static func parse(_ data: Data) -> Reply {
        let bytes = [UInt8](data)
        if bytes.count == 32, bytes[0] == 0x81 {
            var retention: UInt32 = 0
            for index in 0 ..< 4 {
                retention |= UInt32(bytes[20 + index]) << (8 * UInt32(index))
            }
            var nonce: UInt64 = 0
            for index in 0 ..< 8 {
                nonce |= UInt64(bytes[24 + index]) << (8 * UInt64(index))
            }
            guard nonce != 0 else { return .malformed }
            return .welcome(Welcome(token: Data(bytes[1 ..< 17]), retentionMilliseconds: retention, nonce: nonce))
        }
        if bytes.count == 2, bytes[0] == 0x82 {
            return .reject(bytes[1])
        }
        return .malformed
    }
}
