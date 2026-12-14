import Darwin
import Foundation
import os

public struct K9ShellEnvironmentSnapshot: Sendable {
    public let variables: [String: String]
    public let isImported: Bool
}

public actor K9ShellEnvironment {
    public static let shared = K9ShellEnvironment()

    static let resolvingVariable = "K9_RESOLVING_ENVIRONMENT"
    static let droppedVariables: Set<String> = ["PWD", "OLDPWD", "SHLVL", "_", resolvingVariable]
    static let defaultTimeout: TimeInterval = 10

    private static let logger = Logger(subsystem: "dev.bybee.k9", category: "shell-environment")

    private var cached: K9ShellEnvironmentSnapshot?
    private var pending: Task<K9ShellEnvironmentSnapshot, Never>?

    public func snapshot() async -> K9ShellEnvironmentSnapshot {
        if let cached {
            return cached
        }
        if let pending {
            return await pending.value
        }
        let task = Task<K9ShellEnvironmentSnapshot, Never> {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: Self.load())
                }
            }
        }
        pending = task
        let result = await task.value
        cached = result
        pending = nil
        return result
    }

    public nonisolated func prefetch() {
        Task {
            _ = await self.snapshot()
        }
    }

    static func load(
        shell: String? = nil,
        base: [String: String] = ProcessInfo.processInfo.environment,
        timeout: TimeInterval = defaultTimeout
    ) -> K9ShellEnvironmentSnapshot {
        let fallback = K9ShellEnvironmentSnapshot(variables: base, isImported: false)
        guard let shell = shell ?? loginShell(base: base) else {
            logger.error("No login shell found, using the app environment")
            return fallback
        }
        let shellName = URL(fileURLWithPath: shell).lastPathComponent
        let started = Date()
        guard let imported = importEnvironment(shell: shell, base: base, timeout: timeout) else {
            return fallback
        }
        var merged = base.merging(imported) { _, shellValue in shellValue }
        for key in droppedVariables {
            merged.removeValue(forKey: key)
        }
        let elapsed = Date().timeIntervalSince(started)
        logger.info("Imported \(imported.count) variables from \(shellName, privacy: .public) in \(elapsed, format: .fixed(precision: 2))s")
        return K9ShellEnvironmentSnapshot(variables: merged, isImported: true)
    }

    static func loginShell(base: [String: String]) -> String? {
        var candidates: [String] = []
        if let entry = getpwuid(getuid()), let raw = entry.pointee.pw_shell {
            candidates.append(String(cString: raw))
        }
        if let shell = base["SHELL"] {
            candidates.append(shell)
        }
        candidates.append("/bin/zsh")
        return candidates.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func shellArguments(shell: String, command: String) -> [String] {
        let name = URL(fileURLWithPath: shell).lastPathComponent
        if name == "csh" || name == "tcsh" {
            return ["-ic", command]
        }
        return ["-i", "-l", "-c", command]
    }

    private static func importEnvironment(
        shell: String,
        base: [String: String],
        timeout: TimeInterval
    ) -> [String: String]? {
        let shellName = URL(fileURLWithPath: shell).lastPathComponent
        let marker = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        let command = "printf '%s' \(marker); /usr/bin/env -0; printf '%s' \(marker)"
        var environment = base
        environment[resolvingVariable] = "1"

        let probe: K9ShellProbe
        do {
            probe = try K9ShellProbe.spawn(
                executable: shell,
                arguments: shellArguments(shell: shell, command: command),
                environment: environment,
                directory: FileManager.default.homeDirectoryForCurrentUser.path
            )
        } catch {
            logger.error("Could not launch \(shellName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
        defer { probe.closeOutput() }

        guard let result = probe.collect(timeout: timeout) else {
            probe.terminate()
            logger.error("\(shellName, privacy: .public) did not print its environment within \(Int(timeout))s")
            return nil
        }
        guard let variables = parse(result.output, marker: marker) else {
            logger.error("\(shellName, privacy: .public) exited with \(K9ShellProbe.describe(status: result.status), privacy: .public) without printing its environment")
            return nil
        }
        return variables
    }

    static func parse(_ data: Data, marker: String) -> [String: String]? {
        let markerBytes = Data(marker.utf8)
        guard let first = data.range(of: markerBytes),
              let last = data.range(of: markerBytes, options: .backwards),
              first.upperBound <= last.lowerBound
        else {
            return nil
        }
        let body = data.subdata(in: first.upperBound..<last.lowerBound)
        var variables: [String: String] = [:]
        for entry in body.split(separator: 0, omittingEmptySubsequences: true) {
            guard let separator = entry.firstIndex(of: UInt8(ascii: "=")), separator > entry.startIndex else {
                continue
            }
            let key = String(decoding: entry[entry.startIndex..<separator], as: UTF8.self)
            let value = String(decoding: entry[entry.index(after: separator)...], as: UTF8.self)
            variables[key] = value
        }
        return variables.isEmpty ? nil : variables
    }
}

private struct K9ShellProbe {
    let pid: pid_t
    let output: Int32

    static func spawn(
        executable: String,
        arguments: [String],
        environment: [String: String],
        directory: String
    ) throws -> K9ShellProbe {
        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let readEnd = fds[0]
        let writeEnd = fds[1]
        _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(writeEnd, F_SETFD, FD_CLOEXEC)
        defer { close(writeEnd) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, writeEnd, STDOUT_FILENO)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addchdir_np(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var defaultSignals = sigset_t()
        sigfillset(&defaultSignals)
        posix_spawnattr_setsigdefault(&attributes, &defaultSignals)
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        )

        let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }

        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        guard status == 0 else {
            close(readEnd)
            throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EIO)
        }
        return K9ShellProbe(pid: pid, output: readEnd)
    }

    func collect(timeout: TimeInterval) -> (output: Data, status: Int32)? {
        let deadline = Date().addingTimeInterval(timeout)
        _ = fcntl(output, F_SETFL, fcntl(output, F_GETFL) | O_NONBLOCK)
        let queue = kqueue()
        guard queue >= 0 else { return nil }
        defer { close(queue) }
        watch(queue, ident: UInt(output), filter: EVFILT_READ, flags: EV_ADD, fflags: 0)
        watch(queue, ident: UInt(pid), filter: EVFILT_PROC, flags: EV_ADD | EV_ONESHOT, fflags: UInt32(NOTE_EXIT))

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var outputOpen = true
        var events = Array(repeating: Darwin.kevent(), count: 4)
        var exitReported = false
        while true {
            if let status = reap(blocking: exitReported) {
                if outputOpen {
                    _ = drain(into: &data, buffer: &buffer)
                }
                return (data, status)
            }
            if outputOpen, !drain(into: &data, buffer: &buffer) {
                outputOpen = false
                watch(queue, ident: UInt(output), filter: EVFILT_READ, flags: EV_DELETE, fflags: 0)
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return nil }
            let wait = min(remaining, 0.1)
            var interval = timespec(tv_sec: 0, tv_nsec: Int(wait * 1_000_000_000))
            let count = kevent(queue, nil, 0, &events, Int32(events.count), &interval)
            if count > 0 {
                exitReported = events[0..<Int(count)].contains { $0.filter == Int16(EVFILT_PROC) }
            }
        }
    }

    func terminate() {
        let pid = self.pid
        Self.signal(pid, SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) == 0 {
                Self.signal(pid, SIGKILL)
                _ = waitpid(pid, &status, 0)
            }
        }
    }

    func closeOutput() {
        close(output)
    }

    static func describe(status: Int32) -> String {
        if status < 0 {
            return "an unknown status"
        }
        if status & 0x7f == 0 {
            return "status \((status >> 8) & 0xff)"
        }
        return "signal \(status & 0x7f)"
    }

    private static func signal(_ pid: pid_t, _ signal: Int32) {
        if kill(-pid, signal) != 0 {
            _ = kill(pid, signal)
        }
    }

    private func watch(_ queue: Int32, ident: UInt, filter: Int32, flags: Int32, fflags: UInt32) {
        var change = kevent(ident: ident, filter: Int16(filter), flags: UInt16(flags), fflags: fflags, data: 0, udata: nil)
        _ = kevent(queue, &change, 1, nil, 0, nil)
    }

    private func reap(blocking: Bool) -> Int32? {
        var status: Int32 = 0
        while true {
            let result = waitpid(pid, &status, blocking ? 0 : WNOHANG)
            if result == pid {
                return status
            }
            if result == 0 {
                return nil
            }
            if errno != EINTR {
                return -1
            }
        }
    }

    private func drain(into data: inout Data, buffer: inout [UInt8]) -> Bool {
        while true {
            let count = read(output, &buffer, buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else if count == 0 {
                return false
            } else if errno != EINTR {
                return errno == EAGAIN
            }
        }
    }
}
