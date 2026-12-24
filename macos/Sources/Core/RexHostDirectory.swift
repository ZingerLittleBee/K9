import Foundation
import os

@MainActor
final class RexHostDirectory {
    private let control: RexControlClient
    private let logger = Logger(subsystem: "dev.bybee.k9", category: "rex.hosts")

    var onChange: (@MainActor () -> Void)?

    private(set) var hosts: [RexHostRecord] = []
    private(set) var localStatus: RexServerStatus?
    private(set) var isLoaded = false

    private var relay: RexServerEventRelay?
    private var runToken = 0
    private var generation = 0
    private var lastHash: String?
    private var isReloading = false
    private var reloadPending = false

    init(control: RexControlClient) {
        self.control = control
    }

    private var isActive: Bool {
        relay != nil
    }

    func setActive(_ active: Bool) {
        if active {
            guard relay == nil else { return }
            runToken += 1
            let token = runToken
            let relay = RexServerEventRelay { [weak self] event in
                guard let self, self.runToken == token else { return }
                self.handle(event)
            }
            self.relay = relay
            control.addServerListener(relay)
            control.retainLink()
        } else {
            guard let relay else { return }
            runToken += 1
            control.removeServerListener(relay)
            control.releaseLink()
            self.relay = nil
            generation += 1
        }
    }

    func reload() {
        startReload()
    }

    func stop() {
        setActive(false)
        hosts = []
        localStatus = nil
        isLoaded = false
        lastHash = nil
    }

    private func handle(_ event: RexServerEvent) {
        switch event {
        case .linkUp:
            startReload()
        case .hostsChanged(let hash):
            if hash.isEmpty || hash != lastHash {
                startReload()
            }
        case .eventDropped(let eventType, _):
            if eventType == "hosts_changed" {
                startReload()
            }
        default:
            break
        }
    }

    private func startReload() {
        guard isActive, control.status == .online else { return }
        if isReloading {
            reloadPending = true
            return
        }
        isReloading = true
        let generation = generation
        let control = control
        Task { @MainActor [weak self] in
            let result: Result<(RexServerStatus, RexHostsList), Error>
            do {
                async let status = control.serverStatus()
                async let list = control.hostsList()
                result = .success(try await (status, list))
            } catch {
                result = .failure(error)
            }
            self?.finishReload(result, generation: generation)
        }
    }

    private func finishReload(_ result: Result<(RexServerStatus, RexHostsList), Error>, generation: Int) {
        isReloading = false
        if generation == self.generation {
            switch result {
            case .success((let status, let list)):
                let changed = hosts != list.hosts || localStatus != status || !isLoaded
                hosts = list.hosts
                localStatus = status
                lastHash = list.hash
                isLoaded = true
                if changed {
                    onChange?()
                }
            case .failure(let error):
                let reason = (error as? RexCallError)?.logLabel ?? "unknown"
                logger.error("rex host list load failed: \(reason, privacy: .public)")
            }
        }
        if reloadPending {
            reloadPending = false
            if case .failure(let error) = result, let kind = (error as? RexCallError)?.kind,
               kind == .connectionLost || kind == .notConnected
            {
                return
            }
            startReload()
        }
    }
}
