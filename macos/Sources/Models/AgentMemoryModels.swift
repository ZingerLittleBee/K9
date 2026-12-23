import Foundation

public struct AgentMemoryResponse: Codable, Hashable, Sendable {
    public let report: AgentMemoryReport
}

public struct AgentMemoryReport: Codable, Hashable, Sendable {
    public let enabled: Bool
    public let waiting: AgentMemoryHold?
    public let projects: [AgentMemoryProject]

    public var isWorthShowing: Bool {
        enabled || projects.contains(where: \.hasNotes)
    }
}

public struct AgentMemoryHold: Codable, Hashable, Sendable {
    public let reason: String
}

public struct AgentMemoryProject: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let entries: [AgentMemoryEntry]
    public let batches: [AgentMemoryBatch]

    public var hasNotes: Bool {
        entries.contains { $0.status != .retired }
    }

    public func entries(_ status: AgentMemoryEntry.Status) -> [AgentMemoryEntry] {
        entries.filter { $0.status == status }
    }
}

public struct AgentMemoryEntry: Codable, Hashable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable {
        case active
        case watch
        case retired
    }

    public enum Source: String, Codable, Sendable {
        case maintainer
        case episode
    }

    public let id: Int
    public let repoKey: String?
    public let status: Status
    public let source: Source
    public let topic: String
    public let text: String
    public let detail: String
    public let hold: String
    public let evidence: [AgentMemoryEvidence]
    public let shown: Int
    public let recurred: Int

    enum CodingKeys: String, CodingKey {
        case id
        case repoKey = "repo_key"
        case status
        case source
        case topic
        case text
        case detail
        case hold
        case evidence
        case shown
        case recurred
    }
}

public struct AgentMemoryEvidence: Codable, Hashable, Sendable {
    public let taskId: String?
    public let at: String
    public let text: String

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case at
        case text
    }
}

public struct AgentMemoryBatch: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let createdAt: String
    public let error: String?
    public let stopped: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case error
        case stopped
    }
}
