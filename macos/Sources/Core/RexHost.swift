import Foundation

public enum RexHostID: Hashable, Sendable {
    case local
    case remote(String)

    public var isLocal: Bool {
        if case .local = self { return true }
        return false
    }

    public var remoteId: String? {
        if case .remote(let id) = self { return id }
        return nil
    }
}

public enum RexUnreachableReason: Equatable, Sendable {
    case noAnswer
    case hostNotFound
    case untrustedCertificate
    case notRex
    case localNetworkDenied
    case sessionsUnavailable
}

enum RexConnectionStatus: Equatable, Sendable {
    case idle
    case connecting
    case online
    case unreachable(RexUnreachableReason)
    case denied
    case incompatible
    case unsupported
}

struct RexSessionSummary: Equatable, Sendable {
    let sessionId: String
    let label: String
}

struct RexServerStatus: Equatable, Sendable {
    let hostId: String?
    let instanceId: String

    func isSameServer(as other: RexServerStatus) -> Bool {
        if instanceId == other.instanceId {
            return true
        }
        guard let hostId, let otherHostId = other.hostId else { return false }
        return hostId == otherHostId
    }
}

struct RexHostRecord: Identifiable, Equatable, Sendable {
    private static let knownSymbols: Set<String> = [
        "globe", "server.rack", "cloud", "macbook", "macmini", "macstudio", "desktopcomputer",
    ]

    let id: String
    let label: String
    let icon: String?
    let endpoints: [String]
    let recordedHostId: String?

    init?(_ object: [String: Any]) {
        let label = (object["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !label.isEmpty else { return nil }
        let id = object["id"] as? String ?? ""
        let icon = object["icon"] as? String ?? ""
        let recordedHostId = object["host_id"] as? String ?? ""
        self.label = label
        self.id = id.isEmpty ? "label:" + label.lowercased() : id
        self.icon = icon.isEmpty ? nil : icon
        self.endpoints = (object["endpoints"] as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.recordedHostId = recordedHostId.isEmpty ? nil : recordedHostId
    }

    var symbolName: String {
        guard let icon, Self.knownSymbols.contains(icon) else { return "globe" }
        return icon
    }

    var candidates: [RexEndpoint] {
        RexEndpoint.candidates(forHostEndpoints: endpoints)
    }
}

struct RexHostsList: Equatable, Sendable {
    let hosts: [RexHostRecord]
    let hash: String
}
