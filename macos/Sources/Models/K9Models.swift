import Foundation

public enum K9StatusTone: String, Hashable, Sendable {
    case green
    case blue
    case purple
    case amber
    case red
    case gray
}

public enum TaskKind: String, Codable, CaseIterable, Hashable, Sendable {
    case pr = "pr"
    case issueBug = "issue_bug"
    case issueFeature = "issue_feature"
    case issueQuestion = "issue_question"
    case featureEval = "feature_eval"
    case local = "local"

    public var isPR: Bool {
        self == .pr
    }

    public var isLocal: Bool {
        self == .local
    }

    public var isFeatureEval: Bool {
        self == .featureEval
    }

    public var isIssue: Bool {
        self == .issueBug || self == .issueFeature || self == .issueQuestion
    }

    public var shortLabel: String {
        switch self {
        case .pr: return String(localized: "PR")
        case .issueBug: return String(localized: "Bug")
        case .issueFeature: return String(localized: "Feature")
        case .issueQuestion: return String(localized: "Question")
        case .featureEval: return String(localized: "Evaluation")
        case .local: return String(localized: "Local Branch")
        }
    }

    public var displayLabel: String {
        switch self {
        case .pr: return String(localized: "Pull Request")
        case .issueBug: return String(localized: "Bug Issue")
        case .issueFeature: return String(localized: "Feature Issue")
        case .issueQuestion: return String(localized: "Question Issue")
        case .featureEval: return String(localized: "Evaluation")
        case .local: return String(localized: "Local Branch")
        }
    }

    public var symbolName: String {
        switch self {
        case .pr: return "arrow.triangle.pull"
        case .issueBug: return "ladybug"
        case .issueFeature: return "sparkles"
        case .issueQuestion: return "questionmark.circle"
        case .featureEval: return "lightbulb.max"
        case .local: return "arrow.triangle.branch"
        }
    }

    public var octiconName: String {
        switch self {
        case .pr: return "Octicon/git-pull-request"
        case .issueBug, .issueFeature, .issueQuestion: return "Octicon/issue-opened"
        case .featureEval: return "Octicon/light-bulb"
        case .local: return "Octicon/git-branch"
        }
    }
}

public enum FeatureEvalStage: String, Codable, CaseIterable, Hashable, Sendable {
    case evaluating = "evaluating"
    case reviewed = "reviewed"
    case testing = "testing"
    case implementing = "implementing"

    public var displayLabel: String {
        switch self {
        case .evaluating: return String(localized: "Evaluating")
        case .reviewed: return String(localized: "Evaluated")
        case .testing: return String(localized: "Hands-on Testing")
        case .implementing: return String(localized: "Implementing")
        }
    }

    public var symbolName: String {
        switch self {
        case .evaluating: return "sparkle.magnifyingglass"
        case .reviewed: return "lightbulb.max.fill"
        case .testing: return "hand.tap"
        case .implementing: return "hammer.fill"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .evaluating, .testing, .implementing: return .blue
        case .reviewed: return .amber
        }
    }
}

public enum FeatureEvalRecommendation: String, Codable, CaseIterable, Hashable, Sendable {
    case accept = "accept"
    case `defer` = "defer"
    case reject = "reject"

    public var shortLabel: String {
        switch self {
        case .accept: return String(localized: "Accept")
        case .defer: return String(localized: "Defer")
        case .reject: return String(localized: "Reject")
        }
    }

    public var displayLabel: String {
        switch self {
        case .accept: return String(localized: "Recommended: Accept")
        case .defer: return String(localized: "Recommended: Defer")
        case .reject: return String(localized: "Recommended: Reject")
        }
    }

    public var symbolName: String {
        switch self {
        case .accept: return "checkmark.circle.fill"
        case .defer: return "clock.fill"
        case .reject: return "xmark.circle"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .accept: return .green
        case .defer: return .gray
        case .reject: return .red
        }
    }
}

public enum AutonomyLevel: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case manual = "manual"
    case babysit = "babysit"
    case autopilot = "autopilot"

    public var id: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .manual: return String(localized: "Manual")
        case .babysit: return String(localized: "Babysit")
        case .autopilot: return String(localized: "Autopilot")
        }
    }

    public var subtitle: String {
        switch self {
        case .manual: return String(localized: "Wait for explicit approval before actions")
        case .babysit: return String(localized: "Auto-triage blockers and keep PRs green")
        case .autopilot: return String(localized: "Advance reproduced issues and restack automatically")
        }
    }

    public var symbolName: String {
        switch self {
        case .manual: return "hand.raised"
        case .babysit: return "eyes"
        case .autopilot: return "bolt.badge.automatic"
        }
    }
}

public enum PolicySource: String, Codable, Hashable, Sendable {
    case global
    case project
    case repo

    public func label(_ value: String) -> String {
        switch self {
        case .global: return String(localized: "Global (\(value))")
        case .project: return String(localized: "Project (\(value))")
        case .repo: return String(localized: "Repository (\(value))")
        }
    }

    public func followLabel(_ value: String) -> String {
        switch self {
        case .global: return String(localized: "Follow Global (\(value))")
        case .project: return String(localized: "Follow Project (\(value))")
        case .repo: return String(localized: "Follow Repository (\(value))")
        }
    }
}

public struct AutonomyConfig: Codable, Hashable, Sendable {
    public var defaultLevel: AutonomyLevel
    public var autoFixCiAndConflicts: Bool
    public var autoTriageReviewThreads: Bool
    public var autoAdvanceReproducedIssue: Bool
    public var autoFollowupNewComments: Bool
    public var autoVerifyAfterQA: Bool
    public var autoInterrogateHighRisk: Bool
    public var commentGate: Bool
    public var autoFixGateFindings: Bool
    public var autoShipAfterGates: Bool
    public var requireIndependentVerifier: Bool
    public var verifierHarness: String
    public var autoRestackChildren: Bool

    enum CodingKeys: String, CodingKey {
        case defaultLevel = "default_level"
        case autoFixCiAndConflicts = "auto_fix_ci_and_conflicts"
        case autoTriageReviewThreads = "auto_triage_review_threads"
        case autoAdvanceReproducedIssue = "auto_advance_reproduced_issue"
        case autoFollowupNewComments = "auto_followup_new_comments"
        case autoVerifyAfterQA = "auto_verify_after_qa"
        case autoInterrogateHighRisk = "auto_interrogate_high_risk"
        case commentGate = "comment_gate"
        case autoFixGateFindings = "auto_fix_gate_findings"
        case autoShipAfterGates = "auto_ship_after_gates"
        case requireIndependentVerifier = "require_independent_verifier"
        case verifierHarness = "verifier_harness"
        case autoRestackChildren = "auto_restack_children"
    }

    public static let `default` = AutonomyConfig(
        defaultLevel: .babysit,
        autoFixCiAndConflicts: true,
        autoTriageReviewThreads: true,
        autoAdvanceReproducedIssue: false,
        autoFollowupNewComments: true,
        autoVerifyAfterQA: true,
        autoInterrogateHighRisk: true,
        commentGate: false,
        autoFixGateFindings: true,
        autoShipAfterGates: true,
        requireIndependentVerifier: false,
        verifierHarness: "claude",
        autoRestackChildren: true
    )

    public init(
        defaultLevel: AutonomyLevel,
        autoFixCiAndConflicts: Bool,
        autoTriageReviewThreads: Bool,
        autoAdvanceReproducedIssue: Bool,
        autoFollowupNewComments: Bool,
        autoVerifyAfterQA: Bool,
        autoInterrogateHighRisk: Bool,
        commentGate: Bool,
        autoFixGateFindings: Bool,
        autoShipAfterGates: Bool,
        requireIndependentVerifier: Bool,
        verifierHarness: String,
        autoRestackChildren: Bool
    ) {
        self.defaultLevel = defaultLevel
        self.autoFixCiAndConflicts = autoFixCiAndConflicts
        self.autoTriageReviewThreads = autoTriageReviewThreads
        self.autoAdvanceReproducedIssue = autoAdvanceReproducedIssue
        self.autoFollowupNewComments = autoFollowupNewComments
        self.autoVerifyAfterQA = autoVerifyAfterQA
        self.autoInterrogateHighRisk = autoInterrogateHighRisk
        self.commentGate = commentGate
        self.autoFixGateFindings = autoFixGateFindings
        self.autoShipAfterGates = autoShipAfterGates
        self.requireIndependentVerifier = requireIndependentVerifier
        self.verifierHarness = verifierHarness
        self.autoRestackChildren = autoRestackChildren
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        defaultLevel = (try? container.decodeIfPresent(AutonomyLevel.self, forKey: .defaultLevel)) ?? .babysit
        autoFixCiAndConflicts = (try? container.decodeIfPresent(Bool.self, forKey: .autoFixCiAndConflicts)) ?? true
        autoTriageReviewThreads = (try? container.decodeIfPresent(Bool.self, forKey: .autoTriageReviewThreads)) ?? true
        autoAdvanceReproducedIssue = (try? container.decodeIfPresent(Bool.self, forKey: .autoAdvanceReproducedIssue)) ?? false
        autoFollowupNewComments = (try? container.decodeIfPresent(Bool.self, forKey: .autoFollowupNewComments)) ?? true
        autoVerifyAfterQA = (try? container.decodeIfPresent(Bool.self, forKey: .autoVerifyAfterQA)) ?? true
        autoInterrogateHighRisk = (try? container.decodeIfPresent(Bool.self, forKey: .autoInterrogateHighRisk)) ?? true
        commentGate = (try? container.decodeIfPresent(Bool.self, forKey: .commentGate)) ?? false
        autoFixGateFindings = (try? container.decodeIfPresent(Bool.self, forKey: .autoFixGateFindings)) ?? true
        autoShipAfterGates = (try? container.decodeIfPresent(Bool.self, forKey: .autoShipAfterGates)) ?? true
        requireIndependentVerifier = (try? container.decodeIfPresent(Bool.self, forKey: .requireIndependentVerifier)) ?? false
        verifierHarness = (try? container.decodeIfPresent(String.self, forKey: .verifierHarness)) ?? "claude"
        autoRestackChildren = (try? container.decodeIfPresent(Bool.self, forKey: .autoRestackChildren)) ?? true
    }
}

public enum BlockerTier: String, Codable, Hashable, Sendable {
    case mergeConflicts = "merge-conflicts"
    case reviewThreads = "review-threads"
    case failingChecks = "failing-checks"
    case mergeGate = "merge-gate"
    case ready = "ready"

    public var isBlocked: Bool {
        self != .ready
    }

    public var shortLabel: String {
        switch self {
        case .mergeConflicts: return String(localized: "Conflicts")
        case .reviewThreads: return String(localized: "Threads")
        case .failingChecks: return String(localized: "CI Failing")
        case .mergeGate: return String(localized: "Gate")
        case .ready: return String(localized: "Ready")
        }
    }

    public var displayLabel: String {
        switch self {
        case .mergeConflicts: return String(localized: "Merge Conflicts")
        case .reviewThreads: return String(localized: "Unresolved Review Threads")
        case .failingChecks: return String(localized: "Failing CI Checks")
        case .mergeGate: return String(localized: "Waiting on Merge Gate")
        case .ready: return String(localized: "Ready to Merge")
        }
    }

    public var symbolName: String {
        switch self {
        case .mergeConflicts: return "exclamationmark.triangle.fill"
        case .reviewThreads: return "text.bubble.fill"
        case .failingChecks: return "xmark.circle.fill"
        case .mergeGate: return "lock.circle"
        case .ready: return "checkmark.circle.fill"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .mergeConflicts: return .red
        case .reviewThreads: return .amber
        case .failingChecks: return .red
        case .mergeGate: return .gray
        case .ready: return .green
        }
    }
}

public enum VerifierVerdict: String, Codable, Hashable, Sendable {
    case pass = "PASS"
    case passNotes = "PASS+NOTES"
    case fail = "FAIL"

    public var displayLabel: String {
        switch self {
        case .pass: return String(localized: "Verified")
        case .passNotes: return String(localized: "Verified with Notes")
        case .fail: return String(localized: "Verification Failed")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .pass: return .green
        case .passNotes: return .amber
        case .fail: return .red
        }
    }

    public var symbolName: String {
        switch self {
        case .pass: return "checkmark.shield.fill"
        case .passNotes: return "exclamationmark.shield.fill"
        case .fail: return "xmark.shield.fill"
        }
    }
}

public enum RequirementStatus: String, Hashable, Sendable {
    case done
    case partial
    case missing
    case deferred

    public var displayLabel: String {
        switch self {
        case .done: return String(localized: "requirement.status.done", defaultValue: "Done")
        case .partial: return String(localized: "Partly Done")
        case .missing: return String(localized: "Not Done")
        case .deferred: return String(localized: "Left Out")
        }
    }

    public var symbolName: String {
        switch self {
        case .done: return "checkmark.circle.fill"
        case .partial: return "circle.lefthalf.filled"
        case .missing: return "circle.dashed"
        case .deferred: return "minus.circle"
        }
    }
}

public struct RequirementCheck: Decodable, Hashable, Sendable {
    public let text: String
    public let isCore: Bool
    public let status: RequirementStatus
    public let isAccepted: Bool
    public let evidence: String

    enum CodingKeys: String, CodingKey {
        case text
        case isCore = "core"
        case status
        case isAccepted = "accepted"
        case evidence
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        isCore = (try? container.decodeIfPresent(Bool.self, forKey: .isCore)) ?? false
        status = (try? container.decodeIfPresent(String.self, forKey: .status)).flatMap(RequirementStatus.init(rawValue:)) ?? .partial
        isAccepted = (try? container.decodeIfPresent(Bool.self, forKey: .isAccepted)) ?? false
        evidence = (try? container.decodeIfPresent(String.self, forKey: .evidence)) ?? ""
    }

    public var isOpenGap: Bool {
        isCore && status != .done && !isAccepted
    }

    public var tone: K9StatusTone {
        if status == .done {
            return .green
        }
        return isOpenGap ? .amber : .gray
    }
}

public enum ReviewDecision: String, CaseIterable, Hashable, Sendable {
    case approved = "APPROVED"
    case changesRequested = "CHANGES_REQUESTED"
    case reviewRequired = "REVIEW_REQUIRED"

    public var displayLabel: String {
        switch self {
        case .approved: return String(localized: "Approved")
        case .changesRequested: return String(localized: "Changes Requested")
        case .reviewRequired: return String(localized: "Review Required")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .approved: return .green
        case .changesRequested: return .red
        case .reviewRequired: return .gray
        }
    }

    public var symbolName: String {
        switch self {
        case .approved: return "checkmark.circle.fill"
        case .changesRequested: return "xmark.circle"
        case .reviewRequired: return "clock"
        }
    }
}

public struct ReviewThreadItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let commentId: String?
    public let path: String?
    public let line: Int?
    public let author: String
    public let isBot: Bool
    public let isBugbot: Bool
    public let body: String
    public let url: String?
    public let updatedAt: String?
    public let isOutdated: Bool
    public let commentsCount: Int
    public let isResolved: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case commentId
        case path
        case line
        case author
        case isBot
        case isBugbot
        case body
        case url
        case updatedAt
        case isOutdated
        case commentsCount
        case isResolved
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        if let strVal = try? container.decodeIfPresent(String.self, forKey: .commentId) {
            commentId = strVal
        } else if let intVal = try? container.decodeIfPresent(Int.self, forKey: .commentId) {
            commentId = String(intVal)
        } else {
            commentId = nil
        }
        path = try? container.decodeIfPresent(String.self, forKey: .path)
        line = try? container.decodeIfPresent(Int.self, forKey: .line)
        author = (try? container.decodeIfPresent(String.self, forKey: .author)) ?? "unknown"
        isBot = (try? container.decodeIfPresent(Bool.self, forKey: .isBot)) ?? false
        isBugbot = (try? container.decodeIfPresent(Bool.self, forKey: .isBugbot)) ?? false
        body = (try? container.decodeIfPresent(String.self, forKey: .body)) ?? ""
        url = try? container.decodeIfPresent(String.self, forKey: .url)
        updatedAt = try? container.decodeIfPresent(String.self, forKey: .updatedAt)
        isOutdated = (try? container.decodeIfPresent(Bool.self, forKey: .isOutdated)) ?? false
        commentsCount = (try? container.decodeIfPresent(Int.self, forKey: .commentsCount)) ?? 1
        isResolved = (try? container.decodeIfPresent(Bool.self, forKey: .isResolved)) ?? false
    }

    public var locationLabel: String? {
        guard let path, !path.isEmpty else { return nil }
        let fileName = URL(fileURLWithPath: path).lastPathComponent
        if let line {
            return "\(fileName):\(String(line))"
        }
        return fileName
    }
}

public struct InterrogateFinding: Codable, Identifiable, Hashable, Sendable {
    public let severity: String?
    public let title: String
    public let command: String
    public let output: String?
    public let file: String?
    public let line: Int?
    public let recommendation: String?

    public var id: String {
        "\(title)-\(command)-\(file ?? "")-\(line ?? 0)"
    }

    public var severityTone: K9StatusTone {
        switch (severity ?? "").lowercased() {
        case "high", "critical", "error": return .red
        case "medium", "warn", "warning": return .amber
        default: return .gray
        }
    }

    public var severityLabel: String? {
        let raw = (severity ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !raw.isEmpty else { return nil }
        switch raw {
        case "critical": return String(localized: "Critical")
        case "high", "error": return String(localized: "High")
        case "medium", "warn", "warning": return String(localized: "Medium")
        case "low", "minor": return String(localized: "Low")
        default: return String(localized: "Note")
        }
    }
}

public struct InterrogateFix: Codable, Hashable, Sendable {
    public let commit: String
    public let isVerified: Bool

    enum CodingKeys: String, CodingKey {
        case commit
        case isVerified = "verified"
    }

    public var shortSha: String {
        String(commit.prefix(7))
    }
}

public struct InterrogateReport: Codable, Hashable, Sendable {
    public let engine: String?
    public let summary: String
    public let findings: [InterrogateFinding]
    public let generatedAt: String?
    public let headSha: String?
    public let isOutdated: Bool
    public let fix: InterrogateFix?

    enum CodingKeys: String, CodingKey {
        case engine
        case summary
        case findings
        case generatedAt
        case headSha
        case isOutdated = "outdated"
        case fix
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        engine = try? container.decodeIfPresent(String.self, forKey: .engine)
        summary = (try? container.decodeIfPresent(String.self, forKey: .summary)) ?? ""
        findings = (try? container.decodeIfPresent([InterrogateFinding].self, forKey: .findings)) ?? []
        generatedAt = try? container.decodeIfPresent(String.self, forKey: .generatedAt)
        headSha = try? container.decodeIfPresent(String.self, forKey: .headSha)
        isOutdated = (try? container.decodeIfPresent(Bool.self, forKey: .isOutdated)) ?? false
        fix = try? container.decodeIfPresent(InterrogateFix.self, forKey: .fix)
    }
}

public struct IssueBrief: Decodable, Hashable, Sendable {
    public let headline: String
    public let request: String
    public let motivation: String
    public let keyPoints: [String]
    public let openQuestions: [String]

    enum CodingKeys: String, CodingKey {
        case headline
        case request
        case motivation
        case keyPoints = "key_points"
        case openQuestions = "open_questions"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        headline = (try? container.decodeIfPresent(String.self, forKey: .headline)) ?? ""
        request = (try? container.decodeIfPresent(String.self, forKey: .request)) ?? ""
        motivation = (try? container.decodeIfPresent(String.self, forKey: .motivation)) ?? ""
        keyPoints = (try? container.decodeIfPresent([String].self, forKey: .keyPoints)) ?? []
        openQuestions = (try? container.decodeIfPresent([String].self, forKey: .openQuestions)) ?? []
    }

    public var isEmpty: Bool {
        headline.isEmpty && request.isEmpty && motivation.isEmpty && keyPoints.isEmpty && openQuestions.isEmpty
    }
}

public struct DecisionBriefSignal: Codable, Hashable, Sendable {
    public enum Tone: String, Codable, Hashable, Sendable {
        case pass
        case fail
        case pending
        case info

        public var statusTone: K9StatusTone {
            switch self {
            case .pass: return .green
            case .fail: return .red
            case .pending, .info: return .gray
            }
        }

        public var symbolName: String {
            switch self {
            case .pass: return "checkmark.circle.fill"
            case .fail: return "xmark.circle.fill"
            case .pending: return "clock"
            case .info: return "info.circle"
            }
        }
    }

    public let label: String
    public let tone: Tone
    public let detail: String?

    enum CodingKeys: String, CodingKey {
        case label
        case tone
        case detail
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        label = try container.decode(String.self, forKey: .label)
        tone = (try? container.decodeIfPresent(Tone.self, forKey: .tone)) ?? .info
        detail = try? container.decodeIfPresent(String.self, forKey: .detail)
    }
}

public struct DecisionBriefing: Codable, Hashable, Sendable {
    public let why: String
    public let whatChanged: String
    public let scope: String
    public let files: [String]
    public let agentFixes: [String]
    public let signals: [DecisionBriefSignal]
    public let verified: [String]
    public let gaps: [String]
    public let tradeoffs: [String]
    public let attention: [String]
    public let recommendedAction: String
    public let generatedAt: String?
    public let riskLevel: String?
    public let riskReason: String?
    public let staleHead: String?

    enum CodingKeys: String, CodingKey {
        case why
        case whatChanged
        case scope
        case files
        case agentFixes
        case signals
        case verified
        case gaps
        case tradeoffs
        case attention
        case recommendedAction
        case generatedAt
        case riskLevel
        case riskReason
        case staleHead
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        why = (try? container.decodeIfPresent(String.self, forKey: .why)) ?? ""
        whatChanged = (try? container.decodeIfPresent(String.self, forKey: .whatChanged)) ?? ""
        scope = (try? container.decodeIfPresent(String.self, forKey: .scope)) ?? ""
        files = (try? container.decodeIfPresent([String].self, forKey: .files)) ?? []
        agentFixes = (try? container.decodeIfPresent([String].self, forKey: .agentFixes)) ?? []
        signals = (try? container.decodeIfPresent([DecisionBriefSignal].self, forKey: .signals)) ?? []
        verified = (try? container.decodeIfPresent([String].self, forKey: .verified)) ?? []
        gaps = (try? container.decodeIfPresent([String].self, forKey: .gaps)) ?? []
        tradeoffs = (try? container.decodeIfPresent([String].self, forKey: .tradeoffs)) ?? []
        attention = (try? container.decodeIfPresent([String].self, forKey: .attention)) ?? []
        recommendedAction = (try? container.decodeIfPresent(String.self, forKey: .recommendedAction)) ?? ""
        generatedAt = try? container.decodeIfPresent(String.self, forKey: .generatedAt)
        riskLevel = try? container.decodeIfPresent(String.self, forKey: .riskLevel)
        riskReason = try? container.decodeIfPresent(String.self, forKey: .riskReason)
        staleHead = try? container.decodeIfPresent(String.self, forKey: .staleHead)
    }

    public var hasAnalysis: Bool {
        !files.isEmpty || [why, whatChanged, scope].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public var risk: DecisionRiskLevel? {
        DecisionRiskLevel(rawValue: (riskLevel ?? "").lowercased())
    }

}

public struct CommentSlopFinding: Codable, Identifiable, Hashable, Sendable {
    public let file: String
    public let line: Int
    public let kind: String
    public let severity: String
    public let rule: String
    public let snippet: String

    public var id: String {
        "\(file):\(line):\(rule)"
    }

    public var isMustKill: Bool {
        severity == "must_kill"
    }

    public var ruleLabel: String {
        let markerPrefix = "marker:"
        if rule.hasPrefix(markerPrefix) {
            let marker = String(rule.dropFirst(markerPrefix.count))
            return String(localized: "\(marker) Marker")
        }
        switch rule {
        case "line-comment", "hash-comment": return String(localized: "Line Comment")
        case "block-comment-start", "block-comment-line", "block-comment-end": return String(localized: "Block Comment")
        default: return kind == "suppression" ? String(localized: "Suppressed Check") : String(localized: "slop.comment", defaultValue: "Comment")
        }
    }
}

public struct CommentSlopReport: Codable, Hashable, Sendable {
    public let baseRef: String
    public let scannedFiles: Int
    public let mustKillCount: Int
    public let totalFindings: Int
    public let passed: Bool
    public let findings: [CommentSlopFinding]
    public let scannedAt: String?

    enum CodingKeys: String, CodingKey {
        case baseRef
        case scannedFiles
        case mustKillCount
        case totalFindings
        case passed
        case findings
        case scannedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseRef = (try? container.decodeIfPresent(String.self, forKey: .baseRef)) ?? "main"
        scannedFiles = (try? container.decodeIfPresent(Int.self, forKey: .scannedFiles)) ?? 0
        mustKillCount = (try? container.decodeIfPresent(Int.self, forKey: .mustKillCount)) ?? 0
        totalFindings = (try? container.decodeIfPresent(Int.self, forKey: .totalFindings)) ?? 0
        passed = (try? container.decodeIfPresent(Bool.self, forKey: .passed)) ?? true
        findings = (try? container.decodeIfPresent([CommentSlopFinding].self, forKey: .findings)) ?? []
        scannedAt = try? container.decodeIfPresent(String.self, forKey: .scannedAt)
    }

    public var tone: K9StatusTone {
        if passed {
            return .green
        }
        return mustKillCount > 0 ? .red : .amber
    }
}

public struct DecisionLogEntry: Codable, Identifiable, Hashable, Sendable {
    public let ts: String
    public let phase: String
    public let decision: String
    public let why: String
    public let evidence: String
    public let result: String

    public var id: String {
        "\(ts)-\(phase)-\(decision)-\(result)"
    }

    public var phaseLabel: String {
        switch phase {
        case "autonomy": return String(localized: "Autonomy")
        case "babysit": return String(localized: "Monitoring")
        case "ci": return "CI"
        case "complete": return String(localized: "Run Finished")
        case "dispatch": return String(localized: "New Task")
        case "github-comment": return String(localized: "GitHub Comment")
        case "interrogate": return String(localized: "Adversarial Review")
        case "merge": return String(localized: "turn.merge", defaultValue: "Merge")
        case "push": return String(localized: "Push")
        case "quality-gate": return String(localized: "Quality Gate")
        case "rebase": return String(localized: "Rebase")
        case "restack": return String(localized: "Restack")
        case "retry": return String(localized: "Rerun")
        case "review": return String(localized: "Review")
        case "review-triage": return String(localized: "Review Threads")
        case "start": return String(localized: "Run Started")
        case "triage": return String(localized: "Triage")
        case "verify": return String(localized: "Verification")
        default: return String(localized: "Other")
        }
    }
}

public enum FollowupMessageRole: String, Codable, Hashable, Sendable {
    case user = "user"
    case assistant = "assistant"
}

public enum FollowupMessageStatus: String, Codable, Hashable, Sendable {
    case queued = "queued"
    case running = "running"
    case done = "done"
    case failed = "failed"
    case cancelled = "cancelled"

    public var displayLabel: String {
        switch self {
        case .queued: return String(localized: "Queued")
        case .running: return String(localized: "Running")
        case .done: return String(localized: "Done")
        case .failed: return String(localized: "Failed")
        case .cancelled: return String(localized: "Cancelled")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .queued, .cancelled: return .gray
        case .running: return .blue
        case .done: return .green
        case .failed: return .red
        }
    }

    public var symbolName: String {
        switch self {
        case .queued: return "clock"
        case .running: return "play.fill"
        case .done: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .cancelled: return "xmark.circle"
        }
    }
}

public struct FollowupMessage: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let role: FollowupMessageRole
    public let content: String
    public let attachments: [String]
    public let createdAt: String
    public let status: FollowupMessageStatus?
    public let commitSha: String?
    public let newScreenshots: [String]
    public let engine: String?
    public let source: String?
    public let runId: Int?
    public let runKind: String?

    enum CodingKeys: String, CodingKey {
        case id
        case role
        case content
        case attachments
        case createdAt
        case status
        case commitSha
        case newScreenshots
        case engine
        case source
        case runId
        case runKind
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        role = (try? container.decode(FollowupMessageRole.self, forKey: .role)) ?? .assistant
        content = (try? container.decodeIfPresent(String.self, forKey: .content)) ?? ""
        attachments = (try? container.decodeIfPresent([String].self, forKey: .attachments)) ?? []
        createdAt = (try? container.decodeIfPresent(String.self, forKey: .createdAt)) ?? ""
        status = try? container.decodeIfPresent(FollowupMessageStatus.self, forKey: .status)
        commitSha = try? container.decodeIfPresent(String.self, forKey: .commitSha)
        newScreenshots = (try? container.decodeIfPresent([String].self, forKey: .newScreenshots)) ?? []
        engine = try? container.decodeIfPresent(String.self, forKey: .engine)
        source = try? container.decodeIfPresent(String.self, forKey: .source)
        runId = try? container.decodeIfPresent(Int.self, forKey: .runId)
        runKind = try? container.decodeIfPresent(String.self, forKey: .runKind)
    }

    public var shortCommitSha: String? {
        guard let commitSha, !commitSha.isEmpty else { return nil }
        return String(commitSha.prefix(7))
    }
}

public struct FollowupTranscript: Decodable, Hashable, Sendable {
    public let run: FollowupTranscriptRun?
    public let transcript: RunTranscript?

    public var rows: [TranscriptRow] {
        transcript?.rows ?? []
    }
}

public struct FollowupTranscriptRun: Decodable, Hashable, Sendable {
    public let id: Int
    public let status: String
    public let engine: String?
    public let startedAt: String?
    public let finishedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case status
        case engine
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }
}

public struct RunTranscript: Decodable, Hashable, Sendable {
    public let engine: String
    public let rows: [TranscriptRow]
}

public enum TranscriptRowType: String, Decodable, Hashable, Sendable {
    case user
    case text
    case thinking
    case tool
}

public enum TranscriptToolKind: String, Decodable, Hashable, Sendable {
    case command
    case read
    case edit
    case write
    case search
    case listing
    case web
    case agent
    case todo
    case mcp
    case other
}

public enum TranscriptToolStatus: String, Decodable, Hashable, Sendable {
    case running
    case done
    case failed
    case noResult = "no_result"
}

public struct TranscriptRow: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let type: TranscriptRowType
    public let text: String
    public let kind: TranscriptToolKind
    public let name: String
    public let title: String
    public let detail: String?
    public let status: TranscriptToolStatus
    public let exitCode: Int?
    public let output: String?
    public let outputTruncated: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case type
        case text
        case kind
        case name
        case title
        case detail
        case status
        case exitCode = "exit_code"
        case output
        case outputTruncated = "output_truncated"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        type = (try? container.decode(TranscriptRowType.self, forKey: .type)) ?? .text
        text = (try? container.decodeIfPresent(String.self, forKey: .text)) ?? ""
        kind = (try? container.decodeIfPresent(TranscriptToolKind.self, forKey: .kind)) ?? .other
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        detail = try? container.decodeIfPresent(String.self, forKey: .detail)
        status = (try? container.decodeIfPresent(TranscriptToolStatus.self, forKey: .status)) ?? .done
        exitCode = try? container.decodeIfPresent(Int.self, forKey: .exitCode)
        output = try? container.decodeIfPresent(String.self, forKey: .output)
        outputTruncated = (try? container.decodeIfPresent(Bool.self, forKey: .outputTruncated)) ?? false
    }
}

public enum WorktreeSafetyBucket: String, Codable, CaseIterable, Hashable, Sendable {
    case activeTask = "active-task"
    case holdWip = "hold-wip"
    case holdOpenPr = "hold-open-pr"
    case safe = "safe"
    case review = "review"

    public var displayLabel: String {
        switch self {
        case .activeTask: return String(localized: "Active Tasks")
        case .holdWip: return String(localized: "Uncommitted Changes")
        case .holdOpenPr: return String(localized: "Open PRs")
        case .safe: return String(localized: "Safe to Clean")
        case .review: return String(localized: "Needs Review")
        }
    }
}

public struct WorktreeAuditItem: Codable, Identifiable, Hashable, Sendable {
    public let path: String
    public let branch: String?
    public let headSha: String?
    public let isMainWorktree: Bool
    public let isDetached: Bool
    public let isPrunable: Bool
    public let exists: Bool
    public let sizeBytes: Int64
    public let wipCount: Int
    public let scratchCount: Int
    public let isMergedToMain: Bool
    public let hasOpenPr: Bool
    public let isActiveTask: Bool
    public let bucket: WorktreeSafetyBucket
    public let reason: String
    public let repoKey: String?
    public let repoPath: String?

    public var id: String { path }
}

public struct SimulatorAuditItem: Codable, Identifiable, Hashable, Sendable {
    public let udid: String
    public let name: String
    public let runtime: String
    public let state: String
    public let isAvailable: Bool
    public let isUnavailable: Bool
    public let isOrphanedTesting: Bool
    public let dataPath: String?
    public let sizeBytes: Int64
    public let bucket: WorktreeSafetyBucket
    public let reason: String

    public var id: String { udid }
}

public struct DerivedDataAuditItem: Codable, Identifiable, Hashable, Sendable {
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let workspacePath: String?
    public let matchedUdid: String?
    public let bucket: WorktreeSafetyBucket
    public let reason: String

    public var id: String { path }
}

public struct DiskAuditRepoSummary: Codable, Hashable, Sendable {
    public let key: String
    public let repoPath: String?
    public let worktreeRoot: String?
    public let mainRef: String?
    public let error: String?
}

public struct DiskAuditReport: Codable, Hashable, Sendable {
    public let generatedAt: String
    public let repoPath: String
    public let worktreeRoot: String
    public let derivedDataRoot: String
    public let coreSimulatorTotalBytes: Int64
    public let totalBytes: Int64
    public let reclaimableBytes: Int64
    public let worktrees: [WorktreeAuditItem]
    public let simulators: [SimulatorAuditItem]
    public let derivedData: [DerivedDataAuditItem]
    public let repos: [DiskAuditRepoSummary]?

    public var worktreesTotalBytes: Int64 {
        worktrees.reduce(0) { $0 + $1.sizeBytes }
    }

    public var derivedDataTotalBytes: Int64 {
        derivedData.reduce(0) { $0 + $1.sizeBytes }
    }

    public func worktreeCount(for bucket: WorktreeSafetyBucket) -> Int {
        worktrees.filter { $0.bucket == bucket }.count
    }

    public func safeCleanItemsCount() -> Int {
        worktrees.filter { $0.bucket == .safe }.count
            + simulators.filter { $0.bucket == .safe }.count
            + derivedData.filter { $0.bucket == .safe }.count
    }
}

public struct DiskCleanupResult: Codable, Hashable, Sendable {
    public let reclaimedBytes: Int64
    public let removedWorktrees: [String]
    public let removedSimulatorUdids: [String]
    public let removedDerivedData: [String]
    public let removedPaths: [String]
    public let errors: [String]
}

public enum TaskStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case queued = "queued"
    case triaging = "triaging"
    case tracking = "tracking"
    case running = "running"
    case awaitingInput = "awaiting_input"
    case needsDecision = "needs_decision"
    case readyToMerge = "ready_to_merge"
    case tookOverAndFixed = "took_over_and_fixed"
    case needsDevice = "needs_device"
    case reproduced = "reproduced"
    case fixReadyForPr = "fix_ready_for_pr"
    case needsInfo = "needs_info"
    case needsReview = "needs_review"
    case closeRecommended = "close_recommended"
    case securityBlocked = "security_blocked"
    case stalled = "stalled"
    case failed = "failed"
    case onHold = "on_hold"
    case archived = "archived"

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if raw == "skipped" {
            self = .onHold
        } else if let value = TaskStatus(rawValue: raw) {
            self = value
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown TaskStatus: \(raw)"
            )
        }
    }

    public var displayLabel: String {
        switch self {
        case .queued: return String(localized: "Queued")
        case .triaging: return String(localized: "Triaging")
        case .tracking: return String(localized: "Tracking Only")
        case .running: return String(localized: "Running")
        case .awaitingInput: return String(localized: "Awaiting Input")
        case .needsDecision: return String(localized: "Needs Decision")
        case .readyToMerge: return String(localized: "Ready to Review")
        case .tookOverAndFixed: return String(localized: "Fixed & Ready")
        case .needsDevice: return String(localized: "Needs Device")
        case .reproduced: return String(localized: "Reproduced")
        case .fixReadyForPr: return String(localized: "Ready for PR")
        case .needsInfo: return String(localized: "Needs Info")
        case .needsReview: return String(localized: "Needs Review")
        case .closeRecommended: return String(localized: "Close Recommended")
        case .securityBlocked: return String(localized: "Security Blocked")
        case .stalled: return String(localized: "Stalled")
        case .failed: return String(localized: "Failed")
        case .onHold: return String(localized: "On Hold")
        case .archived: return String(localized: "Archived")
        }
    }

    public var symbolName: String {
        switch self {
        case .running: return "play.circle.fill"
        case .awaitingInput: return "exclamationmark.triangle.fill"
        case .queued: return "clock"
        case .triaging: return "sparkle.magnifyingglass"
        case .tracking: return "eye.fill"
        case .readyToMerge: return "checkmark.circle.fill"
        case .reproduced: return "checkmark.seal.fill"
        case .fixReadyForPr: return "arrow.up.doc.fill"
        case .tookOverAndFixed: return "wand.and.stars"
        case .needsDecision: return "diamond.fill"
        case .needsDevice: return "iphone"
        case .needsInfo: return "questionmark.circle.fill"
        case .needsReview: return "eye.circle.fill"
        case .securityBlocked: return "shield.slash.fill"
        case .closeRecommended: return "xmark.octagon.fill"
        case .stalled: return "hourglass.bottomhalf.filled"
        case .failed: return "xmark.circle.fill"
        case .onHold: return "pause.circle.fill"
        case .archived: return "archivebox"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .readyToMerge, .tookOverAndFixed, .reproduced, .fixReadyForPr:
            return .green
        case .running, .triaging:
            return .blue
        case .needsDecision, .awaitingInput, .needsDevice, .needsReview:
            return .amber
        case .closeRecommended, .securityBlocked, .stalled, .failed:
            return .red
        case .needsInfo, .queued, .tracking, .onHold, .archived:
            return .gray
        }
    }

    public var isRunningLike: Bool {
        switch self {
        case .running, .awaitingInput, .queued, .triaging:
            return true
        default:
            return false
        }
    }

    public var isReadyLike: Bool {
        switch self {
        case .readyToMerge, .tookOverAndFixed, .reproduced, .fixReadyForPr:
            return true
        default:
            return false
        }
    }

    public var isDecisionLike: Bool {
        self == .needsDecision || self == .needsReview
    }
}

public enum CIStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case passing = "passing"
    case pending = "pending"
    case actionRequired = "action_required"
    case failing = "failing"
    case none = "none"

    public var displayLabel: String {
        switch self {
        case .passing: return String(localized: "CI Passed")
        case .pending: return String(localized: "CI Running")
        case .actionRequired: return String(localized: "Awaiting Approval")
        case .failing: return String(localized: "CI Failed")
        case .none: return String(localized: "No CI Checks")
        }
    }

    public var symbolName: String {
        switch self {
        case .passing: return "checkmark.circle.fill"
        case .pending: return "clock.fill"
        case .actionRequired: return "hand.raised.fill"
        case .failing: return "xmark.circle.fill"
        case .none: return "minus.circle"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .passing: return .green
        case .pending: return .blue
        case .actionRequired: return .amber
        case .failing: return .red
        case .none: return .gray
        }
    }
}

public struct CICheckItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let name: String
    public let status: String
    public let conclusion: String?
    public let url: String?
    public let workflow: String?
    public let isRequired: Bool?

    enum CodingKeys: String, CodingKey {
        case name
        case status
        case conclusion
        case url
        case detailsUrl
        case workflow
        case workflowName
        case isRequired = "required"
    }

    public init(
        name: String,
        status: String,
        conclusion: String? = nil,
        url: String? = nil,
        workflow: String? = nil,
        isRequired: Bool? = nil
    ) {
        self.name = name
        self.status = status
        self.conclusion = conclusion
        self.url = url
        self.workflow = workflow
        self.isRequired = isRequired
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        status = try container.decode(String.self, forKey: .status)
        isRequired = try container.decodeIfPresent(Bool.self, forKey: .isRequired)
        conclusion = try container.decodeIfPresent(String.self, forKey: .conclusion)
        url = (try? container.decodeIfPresent(String.self, forKey: .url))
            ?? (try? container.decodeIfPresent(String.self, forKey: .detailsUrl))
        workflow = (try? container.decodeIfPresent(String.self, forKey: .workflow))
            ?? (try? container.decodeIfPresent(String.self, forKey: .workflowName))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(conclusion, forKey: .conclusion)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(workflow, forKey: .workflow)
        try container.encodeIfPresent(isRequired, forKey: .isRequired)
    }

    public var id: String {
        "\(workflow ?? "")|\(name)|\(url ?? "")"
    }

    public var isPassing: Bool {
        guard let value = conclusion?.uppercased() else { return false }
        return value == "SUCCESS" || value == "NEUTRAL" || value == "SKIPPED"
    }

    public var isActionRequired: Bool {
        conclusion?.uppercased() == "ACTION_REQUIRED"
            || status.uppercased() == "ACTION_REQUIRED"
    }

    public var isFailing: Bool {
        guard let value = conclusion?.uppercased() else { return false }
        switch value {
        case "FAILURE", "ERROR", "TIMED_OUT", "STARTUP_FAILURE", "CANCELLED":
            return true
        default:
            return false
        }
    }

    public var isPending: Bool {
        if isPassing || isFailing || isActionRequired {
            return false
        }
        switch status.uppercased() {
        case "QUEUED", "IN_PROGRESS", "WAITING", "PENDING", "REQUESTED", "EXPECTED":
            return true
        default:
            return conclusion == nil
        }
    }

    public var tone: K9StatusTone {
        if isFailing { return .red }
        if isActionRequired { return .amber }
        if isPending { return .blue }
        if isPassing {
            let value = conclusion?.uppercased()
            if value == "SKIPPED" || value == "NEUTRAL" {
                return .gray
            }
            return .green
        }
        return .gray
    }

    public var symbolName: String {
        if isFailing { return "xmark.circle.fill" }
        if isActionRequired { return "hand.raised.fill" }
        if isPending { return "clock.fill" }
        if conclusion?.uppercased() == "SKIPPED" { return "slash.circle" }
        if isPassing { return "checkmark.circle.fill" }
        return "circle"
    }

    public var stateLabel: String {
        if isActionRequired {
            return String(localized: "Awaiting Approval")
        }
        if isPending {
            if status.uppercased() == "QUEUED" {
                return String(localized: "Queued")
            }
            return String(localized: "Running")
        }
        switch conclusion?.uppercased() {
        case "SUCCESS": return String(localized: "Passed")
        case "FAILURE": return String(localized: "Failed")
        case "ERROR": return String(localized: "Error")
        case "TIMED_OUT": return String(localized: "Timed Out")
        case "CANCELLED": return String(localized: "Cancelled")
        case "SKIPPED": return String(localized: "Skipped")
        case "NEUTRAL": return String(localized: "Neutral")
        case "ACTION_REQUIRED": return String(localized: "Awaiting Approval")
        case "STARTUP_FAILURE": return String(localized: "Startup Failure")
        default: return String(localized: "Pending")
        }
    }
}

public enum MergeConflictState: String, Hashable, Sendable {
    case clean
    case resolvedLocally
    case conflicting
    case unknown

    public var shortLabel: String {
        switch self {
        case .clean: return String(localized: "No Conflicts")
        case .resolvedLocally: return String(localized: "Resolved")
        case .conflicting: return String(localized: "Conflict")
        case .unknown: return String(localized: "Checking")
        }
    }

    public var displayLabel: String {
        switch self {
        case .clean: return String(localized: "No Merge Conflicts")
        case .resolvedLocally: return String(localized: "Remote Conflict · Resolved Locally")
        case .conflicting: return String(localized: "Merge Conflict")
        case .unknown: return String(localized: "Mergeability Unknown")
        }
    }

    public var symbolName: String {
        switch self {
        case .clean: return "checkmark.circle.fill"
        case .resolvedLocally: return "checkmark.shield.fill"
        case .conflicting: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .clean: return .green
        case .resolvedLocally: return .amber
        case .conflicting: return .red
        case .unknown: return .gray
        }
    }
}

public struct RelatedPRRecord: Codable, Hashable, Identifiable, Sendable {
    public let number: Int
    public let title: String
    public let url: String
    public let state: String
    public let isDraft: Bool
    public let mergedAt: String?
    public let author: String?

    public var id: Int { number }

    enum CodingKeys: String, CodingKey {
        case number
        case title
        case url
        case state
        case isDraft = "is_draft"
        case mergedAt = "merged_at"
        case author
    }

    public init(
        number: Int,
        title: String,
        url: String,
        state: String,
        isDraft: Bool = false,
        mergedAt: String? = nil,
        author: String? = nil
    ) {
        self.number = number
        self.title = title
        self.url = url
        self.state = state.uppercased()
        self.isDraft = isDraft
        self.mergedAt = mergedAt
        self.author = author
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        number = try container.decode(Int.self, forKey: .number)
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        url = (try? container.decodeIfPresent(String.self, forKey: .url)) ?? ""
        state = ((try? container.decodeIfPresent(String.self, forKey: .state)) ?? "OPEN").uppercased()
        if let boolVal = try? container.decodeIfPresent(Bool.self, forKey: .isDraft) {
            isDraft = boolVal
        } else if let intVal = try? container.decodeIfPresent(Int.self, forKey: .isDraft) {
            isDraft = intVal != 0
        } else {
            isDraft = false
        }
        mergedAt = try? container.decodeIfPresent(String.self, forKey: .mergedAt)
        author = try? container.decodeIfPresent(String.self, forKey: .author)
    }

    public var isMerged: Bool {
        state == "MERGED"
    }

    public var isOpen: Bool {
        state == "OPEN"
    }

    public var isClosed: Bool {
        state == "CLOSED"
    }

    public var isBlocking: Bool {
        isOpen || isMerged
    }

    public var sortPriority: Int {
        if isMerged { return 0 }
        if isOpen && !isDraft { return 1 }
        if isOpen && isDraft { return 2 }
        return 3
    }

    public var stateBadgeLabel: String {
        if isMerged {
            return String(localized: "relatedPR.state.merged", defaultValue: "Merged")
        }
        if isOpen && isDraft {
            return String(localized: "relatedPR.state.draft", defaultValue: "Draft")
        }
        if isOpen {
            return String(localized: "relatedPR.state.open", defaultValue: "Open")
        }
        return String(localized: "relatedPR.state.closed", defaultValue: "Closed")
    }

    public var stateTone: K9StatusTone {
        if isMerged { return .purple }
        if isOpen && isDraft { return .gray }
        if isOpen { return .green }
        return .red
    }

    public var stateSymbolName: String {
        if isMerged { return "arrow.triangle.merge" }
        if isOpen && isDraft { return "doc.text" }
        if isOpen { return "arrow.triangle.pull" }
        return "xmark.circle"
    }

    public var compactRowPillLabel: String {
        let num = String(number)
        if isMerged {
            return String(localized: "PR #\(num) · Merged")
        }
        if isOpen && isDraft {
            return String(localized: "PR #\(num) · Draft")
        }
        if isOpen {
            return String(localized: "PR #\(num) · Open")
        }
        return String(localized: "PR #\(num) · Closed")
    }
}

private struct LossyDecodableItem<Element: Decodable>: Decodable {
    let value: Element?

    init(from decoder: Decoder) {
        value = try? Element(from: decoder)
    }
}

public struct TaskRecord: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let repoKey: String?
    public let kind: TaskKind
    public let number: Int
    public let title: String
    public let url: String
    public let author: String
    public let headSha: String?
    public let status: TaskStatus
    public let engine: String?
    public let worktreePath: String?
    public let branchName: String?
    public let rexSessionId: String?
    public let rexWindowId: String?
    public let rexSessionLabel: String?
    public let simulatorUdid: String?
    public let summary: String?
    public let reportPath: String?
    public let fixesJson: String?
    public let needsDeviceRaw: Int
    public let progressPercent: Int
    public let progressStep: String?
    public let liveActivity: String?
    public let screenshotCount: Int
    public let ciStatus: CIStatus?
    public let ciChecksJson: String?
    public let mergeable: String?
    public let mergeStateStatus: String?
    public let localMergeCleanRaw: Int?
    public let conflictFilesJson: String?
    public let autoMergeMethod: String?
    public let autoMergeSha: String?
    public let autoMergeCIWait: MergeCIWait?
    public let ciFixLoopActiveRaw: Int
    public let ciFixAttempt: Int
    public let ciFixMaxAttempts: Int
    public let ciFixWatchedSha: String?
    public let ciFixPushedAt: String?
    public let holdBy: String?
    public let holdReason: String?
    public let holdPreviousStatus: String?
    public let holdCommentCount: Int?
    public let linkedPrNumber: Int?
    public let fixedByPr: Int?
    public let linkedPrUrl: String?
    public let relatedPrsJson: String?
    public let commentsReadAt: String?
    public let latestCommentAt: String?
    public let latestCommentAuthor: String?
    public let unreadCommentCount: Int
    public let githubSyncedAt: String?
    public let acceptedHeadSha: String?
    public let archiveReason: String?
    public let archiveNote: String?
    public let evalStage: String?
    public let evalRecommendation: String?
    public let evalNeedsHandsOnTestRaw: Int
    public let evalHandsOnTestPlan: String?
    public let evalTestedAt: String?
    public let evalAutoPrRaw: Int
    public let baseBranch: String?
    public let headRefName: String?
    public let parentTaskId: String?
    public let stackId: String?
    public let stackOrder: Int?
    public let stackTotal: Int?
    public let reviewDecision: String?
    public let unresolvedThreadsCount: Int
    public let reviewThreadsJson: String?
    public let blockerTier: String?
    public let additions: Int?
    public let deletions: Int?
    public let changedFiles: Int?
    public let rebaseAttempts: Int
    public let autonomyLevel: String?
    public let existingFixRef: String?
    public let verifiedPatchId: String?
    public let verifiedHeadSha: String?
    public let verifierVerdict: String?
    public let verifierEngine: String?
    public let verifierSummary: String?
    public let requirementsJson: String?
    public let interrogateReportJson: String?
    public let decisionBriefJson: String?
    public let decisionAfterRun: String?
    public let decisionAfterRunStatus: TaskStatus?
    public let commentSlopJson: String?
    public let followupMessagesJson: String?
    public let issueBody: String?
    public let issueBriefJson: String?
    public let retryCount: Int
    public let maxRetries: Int
    public let lastRetryAt: String?
    public let lastError: String?
    public let createdAt: String
    public let updatedAt: String
    public let startedAt: String?
    public let finishedAt: String?
    public let fixes: [String]
    public let ciChecks: [CICheckItem]
    public let ciPassedCount: Int
    public let ciFailedCount: Int
    public let ciPendingCount: Int
    public let ciActionRequiredCount: Int
    public let conflictFiles: [String]
    public let relatedPRs: [RelatedPRRecord]
    public let reviewThreads: [ReviewThreadItem]
    public let requirements: [RequirementCheck]
    public let interrogateReport: InterrogateReport?
    public let decisionBriefing: DecisionBriefing?
    public let issueBrief: IssueBrief?
    public let commentSlopReport: CommentSlopReport?
    public let followupMessages: [FollowupMessage]
    public let updatedAtDate: Date?
    public let latestCommentAtDate: Date?
    public let githubSyncedAtDate: Date?
    public let runNeedsApproval: Bool
    public var repoLabelSuffix: String = ""
    public var repoPlatform: String = "ios"
    public var repoBaseBranch: String = "main"
    public var repoSlug: String = ""
    public var repoDeviceInstallCommand: String = ""
    public var repoPreviewCommand: String = ""
    public var projectId: String? = nil
    public var repoConfigured: Bool = true
    public var repoGitHubSync: Bool = true

    enum CodingKeys: String, CodingKey {
        case id
        case repoKey = "repo_key"
        case kind
        case number
        case title
        case url
        case author
        case headSha = "head_sha"
        case status
        case engine
        case worktreePath = "worktree_path"
        case branchName = "branch_name"
        case rexSessionId = "rex_session_id"
        case rexWindowId = "rex_window_id"
        case rexSessionLabel = "rex_session_label"
        case simulatorUdid = "simulator_udid"
        case summary
        case reportPath = "report_path"
        case fixesJson = "fixes_json"
        case needsDeviceRaw = "needs_device"
        case runNeedsApproval = "run_needs_approval"
        case progressPercent = "progress_percent"
        case progressStep = "progress_step"
        case liveActivity = "live_activity"
        case screenshotCount = "screenshot_count"
        case ciStatus = "ci_status"
        case ciChecksJson = "ci_checks_json"
        case mergeable
        case mergeStateStatus = "merge_state_status"
        case localMergeCleanRaw = "local_merge_clean"
        case conflictFilesJson = "conflict_files_json"
        case autoMergeMethod = "auto_merge_method"
        case autoMergeSha = "auto_merge_sha"
        case autoMergeCIWait = "auto_merge_ci_wait"
        case ciFixLoopActiveRaw = "ci_fix_loop_active"
        case ciFixAttempt = "ci_fix_attempt"
        case ciFixMaxAttempts = "ci_fix_max_attempts"
        case ciFixWatchedSha = "ci_fix_watched_sha"
        case ciFixPushedAt = "ci_fix_pushed_at"
        case holdBy = "hold_by"
        case holdReason = "hold_reason"
        case holdPreviousStatus = "hold_previous_status"
        case holdCommentCount = "hold_comment_count"
        case linkedPrNumber = "linked_pr_number"
        case fixedByPr = "fixed_by_pr"
        case linkedPrUrl = "linked_pr_url"
        case relatedPrsJson = "related_prs_json"
        case commentsReadAt = "comments_read_at"
        case latestCommentAt = "latest_comment_at"
        case latestCommentAuthor = "latest_comment_author"
        case unreadCommentCount = "unread_comment_count"
        case githubSyncedAt = "github_synced_at"
        case acceptedHeadSha = "accepted_head_sha"
        case archiveReason = "archive_reason"
        case archiveNote = "archive_note"
        case evalStage = "eval_stage"
        case evalRecommendation = "eval_recommendation"
        case evalNeedsHandsOnTestRaw = "eval_needs_hands_on_test"
        case evalHandsOnTestPlan = "eval_hands_on_test_plan"
        case evalTestedAt = "eval_tested_at"
        case evalAutoPrRaw = "eval_auto_pr"
        case baseBranch = "base_branch"
        case headRefName = "head_ref_name"
        case parentTaskId = "parent_task_id"
        case stackId = "stack_id"
        case stackOrder = "stack_order"
        case stackTotal = "stack_total"
        case reviewDecision = "review_decision"
        case unresolvedThreadsCount = "unresolved_threads_count"
        case reviewThreadsJson = "review_threads_json"
        case blockerTier = "blocker_tier"
        case additions
        case deletions
        case changedFiles = "changed_files"
        case rebaseAttempts = "rebase_attempts"
        case autonomyLevel = "autonomy_level"
        case existingFixRef = "existing_fix_ref"
        case verifiedPatchId = "verified_patch_id"
        case verifiedHeadSha = "verified_head_sha"
        case verifierVerdict = "verifier_verdict"
        case verifierEngine = "verifier_engine"
        case verifierSummary = "verifier_summary"
        case requirementsJson = "requirements_json"
        case interrogateReportJson = "interrogate_report_json"
        case decisionBriefJson = "decision_brief_json"
        case decisionAfterRun = "decision_after_run"
        case decisionAfterRunStatus = "decision_after_run_status"
        case commentSlopJson = "comment_slop_json"
        case followupMessagesJson = "followup_messages_json"
        case issueBody = "issue_body"
        case issueBriefJson = "issue_brief_json"
        case retryCount = "retry_count"
        case maxRetries = "max_retries"
        case lastRetryAt = "last_retry_at"
        case lastError = "last_error"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        repoKey = try? container.decodeIfPresent(String.self, forKey: .repoKey)
        kind = try container.decode(TaskKind.self, forKey: .kind)
        number = try container.decode(Int.self, forKey: .number)
        title = try container.decode(String.self, forKey: .title)
        url = try container.decode(String.self, forKey: .url)
        author = try container.decode(String.self, forKey: .author)
        headSha = try container.decodeIfPresent(String.self, forKey: .headSha)
        status = try container.decode(TaskStatus.self, forKey: .status)
        engine = try container.decodeIfPresent(String.self, forKey: .engine)
        worktreePath = try container.decodeIfPresent(String.self, forKey: .worktreePath)
        branchName = try container.decodeIfPresent(String.self, forKey: .branchName)
        rexSessionId = try container.decodeIfPresent(String.self, forKey: .rexSessionId)
        rexWindowId = try container.decodeIfPresent(String.self, forKey: .rexWindowId)
        rexSessionLabel = try container.decodeIfPresent(String.self, forKey: .rexSessionLabel)
        simulatorUdid = try container.decodeIfPresent(String.self, forKey: .simulatorUdid)
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        reportPath = try container.decodeIfPresent(String.self, forKey: .reportPath)
        fixesJson = try container.decodeIfPresent(String.self, forKey: .fixesJson)
        if let intVal = try? container.decode(Int.self, forKey: .needsDeviceRaw) {
            needsDeviceRaw = intVal
        } else if let boolVal = try? container.decode(Bool.self, forKey: .needsDeviceRaw) {
            needsDeviceRaw = boolVal ? 1 : 0
        } else {
            needsDeviceRaw = 0
        }
        progressPercent = (try? container.decodeIfPresent(Int.self, forKey: .progressPercent)) ?? 0
        progressStep = try container.decodeIfPresent(String.self, forKey: .progressStep)
        liveActivity = try container.decodeIfPresent(String.self, forKey: .liveActivity)
        screenshotCount = (try? container.decodeIfPresent(Int.self, forKey: .screenshotCount)) ?? 0
        ciStatus = try? container.decodeIfPresent(CIStatus.self, forKey: .ciStatus)
        ciChecksJson = try container.decodeIfPresent(String.self, forKey: .ciChecksJson)
        mergeable = try container.decodeIfPresent(String.self, forKey: .mergeable)
        mergeStateStatus = try container.decodeIfPresent(String.self, forKey: .mergeStateStatus)
        if let intVal = try? container.decodeIfPresent(Int.self, forKey: .localMergeCleanRaw) {
            localMergeCleanRaw = intVal
        } else if let boolVal = try? container.decodeIfPresent(Bool.self, forKey: .localMergeCleanRaw) {
            localMergeCleanRaw = boolVal ? 1 : 0
        } else {
            localMergeCleanRaw = nil
        }
        conflictFilesJson = try container.decodeIfPresent(String.self, forKey: .conflictFilesJson)
        autoMergeMethod = try container.decodeIfPresent(String.self, forKey: .autoMergeMethod)
        autoMergeSha = try container.decodeIfPresent(String.self, forKey: .autoMergeSha)
        autoMergeCIWait = try container.decodeIfPresent(MergeCIWait.self, forKey: .autoMergeCIWait)
        if let intVal = try? container.decodeIfPresent(Int.self, forKey: .ciFixLoopActiveRaw) {
            ciFixLoopActiveRaw = intVal
        } else if let boolVal = try? container.decodeIfPresent(Bool.self, forKey: .ciFixLoopActiveRaw) {
            ciFixLoopActiveRaw = boolVal ? 1 : 0
        } else {
            ciFixLoopActiveRaw = 0
        }
        ciFixAttempt = (try? container.decodeIfPresent(Int.self, forKey: .ciFixAttempt)) ?? 0
        ciFixMaxAttempts = (try? container.decodeIfPresent(Int.self, forKey: .ciFixMaxAttempts)) ?? 5
        ciFixWatchedSha = try container.decodeIfPresent(String.self, forKey: .ciFixWatchedSha)
        ciFixPushedAt = try container.decodeIfPresent(String.self, forKey: .ciFixPushedAt)
        holdBy = try container.decodeIfPresent(String.self, forKey: .holdBy)
        holdReason = try container.decodeIfPresent(String.self, forKey: .holdReason)
        holdPreviousStatus = try container.decodeIfPresent(String.self, forKey: .holdPreviousStatus)
        holdCommentCount = try? container.decodeIfPresent(Int.self, forKey: .holdCommentCount)
        linkedPrNumber = try? container.decodeIfPresent(Int.self, forKey: .linkedPrNumber)
        fixedByPr = try? container.decodeIfPresent(Int.self, forKey: .fixedByPr)
        linkedPrUrl = try container.decodeIfPresent(String.self, forKey: .linkedPrUrl)
        relatedPrsJson = try? container.decodeIfPresent(String.self, forKey: .relatedPrsJson)
        commentsReadAt = try? container.decodeIfPresent(String.self, forKey: .commentsReadAt)
        latestCommentAt = try? container.decodeIfPresent(String.self, forKey: .latestCommentAt)
        latestCommentAuthor = try? container.decodeIfPresent(String.self, forKey: .latestCommentAuthor)
        unreadCommentCount = (try? container.decodeIfPresent(Int.self, forKey: .unreadCommentCount)) ?? 0
        githubSyncedAt = try? container.decodeIfPresent(String.self, forKey: .githubSyncedAt)
        acceptedHeadSha = try? container.decodeIfPresent(String.self, forKey: .acceptedHeadSha)
        archiveReason = try container.decodeIfPresent(String.self, forKey: .archiveReason)
        archiveNote = try? container.decodeIfPresent(String.self, forKey: .archiveNote)
        evalStage = try? container.decodeIfPresent(String.self, forKey: .evalStage)
        evalRecommendation = try? container.decodeIfPresent(String.self, forKey: .evalRecommendation)
        if let intVal = try? container.decodeIfPresent(Int.self, forKey: .evalNeedsHandsOnTestRaw) {
            evalNeedsHandsOnTestRaw = intVal
        } else if let boolVal = try? container.decodeIfPresent(Bool.self, forKey: .evalNeedsHandsOnTestRaw) {
            evalNeedsHandsOnTestRaw = boolVal ? 1 : 0
        } else {
            evalNeedsHandsOnTestRaw = 0
        }
        evalHandsOnTestPlan = try? container.decodeIfPresent(String.self, forKey: .evalHandsOnTestPlan)
        evalTestedAt = try? container.decodeIfPresent(String.self, forKey: .evalTestedAt)
        if let intVal = try? container.decodeIfPresent(Int.self, forKey: .evalAutoPrRaw) {
            evalAutoPrRaw = intVal
        } else if let boolVal = try? container.decodeIfPresent(Bool.self, forKey: .evalAutoPrRaw) {
            evalAutoPrRaw = boolVal ? 1 : 0
        } else {
            evalAutoPrRaw = 0
        }
        baseBranch = try container.decodeIfPresent(String.self, forKey: .baseBranch)
        headRefName = try container.decodeIfPresent(String.self, forKey: .headRefName)
        parentTaskId = try container.decodeIfPresent(String.self, forKey: .parentTaskId)
        stackId = try container.decodeIfPresent(String.self, forKey: .stackId)
        stackOrder = try? container.decodeIfPresent(Int.self, forKey: .stackOrder)
        stackTotal = try? container.decodeIfPresent(Int.self, forKey: .stackTotal)
        additions = try? container.decodeIfPresent(Int.self, forKey: .additions)
        deletions = try? container.decodeIfPresent(Int.self, forKey: .deletions)
        changedFiles = try? container.decodeIfPresent(Int.self, forKey: .changedFiles)
        reviewDecision = try container.decodeIfPresent(String.self, forKey: .reviewDecision)
        unresolvedThreadsCount = (try? container.decodeIfPresent(Int.self, forKey: .unresolvedThreadsCount)) ?? 0
        reviewThreadsJson = try container.decodeIfPresent(String.self, forKey: .reviewThreadsJson)
        blockerTier = try container.decodeIfPresent(String.self, forKey: .blockerTier)
        rebaseAttempts = (try? container.decodeIfPresent(Int.self, forKey: .rebaseAttempts)) ?? 0
        autonomyLevel = try container.decodeIfPresent(String.self, forKey: .autonomyLevel)
        existingFixRef = try container.decodeIfPresent(String.self, forKey: .existingFixRef)
        verifiedPatchId = try container.decodeIfPresent(String.self, forKey: .verifiedPatchId)
        verifiedHeadSha = try container.decodeIfPresent(String.self, forKey: .verifiedHeadSha)
        verifierVerdict = try container.decodeIfPresent(String.self, forKey: .verifierVerdict)
        verifierEngine = try container.decodeIfPresent(String.self, forKey: .verifierEngine)
        verifierSummary = try container.decodeIfPresent(String.self, forKey: .verifierSummary)
        requirementsJson = try container.decodeIfPresent(String.self, forKey: .requirementsJson)
        interrogateReportJson = try container.decodeIfPresent(String.self, forKey: .interrogateReportJson)
        decisionBriefJson = try container.decodeIfPresent(String.self, forKey: .decisionBriefJson)
        decisionAfterRun = try? container.decodeIfPresent(String.self, forKey: .decisionAfterRun)
        decisionAfterRunStatus = try? container.decodeIfPresent(TaskStatus.self, forKey: .decisionAfterRunStatus)
        commentSlopJson = try container.decodeIfPresent(String.self, forKey: .commentSlopJson)
        followupMessagesJson = try container.decodeIfPresent(String.self, forKey: .followupMessagesJson)
        issueBody = try? container.decodeIfPresent(String.self, forKey: .issueBody)
        issueBriefJson = try? container.decodeIfPresent(String.self, forKey: .issueBriefJson)
        runNeedsApproval = (try? container.decodeIfPresent(Bool.self, forKey: .runNeedsApproval)) ?? false
        retryCount = (try? container.decodeIfPresent(Int.self, forKey: .retryCount)) ?? 0
        maxRetries = (try? container.decodeIfPresent(Int.self, forKey: .maxRetries)) ?? 3
        lastRetryAt = try container.decodeIfPresent(String.self, forKey: .lastRetryAt)
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        startedAt = try container.decodeIfPresent(String.self, forKey: .startedAt)
        finishedAt = try container.decodeIfPresent(String.self, forKey: .finishedAt)
        let needsJsonDecode = fixesJson != nil
            || ciChecksJson != nil
            || conflictFilesJson != nil
            || relatedPrsJson != nil
            || reviewThreadsJson != nil
            || requirementsJson != nil
            || interrogateReportJson != nil
            || decisionBriefJson != nil
            || issueBriefJson != nil
            || commentSlopJson != nil
            || followupMessagesJson != nil
        let jsonDecoder = needsJsonDecode ? JSONDecoder() : nil
        if let jsonDecoder, let fixesJson, let data = fixesJson.data(using: .utf8),
           let list = try? jsonDecoder.decode([String].self, from: data) {
            fixes = list
        } else {
            fixes = []
        }
        if let jsonDecoder, let ciChecksJson, let data = ciChecksJson.data(using: .utf8),
           let list = try? jsonDecoder.decode([CICheckItem].self, from: data) {
            ciChecks = list
        } else {
            ciChecks = []
        }
        var passed = 0
        var failed = 0
        var pending = 0
        var actionRequired = 0
        for check in ciChecks {
            if check.isPassing { passed += 1 }
            if check.isFailing { failed += 1 }
            if check.isPending { pending += 1 }
            if check.isActionRequired { actionRequired += 1 }
        }
        ciPassedCount = passed
        ciFailedCount = failed
        ciPendingCount = pending
        ciActionRequiredCount = actionRequired
        if let jsonDecoder, let conflictFilesJson, let data = conflictFilesJson.data(using: .utf8),
           let list = try? jsonDecoder.decode([String].self, from: data) {
            conflictFiles = list
        } else {
            conflictFiles = []
        }
        if let jsonDecoder, let relatedPrsJson, let data = relatedPrsJson.data(using: .utf8),
           let wrapped = try? jsonDecoder.decode([LossyDecodableItem<RelatedPRRecord>].self, from: data) {
            relatedPRs = wrapped.compactMap(\.value)
        } else {
            relatedPRs = []
        }
        if let jsonDecoder, let reviewThreadsJson, let data = reviewThreadsJson.data(using: .utf8),
           let list = try? jsonDecoder.decode([ReviewThreadItem].self, from: data) {
            reviewThreads = list
        } else {
            reviewThreads = []
        }
        if let jsonDecoder, let requirementsJson, let data = requirementsJson.data(using: .utf8),
           let list = try? jsonDecoder.decode([RequirementCheck].self, from: data) {
            requirements = list
        } else {
            requirements = []
        }
        if let jsonDecoder, let interrogateReportJson, let data = interrogateReportJson.data(using: .utf8) {
            interrogateReport = try? jsonDecoder.decode(InterrogateReport.self, from: data)
        } else {
            interrogateReport = nil
        }
        if let jsonDecoder, let decisionBriefJson, let data = decisionBriefJson.data(using: .utf8) {
            decisionBriefing = try? jsonDecoder.decode(DecisionBriefing.self, from: data)
        } else {
            decisionBriefing = nil
        }
        if let jsonDecoder, let issueBriefJson, let data = issueBriefJson.data(using: .utf8),
           let brief = try? jsonDecoder.decode(IssueBrief.self, from: data), !brief.isEmpty {
            issueBrief = brief
        } else {
            issueBrief = nil
        }
        if let jsonDecoder, let commentSlopJson, let data = commentSlopJson.data(using: .utf8) {
            commentSlopReport = try? jsonDecoder.decode(CommentSlopReport.self, from: data)
        } else {
            commentSlopReport = nil
        }
        if let jsonDecoder, let followupMessagesJson, let data = followupMessagesJson.data(using: .utf8),
           let list = try? jsonDecoder.decode([FollowupMessage].self, from: data) {
            followupMessages = list
        } else {
            followupMessages = []
        }
        updatedAtDate = K9Formatter.parseISO(updatedAt)
        latestCommentAtDate = K9Formatter.parseISO(latestCommentAt)
        githubSyncedAtDate = K9Formatter.parseISO(githubSyncedAt)
    }

    public var needsDevice: Bool {
        needsDeviceRaw != 0
    }

    public var hasUnreadComments: Bool {
        unreadCommentCount > 0 && status != .archived
    }

    public var isPR: Bool {
        kind == .pr
    }

    public var isLocal: Bool {
        kind == .local
    }

    public var isFeatureEval: Bool {
        kind == .featureEval
    }

    public var isIssue: Bool {
        kind.isIssue
    }

    public var hasGitHubItem: Bool {
        !isLocal && number > 0 && !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var evalStageEnum: FeatureEvalStage? {
        evalStage.flatMap(FeatureEvalStage.init(rawValue:))
    }

    public var evalRecommendationEnum: FeatureEvalRecommendation? {
        evalRecommendation.flatMap(FeatureEvalRecommendation.init(rawValue:))
    }

    public var evalNeedsHandsOnTest: Bool {
        evalNeedsHandsOnTestRaw != 0
    }

    public var evalAutoPr: Bool {
        evalAutoPrRaw != 0
    }

    public var isRejected: Bool {
        status == .archived && archiveReason == "rejected"
    }

    public var isMergedLocally: Bool {
        status == .archived && archiveReason == "merged_local"
    }

    public var isMerged: Bool {
        status == .archived && archiveReason.map(Self.mergedArchiveReasons.contains) == true
    }

    public var resolvedArchiveReasonText: String? {
        if let note = archiveNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return note
        }
        if isMergedLocally {
            return String(localized: "Merged Locally")
        }
        if let reason = archiveReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !reason.isEmpty,
           !Self.internalArchiveReasons.contains(reason)
        {
            return reason
        }
        if let summaryText = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summaryText.isEmpty {
            return summaryText
        }
        return nil
    }

    private static let mergedArchiveReasons: Set<String> = [
        "merged_local",
        "merged_k9",
        "auto_merged_k9",
        "external_merged",
        "pr_merged",
        "linked_pr_merged"
    ]

    private static let internalArchiveReasons: Set<String> = mergedArchiveReasons.union([
        "manual",
        "skipped",
        "rejected",
        "handed_to_pr",
        "closed_k9",
        "external_closed",
        "pr_closed",
        "issue_closed"
    ])

    public var baseTaskId: String {
        id.split(separator: "@", maxSplits: 1).first.map(String.init) ?? id
    }

    public var isCIFixLoopActive: Bool {
        ciFixLoopActiveRaw != 0
    }

    public var requiredCIChecks: [CICheckItem] {
        ciChecks.filter { $0.isRequired == true }
    }

    public var hasRequiredCI: Bool {
        ciChecks.contains { $0.isRequired != nil }
    }

    public var hasNoCIChecks: Bool {
        (ciStatus ?? CIStatus.none) == CIStatus.none && ciChecks.isEmpty
    }

    public func mergeGateStatus(ciWait: MergeCIWait) -> CIStatus? {
        guard ciWait == .required, hasRequiredCI else { return ciStatus }
        let checks = requiredCIChecks
        if checks.contains(where: \.isFailing) { return .failing }
        if checks.contains(where: \.isActionRequired) { return .actionRequired }
        return !checks.isEmpty && checks.allSatisfy(\.isPassing) ? .passing : .pending
    }

    public func mergesAtOnce(ciWait: MergeCIWait, pushFixes: Bool) -> Bool {
        if ciWait == .nothing { return true }
        let mergeState = mergeStateStatus?.uppercased()
        return !pushFixes
            && mergeState != "BEHIND"
            && mergeState != "BLOCKED"
            && mergeGateStatus(ciWait: ciWait) == .passing
    }

    public var ciFixShortSha: String? {
        guard let sha = ciFixWatchedSha, !sha.isEmpty else { return nil }
        return String(sha.prefix(7))
    }

    public var isWaitingOnCIFixLoopChecks: Bool {
        isPR
            && isCIFixLoopActive
            && !(ciFixWatchedSha ?? "").isEmpty
            && !status.isRunningLike
            && status != .archived
            && status != .onHold
            && status != .failed
            && status != .stalled
    }

    public var blockerTierEnum: BlockerTier? {
        blockerTier.flatMap(BlockerTier.init(rawValue:))
    }

    public var autonomyLevelEnum: AutonomyLevel? {
        autonomyLevel.flatMap(AutonomyLevel.init(rawValue:))
    }

    public var verifierVerdictEnum: VerifierVerdict? {
        verifierVerdict.flatMap(VerifierVerdict.init(rawValue:))
    }

    public var reviewDecisionEnum: ReviewDecision? {
        reviewDecision.flatMap(ReviewDecision.init(rawValue:))
    }

    public var pausedProjectNotice: String? {
        guard status == .queued, let match = progressStep?.wholeMatch(of: #/Waiting: project (.+) is paused/#) else { return nil }
        return String(localized: "Waiting: project \(String(match.1)) is paused")
    }

    public var pendingDecisionAfterRun: String? {
        guard isPR, let text = decisionAfterRun?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    public var isParkedForDecisionAfterRun: Bool {
        status == .needsDecision
            && decisionAfterRunStatus != nil
            && (!isPR || (acceptedHeadSha != nil && acceptedHeadSha == headSha))
    }

    public var openRequirements: [RequirementCheck] {
        guard isParkedForDecisionAfterRun, let verdict = verifierVerdictEnum, verdict != .fail else { return [] }
        return requirements.filter(\.isOpenGap)
    }

    public var parkedReasons: [String] {
        guard isParkedForDecisionAfterRun else { return [] }
        return openRequirements.map(\.text) + [pendingDecisionAfterRun].compactMap { $0 }
    }

    public var isFixedByMergedPR: Bool {
        status == .needsInfo && fixedByPr != nil
    }

    public var decisionReason: String? {
        let reasons = parkedReasons
        if !reasons.isEmpty {
            return reasons.joined(separator: "\n")
        }
        guard let text = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        let prefix = "Needs decision: "
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    public var showsQualityGates: Bool {
        (isPR || isLocal) && status != .archived
    }

    public var qualityGateConcern: QualityGateConcern? {
        guard showsQualityGates else { return nil }
        if verifierVerdictEnum == .fail {
            return .verifierFailed
        }
        if let slop = commentSlopReport, !slop.passed || slop.mustKillCount > 0 {
            return .commentCleanup
        }
        if let report = interrogateReport, !report.isOutdated, !report.findings.isEmpty {
            return .reviewFindings
        }
        return nil
    }

    public func effectiveVerdict(for card: DecisionCard, conflictState: MergeConflictState) -> EffectiveVerdict {
        if isParkedForDecisionAfterRun {
            return EffectiveVerdict(DecisionVerdict.needsReview)
        }
        if card.verdict == .close || status == .closeRecommended || status == .securityBlocked {
            return EffectiveVerdict(card.verdict)
        }
        if isPR && conflictState == .conflicting {
            return EffectiveVerdict(
                displayLabel: String(localized: "Resolve Conflicts First"),
                tone: .red,
                symbolName: "exclamationmark.triangle.fill"
            )
        }
        if isPR && ciStatus == .failing && card.verdict.recommendsMerge {
            return EffectiveVerdict(
                displayLabel: String(localized: "CI Failing · Check Before Merge"),
                tone: .red,
                symbolName: "xmark.circle.fill"
            )
        }
        if card.verdict.recommendsMerge, let concern = qualityGateConcern {
            return EffectiveVerdict(
                displayLabel: concern.verdictLabel,
                tone: concern.tone,
                symbolName: concern.symbolName
            )
        }
        return EffectiveVerdict(card.verdict)
    }

    public var isIOSRepo: Bool { repoPlatform == "ios" }
    public var isWebRepo: Bool { repoPlatform == "web" }
    public var capturesScreenshots: Bool { isIOSRepo || isWebRepo }

    public var effectiveBaseBranch: String {
        if let baseBranch, !baseBranch.isEmpty {
            return baseBranch
        }
        return repoBaseBranch
    }

    public var baseRef: String { "origin/\(effectiveBaseBranch)" }

    func stamped(repo: RepoSummary?) -> TaskRecord {
        var copy = self
        copy.repoLabelSuffix = repo?.labelSuffix ?? ""
        copy.repoPlatform = repo?.platform ?? "ios"
        copy.repoBaseBranch = repo?.baseBranch ?? "main"
        copy.repoSlug = repo?.repo ?? ""
        copy.repoDeviceInstallCommand = repo?.deviceInstallCommand ?? ""
        copy.repoPreviewCommand = repo?.previewCommand ?? ""
        copy.projectId = repo?.projectId
        copy.repoConfigured = repo != nil
        copy.repoGitHubSync = repo?.githubSync ?? true
        return copy
    }

    public var isStacked: Bool {
        if let total = stackTotal, total > 1 {
            return true
        }
        guard let base = baseBranch, !base.isEmpty else {
            return false
        }
        if projectId != nil {
            return base != repoBaseBranch
        }
        return base != "main" && base != "master"
    }

    public var stackPositionLabel: String? {
        guard let order = stackOrder, let total = stackTotal, total > 1 else { return nil }
        return "\(String(order))/\(String(total))"
    }

    public var isVerdictRetainedViaPatchId: Bool {
        guard verifierVerdictEnum != nil,
              let patchId = verifiedPatchId, !patchId.isEmpty,
              let verifiedSha = verifiedHeadSha, !verifiedSha.isEmpty,
              let currentSha = headSha, !currentSha.isEmpty
        else {
            return false
        }
        return verifiedSha != currentSha
    }

    public var displayNumber: String {
        if isLocal {
            if let branch = branchName, !branch.isEmpty {
                return branch
            }
            return id
        }
        if isFeatureEval && number <= 0 {
            return baseTaskId
        }
        return "#\(String(number))"
    }

    public var displayBadgeTag: String {
        if isLocal {
            if let branch = branchName, !branch.isEmpty {
                return "LOCAL · \(branch)"
            }
            return "LOCAL · \(id)"
        }
        if isFeatureEval {
            if number > 0 {
                return "EVAL #\(String(number))" + repoLabelSuffix
            }
            return "EVAL · \(baseTaskId)" + repoLabelSuffix
        }
        return (isPR ? "PR #\(String(number))" : "Issue #\(String(number))") + repoLabelSuffix
    }

    public var displayTagWithoutRepo: String {
        displayTag.hasSuffix(repoLabelSuffix) ? String(displayTag.dropLast(repoLabelSuffix.count)) : displayTag
    }

    public var displayTag: String {
        if isLocal {
            if let branch = branchName, !branch.isEmpty {
                return "\(kind.shortLabel) · \(branch)"
            }
            return "\(kind.shortLabel) · \(id)"
        }
        if isFeatureEval {
            if number > 0 {
                return "\(kind.shortLabel) #\(String(number))" + repoLabelSuffix
            }
            return "\(kind.shortLabel) · \(baseTaskId)" + repoLabelSuffix
        }
        return displayBadgeTag
    }

    public var shortSha: String? {
        guard let headSha, !headSha.isEmpty else { return nil }
        return String(headSha.prefix(7))
    }

    public var localMergeClean: Bool? {
        localMergeCleanRaw.map { $0 != 0 }
    }

    public var isAutoMergeArmed: Bool {
        guard status != .archived, let autoMergeMethod else { return false }
        return !autoMergeMethod.isEmpty
    }

    public var autoMergeMethodEnum: PRMergeMethod? {
        autoMergeMethod.flatMap(PRMergeMethod.init(rawValue:))
    }

    public var isWaitingForAutoMerge: Bool {
        isPR
            && isAutoMergeArmed
            && !status.isRunningLike
            && status != .onHold
            && status != .failed
            && status != .stalled
    }

    public var effectiveStatusDisplayLabel: String {
        effectiveStatusDisplayLabel(hasAheadCommits: false)
    }

    public func effectiveStatusDisplayLabel(hasAheadCommits: Bool) -> String {
        if isRejected {
            return String(localized: "Rejected")
        }
        if isMerged {
            return isMergedLocally ? String(localized: "Merged Locally") : String(localized: "Merged")
        }
        if isFeatureEval, let stage = evalStageEnum {
            if status == .running {
                return stage.displayLabel
            }
            if status == .needsReview && stage == .reviewed {
                return stage.displayLabel
            }
        }
        if status.isRunningLike {
            return status.displayLabel
        }
        if isWaitingForAutoMerge {
            return String(localized: "Auto-Merge")
        }
        if isWaitingOnCIFixLoopChecks {
            return mergeConflictState() == .conflicting
                ? String(localized: "Conflict Fix")
                : String(localized: "CI Auto-Fix")
        }
        if isPR && status == .tookOverAndFixed {
            if hasAheadCommits || mergeConflictState() == .resolvedLocally {
                return String(localized: "Fixed (Unpushed)")
            }
            return TaskStatus.readyToMerge.displayLabel
        }
        if isFixedByMergedPR {
            return String(localized: "Fix Merged")
        }
        return status.displayLabel
    }

    public var effectiveStatusSymbolName: String {
        effectiveStatusSymbolName(hasAheadCommits: false)
    }

    public func effectiveStatusSymbolName(hasAheadCommits: Bool) -> String {
        if isRejected {
            return "xmark.circle"
        }
        if isMerged {
            return "arrow.triangle.merge"
        }
        if isFeatureEval, let stage = evalStageEnum {
            if status == .running {
                return stage.symbolName
            }
            if status == .needsReview && stage == .reviewed {
                return stage.symbolName
            }
        }
        if status.isRunningLike {
            return status.symbolName
        }
        if isWaitingForAutoMerge {
            return "clock.badge.checkmark"
        }
        if isWaitingOnCIFixLoopChecks {
            return "wrench.and.screwdriver.fill"
        }
        if isPR && status == .tookOverAndFixed {
            if hasAheadCommits || mergeConflictState() == .resolvedLocally {
                return "arrow.up.circle.fill"
            }
            return TaskStatus.readyToMerge.symbolName
        }
        if isFixedByMergedPR {
            return "arrow.triangle.merge"
        }
        return status.symbolName
    }

    public var effectiveStatusTone: K9StatusTone {
        effectiveStatusTone(hasAheadCommits: false)
    }

    public func effectiveStatusTone(hasAheadCommits: Bool) -> K9StatusTone {
        if isRejected {
            return .red
        }
        if isMerged {
            return .purple
        }
        if isFeatureEval, let stage = evalStageEnum {
            if status == .running {
                return stage.tone
            }
            if status == .needsReview && stage == .reviewed {
                return stage.tone
            }
        }
        if status.isRunningLike {
            return status.tone
        }
        if isWaitingForAutoMerge {
            return .blue
        }
        if isWaitingOnCIFixLoopChecks {
            return .blue
        }
        if isPR && status == .tookOverAndFixed {
            if hasAheadCommits || mergeConflictState() == .resolvedLocally {
                return .green
            }
            return TaskStatus.readyToMerge.tone
        }
        return status.tone
    }

    public func mergeConflictState(diffSummary: WorktreeDiffSummary? = nil) -> MergeConflictState {
        let remoteConflicting = mergeable == "CONFLICTING" || mergeStateStatus == "DIRTY"
        let hasLocalResolution =
            status == .tookOverAndFixed
            || !fixes.isEmpty
            || (diffSummary?.hasAheadCommits == true)

        if localMergeClean == false {
            return .conflicting
        }
        if remoteConflicting {
            if hasLocalResolution && localMergeClean == true {
                return .resolvedLocally
            }
            return .conflicting
        }
        if localMergeClean == true || mergeable == "MERGEABLE" {
            return .clean
        }
        return .unknown
    }

    public func isResolvingConflicts(openRuns: [OpenRun] = [], diffSummary: WorktreeDiffSummary? = nil) -> Bool {
        isPR && (openRuns.contains(where: \.isResolveConflicts) || mergeConflictState(diffSummary: diffSummary) == .conflicting)
    }

    public var canApproveToRex: Bool {
        status == .needsDecision || status == .onHold || status == .tracking
    }

    public var isAIHeld: Bool {
        holdBy == "ai"
    }

    public var isRunningInRex: Bool {
        status == .running || status == .awaitingInput
    }

    public var canOpenInRex: Bool {
        rexSessionId != nil || (worktreePath != nil && !(worktreePath?.isEmpty ?? true))
    }

    public var rexDisplayTabLabel: String {
        if let rexSessionLabel, !rexSessionLabel.isEmpty {
            return rexSessionLabel
        }
        return displayTag
    }

    public var isHandedToPR: Bool {
        !isPR && status == .archived && archiveReason == "handed_to_pr" && linkedPrNumber != nil
    }

    public var hasCompetingPR: Bool {
        (isIssue || isFeatureEval) && status != .archived && linkedPrNumber != nil
    }

    public var blockingRelatedPRs: [RelatedPRRecord] {
        relatedPRs.filter { $0.state == "OPEN" || $0.state == "MERGED" }
    }

    public var hasBlockingRelatedPR: Bool {
        !blockingRelatedPRs.isEmpty || linkedPrNumber != nil
    }

    public var sortedRelatedPRs: [RelatedPRRecord] {
        relatedPRs.sorted { lhs, rhs in
            if lhs.sortPriority != rhs.sortPriority {
                return lhs.sortPriority < rhs.sortPriority
            }
            return lhs.number > rhs.number
        }
    }

    public var primaryRelatedPR: RelatedPRRecord? {
        sortedRelatedPRs.first
    }

    public var isFinishedForDecisionCard: Bool {
        !(status == .running || status == .queued || status == .triaging || status == .awaitingInput)
    }

    public var awaitsHeadApproval: Bool {
        isPR
            && (status == .needsDecision || status == .closeRecommended || status == .securityBlocked)
            && (acceptedHeadSha == nil || acceptedHeadSha != headSha)
    }

    public var clampedProgress: Int {
        min(100, max(0, progressPercent))
    }

    public var workbenchStatusText: String {
        if isMerged {
            return String(localized: "Merged")
        }
        if status == .running, clampedProgress > 0 {
            return "\(status.displayLabel) \(clampedProgress)%"
        }
        if isFixedByMergedPR {
            return String(localized: "Fix Merged")
        }
        return status.displayLabel
    }

    public var workbenchStatusTone: K9StatusTone {
        isMerged ? .purple : status.tone
    }

    public var workbenchStatusSymbolName: String {
        isMerged ? "arrow.triangle.merge" : status.symbolName
    }

    public var relativeUpdatedAge: String {
        K9Formatter.formatAge(updatedAtDate)
    }
}

public enum DraftKind: String, Codable, CaseIterable, Hashable, Sendable {
    case comment = "comment"
    case close = "close"
    case merge = "merge"

    public var displayLabel: String {
        switch self {
        case .comment: return String(localized: "Comment")
        case .close: return String(localized: "Close")
        case .merge: return String(localized: "turn.merge", defaultValue: "Merge")
        }
    }
}

public enum DraftStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case pending = "pending"
    case approved = "approved"
    case dismissed = "dismissed"

    public var displayLabel: String {
        switch self {
        case .pending: return String(localized: "Pending Approval")
        case .approved: return String(localized: "Published")
        case .dismissed: return String(localized: "Dismissed")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .pending: return .amber
        case .approved: return .green
        case .dismissed: return .gray
        }
    }

    public var symbolName: String {
        switch self {
        case .pending: return "clock"
        case .approved: return "checkmark.circle.fill"
        case .dismissed: return "xmark.circle"
        }
    }
}

public enum DraftTargetType: String, Codable, CaseIterable, Hashable, Sendable {
    case pr = "pr"
    case issue = "issue"
}

public struct DraftRecord: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let taskId: String
    public let targetType: DraftTargetType
    public let targetNumber: Int
    public let kind: DraftKind
    public let body: String
    public let status: DraftStatus
    public let createdAt: String
    public let resolvedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case taskId = "task_id"
        case targetType = "target_type"
        case targetNumber = "target_number"
        case kind
        case body
        case status
        case createdAt = "created_at"
        case resolvedAt = "resolved_at"
    }

    public var relativeCreatedAge: String {
        K9Formatter.formatAge(createdAt)
    }

    public var targetLabel: String {
        "\(targetType == .pr ? "PR" : "Issue") #\(targetNumber)"
    }
}

public struct SimulatorLease: Codable, Identifiable, Hashable, Sendable {
    public let udid: String
    public let name: String
    public let taskId: String?
    public let leasedAt: String?
    public let booted: Bool?

    public var id: String { udid }
    public var isBusy: Bool { taskId != nil }

    public var displayLabel: String {
        if isBusy {
            return String(localized: "simulator.inUse", defaultValue: "In Use")
        }
        guard let booted else {
            return String(localized: "Unknown")
        }
        return booted
            ? String(localized: "Booted")
            : String(localized: "simulator.off", defaultValue: "Off")
    }

    public var tone: K9StatusTone {
        if isBusy {
            return .blue
        }
        return booted == true ? .green : .gray
    }

    enum CodingKeys: String, CodingKey {
        case udid
        case name
        case taskId = "task_id"
        case leasedAt = "leased_at"
        case booted
    }
}

public struct WebPreview: Codable, Identifiable, Hashable, Sendable {
    public let taskId: String
    public let port: Int
    public let pid: Int?
    public let status: String
    public let command: String?
    public let error: String?
    public let startedAt: String?
    public let url: String
    public let logPath: String
    public let logTail: String?

    public var id: String { taskId }
    public var isRunning: Bool { status == "running" }
    public var isStarting: Bool { status == "starting" }
    public var isActive: Bool { isRunning || isStarting }
    public var isFailed: Bool { status == "failed" }

    public var displayLabel: String {
        if isRunning {
            return String(localized: "Running")
        }
        if isStarting {
            return String(localized: "Starting")
        }
        return isFailed ? String(localized: "Errored") : String(localized: "Stopped")
    }

    public var tone: K9StatusTone {
        if isRunning {
            return .green
        }
        if isStarting {
            return .blue
        }
        return isFailed ? .red : .gray
    }

    public var symbolName: String {
        if isRunning {
            return "globe"
        }
        if isStarting {
            return "clock"
        }
        return isFailed ? "xmark.circle.fill" : "stop.fill"
    }

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case port
        case pid
        case status
        case command
        case error
        case startedAt = "started_at"
        case url
        case logPath = "log_path"
        case logTail = "log_tail"
    }
}

public struct RexWindowInfo: Codable, Identifiable, Hashable, Sendable {
    public let windowId: String
    public let label: String
    public let focusedBlockId: String?

    public var id: String { windowId }

    enum CodingKeys: String, CodingKey {
        case windowId = "window_id"
        case label
        case focusedBlockId = "focused_block_id"
    }
}

public struct RexSessionInfo: Codable, Identifiable, Hashable, Sendable {
    public let sessionId: String
    public let label: String
    public let activeWindowId: String?
    public let windows: [RexWindowInfo]?

    public var id: String { sessionId }
    public var windowList: [RexWindowInfo] { windows ?? [] }
    var tabIds: [String] {
        windowList.map { K9TerminalTabKind.rexTabId(sessionId: sessionId, windowId: $0.windowId) }
    }

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case label
        case activeWindowId = "active_window_id"
        case windows
    }

    func removingTabs(_ closedTabIds: Set<String>) -> RexSessionInfo {
        RexSessionInfo(
            sessionId: sessionId,
            label: label,
            activeWindowId: activeWindowId,
            windows: windows?.filter {
                !closedTabIds.contains(K9TerminalTabKind.rexTabId(sessionId: sessionId, windowId: $0.windowId))
            }
        )
    }

    func mergingWindows(_ extraWindows: [RexWindowInfo], activeWindowId: String? = nil) -> RexSessionInfo {
        var merged = windowList
        var existingIds = Set(merged.map(\.windowId))
        for window in extraWindows where existingIds.insert(window.windowId).inserted {
            merged.append(window)
        }
        return RexSessionInfo(
            sessionId: sessionId,
            label: label,
            activeWindowId: activeWindowId ?? self.activeWindowId,
            windows: merged
        )
    }
}

public enum RunKind: Hashable, Sendable {
    case adhoc
    case taskRun
    case implement
    case fixCI
    case resolveConflicts
    case verify
    case interrogate
    case threads
    case evalTest
    case followup
    case other

    public init(_ raw: String) {
        switch raw {
        case "adhoc": self = .adhoc
        case "default": self = .taskRun
        case "implement": self = .implement
        case "fix_ci": self = .fixCI
        case "resolve_conflicts": self = .resolveConflicts
        case "verify": self = .verify
        case "interrogate": self = .interrogate
        case "threads": self = .threads
        case "eval_test": self = .evalTest
        case "followup": self = .followup
        default: self = .other
        }
    }

    public var displayLabel: String {
        switch self {
        case .adhoc: return String(localized: "Ad-hoc Task")
        case .taskRun: return String(localized: "Task Run")
        case .implement: return String(localized: "Implementation")
        case .fixCI: return String(localized: "CI Fix")
        case .resolveConflicts: return String(localized: "Conflict Resolution")
        case .verify: return String(localized: "Independent Verification")
        case .interrogate: return String(localized: "Adversarial Review")
        case .threads: return String(localized: "Review Threads")
        case .evalTest: return String(localized: "Evaluation Test")
        case .followup: return String(localized: "Follow-up")
        case .other: return String(localized: "Other Run")
        }
    }

    public var symbolName: String {
        switch self {
        case .adhoc, .taskRun, .other: return "play.fill"
        case .implement: return "hammer.fill"
        case .fixCI: return "wrench.and.screwdriver.fill"
        case .resolveConflicts: return "arrow.triangle.branch"
        case .verify: return "checkmark.seal"
        case .interrogate: return "person.fill.questionmark"
        case .threads: return "bubble.left.and.bubble.right"
        case .evalTest: return "hand.tap"
        case .followup: return "ellipsis.bubble"
        }
    }
}

public struct TaskRexConversation: Codable, Identifiable, Hashable, Sendable {
    public let runId: Int
    public let primaryRunKind: String
    public let latestRunKind: String
    public let runCount: Int
    public let engine: String
    public let status: String
    public let startedAt: String?
    public let finishedAt: String?
    public let agentSessionId: String?
    public let resumable: Bool
    public let isActive: Bool
    public let isCurrentRex: Bool
    public let isDefault: Bool
    public let isReview: Bool

    public var id: Int { runId }

    enum CodingKeys: String, CodingKey {
        case runId = "run_id"
        case primaryRunKind = "primary_run_kind"
        case latestRunKind = "latest_run_kind"
        case runCount = "run_count"
        case engine
        case status
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case agentSessionId = "agent_session_id"
        case resumable
        case isActive = "is_active"
        case isCurrentRex = "is_current_rex"
        case isDefault = "is_default"
        case isReview = "is_review"
    }
}

public struct TaskRexConversationsResponse: Codable, Hashable, Sendable {
    public let taskId: String
    public let defaultRunId: Int?
    public let currentRexRunId: Int?
    public let hasLiveRex: Bool
    public let canOpenTerminal: Bool
    public let conversations: [TaskRexConversation]

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case defaultRunId = "default_run_id"
        case currentRexRunId = "current_rex_run_id"
        case hasLiveRex = "has_live_rex"
        case canOpenTerminal = "can_open_terminal"
        case conversations
    }
}

public enum ScreenshotPhase: String, Codable, CaseIterable, Hashable, Sendable {
    case before = "before"
    case after = "after"

    public var shortLabel: String {
        switch self {
        case .before: return String(localized: "Before")
        case .after: return String(localized: "After")
        }
    }

    public var detailedLabel: String {
        switch self {
        case .before: return String(localized: "Before Fix")
        case .after: return String(localized: "After Fix (Verified)")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .before: return .amber
        case .after: return .green
        }
    }
}

public struct RunCheckItem: Codable, Identifiable, Hashable, Sendable {
    public let name: String
    public let passed: Bool
    public let notes: String?
    public let screenshot: String?
    public let phase: ScreenshotPhase?

    public var id: String {
        "\(name)|\(screenshot ?? "")|\(passed)|\(phase?.rawValue ?? "")"
    }

    enum CodingKeys: String, CodingKey {
        case name
        case passed
        case notes
        case screenshot
        case phase
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        passed = try container.decode(Bool.self, forKey: .passed)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        screenshot = try container.decodeIfPresent(String.self, forKey: .screenshot)
        phase = (try? container.decodeIfPresent(String.self, forKey: .phase))
            .flatMap { ScreenshotPhase(rawValue: $0) }
    }

    public var displayLabel: String {
        passed ? String(localized: "Check Passed") : String(localized: "Check Failed")
    }

    public var tone: K9StatusTone {
        passed ? .green : .red
    }

    public var symbolName: String {
        passed ? "checkmark.circle.fill" : "xmark.circle.fill"
    }
}

public struct EffectiveVerdict: Hashable, Sendable {
    public let displayLabel: String
    public let tone: K9StatusTone
    public let symbolName: String

    public init(displayLabel: String, tone: K9StatusTone, symbolName: String) {
        self.displayLabel = displayLabel
        self.tone = tone
        self.symbolName = symbolName
    }

    public init(_ verdict: DecisionVerdict) {
        self.init(displayLabel: verdict.displayLabel, tone: verdict.tone, symbolName: verdict.symbolName)
    }
}

public enum DecisionVerdict: String, Codable, CaseIterable, Hashable, Sendable {
    case merge = "merge"
    case mergeAfterDeviceCheck = "merge_after_device_check"
    case needsReview = "needs_review"
    case close = "close"

    public var displayLabel: String {
        switch self {
        case .merge: return String(localized: "Recommended to Merge")
        case .mergeAfterDeviceCheck: return String(localized: "Verify on Device First")
        case .needsReview: return String(localized: "Needs Decision")
        case .close: return String(localized: "Close Recommended")
        }
    }

    public var symbolName: String {
        switch self {
        case .merge: return "checkmark.seal.fill"
        case .mergeAfterDeviceCheck: return "iphone"
        case .needsReview: return "diamond.fill"
        case .close: return "xmark.octagon.fill"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .merge: return .green
        case .mergeAfterDeviceCheck: return .amber
        case .needsReview: return .amber
        case .close: return .red
        }
    }

    public var recommendsMerge: Bool {
        self == .merge || self == .mergeAfterDeviceCheck
    }
}

public enum QualityGateConcern: Hashable, Sendable {
    case verifierFailed
    case commentCleanup
    case reviewFindings

    public var verdictLabel: String {
        switch self {
        case .verifierFailed: return String(localized: "Verification Failed · Fix Before Merge")
        case .commentCleanup: return String(localized: "Clean Up Comments Before Merge")
        case .reviewFindings: return String(localized: "Address Review Findings Before Merge")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .verifierFailed, .commentCleanup: return .red
        case .reviewFindings: return .amber
        }
    }

    public var symbolName: String {
        switch self {
        case .verifierFailed, .commentCleanup: return "exclamationmark.triangle.fill"
        case .reviewFindings: return "exclamationmark.triangle.fill"
        }
    }
}

public enum DecisionRiskLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case low = "low"
    case medium = "medium"
    case high = "high"

    public var displayLabel: String {
        switch self {
        case .low: return String(localized: "Low Risk")
        case .medium: return String(localized: "Medium Risk")
        case .high: return String(localized: "High Risk")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .low: return .green
        case .medium: return .amber
        case .high: return .red
        }
    }
}

public enum PRMergeMethod: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case merge = "merge"
    case squash = "squash"
    case rebase = "rebase"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .merge: return String(localized: "Merge")
        case .squash: return String(localized: "Squash")
        case .rebase: return String(localized: "Rebase")
        }
    }
}

public enum MergeCIWait: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case required = "required"
    case all = "all"
    case nothing = "none"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .required: return String(localized: "After Required CI")
        case .all: return String(localized: "After All CI")
        case .nothing: return String(localized: "Right Away")
        }
    }
}

public enum LocalMergeMethod: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case squash = "squash"
    case merge = "merge"
    case rebase = "rebase"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .squash: return String(localized: "Squash")
        case .merge: return String(localized: "Merge Commit")
        case .rebase: return String(localized: "Rebase & FF")
        }
    }
}

public struct DecisionCard: Codable, Hashable, Sendable {
    public let verdict: DecisionVerdict
    public let riskLevel: DecisionRiskLevel
    public let riskReason: String
    public let problemSolved: String
    public let solutionSummary: String
    public let problemAndImpact: String
    public let scopeSummary: String
    public let filesChanged: [String]
    public let verifiedHighlights: [String]
    public let unverifiedGaps: [String]
    public let reviewCaveats: [String]

    enum CodingKeys: String, CodingKey {
        case verdict
        case riskLevel = "risk_level"
        case riskReason = "risk_reason"
        case problemSolved = "problem_solved"
        case solutionSummary = "solution_summary"
        case problemAndImpact = "problem_and_impact"
        case scopeSummary = "scope_summary"
        case filesChanged = "files_changed"
        case verifiedHighlights = "verified_highlights"
        case unverifiedGaps = "unverified_gaps"
        case reviewCaveats = "review_caveats"
    }

    public init(
        verdict: DecisionVerdict,
        riskLevel: DecisionRiskLevel,
        riskReason: String = "",
        problemSolved: String = "",
        solutionSummary: String = "",
        problemAndImpact: String,
        scopeSummary: String,
        filesChanged: [String],
        verifiedHighlights: [String],
        unverifiedGaps: [String],
        reviewCaveats: [String]
    ) {
        self.verdict = verdict
        self.riskLevel = riskLevel
        self.riskReason = riskReason
        self.problemSolved = problemSolved
        self.solutionSummary = solutionSummary
        self.problemAndImpact = problemAndImpact
        self.scopeSummary = scopeSummary
        self.filesChanged = filesChanged
        self.verifiedHighlights = verifiedHighlights
        self.unverifiedGaps = unverifiedGaps
        self.reviewCaveats = reviewCaveats
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        verdict = (try? container.decode(DecisionVerdict.self, forKey: .verdict)) ?? .needsReview
        riskLevel = (try? container.decode(DecisionRiskLevel.self, forKey: .riskLevel)) ?? .medium
        riskReason = ((try? container.decodeIfPresent(String.self, forKey: .riskReason)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        problemSolved = (try? container.decodeIfPresent(String.self, forKey: .problemSolved)) ?? ""
        solutionSummary = (try? container.decodeIfPresent(String.self, forKey: .solutionSummary)) ?? ""
        problemAndImpact = (try? container.decodeIfPresent(String.self, forKey: .problemAndImpact)) ?? ""
        scopeSummary = (try? container.decodeIfPresent(String.self, forKey: .scopeSummary)) ?? ""
        filesChanged = (try? container.decodeIfPresent([String].self, forKey: .filesChanged)) ?? []
        verifiedHighlights = (try? container.decodeIfPresent([String].self, forKey: .verifiedHighlights)) ?? []
        unverifiedGaps = (try? container.decodeIfPresent([String].self, forKey: .unverifiedGaps)) ?? []
        reviewCaveats = (try? container.decodeIfPresent([String].self, forKey: .reviewCaveats)) ?? []
    }
}

public struct WorktreeDiffSummary: Hashable, Sendable {
    public let fileCount: Int
    public let insertions: Int
    public let deletions: Int
    public let files: [String]
    public let aheadCommits: [String]

    public var statLabel: String {
        let files = String(localized: "\(fileCount) files")
        return "\(files) · +\(insertions) / -\(deletions)"
    }

    public var hasAheadCommits: Bool {
        !aheadCommits.isEmpty
    }

    public init(
        fileCount: Int,
        insertions: Int,
        deletions: Int,
        files: [String],
        aheadCommits: [String]
    ) {
        self.fileCount = fileCount
        self.insertions = insertions
        self.deletions = deletions
        self.files = files
        self.aheadCommits = aheadCommits
    }
}

public struct RunResult: Codable, Hashable, Sendable {
    public let taskId: String
    public let kind: String
    public let engine: String?
    public let status: String
    public let simulatorUdid: String?
    public let prTitle: String?
    public let prBody: String?
    public let fixesAppliedByAgent: [String]?
    public let checks: [RunCheckItem]?
    public let needsPhysicalDevice: Bool?
    public let summary: String
    public let reply: String?
    public let detailsMarkdown: String?
    public let draftGithubComment: String?
    public let recommendation: String?
    public let decisionCard: DecisionCard?

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case kind
        case engine
        case status
        case simulatorUdid = "simulator_udid"
        case prTitle = "pr_title"
        case prBody = "pr_body"
        case fixesAppliedByAgent = "fixes_applied_by_agent"
        case checks
        case needsPhysicalDevice = "needs_physical_device"
        case summary
        case reply
        case detailsMarkdown = "details_markdown"
        case draftGithubComment = "draft_github_comment"
        case recommendation
        case decisionCard = "decision_card"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            try? container.decodeIfPresent(String.self, forKey: key)
        }
        taskId = try container.decode(String.self, forKey: .taskId)
        kind = text(.kind) ?? ""
        engine = text(.engine)
        status = try container.decode(String.self, forKey: .status)
        simulatorUdid = text(.simulatorUdid)
        prTitle = text(.prTitle)
        prBody = text(.prBody)
        fixesAppliedByAgent = try? container.decodeIfPresent([String].self, forKey: .fixesAppliedByAgent)
        checks = (try? container.decodeIfPresent(K9LossyArray<RunCheckItem>.self, forKey: .checks))?.elements
        needsPhysicalDevice = try? container.decodeIfPresent(Bool.self, forKey: .needsPhysicalDevice)
        summary = text(.summary) ?? ""
        reply = text(.reply)
        detailsMarkdown = text(.detailsMarkdown)
        draftGithubComment = text(.draftGithubComment)
        recommendation = text(.recommendation)
        decisionCard = try? container.decodeIfPresent(DecisionCard.self, forKey: .decisionCard)
    }
}

public struct ScreenshotManifest: Decodable, Hashable, Sendable {
    public struct Shot: Decodable, Hashable, Sendable {
        public let path: String
        public let phase: String?
        public let caption: String?
        public let notes: String?
    }

    public struct Pair: Decodable, Hashable, Sendable {
        public let before: String
        public let after: String
        public let label: String?
    }

    public let visualChange: Bool?
    public let visualSkipReason: String
    public let baselineSkipReason: String
    public let missingBaseline: Bool
    public let screenshots: [Shot]
    public let pairs: [Pair]
    public let checks: [RunCheckItem]

    enum CodingKeys: String, CodingKey {
        case visualChange = "visual_change"
        case visualSkipReason = "visual_skip_reason"
        case baselineSkipReason = "baseline_skip_reason"
        case missingBaseline = "missing_baseline"
        case screenshots
        case pairs
        case checks
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        visualChange = try? container.decodeIfPresent(Bool.self, forKey: .visualChange)
        visualSkipReason = (try? container.decodeIfPresent(String.self, forKey: .visualSkipReason)) ?? ""
        baselineSkipReason = (try? container.decodeIfPresent(String.self, forKey: .baselineSkipReason)) ?? ""
        missingBaseline = (try? container.decodeIfPresent(Bool.self, forKey: .missingBaseline)) ?? false
        screenshots = (try? container.decodeIfPresent([Shot].self, forKey: .screenshots)) ?? []
        pairs = (try? container.decodeIfPresent([Pair].self, forKey: .pairs)) ?? []
        checks = (try? container.decodeIfPresent([RunCheckItem].self, forKey: .checks)) ?? []
    }
}

public struct TaskScreenshot: Identifiable, Hashable, Sendable {
    public let path: String
    public let filename: String
    public let url: URL
    public let caption: String?
    public let notes: String?
    public let phase: ScreenshotPhase?

    public var id: String { path }

    public init(
        path: String,
        url: URL,
        caption: String? = nil,
        notes: String? = nil,
        phase: ScreenshotPhase? = nil
    ) {
        self.path = path
        self.filename = url.lastPathComponent
        self.url = url
        self.caption = caption
        self.notes = notes
        self.phase = phase
    }
}

public struct TaskScreenshotPair: Identifiable, Hashable, Sendable {
    public let before: TaskScreenshot
    public let after: TaskScreenshot
    public let label: String?

    public var id: String { "\(before.id)::\(after.id)" }

    public init(before: TaskScreenshot, after: TaskScreenshot, label: String?) {
        self.before = before
        self.after = after
        self.label = label
    }
}

extension Array where Element == TaskScreenshot {
    public func index(matchingReference reference: String) -> Int? {
        var relative = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !relative.isEmpty else { return nil }
        if let exact = firstIndex(where: { $0.path == relative }) {
            return exact
        }
        if relative.hasPrefix("/") || relative.hasPrefix("~") {
            let absolute = URL(fileURLWithPath: (relative as NSString).expandingTildeInPath).standardizedFileURL.path
            if let match = firstIndex(where: { $0.url.standardizedFileURL.path == absolute }) {
                return match
            }
        }
        while relative.hasPrefix("./") {
            relative = String(relative.dropFirst(2))
        }
        if let exact = firstIndex(where: { $0.path == relative }) {
            return exact
        }
        let name = URL(fileURLWithPath: relative).lastPathComponent
        return firstIndex(where: { $0.path == name }) ?? firstIndex(where: { $0.filename == name })
    }
}

public struct TaskArtifacts: Hashable, Sendable {
    public let taskId: String
    public let runDirectoryURL: URL
    public let runResult: RunResult?
    public let screenshots: [TaskScreenshot]
    public let screenshotChecks: [RunCheckItem]
    public let screenshotPairs: [TaskScreenshotPair]
    public let noVisualChange: Bool
    public let visualSkipReason: String?
    public let baselineSkipReason: String?
    public let missingBaseline: Bool
    public let reportURL: URL?
    public let diffSummary: WorktreeDiffSummary?
    public let decisionCard: DecisionCard?

    public var hasReport: Bool {
        reportURL != nil
    }

    public init(
        taskId: String,
        runDirectoryURL: URL,
        runResult: RunResult?,
        screenshots: [TaskScreenshot],
        screenshotChecks: [RunCheckItem] = [],
        screenshotPairs: [TaskScreenshotPair] = [],
        noVisualChange: Bool = false,
        visualSkipReason: String? = nil,
        baselineSkipReason: String? = nil,
        missingBaseline: Bool = false,
        reportURL: URL?,
        diffSummary: WorktreeDiffSummary? = nil,
        decisionCard: DecisionCard? = nil
    ) {
        self.taskId = taskId
        self.runDirectoryURL = runDirectoryURL
        self.runResult = runResult
        self.screenshots = screenshots
        self.screenshotChecks = screenshotChecks
        self.screenshotPairs = screenshotPairs
        self.noVisualChange = noVisualChange
        self.visualSkipReason = visualSkipReason
        self.baselineSkipReason = baselineSkipReason
        self.missingBaseline = missingBaseline
        self.reportURL = reportURL
        self.diffSummary = diffSummary
        self.decisionCard = decisionCard
    }

    public func replacing(diffSummary: WorktreeDiffSummary?, decisionCard: DecisionCard?) -> TaskArtifacts {
        TaskArtifacts(
            taskId: taskId,
            runDirectoryURL: runDirectoryURL,
            runResult: runResult,
            screenshots: screenshots,
            screenshotChecks: screenshotChecks,
            screenshotPairs: screenshotPairs,
            noVisualChange: noVisualChange,
            visualSkipReason: visualSkipReason,
            baselineSkipReason: baselineSkipReason,
            missingBaseline: missingBaseline,
            reportURL: reportURL,
            diffSummary: diffSummary,
            decisionCard: decisionCard
        )
    }
}

public struct OpenRun: Codable, Hashable, Sendable {
    public let taskId: String
    public let kind: String
    public let status: String

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case kind
        case status
    }

    public var isRunning: Bool {
        status == "running"
    }

    public var isResolveConflicts: Bool {
        kind == "resolve_conflicts"
    }
}

public struct WorkbenchMessageImage: Codable, Hashable, Sendable {
    public let path: String
    public let name: String
    public let width: Int?
    public let height: Int?

    public init(path: String, name: String, width: Int? = nil, height: Int? = nil) {
        self.path = path
        self.name = name
        self.width = width
        self.height = height
    }

    public var url: URL {
        URL(fileURLWithPath: path)
    }
}

public enum WorkbenchEventCode: String, CaseIterable, Hashable, Sendable {
    case finished = "finished"
    case failed = "failed"
    case stalled = "stalled"
    case needsInput = "needs_input"
    case actionDone = "action_done"
    case actionFailed = "action_failed"
    case closed = "closed"

    public init(_ raw: String?) {
        self = raw.flatMap(WorkbenchEventCode.init(rawValue:)) ?? .closed
    }

    public var displayLabel: String {
        switch self {
        case .finished: return String(localized: "Finished")
        case .failed: return String(localized: "Failed")
        case .stalled: return TaskStatus.stalled.displayLabel
        case .needsInput: return TaskStatus.awaitingInput.displayLabel
        case .actionDone: return String(localized: "Action Done")
        case .actionFailed: return String(localized: "Action Failed")
        case .closed: return String(localized: "No Longer Tracked")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .finished, .actionDone: return .green
        case .failed, .actionFailed: return .red
        case .stalled: return TaskStatus.stalled.tone
        case .needsInput: return TaskStatus.awaitingInput.tone
        case .closed: return .gray
        }
    }

    public var symbolName: String? {
        switch self {
        case .finished, .actionDone: return "checkmark.circle.fill"
        case .failed, .actionFailed: return "xmark.circle.fill"
        case .stalled: return TaskStatus.stalled.symbolName
        case .needsInput: return nil
        case .closed: return "minus.circle"
        }
    }
}

public enum WorkbenchNoticeCode: String, CaseIterable, Hashable, Sendable {
    case stopped = "stopped"
    case failed = "failed"
    case stepLimit = "step_limit"
    case truncated = "truncated"
    case compacted = "compacted"
    case empty = "empty"
    case refused = "refused"

    public var displayLabel: String {
        switch self {
        case .stopped: return String(localized: "Stopped.")
        case .failed: return String(localized: "Couldn't get a reply")
        case .stepLimit: return String(localized: "K9 Agent paused after many steps. Send a message to let it continue.")
        case .truncated: return String(localized: "The reply was cut off at the output limit.")
        case .compacted: return String(localized: "Earlier messages summarized")
        case .empty: return String(localized: "K9 Agent returned no reply.")
        case .refused: return String(localized: "The model declined this request. Rephrase it, or start a new conversation.")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .failed, .empty, .refused: return .red
        case .stepLimit: return .amber
        case .stopped, .truncated, .compacted: return .gray
        }
    }

    public var symbolName: String {
        switch self {
        case .stopped: return "stop.fill"
        case .failed, .empty, .refused: return "exclamationmark.triangle.fill"
        case .stepLimit: return "pause.fill"
        case .truncated, .compacted: return "info.circle"
        }
    }
}

public struct WorkbenchMessage: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let role: String
    public let text: String
    public let images: [WorkbenchMessageImage]?
    public let toolName: String?
    public let toolOk: Bool?
    public let taskId: String?
    public let taskIds: [String]?
    public let taskStatus: String?
    public let detail: String?
    public let durationMs: Int?
    public let code: String?
    public let engines: [String]?
    public let rounds: Int?
    public let action: WorkbenchAction?
    public let question: WorkbenchQuestion?
    public let answers: String?
    public let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case role
        case text
        case images
        case toolName = "tool_name"
        case toolOk = "tool_ok"
        case taskId = "task_id"
        case taskIds = "task_ids"
        case taskStatus = "task_status"
        case detail
        case durationMs = "duration_ms"
        case code
        case engines
        case rounds
        case action
        case question
        case answers
        case createdAt = "created_at"
    }

    public var eventCode: WorkbenchEventCode {
        WorkbenchEventCode(code)
    }

    public var noticeCode: WorkbenchNoticeCode? {
        WorkbenchNoticeCode(rawValue: code ?? WorkbenchNoticeCode.failed.rawValue)
    }

    static func pending(
        role: String,
        text: String,
        images: [WorkbenchMessageImage] = [],
        taskIds: [String] = [],
        code: String? = nil,
        answers: String? = nil
    ) -> WorkbenchMessage {
        WorkbenchMessage(
            id: "pending-\(UUID().uuidString)",
            role: role,
            text: text,
            images: images.isEmpty ? nil : images,
            toolName: nil,
            toolOk: nil,
            taskId: nil,
            taskIds: taskIds.isEmpty ? nil : taskIds,
            taskStatus: nil,
            detail: nil,
            durationMs: nil,
            code: code,
            engines: nil,
            rounds: nil,
            action: nil,
            question: nil,
            answers: answers,
            createdAt: ISO8601DateFormatter().string(from: Date())
        )
    }
}

public enum WorkbenchTaskView: String, Codable, CaseIterable, Hashable, Sendable {
    case result
    case screenshots
    case changes
    case chat
}

public struct WorkbenchQuestionItem: Codable, Hashable, Sendable {
    public let text: String
    public let view: WorkbenchTaskView?
}

public struct WorkbenchQuestionOption: Codable, Hashable, Sendable {
    public let label: String
    public let recommended: Bool?

    public var isRecommended: Bool {
        recommended ?? false
    }
}

public struct WorkbenchQuestionChange: Codable, Hashable, Sendable {
    public let item: Int
    public let note: String

    public init(item: Int, note: String) {
        self.item = item
        self.note = note
    }
}

public struct WorkbenchQuestionAnswer: Codable, Hashable, Sendable {
    public let option: Int
    public let changes: [WorkbenchQuestionChange]
}

public struct WorkbenchQuestion: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let note: String?
    public let items: [WorkbenchQuestionItem]
    public let options: [WorkbenchQuestionOption]
    public let reason: String?
    public let taskId: String?
    public let state: String
    public let answer: WorkbenchQuestionAnswer?
    public let createdAt: String
    public let resolvedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case note
        case items
        case options
        case reason
        case taskId = "task_id"
        case state
        case answer
        case createdAt = "created_at"
        case resolvedAt = "resolved_at"
    }

    public var isOpen: Bool {
        state == "open"
    }
}

public struct WorkbenchPlanStep: Codable, Hashable, Sendable {
    public let title: String
    public let state: String
    public let taskId: String?

    enum CodingKeys: String, CodingKey {
        case title
        case state
        case taskId = "task_id"
    }
}

public struct WorkbenchReply: Hashable, Sendable {
    public let questionId: String
    public let option: Int
    public let changes: [WorkbenchQuestionChange]
}

public struct WorkbenchViewing: Hashable, Sendable {
    public let taskId: String
    public let view: WorkbenchTaskView
    public let item: String?
}

public enum WorkbenchActionState: String, CaseIterable, Hashable, Sendable {
    case pending = "pending"
    case running = "running"
    case confirmed = "confirmed"
    case cancelled = "cancelled"
    case expired = "expired"
    case failed = "failed"

    public init(_ raw: String) {
        self = WorkbenchActionState(rawValue: raw) ?? .failed
    }

    public var displayLabel: String {
        switch self {
        case .pending: return String(localized: "Needs Confirmation")
        case .running: return String(localized: "Running")
        case .confirmed: return String(localized: "Done")
        case .cancelled: return String(localized: "Cancelled")
        case .expired: return String(localized: "Expired")
        case .failed: return String(localized: "Failed")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .pending: return .amber
        case .running: return .blue
        case .confirmed: return .green
        case .cancelled, .expired: return .gray
        case .failed: return .red
        }
    }

    public var symbolName: String? {
        switch self {
        case .pending: return nil
        case .running: return "play.fill"
        case .confirmed: return "checkmark.circle.fill"
        case .cancelled: return "xmark.circle"
        case .expired: return "clock"
        case .failed: return "xmark.circle.fill"
        }
    }
}

public struct WorkbenchAction: Codable, Hashable, Sendable {
    public let id: String
    public let tool: String
    public let summary: String
    public let label: String?
    public let preview: String?
    public let detail: String
    public let taskId: String?
    public let state: String
    public let result: String?
    public let createdAt: String
    public let expiresAt: String
    public let resolvedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case tool
        case summary
        case label
        case preview
        case detail
        case taskId = "task_id"
        case state
        case result
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case resolvedAt = "resolved_at"
    }

    public var expiryDate: Date? {
        K9Formatter.parseISO(expiresAt)
    }

    public func effectiveState(at now: Date) -> String {
        guard state == "pending", let expiryDate, expiryDate <= now else { return state }
        return "expired"
    }

    public func resolvedState(at now: Date) -> WorkbenchActionState {
        WorkbenchActionState(effectiveState(at: now))
    }
}

public struct WorkbenchAttachment: Identifiable, Hashable, Sendable {
    private static let pastedHeader = "[Pasted text]"
    private static let fileHeaderPrefix = "[Attached file: "

    public let id: UUID
    public let text: String
    public let filename: String?

    public init(text: String, filename: String? = nil) {
        self.id = UUID()
        self.text = text
        self.filename = filename
    }

    public var content: String {
        String(text.reversed().drop(while: \.isNewline).reversed())
    }

    public var lineCount: Int {
        content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
    }

    public var fenced: String {
        let body = content
        var longestRun = 0
        var run = 0
        for character in body {
            run = character == "`" ? run + 1 : 0
            longestRun = max(longestRun, run)
        }
        let fence = String(repeating: "`", count: max(3, longestRun + 1))
        if let filename {
            let language = URL(fileURLWithPath: filename).pathExtension.lowercased()
            return "\(Self.fileHeaderPrefix)\(filename)]\n\(fence)\(language)\n\(body)\n\(fence)"
        }
        return "\(Self.pastedHeader)\n\(fence)text\n\(body)\n\(fence)"
    }

    public static func split(_ message: String) -> (text: String, attachments: [WorkbenchAttachment]) {
        let lines = message.components(separatedBy: "\n")
        var kept: [String] = []
        var attachments: [WorkbenchAttachment] = []
        var index = 0
        while index < lines.count {
            let startsBlock = index == 0 || lines[index - 1].trimmingCharacters(in: .whitespaces).isEmpty
            if startsBlock, let found = block(in: lines, at: index) {
                attachments.append(found.attachment)
                index = found.next
            } else {
                kept.append(lines[index])
                index += 1
            }
        }
        return (kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), attachments)
    }

    private static func block(in lines: [String], at index: Int) -> (attachment: WorkbenchAttachment, next: Int)? {
        let line = lines[index]
        let filename: String?
        if line == pastedHeader {
            filename = nil
        } else if line.hasPrefix(fileHeaderPrefix), line.hasSuffix("]"), line.count > fileHeaderPrefix.count + 1 {
            filename = String(line.dropFirst(fileHeaderPrefix.count).dropLast())
        } else {
            return nil
        }
        let fenceIndex = index + 1
        guard fenceIndex < lines.count, let ticks = fenceTicks(lines[fenceIndex]) else {
            return nil
        }
        let bodyStart = fenceIndex + 1
        guard let close = lines[bodyStart...].firstIndex(of: ticks) else {
            return nil
        }
        let body = lines[bodyStart..<close].joined(separator: "\n")
        return (WorkbenchAttachment(text: body, filename: filename), close + 1)
    }

    private static func fenceTicks(_ line: String) -> String? {
        let ticks = line.prefix(while: { $0 == "`" })
        return ticks.count >= 3 ? String(ticks) : nil
    }
}

public struct WorkbenchDraft: Hashable {
    public static let maxImages = 10

    public var text: String = ""
    public var taskIds: [String] = []
    public var attachments: [WorkbenchAttachment] = []
    public var images: [K9ComposerAttachment] = []

    public init(
        text: String = "",
        taskIds: [String] = [],
        attachments: [WorkbenchAttachment] = [],
        images: [K9ComposerAttachment] = []
    ) {
        self.text = text
        self.taskIds = taskIds
        self.attachments = attachments
        self.images = images
    }

    public var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty && images.isEmpty
    }

    public var readyImages: [WorkbenchMessageImage] {
        images.filter(\.isReady).map { image in
            WorkbenchMessageImage(path: image.url.path, name: image.filename, width: image.pixelWidth, height: image.pixelHeight)
        }
    }

    public var canSend: Bool {
        !images.contains(where: \.isPreparing) && !(composedText.isEmpty && readyImages.isEmpty)
    }

    public var composedText: String {
        var parts: [String] = []
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            parts.append(typed)
        }
        for attachment in attachments {
            parts.append(attachment.fenced)
        }
        return parts.joined(separator: "\n\n")
    }
}

public struct WorkbenchOutgoing: Hashable, Sendable {
    public let text: String
    public let taskIds: [String]
    public let images: [WorkbenchMessageImage]
    public let reply: WorkbenchReply?
    public let viewing: WorkbenchViewing?
    public let contextPrefix: String?
    public let contextTaskId: String?

    public init(
        text: String,
        taskIds: [String],
        images: [WorkbenchMessageImage] = [],
        reply: WorkbenchReply? = nil,
        viewing: WorkbenchViewing? = nil,
        contextPrefix: String? = nil,
        contextTaskId: String? = nil
    ) {
        self.text = text
        self.taskIds = taskIds
        self.images = images
        self.reply = reply
        self.viewing = viewing
        self.contextPrefix = contextPrefix
        self.contextTaskId = contextTaskId
    }

    public var messageText: String {
        [contextPrefix, text]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    public var messageTaskIds: [String] {
        guard let contextTaskId, !taskIds.contains(contextTaskId) else { return taskIds }
        return taskIds + [contextTaskId]
    }

    public var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty
    }
}

public struct WorkbenchActivity: Codable, Hashable, Sendable {
    public let phase: String
    public let toolName: String?
    public let detail: String?
    public let step: Int
    public let startedAt: String
    public let turnStartedAt: String

    enum CodingKeys: String, CodingKey {
        case phase
        case toolName = "tool_name"
        case detail
        case step
        case startedAt = "started_at"
        case turnStartedAt = "turn_started_at"
    }
}

public struct WorkbenchStreamEvent: Codable, Hashable, Sendable {
    public let sessionId: String
    public let phase: String
    public let text: String
    public let thinking: String?
    public let step: Int
    public let persistedMessageId: String?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case phase
        case text
        case thinking
        case step
        case persistedMessageId = "persisted_message_id"
    }
}

public struct WorkbenchLiveStream: Equatable, Sendable {
    public let phase: String
    public let text: String
    public let thinking: String?
    public let step: Int
    public let awaitingMessageId: String?
}

public struct WorkbenchContextUsage: Codable, Hashable, Sendable {
    public let tokens: Int
    public let triggerTokens: Int
    public let windowTokens: Int

    enum CodingKeys: String, CodingKey {
        case tokens
        case triggerTokens = "trigger_tokens"
        case windowTokens = "window_tokens"
    }

    public init(tokens: Int, triggerTokens: Int, windowTokens: Int) {
        self.tokens = tokens
        self.triggerTokens = triggerTokens
        self.windowTokens = windowTokens
    }

    public var fraction: Double {
        triggerTokens > 0 ? min(max(Double(tokens) / Double(triggerTokens), 0), 1) : 0
    }

    public var percent: Int {
        triggerTokens > 0 ? min(max(Int((Double(tokens) / Double(triggerTokens) * 100).rounded()), 0), 100) : 0
    }

    public var tone: K9StatusTone {
        if fraction >= 0.90 {
            return .red
        }
        if fraction >= 0.75 {
            return .amber
        }
        return .gray
    }

    public var formattedTokens: String {
        Self.formatTokens(tokens)
    }

    public var formattedTriggerTokens: String {
        Self.formatTokens(triggerTokens)
    }

    public var formattedWindowTokens: String {
        Self.formatTokens(windowTokens)
    }

    public static func formatTokens(_ count: Int) -> String {
        let value = max(0, count)
        if value < 1_000 {
            return String(value)
        }
        if value < 999_500 {
            let thousands = Double(value) / 1_000
            if thousands < 10 {
                let rounded = (thousands * 10).rounded() / 10
                if rounded >= 10 {
                    return "10K"
                }
                if rounded == rounded.rounded() {
                    return "\(Int(rounded))K"
                }
                return String(format: "%.1fK", rounded)
            }
            return "\(Int(thousands.rounded()))K"
        }
        let millions = Double(value) / 1_000_000
        let rounded = (millions * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return "\(Int(rounded))M"
        }
        return String(format: "%.1fM", rounded)
    }
}

public struct WorkbenchSessionSummary: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let projectId: String?
    public let title: String
    public let status: String
    public let busy: Bool
    public let activity: WorkbenchActivity?
    public let watching: [String]?
    public let pendingActions: Int
    public let openQuestions: Int
    public let preview: String?
    public let messageCount: Int
    public let createdAt: String
    public let updatedAt: String
    public let usage: ApiUsageTotals?
    public let context: WorkbenchContextUsage?

    enum CodingKeys: String, CodingKey {
        case id
        case projectId = "project_id"
        case title
        case status
        case busy
        case activity
        case watching
        case pendingActions = "pending_actions"
        case openQuestions = "open_questions"
        case preview
        case messageCount = "message_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case usage
        case context
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        projectId = try container.decodeIfPresent(String.self, forKey: .projectId)
        title = try container.decode(String.self, forKey: .title)
        status = try container.decode(String.self, forKey: .status)
        busy = try container.decode(Bool.self, forKey: .busy)
        activity = try container.decodeIfPresent(WorkbenchActivity.self, forKey: .activity)
        watching = try container.decodeIfPresent([String].self, forKey: .watching)
        pendingActions = try container.decodeIfPresent(Int.self, forKey: .pendingActions) ?? 0
        openQuestions = try container.decodeIfPresent(Int.self, forKey: .openQuestions) ?? 0
        preview = try container.decodeIfPresent(String.self, forKey: .preview)
        messageCount = try container.decode(Int.self, forKey: .messageCount)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        usage = try? container.decodeIfPresent(ApiUsageTotals.self, forKey: .usage)
        context = try? container.decodeIfPresent(WorkbenchContextUsage.self, forKey: .context)
    }

    public var isArchived: Bool {
        status == "archived"
    }

    public var watchedTaskIds: [String] {
        watching ?? []
    }

    public var revision: String {
        "\(updatedAt)|\(String(messageCount))"
    }
}

public struct WorkbenchSession: Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let status: String
    public let messages: [WorkbenchMessage]
    public let plan: [WorkbenchPlanStep]?
    public let context: WorkbenchContextUsage?
}

public struct WorkbenchCompactResponse: Decodable, Sendable {
    public let session: WorkbenchSession
    public let compacted: Bool
    public let stopped: Bool?
}

public struct WorkbenchState: Codable, Hashable, Sendable {
    public let provider: String?
    public let providerBudgetBlocked: Bool?
    public let sessions: [WorkbenchSessionSummary]

    enum CodingKeys: String, CodingKey {
        case provider
        case providerBudgetBlocked = "provider_budget_blocked"
        case sessions
    }

    public init(provider: String?, providerBudgetBlocked: Bool? = nil, sessions: [WorkbenchSessionSummary]) {
        self.provider = provider
        self.providerBudgetBlocked = providerBudgetBlocked
        self.sessions = sessions
    }

    public static let empty = WorkbenchState(provider: nil, sessions: [])
}

struct K9LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var result: [Element] = []
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                result.append(element)
            } else if (try? container.decode(JSONValue.self)) == nil {
                break
            }
        }
        elements = result
    }
}

public struct RepoSummary: Codable, Identifiable, Hashable, Sendable {
    public let key: String
    public let projectId: String
    public let repo: String
    public let repoPath: String
    public let worktreeRoot: String
    public let baseBranch: String
    public let role: String
    public let description: String
    public let platform: String
    public let githubSync: Bool
    public let legacyTaskIds: Bool
    public let deviceInstallCommand: String
    public let previewCommand: String
    public let labelSuffix: String
    public let openTaskCount: Int?
    public let repoPathOk: Bool?
    public let autonomyLevel: AutonomyLevel?
    public let engine: String?
    public let effectiveAutonomyLevel: AutonomyLevel?
    public let autonomyLevelSource: PolicySource
    public let effectiveEngine: String?
    public let engineSource: PolicySource

    public var id: String { key }
    public var isIOS: Bool { platform == "ios" }
    public var isWeb: Bool { platform == "web" }
    public var shortName: String { repo.split(separator: "/").last.map(String.init) ?? repo }

    enum CodingKeys: String, CodingKey {
        case key
        case projectId = "project_id"
        case repo
        case repoPath = "repo_path"
        case worktreeRoot = "worktree_root"
        case baseBranch = "base_branch"
        case role
        case description
        case platform
        case githubSync = "github_sync"
        case legacyTaskIds = "legacy_task_ids"
        case deviceInstallCommand = "device_install_command"
        case previewCommand = "preview_command"
        case labelSuffix = "label_suffix"
        case openTaskCount = "open_task_count"
        case repoPathOk = "repo_path_ok"
        case autonomyLevel = "autonomy_level"
        case engine
        case effectiveAutonomyLevel = "effective_autonomy_level"
        case autonomyLevelSource = "autonomy_level_source"
        case effectiveEngine = "effective_engine"
        case engineSource = "engine_source"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String {
            (try? container.decodeIfPresent(String.self, forKey: key)) ?? ""
        }
        key = try container.decode(String.self, forKey: .key)
        projectId = text(.projectId)
        repo = text(.repo)
        repoPath = text(.repoPath)
        worktreeRoot = text(.worktreeRoot)
        let branch = text(.baseBranch)
        baseBranch = branch.isEmpty ? "main" : branch
        role = text(.role)
        description = text(.description)
        let platformText = text(.platform)
        platform = platformText.isEmpty ? "generic" : platformText
        githubSync = (try? container.decodeIfPresent(Bool.self, forKey: .githubSync)) ?? true
        legacyTaskIds = (try? container.decodeIfPresent(Bool.self, forKey: .legacyTaskIds)) ?? false
        deviceInstallCommand = text(.deviceInstallCommand)
        previewCommand = text(.previewCommand)
        labelSuffix = text(.labelSuffix)
        openTaskCount = try? container.decodeIfPresent(Int.self, forKey: .openTaskCount)
        repoPathOk = try? container.decodeIfPresent(Bool.self, forKey: .repoPathOk)
        autonomyLevel = try? container.decodeIfPresent(AutonomyLevel.self, forKey: .autonomyLevel)
        engine = try? container.decodeIfPresent(String.self, forKey: .engine)
        effectiveAutonomyLevel = try? container.decodeIfPresent(AutonomyLevel.self, forKey: .effectiveAutonomyLevel)
        autonomyLevelSource = (try? container.decodeIfPresent(PolicySource.self, forKey: .autonomyLevelSource)) ?? .global
        effectiveEngine = try? container.decodeIfPresent(String.self, forKey: .effectiveEngine)
        engineSource = (try? container.decodeIfPresent(PolicySource.self, forKey: .engineSource)) ?? .global
    }
}

public struct ProjectSummary: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let description: String
    public let paused: Bool
    public let pausedSince: String?
    public let autonomyLevel: AutonomyLevel?
    public let autoShipAfterGates: Bool?
    public let engine: String?
    public let instructionsPath: String
    public let repos: [RepoSummary]
    public let instructionsExists: Bool?
    public let instructionsChars: Int?
    public let instructionsError: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case description
        case paused
        case pausedSince = "paused_since"
        case autonomyLevel = "autonomy_level"
        case autoShipAfterGates = "auto_ship_after_gates"
        case engine
        case instructionsPath = "instructions_path"
        case repos
        case instructionsExists = "instructions_exists"
        case instructionsChars = "instructions_chars"
        case instructionsError = "instructions_error"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let identifier = try container.decode(String.self, forKey: .id)
        let nameText = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        id = identifier
        name = nameText.isEmpty ? identifier : nameText
        description = (try? container.decodeIfPresent(String.self, forKey: .description)) ?? ""
        paused = (try? container.decodeIfPresent(Bool.self, forKey: .paused)) ?? false
        pausedSince = try? container.decodeIfPresent(String.self, forKey: .pausedSince)
        autonomyLevel = try? container.decodeIfPresent(AutonomyLevel.self, forKey: .autonomyLevel)
        autoShipAfterGates = try? container.decodeIfPresent(Bool.self, forKey: .autoShipAfterGates)
        engine = try? container.decodeIfPresent(String.self, forKey: .engine)
        instructionsPath = (try? container.decodeIfPresent(String.self, forKey: .instructionsPath)) ?? ""
        repos = (try? container.decodeIfPresent(K9LossyArray<RepoSummary>.self, forKey: .repos))?.elements ?? []
        instructionsExists = try? container.decodeIfPresent(Bool.self, forKey: .instructionsExists)
        instructionsChars = try? container.decodeIfPresent(Int.self, forKey: .instructionsChars)
        instructionsError = try? container.decodeIfPresent(String.self, forKey: .instructionsError)
    }
}

public struct ProjectDocumentPayload: Decodable, Hashable, Sendable {
    public let projectId: String
    public let path: String
    public let exists: Bool
    public let text: String
    public let inlineChars: Int
    public let inlineLimit: Int
    public let maxChars: Int
    public let truncated: Bool
    public let revision: String

    enum CodingKeys: String, CodingKey {
        case projectId = "project_id"
        case path
        case exists
        case text
        case inlineChars = "inline_chars"
        case inlineLimit = "inline_limit"
        case maxChars = "max_chars"
        case truncated
        case revision
    }
}

public struct ProjectDocumentDraftUsage: Decodable, Hashable, Sendable {
    public let inputTokens: Int
    public let cachedInputTokens: Int
    public let outputTokens: Int

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case cachedInputTokens = "cached_input_tokens"
        case outputTokens = "output_tokens"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = (try? container.decodeIfPresent(Int.self, forKey: .inputTokens)) ?? 0
        cachedInputTokens = (try? container.decodeIfPresent(Int.self, forKey: .cachedInputTokens)) ?? 0
        outputTokens = (try? container.decodeIfPresent(Int.self, forKey: .outputTokens)) ?? 0
    }
}

public struct ProjectDocumentDraft: Decodable, Hashable, Sendable, Identifiable {
    public let projectId: String
    public let jobId: String
    public let status: String
    public let mode: String
    public let provider: String
    public let startedAt: String
    public let finishedAt: String?
    public let baseRevision: String
    public let activity: WorkbenchActivity?
    public let steps: Int
    public let maxSteps: Int
    public let toolCalls: Int
    public let maxToolCalls: Int
    public let chars: Int?
    public let reviewNotesCount: Int
    public let warnings: [String]
    public let usage: ProjectDocumentDraftUsage?
    public let error: String?
    public let errorCode: String?

    enum CodingKeys: String, CodingKey {
        case projectId = "project_id"
        case jobId = "job_id"
        case status
        case mode
        case provider
        case startedAt = "started_at"
        case finishedAt = "finished_at"
        case baseRevision = "base_revision"
        case activity
        case steps
        case maxSteps = "max_steps"
        case toolCalls = "tool_calls"
        case maxToolCalls = "max_tool_calls"
        case chars
        case reviewNotesCount = "review_notes_count"
        case warnings
        case usage
        case error
        case errorCode = "error_code"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String {
            (try? container.decodeIfPresent(String.self, forKey: key)) ?? ""
        }
        func count(_ key: CodingKeys) -> Int {
            (try? container.decodeIfPresent(Int.self, forKey: key)) ?? 0
        }
        projectId = try container.decode(String.self, forKey: .projectId)
        jobId = try container.decode(String.self, forKey: .jobId)
        status = try container.decode(String.self, forKey: .status)
        mode = text(.mode)
        provider = text(.provider)
        startedAt = text(.startedAt)
        finishedAt = try? container.decodeIfPresent(String.self, forKey: .finishedAt)
        baseRevision = text(.baseRevision)
        activity = try? container.decodeIfPresent(WorkbenchActivity.self, forKey: .activity)
        steps = count(.steps)
        maxSteps = count(.maxSteps)
        toolCalls = count(.toolCalls)
        maxToolCalls = count(.maxToolCalls)
        chars = try? container.decodeIfPresent(Int.self, forKey: .chars)
        reviewNotesCount = count(.reviewNotesCount)
        warnings = (try? container.decodeIfPresent([String].self, forKey: .warnings)) ?? []
        usage = try? container.decodeIfPresent(ProjectDocumentDraftUsage.self, forKey: .usage)
        error = try? container.decodeIfPresent(String.self, forKey: .error)
        errorCode = try? container.decodeIfPresent(String.self, forKey: .errorCode)
    }

    public var id: String { jobId }
    public var isRunning: Bool { status == "running" }
    public var isReady: Bool { status == "ready" }
    public var isFailed: Bool { status == "failed" }
    public var isStopped: Bool { status == "stopped" }
}

public struct ProjectDocumentDraftResult: Decodable, Hashable, Sendable {
    public let draft: ProjectDocumentDraft
    public let text: String?
    public let reviewNotes: [String]?

    enum CodingKeys: String, CodingKey {
        case draft
        case text
        case reviewNotes = "review_notes"
    }
}

public struct ServerSnapshot: Decodable, Hashable, Sendable {
    public let pid: Int
    public let startedAt: String
    public let lastTickAt: String?
    public let paused: Bool
    public let pollIntervalSeconds: Int
    public let pollIntervalEffectiveSeconds: Int?
    public let maxConcurrency: Int
    public let activeProvider: String
    public let fallbackProviders: [String]
    public let providerEffort: String
    public let availableProviders: [String]
    public let activeEngine: String
    public let fallbackEngines: [String]
    public let engineEffort: String
    public let availableEngines: [String]
    public let repo: String
    public let projects: [ProjectSummary]?
    public let projectDrafts: [ProjectDocumentDraft]
    public let projectDraftProvider: String?
    public let configProblems: [String]
    public let autonomy: AutonomyConfig
    public let tasks: [TaskRecord]
    public let openRuns: [OpenRun]
    public let archivedCount: Int
    public let drafts: [DraftRecord]
    public let simulators: [SimulatorLease]
    public let simulatorLimit: Int?
    public let previews: [WebPreview]
    public let rexSessions: [RexSessionInfo]
    public let recentLogs: [String]
    public let lastError: String?
    public let workbench: WorkbenchState
    public let subscriptionLogins: [SubscriptionLoginFlow]
    public let apiChannelReady: Bool

    enum CodingKeys: String, CodingKey {
        case pid
        case startedAt = "started_at"
        case lastTickAt = "last_tick_at"
        case paused
        case pollIntervalSeconds = "poll_interval_seconds"
        case pollIntervalEffectiveSeconds = "poll_interval_effective_seconds"
        case maxConcurrency = "max_concurrency"
        case activeProvider = "active_provider"
        case fallbackProviders = "fallback_providers"
        case providerEffort = "provider_effort"
        case availableProviders = "available_providers"
        case activeEngine = "active_engine"
        case fallbackEngines = "fallback_engines"
        case engineEffort = "engine_effort"
        case availableEngines = "available_engines"
        case repo
        case projects
        case projectDrafts = "project_drafts"
        case projectDraftProvider = "project_draft_provider"
        case configProblems = "config_problems"
        case autonomy
        case tasks
        case openRuns = "open_runs"
        case archivedCount = "archived_count"
        case drafts
        case simulators
        case simulatorLimit = "simulator_limit"
        case previews
        case rexSessions = "rex_sessions"
        case recentLogs = "recent_logs"
        case lastError = "last_error"
        case workbench
        case subscriptionLogins = "subscription_logins"
        case apiChannelReady = "api_channel_ready"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pid = try container.decode(Int.self, forKey: .pid)
        startedAt = try container.decode(String.self, forKey: .startedAt)
        lastTickAt = try container.decodeIfPresent(String.self, forKey: .lastTickAt)
        paused = try container.decode(Bool.self, forKey: .paused)
        pollIntervalSeconds = try container.decode(Int.self, forKey: .pollIntervalSeconds)
        pollIntervalEffectiveSeconds = try? container.decodeIfPresent(Int.self, forKey: .pollIntervalEffectiveSeconds)
        maxConcurrency = try container.decode(Int.self, forKey: .maxConcurrency)
        activeProvider = try container.decode(String.self, forKey: .activeProvider)
        fallbackProviders = try container.decode([String].self, forKey: .fallbackProviders)
        providerEffort = try container.decode(String.self, forKey: .providerEffort)
        availableProviders = try container.decode([String].self, forKey: .availableProviders)
        activeEngine = try container.decode(String.self, forKey: .activeEngine)
        fallbackEngines = try container.decode([String].self, forKey: .fallbackEngines)
        engineEffort = try container.decode(String.self, forKey: .engineEffort)
        availableEngines = try container.decode([String].self, forKey: .availableEngines)
        repo = (try? container.decodeIfPresent(String.self, forKey: .repo)) ?? ""
        projects = (try? container.decodeIfPresent(K9LossyArray<ProjectSummary>.self, forKey: .projects))?.elements
        projectDrafts = (try? container.decodeIfPresent(K9LossyArray<ProjectDocumentDraft>.self, forKey: .projectDrafts))?.elements ?? []
        projectDraftProvider = try? container.decodeIfPresent(String.self, forKey: .projectDraftProvider)
        configProblems = (try? container.decodeIfPresent([String].self, forKey: .configProblems)) ?? []
        autonomy = (try? container.decodeIfPresent(AutonomyConfig.self, forKey: .autonomy)) ?? .default
        let decodedTasks = try container.decode([TaskRecord].self, forKey: .tasks)
        if let projects {
            var byKey: [String: RepoSummary] = [:]
            for repo in projects.flatMap(\.repos) {
                byKey[repo.key] = repo
            }
            tasks = decodedTasks.map { task in task.stamped(repo: task.repoKey.flatMap { byKey[$0] }) }
        } else {
            tasks = decodedTasks
        }
        openRuns = (try? container.decodeIfPresent([OpenRun].self, forKey: .openRuns)) ?? []
        archivedCount = (try? container.decodeIfPresent(Int.self, forKey: .archivedCount)) ?? 0
        drafts = try container.decode([DraftRecord].self, forKey: .drafts)
        simulators = try container.decode([SimulatorLease].self, forKey: .simulators)
        simulatorLimit = try? container.decodeIfPresent(Int.self, forKey: .simulatorLimit)
        previews = (try? container.decodeIfPresent(K9LossyArray<WebPreview>.self, forKey: .previews))?.elements ?? []
        rexSessions = try container.decode([RexSessionInfo].self, forKey: .rexSessions)
        recentLogs = try container.decode([String].self, forKey: .recentLogs)
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
        workbench = (try? container.decodeIfPresent(WorkbenchState.self, forKey: .workbench)) ?? .empty
        subscriptionLogins = (try? container.decodeIfPresent(K9LossyArray<SubscriptionLoginFlow>.self, forKey: .subscriptionLogins))?.elements ?? []
        apiChannelReady = (try? container.decodeIfPresent(Bool.self, forKey: .apiChannelReady)) ?? true
    }

    public var providerChainLabel: String {
        let parts = [activeProvider] + fallbackProviders.filter { $0 != activeProvider }
        return parts.joined(separator: " → ")
    }

    public var engineChainLabel: String {
        let parts = [activeEngine] + fallbackEngines.filter { $0 != activeEngine }
        return parts.joined(separator: " → ")
    }

    public var allRepos: [RepoSummary] {
        projects?.flatMap(\.repos) ?? []
    }
}

public struct ApiUsageTotals: Codable, Hashable, Sendable {
    public var costUsd: Double
    public var calls: Int
    public var unpricedCalls: Int
    public var subscriptionCalls: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int

    enum CodingKeys: String, CodingKey {
        case costUsd = "cost_usd"
        case calls
        case unpricedCalls = "unpriced_calls"
        case subscriptionCalls = "subscription_calls"
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case cacheWriteTokens = "cache_write_tokens"
    }

    public init(
        costUsd: Double = 0,
        calls: Int = 0,
        unpricedCalls: Int = 0,
        subscriptionCalls: Int = 0,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cacheReadTokens: Int = 0,
        cacheWriteTokens: Int = 0
    ) {
        self.costUsd = costUsd
        self.calls = calls
        self.unpricedCalls = unpricedCalls
        self.subscriptionCalls = subscriptionCalls
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        costUsd = (try? container.decodeIfPresent(Double.self, forKey: .costUsd)) ?? 0
        calls = (try? container.decodeIfPresent(Int.self, forKey: .calls)) ?? 0
        unpricedCalls = (try? container.decodeIfPresent(Int.self, forKey: .unpricedCalls)) ?? 0
        subscriptionCalls = (try? container.decodeIfPresent(Int.self, forKey: .subscriptionCalls)) ?? 0
        inputTokens = (try? container.decodeIfPresent(Int.self, forKey: .inputTokens)) ?? 0
        outputTokens = (try? container.decodeIfPresent(Int.self, forKey: .outputTokens)) ?? 0
        cacheReadTokens = (try? container.decodeIfPresent(Int.self, forKey: .cacheReadTokens)) ?? 0
        cacheWriteTokens = (try? container.decodeIfPresent(Int.self, forKey: .cacheWriteTokens)) ?? 0
    }

    public static let empty = ApiUsageTotals()

    public var isFullyUnpriced: Bool {
        calls > 0 && unpricedCalls >= calls
    }

    public var isFullySubscription: Bool {
        calls > 0 && subscriptionCalls >= calls
    }

    public var costLabel: String {
        if isFullySubscription {
            return String(localized: "Subscription")
        }
        return isFullyUnpriced ? String(localized: "\(calls) API calls") : K9Formatter.usd(costUsd)
    }

    public var breakdownText: String {
        var lines = [
            String(localized: "API Calls: \(calls.formatted())"),
            String(localized: "Input Tokens: \(inputTokens.formatted())"),
            String(localized: "Output Tokens: \(outputTokens.formatted())"),
            String(localized: "Cache Read Tokens: \(cacheReadTokens.formatted())"),
            String(localized: "Cache Write Tokens: \(cacheWriteTokens.formatted())")
        ]
        if unpricedCalls > 0 {
            lines.append(String(localized: "Calls Without a Price: \(unpricedCalls.formatted())"))
        }
        if subscriptionCalls > 0 {
            lines.append(String(localized: "Subscription Calls: \(subscriptionCalls.formatted())"))
        }
        return lines.joined(separator: "\n")
    }
}

public struct ApiPriceRates: Codable, Hashable, Sendable {
    public var input: Double
    public var output: Double
    public var cacheRead: Double
    public var cacheWrite: Double

    enum CodingKeys: String, CodingKey {
        case input
        case output
        case cacheRead = "cache_read"
        case cacheWrite = "cache_write"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        input = try container.decode(Double.self, forKey: .input)
        output = try container.decode(Double.self, forKey: .output)
        cacheRead = (try? container.decodeIfPresent(Double.self, forKey: .cacheRead)) ?? 0
        cacheWrite = (try? container.decodeIfPresent(Double.self, forKey: .cacheWrite)) ?? 0
    }
}

public struct ApiChannelPricing: Codable, Hashable, Sendable {
    public var source: String
    public var rates: ApiPriceRates?
    public var catalog: ApiPriceRates?

    enum CodingKeys: String, CodingKey {
        case source
        case rates
        case catalog
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = (try? container.decodeIfPresent(String.self, forKey: .source)) ?? "unknown"
        rates = try? container.decodeIfPresent(ApiPriceRates.self, forKey: .rates)
        catalog = try? container.decodeIfPresent(ApiPriceRates.self, forKey: .catalog)
    }

    public var isUnknown: Bool {
        source == "unknown"
    }

    public var isSubscription: Bool {
        source == ApiPriceSource.subscription
    }
}

public enum ApiPriceSource {
    public static let subscription = "subscription"
}

public struct ApiUsageChannelReport: Codable, Hashable, Sendable, Identifiable {
    public var provider: String
    public var configured: Bool
    public var today: ApiUsageTotals
    public var month: ApiUsageTotals
    public var total: ApiUsageTotals
    public var monthlyBudgetUsd: Double?
    public var budgetExhausted: Bool
    public var pricing: ApiChannelPricing?

    public var id: String { provider }

    enum CodingKeys: String, CodingKey {
        case provider
        case configured
        case today
        case month
        case total
        case monthlyBudgetUsd = "monthly_budget_usd"
        case budgetExhausted = "budget_exhausted"
        case pricing
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try container.decode(String.self, forKey: .provider)
        configured = (try? container.decodeIfPresent(Bool.self, forKey: .configured)) ?? true
        today = (try? container.decodeIfPresent(ApiUsageTotals.self, forKey: .today)) ?? .empty
        month = (try? container.decodeIfPresent(ApiUsageTotals.self, forKey: .month)) ?? .empty
        total = (try? container.decodeIfPresent(ApiUsageTotals.self, forKey: .total)) ?? .empty
        monthlyBudgetUsd = try? container.decodeIfPresent(Double.self, forKey: .monthlyBudgetUsd)
        budgetExhausted = (try? container.decodeIfPresent(Bool.self, forKey: .budgetExhausted)) ?? false
        pricing = try? container.decodeIfPresent(ApiChannelPricing.self, forKey: .pricing)
    }
}

public struct ApiUsageDay: Codable, Hashable, Sendable {
    public var date: String
    public var provider: String
    public var costUsd: Double
    public var calls: Int

    enum CodingKeys: String, CodingKey {
        case date
        case provider
        case costUsd = "cost_usd"
        case calls
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(String.self, forKey: .date)
        provider = try container.decode(String.self, forKey: .provider)
        costUsd = (try? container.decodeIfPresent(Double.self, forKey: .costUsd)) ?? 0
        calls = (try? container.decodeIfPresent(Int.self, forKey: .calls)) ?? 0
    }
}

public struct ApiUsagePurposeTotal: Codable, Hashable, Sendable, Identifiable {
    public var purpose: String
    public var costUsd: Double
    public var calls: Int
    public var subscriptionCalls: Int

    public var id: String { purpose }

    enum CodingKeys: String, CodingKey {
        case purpose
        case costUsd = "cost_usd"
        case calls
        case subscriptionCalls = "subscription_calls"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        purpose = try container.decode(String.self, forKey: .purpose)
        costUsd = (try? container.decodeIfPresent(Double.self, forKey: .costUsd)) ?? 0
        calls = (try? container.decodeIfPresent(Int.self, forKey: .calls)) ?? 0
        subscriptionCalls = (try? container.decodeIfPresent(Int.self, forKey: .subscriptionCalls)) ?? 0
    }

    public var isFullySubscription: Bool {
        calls > 0 && subscriptionCalls >= calls
    }
}

public struct ApiUsageReport: Codable, Hashable, Sendable {
    public var generatedAt: String
    public var todayStart: String
    public var monthStart: String
    public var today: ApiUsageTotals
    public var month: ApiUsageTotals
    public var total: ApiUsageTotals
    public var channels: [ApiUsageChannelReport]
    public var days: [ApiUsageDay]
    public var purposes: [ApiUsagePurposeTotal]

    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case todayStart = "today_start"
        case monthStart = "month_start"
        case today
        case month
        case total
        case channels
        case days
        case purposes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = (try? container.decodeIfPresent(String.self, forKey: .generatedAt)) ?? ""
        todayStart = (try? container.decodeIfPresent(String.self, forKey: .todayStart)) ?? ""
        monthStart = (try? container.decodeIfPresent(String.self, forKey: .monthStart)) ?? ""
        today = (try? container.decodeIfPresent(ApiUsageTotals.self, forKey: .today)) ?? .empty
        month = (try? container.decodeIfPresent(ApiUsageTotals.self, forKey: .month)) ?? .empty
        total = (try? container.decodeIfPresent(ApiUsageTotals.self, forKey: .total)) ?? .empty
        channels = (try? container.decodeIfPresent(K9LossyArray<ApiUsageChannelReport>.self, forKey: .channels))?.elements ?? []
        days = (try? container.decodeIfPresent(K9LossyArray<ApiUsageDay>.self, forKey: .days))?.elements ?? []
        purposes = (try? container.decodeIfPresent(K9LossyArray<ApiUsagePurposeTotal>.self, forKey: .purposes))?.elements ?? []
    }

    public func channel(named name: String) -> ApiUsageChannelReport? {
        channels.first { $0.provider == name }
    }
}

public struct ApiUsageEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var createdAt: String
    public var provider: String
    public var model: String
    public var purpose: String
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int
    public var costUsd: Double?
    public var ok: Bool
    public var priceSource: String?

    public var isSubscription: Bool { priceSource == ApiPriceSource.subscription }

    enum CodingKeys: String, CodingKey {
        case id
        case createdAt = "created_at"
        case provider
        case model
        case purpose
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case cacheWriteTokens = "cache_write_tokens"
        case costUsd = "cost_usd"
        case ok
        case priceSource = "price_source"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        createdAt = (try? container.decodeIfPresent(String.self, forKey: .createdAt)) ?? ""
        provider = (try? container.decodeIfPresent(String.self, forKey: .provider)) ?? ""
        model = (try? container.decodeIfPresent(String.self, forKey: .model)) ?? ""
        purpose = (try? container.decodeIfPresent(String.self, forKey: .purpose)) ?? ""
        inputTokens = (try? container.decodeIfPresent(Int.self, forKey: .inputTokens)) ?? 0
        outputTokens = (try? container.decodeIfPresent(Int.self, forKey: .outputTokens)) ?? 0
        cacheReadTokens = (try? container.decodeIfPresent(Int.self, forKey: .cacheReadTokens)) ?? 0
        cacheWriteTokens = (try? container.decodeIfPresent(Int.self, forKey: .cacheWriteTokens)) ?? 0
        costUsd = try? container.decodeIfPresent(Double.self, forKey: .costUsd)
        ok = (try? container.decodeIfPresent(Bool.self, forKey: .ok)) ?? true
        priceSource = try? container.decodeIfPresent(String.self, forKey: .priceSource)
    }

    public var totals: ApiUsageTotals {
        ApiUsageTotals(
            costUsd: costUsd ?? 0,
            calls: 1,
            unpricedCalls: costUsd == nil ? 1 : 0,
            subscriptionCalls: isSubscription ? 1 : 0,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            cacheReadTokens: cacheReadTokens,
            cacheWriteTokens: cacheWriteTokens
        )
    }
}

public struct TaskApiUsage: Codable, Hashable, Sendable {
    public var taskId: String
    public var totals: ApiUsageTotals
    public var entries: [ApiUsageEntry]

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case totals
        case entries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        taskId = (try? container.decodeIfPresent(String.self, forKey: .taskId)) ?? ""
        totals = (try? container.decodeIfPresent(ApiUsageTotals.self, forKey: .totals)) ?? .empty
        entries = (try? container.decodeIfPresent(K9LossyArray<ApiUsageEntry>.self, forKey: .entries))?.elements ?? []
    }
}

public enum TaskCommentKind: String, Hashable, Sendable {
    case comment = "comment"
    case review = "review"
    case reviewComment = "review_comment"
}

public enum TaskCommentK9State: String, Hashable, Sendable {
    case read = "read"
    case reading = "reading"
    case queued = "queued"
    case skipped = "skipped"

    public var displayLabel: String {
        switch self {
        case .read: return String(localized: "K9 Read")
        case .reading: return String(localized: "K9 Reading")
        case .queued: return String(localized: "Waiting for K9")
        case .skipped: return String(localized: "Not Read by K9")
        }
    }

    public var tone: K9StatusTone {
        self == .reading ? .blue : .gray
    }

    public var symbolName: String {
        switch self {
        case .read: return "checkmark"
        case .reading: return "ellipsis"
        case .queued: return "clock"
        case .skipped: return "minus.circle"
        }
    }
}

public struct TaskCommentEntry: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: TaskCommentKind
    public let author: String
    public let createdAt: String
    public let url: String?
    public let body: String
    public let state: String?
    public let path: String?
    public let source: String?
    public let unread: Bool
    public let mine: Bool
    public let k9State: TaskCommentK9State?
    public let k9Reason: String?
    public let createdAtDate: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case author
        case createdAt = "created_at"
        case url
        case body
        case state
        case path
        case source
        case unread
        case mine
        case k9State = "k9_state"
        case k9Reason = "k9_reason"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let strVal = try? container.decode(String.self, forKey: .id) {
            id = strVal
        } else {
            id = try String(container.decode(Int.self, forKey: .id))
        }
        kind = (try? container.decodeIfPresent(String.self, forKey: .kind))
            .flatMap(TaskCommentKind.init(rawValue:)) ?? .comment
        author = (try? container.decodeIfPresent(String.self, forKey: .author)) ?? "unknown"
        createdAt = (try? container.decodeIfPresent(String.self, forKey: .createdAt)) ?? ""
        url = try? container.decodeIfPresent(String.self, forKey: .url)
        body = (try? container.decodeIfPresent(String.self, forKey: .body)) ?? ""
        state = try? container.decodeIfPresent(String.self, forKey: .state)
        path = try? container.decodeIfPresent(String.self, forKey: .path)
        source = try? container.decodeIfPresent(String.self, forKey: .source)
        unread = (try? container.decodeIfPresent(Bool.self, forKey: .unread)) ?? false
        mine = (try? container.decodeIfPresent(Bool.self, forKey: .mine)) ?? false
        k9State = (try? container.decodeIfPresent(String.self, forKey: .k9State))
            .flatMap(TaskCommentK9State.init(rawValue:))
        k9Reason = try? container.decodeIfPresent(String.self, forKey: .k9Reason)
        createdAtDate = K9Formatter.parseISO(createdAt)
    }
}

public struct TaskCommentsResponse: Decodable, Hashable, Sendable {
    public let taskId: String
    public let readAt: String?
    public let latestCommentAt: String?
    public let unreadCount: Int
    public let comments: [TaskCommentEntry]

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case readAt = "read_at"
        case latestCommentAt = "latest_comment_at"
        case unreadCount = "unread_count"
        case comments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        taskId = (try? container.decodeIfPresent(String.self, forKey: .taskId)) ?? ""
        readAt = try? container.decodeIfPresent(String.self, forKey: .readAt)
        latestCommentAt = try? container.decodeIfPresent(String.self, forKey: .latestCommentAt)
        unreadCount = (try? container.decodeIfPresent(Int.self, forKey: .unreadCount)) ?? 0
        comments = (try? container.decodeIfPresent(K9LossyArray<TaskCommentEntry>.self, forKey: .comments))?.elements ?? []
    }
}

public struct CommentFeedItem: Decodable, Identifiable, Hashable, Sendable {
    public let taskId: String
    public let entry: TaskCommentEntry

    public var id: String { entry.id }

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        taskId = try container.decode(String.self, forKey: .taskId)
        entry = try TaskCommentEntry(from: decoder)
    }
}

public struct CommentFeedResponse: Decodable, Hashable, Sendable {
    public let entries: [CommentFeedItem]

    enum CodingKeys: String, CodingKey {
        case entries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = (try? container.decodeIfPresent(K9LossyArray<CommentFeedItem>.self, forKey: .entries))?.elements ?? []
    }
}

public enum K9CommentFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case unread
    case prs
    case issues

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return String(localized: "comments.filter.all", defaultValue: "All")
        case .unread: return String(localized: "comments.filter.unread", defaultValue: "Unread")
        case .prs: return String(localized: "comments.filter.prs", defaultValue: "PR")
        case .issues: return String(localized: "comments.filter.issues", defaultValue: "Issue")
        }
    }
}

public struct TaskCommentTranslation: Decodable, Hashable, Sendable {
    public let commentId: String
    public let sameLanguage: Bool
    public let text: String

    enum CodingKeys: String, CodingKey {
        case commentId = "comment_id"
        case sameLanguage = "same_language"
        case text
    }
}

public struct CommentTranslationsResponse: Decodable, Hashable, Sendable {
    public let language: String
    public let translations: [TaskCommentTranslation]
}

public struct TaskCommentSummary: Decodable, Hashable, Sendable {
    public let language: String
    public let summary: String
    public let points: [String]
    public let commentCount: Int
    public let latestCommentAt: String?
    public let generatedAt: String
    public let provider: String

    enum CodingKeys: String, CodingKey {
        case language
        case summary
        case points
        case commentCount = "comment_count"
        case latestCommentAt = "latest_comment_at"
        case generatedAt = "generated_at"
        case provider
    }
}

public struct CommentSummaryResponse: Decodable, Hashable, Sendable {
    public let summary: TaskCommentSummary?
}

public struct GitHubCommentComposeResponse: Decodable, Hashable, Sendable {
    public let language: String
    public let body: String
}

public struct GitHubCommentPostResponse: Decodable, Hashable, Sendable {
    public let url: String?
    public let comments: TaskCommentsResponse?
}

public enum K9GitHubLanguage {
    public static let defaultCode = "en"

    public static let options: [(code: String, title: String)] = [
        ("en", "English"),
        ("zh-CN", "简体中文"),
        ("zh-TW", "繁體中文"),
        ("ja", "日本語"),
        ("ko", "한국어"),
        ("es", "Español"),
        ("fr", "Français"),
        ("de", "Deutsch"),
        ("pt-BR", "Português (Brasil)"),
        ("ru", "Русский")
    ]

    public static func code(_ value: String?) -> String {
        guard let value, options.contains(where: { $0.code == value }) else { return defaultCode }
        return value
    }

    public static func title(for value: String?) -> String {
        let resolved = code(value)
        return options.first { $0.code == resolved }?.title ?? resolved
    }
}

public struct K9GitHubCommentDraft: Hashable, Sendable {
    public var notes: String = ""
    public var body: String?
    public var bodyLanguage: String?
    public var isComposing = false
    public var isPosting = false
    public var error: String?

    public var isEmpty: Bool {
        notes.isEmpty && body == nil && !isComposing && !isPosting && error == nil
    }
}

public enum K9CommentTranslationState: Hashable, Sendable {
    case translating
    case translated(String)
    case sameLanguage
    case failed(String)
}

public struct K9CommentSummaryState: Hashable, Sendable {
    public var sourceKey: String
    public var summary: TaskCommentSummary?
    public var isLoading: Bool
    public var error: String?
}

public struct K9CommentFocus: Hashable, Sendable {
    public let taskId: String
    public let commentId: String
    public let requestId: Int
}

public struct ProviderBilling: Hashable, Sendable {
    public var monthlyBudgetUsd: Double?
    public var inputUsdPerMtok: Double?
    public var outputUsdPerMtok: Double?
    public var cacheReadUsdPerMtok: Double?
    public var cacheWriteUsdPerMtok: Double?

    public var payloadValues: [(String, Double?)] {
        [
            ("monthly_budget_usd", monthlyBudgetUsd),
            ("input_usd_per_mtok", inputUsdPerMtok),
            ("output_usd_per_mtok", outputUsdPerMtok),
            ("cache_read_usd_per_mtok", cacheReadUsdPerMtok),
            ("cache_write_usd_per_mtok", cacheWriteUsdPerMtok)
        ]
    }
}

public enum ApiUsagePurpose {
    public static func label(for purpose: String) -> String {
        switch purpose {
        case "issue_triage": return String(localized: "Issue Triage")
        case "issue_brief": return String(localized: "Issue Summary")
        case "pr_screen": return String(localized: "PR Screening")
        case "draft_comment": return String(localized: "Comment Draft")
        case "decision_summary": return String(localized: "Decision Summary")
        case "k9_agent": return String(localized: "K9 Agent")
        case "project_draft": return String(localized: "Project Document Draft")
        case "comment_translation": return String(localized: "Comment Translation")
        case "comment_summary": return String(localized: "Comment Summary")
        case "comment_compose": return String(localized: "Comment Writing")
        case "memory": return String(localized: "Agent Memory")
        case "connection_test": return String(localized: "Connection Test")
        default: return String(localized: "Other")
        }
    }
}

public struct OriginUpdate: Codable, Hashable, Sendable {
    public let repoPath: String
    public let origin: String
    public let repo: String
    public let command: String

    enum CodingKeys: String, CodingKey {
        case repoPath = "repo_path"
        case origin
        case repo
        case command
    }
}

public struct SettingsPayload: Codable, Hashable, Sendable {
    public var configPath: String
    public var k9Home: String
    public var envPath: String
    public var values: SettingsValues
    public var providers: [SettingsProvider]
    public var engines: [SettingsEngine]
    public var agentModel: String?
    public var githubLogin: String?
    public var server: SettingsServerInfo
    public var simulators: [SettingsSimulator]
    public var simulatorDeviceTypes: [SettingsDeviceType]
    public var simulatorRuntimes: [SettingsRuntime]
    public var projects: [ProjectSummary]?
    public var configLayout: String?
    public var configProblems: [String]?
    public var originUpdate: OriginUpdate?
    public var documentInlineLimit: Int?
    public var apiUsage: ApiUsageReport?
    public var agentModelBudgetBlocked: Bool?
    public var agentModelProblem: String?
    public var memoryWaiting: String?
    public var skills: [SettingsSkill]?
    public var subscriptions: [SettingsSubscription]
    public var environment: SetupEnvironment?

    enum CodingKeys: String, CodingKey {
        case configPath = "config_path"
        case k9Home = "k9_home"
        case envPath = "env_path"
        case values
        case providers
        case engines
        case agentModel = "agent_model"
        case githubLogin = "github_login"
        case server
        case simulators
        case simulatorDeviceTypes = "simulator_device_types"
        case simulatorRuntimes = "simulator_runtimes"
        case projects
        case configLayout = "config_layout"
        case configProblems = "config_problems"
        case originUpdate = "origin_update"
        case documentInlineLimit = "document_inline_limit"
        case apiUsage = "api_usage"
        case agentModelBudgetBlocked = "agent_model_budget_blocked"
        case agentModelProblem = "agent_model_problem"
        case memoryWaiting = "memory_waiting"
        case skills
        case subscriptions
        case environment
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        configPath = try container.decode(String.self, forKey: .configPath)
        k9Home = try container.decode(String.self, forKey: .k9Home)
        envPath = try container.decode(String.self, forKey: .envPath)
        values = try container.decode(SettingsValues.self, forKey: .values)
        providers = try container.decodeIfPresent([SettingsProvider].self, forKey: .providers) ?? []
        engines = try container.decodeIfPresent([SettingsEngine].self, forKey: .engines) ?? []
        agentModel = try container.decodeIfPresent(String.self, forKey: .agentModel)
        githubLogin = try container.decodeIfPresent(String.self, forKey: .githubLogin)
        server = try container.decode(SettingsServerInfo.self, forKey: .server)
        simulators = try container.decodeIfPresent([SettingsSimulator].self, forKey: .simulators) ?? []
        simulatorDeviceTypes = try container.decodeIfPresent([SettingsDeviceType].self, forKey: .simulatorDeviceTypes) ?? []
        simulatorRuntimes = try container.decodeIfPresent([SettingsRuntime].self, forKey: .simulatorRuntimes) ?? []
        projects = (try? container.decodeIfPresent(K9LossyArray<ProjectSummary>.self, forKey: .projects))?.elements
        configLayout = try? container.decodeIfPresent(String.self, forKey: .configLayout)
        configProblems = try? container.decodeIfPresent([String].self, forKey: .configProblems)
        originUpdate = try? container.decodeIfPresent(OriginUpdate.self, forKey: .originUpdate)
        documentInlineLimit = try? container.decodeIfPresent(Int.self, forKey: .documentInlineLimit)
        apiUsage = try? container.decodeIfPresent(ApiUsageReport.self, forKey: .apiUsage)
        agentModelBudgetBlocked = try? container.decodeIfPresent(Bool.self, forKey: .agentModelBudgetBlocked)
        agentModelProblem = (try? container.decodeIfPresent(String.self, forKey: .agentModelProblem)).flatMap { $0.isEmpty ? nil : $0 }
        memoryWaiting = try? container.decodeIfPresent(String.self, forKey: .memoryWaiting)
        skills = (try? container.decodeIfPresent(K9LossyArray<SettingsSkill>.self, forKey: .skills))?.elements
        subscriptions = (try? container.decodeIfPresent(K9LossyArray<SettingsSubscription>.self, forKey: .subscriptions))?.elements ?? []
        environment = try? container.decodeIfPresent(SetupEnvironment.self, forKey: .environment)
    }

    public var readyChannel: SettingsProvider? {
        for name in [values.activeProvider] + values.fallbackProviders {
            if let provider = providers.first(where: { $0.name == name && $0.keyConfigured }) {
                return provider
            }
        }
        return nil
    }

    public var hasReadyChannel: Bool {
        readyChannel != nil
    }

    public var hasRepository: Bool {
        guard let projects else { return !values.repo.isEmpty }
        return projects.contains { !$0.repos.isEmpty }
    }

    public func providerOrderUses(_ subscription: SettingsSubscription) -> Bool {
        let order = [values.activeProvider] + values.fallbackProviders
        return subscription.channels.contains { order.contains($0) }
    }

    public func canUseSubscription(_ subscription: SettingsSubscription) -> Bool {
        subscription.signedIn && !providerOrderUses(subscription)
    }

    public func subscription(for provider: SettingsProvider) -> SettingsSubscription? {
        guard provider.isSubscription else { return nil }
        if let id = provider.subscription, let match = subscriptions.first(where: { $0.id == id }) {
            return match
        }
        return subscriptions.first { $0.channels.contains(provider.name) || $0.providerType == provider.type }
    }
}

public struct SettingsValues: Codable, Hashable, Sendable {
    public var repo: String
    public var repoPath: String
    public var worktreeRoot: String
    public var maxConcurrency: Int
    public var pollIntervalSeconds: Int
    public var stallTimeoutMinutes: Int
    public var finishedTabCloseMinutes: Int?
    public var draftOnly: Bool
    public var autoPollGithub: Bool
    public var reportLanguage: String
    public var githubLanguage: String?
    public var macosPopup: Bool
    public var memoryEnabled: Bool?
    public var memoryDailyLimitUsd: Int?
    public var skillsDisabled: [String]?
    public var k9AgentShell: Bool?
    public var selfAuthors: [String]
    public var selfPrMode: String
    public var autonomy: AutonomyConfig
    public var activeProvider: String
    public var fallbackProviders: [String]
    public var providerEffort: String
    public var activeEngine: String
    public var fallbackEngines: [String]
    public var engineEffort: String
    public var simulatorNames: [String]
    public var simulatorUdids: [String]
    public var simulatorMaxInUse: Int?
    public var buildCacheEnabled: Bool
    public var buildCacheRoot: String
    public var deviceDerivedPath: String
    public var enableCas: Bool

    enum CodingKeys: String, CodingKey {
        case repo
        case repoPath = "repo_path"
        case worktreeRoot = "worktree_root"
        case maxConcurrency = "max_concurrency"
        case pollIntervalSeconds = "poll_interval_seconds"
        case stallTimeoutMinutes = "stall_timeout_minutes"
        case finishedTabCloseMinutes = "finished_tab_close_minutes"
        case draftOnly = "draft_only"
        case autoPollGithub = "auto_poll_github"
        case reportLanguage = "report_language"
        case githubLanguage = "github_language"
        case macosPopup = "macos_popup"
        case memoryEnabled = "memory_enabled"
        case memoryDailyLimitUsd = "memory_daily_limit_usd"
        case skillsDisabled = "skills_disabled"
        case k9AgentShell = "k9_agent_shell"
        case selfAuthors = "self_authors"
        case selfPrMode = "self_pr_mode"
        case autonomy
        case activeProvider = "active_provider"
        case fallbackProviders = "fallback_providers"
        case providerEffort = "provider_effort"
        case activeEngine = "active_engine"
        case fallbackEngines = "fallback_engines"
        case engineEffort = "engine_effort"
        case simulatorNames = "simulator_names"
        case simulatorUdids = "simulator_udids"
        case simulatorMaxInUse = "simulator_max_in_use"
        case buildCacheEnabled = "build_cache_enabled"
        case buildCacheRoot = "build_cache_root"
        case deviceDerivedPath = "device_derived_path"
        case enableCas = "enable_cas"
    }
}

public enum K9Effort {
    public static func label(for raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "low": return String(localized: "Low")
        case "medium": return String(localized: "Medium")
        case "high": return String(localized: "High")
        case "xhigh": return String(localized: "Extra High")
        case "max": return String(localized: "Max")
        default: return raw
        }
    }
}

public struct SettingsProvider: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var type: String
    public var model: String
    public var apiKeyEnv: String
    public var baseUrl: String?
    public var keyConfigured: Bool
    public var monthlyBudgetUsd: Double?
    public var inputUsdPerMtok: Double?
    public var outputUsdPerMtok: Double?
    public var cacheReadUsdPerMtok: Double?
    public var cacheWriteUsdPerMtok: Double?
    public var auth: String
    public var subscription: String?

    public var id: String { name }

    public static func typeLabel(_ type: String) -> String {
        switch type {
        case "anthropic": return "Anthropic"
        case "gemini": return "Gemini"
        case "openai": return "OpenAI"
        default: return type
        }
    }

    public var isSubscription: Bool { auth == ProviderAuth.subscription }

    enum CodingKeys: String, CodingKey {
        case name
        case type
        case model
        case apiKeyEnv = "api_key_env"
        case baseUrl = "base_url"
        case keyConfigured = "key_configured"
        case monthlyBudgetUsd = "monthly_budget_usd"
        case inputUsdPerMtok = "input_usd_per_mtok"
        case outputUsdPerMtok = "output_usd_per_mtok"
        case cacheReadUsdPerMtok = "cache_read_usd_per_mtok"
        case cacheWriteUsdPerMtok = "cache_write_usd_per_mtok"
        case auth
        case subscription
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        type = try container.decode(String.self, forKey: .type)
        model = try container.decode(String.self, forKey: .model)
        apiKeyEnv = (try? container.decodeIfPresent(String.self, forKey: .apiKeyEnv)) ?? ""
        baseUrl = try? container.decodeIfPresent(String.self, forKey: .baseUrl)
        keyConfigured = (try? container.decodeIfPresent(Bool.self, forKey: .keyConfigured)) ?? false
        monthlyBudgetUsd = try? container.decodeIfPresent(Double.self, forKey: .monthlyBudgetUsd)
        inputUsdPerMtok = try? container.decodeIfPresent(Double.self, forKey: .inputUsdPerMtok)
        outputUsdPerMtok = try? container.decodeIfPresent(Double.self, forKey: .outputUsdPerMtok)
        cacheReadUsdPerMtok = try? container.decodeIfPresent(Double.self, forKey: .cacheReadUsdPerMtok)
        cacheWriteUsdPerMtok = try? container.decodeIfPresent(Double.self, forKey: .cacheWriteUsdPerMtok)
        auth = (try? container.decodeIfPresent(String.self, forKey: .auth)) ?? ProviderAuth.apiKey
        subscription = try? container.decodeIfPresent(String.self, forKey: .subscription)
    }
}

public enum ProviderAuth {
    public static let apiKey = "api_key"
    public static let subscription = "subscription"
}

public struct SettingsSubscription: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var plan: String
    public var providerType: String
    public var defaultModel: String
    public var signedIn: Bool
    public var account: String?
    public var expiresAt: String?
    public var channels: [String]
    public var problem: String?

    enum CodingKeys: String, CodingKey {
        case id
        case label
        case plan
        case providerType = "provider_type"
        case defaultModel = "default_model"
        case signedIn = "signed_in"
        case account
        case expiresAt = "expires_at"
        case channels
        case problem
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = (try? container.decodeIfPresent(String.self, forKey: .label)) ?? id
        plan = (try? container.decodeIfPresent(String.self, forKey: .plan)) ?? ""
        providerType = (try? container.decodeIfPresent(String.self, forKey: .providerType)) ?? ""
        defaultModel = (try? container.decodeIfPresent(String.self, forKey: .defaultModel)) ?? ""
        signedIn = (try? container.decodeIfPresent(Bool.self, forKey: .signedIn)) ?? false
        account = try? container.decodeIfPresent(String.self, forKey: .account)
        expiresAt = try? container.decodeIfPresent(String.self, forKey: .expiresAt)
        channels = (try? container.decodeIfPresent([String].self, forKey: .channels)) ?? []
        problem = (try? container.decodeIfPresent(String.self, forKey: .problem)).flatMap { $0.isEmpty ? nil : $0 }
    }

    public var localizedLabel: String {
        id == "chatgpt" ? String(localized: "ChatGPT") : label
    }

    public var localizedPlan: String {
        plan == "ChatGPT Plus or Pro" ? String(localized: "ChatGPT Plus or Pro") : plan
    }
}

public struct SetupCheck: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var required: Bool
    public var status: String
    public var title: String
    public var detail: String?
    public var fix: String?
    public var link: String?

    public var displayLabel: String {
        switch status {
        case "ok": return String(localized: "Found")
        case "missing": return String(localized: "Missing")
        default: return String(localized: "Needs Attention")
        }
    }

    public var tone: K9StatusTone {
        switch status {
        case "ok": return .green
        case "missing": return .red
        default: return .amber
        }
    }

    public var symbolName: String {
        switch status {
        case "ok": return "checkmark.circle.fill"
        case "missing": return "xmark.circle.fill"
        default: return "exclamationmark.triangle.fill"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id
        case required
        case status
        case title
        case detail
        case fix
        case link
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        required = (try? container.decodeIfPresent(Bool.self, forKey: .required)) ?? false
        status = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? "warning"
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? id
        detail = try? container.decodeIfPresent(String.self, forKey: .detail)
        fix = try? container.decodeIfPresent(String.self, forKey: .fix)
        link = try? container.decodeIfPresent(String.self, forKey: .link)
    }

    public var isOk: Bool { status == "ok" }
    public var isMissing: Bool { status == "missing" }
}

public struct SetupEnvironment: Codable, Hashable, Sendable {
    public var checkedAt: String
    public var checks: [SetupCheck]

    enum CodingKeys: String, CodingKey {
        case checkedAt = "checked_at"
        case checks
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        checkedAt = (try? container.decodeIfPresent(String.self, forKey: .checkedAt)) ?? ""
        checks = (try? container.decodeIfPresent(K9LossyArray<SetupCheck>.self, forKey: .checks))?.elements ?? []
    }

    public var hasMissingRequired: Bool {
        checks.contains { $0.required && $0.isMissing }
    }
}

public struct SubscriptionLoginOption: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let description: String?

    enum CodingKeys: String, CodingKey {
        case id
        case label
        case description
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = (try? container.decodeIfPresent(String.self, forKey: .label)) ?? id
        description = try? container.decodeIfPresent(String.self, forKey: .description)
    }
}

public struct SubscriptionLoginPrompt: Decodable, Hashable, Sendable {
    public let promptId: String
    public let type: String
    public let message: String
    public let placeholder: String?
    public let options: [SubscriptionLoginOption]

    enum CodingKeys: String, CodingKey {
        case promptId = "prompt_id"
        case type
        case message
        case placeholder
        case options
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        promptId = try container.decode(String.self, forKey: .promptId)
        type = (try? container.decodeIfPresent(String.self, forKey: .type)) ?? "text"
        message = (try? container.decodeIfPresent(String.self, forKey: .message)) ?? ""
        placeholder = try? container.decodeIfPresent(String.self, forKey: .placeholder)
        options = (try? container.decodeIfPresent(K9LossyArray<SubscriptionLoginOption>.self, forKey: .options))?.elements ?? []
    }
}

public struct SubscriptionLoginDeviceCode: Decodable, Hashable, Sendable {
    public let userCode: String
    public let verificationUri: String
    public let expiresAt: String?

    enum CodingKeys: String, CodingKey {
        case userCode = "user_code"
        case verificationUri = "verification_uri"
        case expiresAt = "expires_at"
    }
}

public struct SubscriptionLoginFlow: Decodable, Hashable, Sendable, Identifiable {
    public let flowId: String
    public let subscription: String
    public let status: String
    public let authUrl: String?
    public let instructions: String?
    public let deviceCode: SubscriptionLoginDeviceCode?
    public let prompt: SubscriptionLoginPrompt?
    public let progress: String?
    public let error: String?
    public let channel: String?
    public let activated: Bool
    public let account: String?
    public let startedAt: String
    public let finishedAt: String?

    public var id: String { flowId }
    public var isRunning: Bool { status == "running" }
    public var isSucceeded: Bool { status == "succeeded" }
    public var isFailed: Bool { status == "failed" }
    public var isCancelled: Bool { status == "cancelled" }

    enum CodingKeys: String, CodingKey {
        case flowId = "flow_id"
        case subscription
        case status
        case authUrl = "auth_url"
        case instructions
        case deviceCode = "device_code"
        case prompt
        case progress
        case error
        case channel
        case activated
        case account
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        flowId = try container.decode(String.self, forKey: .flowId)
        subscription = (try? container.decodeIfPresent(String.self, forKey: .subscription)) ?? ""
        status = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? "running"
        authUrl = try? container.decodeIfPresent(String.self, forKey: .authUrl)
        instructions = try? container.decodeIfPresent(String.self, forKey: .instructions)
        deviceCode = try? container.decodeIfPresent(SubscriptionLoginDeviceCode.self, forKey: .deviceCode)
        prompt = try? container.decodeIfPresent(SubscriptionLoginPrompt.self, forKey: .prompt)
        progress = try? container.decodeIfPresent(String.self, forKey: .progress)
        error = try? container.decodeIfPresent(String.self, forKey: .error)
        channel = try? container.decodeIfPresent(String.self, forKey: .channel)
        activated = (try? container.decodeIfPresent(Bool.self, forKey: .activated)) ?? false
        account = try? container.decodeIfPresent(String.self, forKey: .account)
        startedAt = (try? container.decodeIfPresent(String.self, forKey: .startedAt)) ?? ""
        finishedAt = try? container.decodeIfPresent(String.self, forKey: .finishedAt)
    }

    public init(failing flow: SubscriptionLoginFlow, error: String) {
        flowId = flow.flowId
        subscription = flow.subscription
        status = "failed"
        authUrl = flow.authUrl
        instructions = flow.instructions
        deviceCode = nil
        prompt = nil
        progress = nil
        self.error = error
        channel = nil
        activated = false
        account = nil
        startedAt = flow.startedAt
        finishedAt = flow.finishedAt
    }
}

public struct ProviderTestResult: Decodable, Hashable, Sendable {
    public let ok: Bool
    public let latencyMs: Int
    public let error: String?
    public let model: String

    enum CodingKeys: String, CodingKey {
        case ok
        case latencyMs = "latency_ms"
        case error
        case model
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? container.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        if let integer = try? container.decodeIfPresent(Int.self, forKey: .latencyMs) {
            latencyMs = integer
        } else {
            latencyMs = Int(((try? container.decodeIfPresent(Double.self, forKey: .latencyMs)) ?? 0).rounded())
        }
        error = try? container.decodeIfPresent(String.self, forKey: .error)
        model = (try? container.decodeIfPresent(String.self, forKey: .model)) ?? ""
    }
}

public struct SettingsEngine: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var command: String
    public var args: [String]
    public var promptMode: String
    public var installed: Bool
    public var commandPath: String?

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case command
        case args
        case promptMode = "prompt_mode"
        case installed
        case commandPath = "command_path"
    }
}

public struct SettingsSkill: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var description: String
    public var location: String
    public var byNameOnly: Bool
    public var enabled: Bool

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case description
        case location
        case byNameOnly = "by_name_only"
        case enabled
    }
}

public struct SettingsServerInfo: Codable, Hashable, Sendable {
    public var pid: Int
    public var startedAt: String
    public var pollIntervalEffectiveSeconds: Int
    public var paused: Bool
    public var lastTickAt: String?

    enum CodingKeys: String, CodingKey {
        case pid
        case startedAt = "started_at"
        case pollIntervalEffectiveSeconds = "poll_interval_effective_seconds"
        case paused
        case lastTickAt = "last_tick_at"
    }
}

public struct SettingsSimulator: Codable, Hashable, Sendable, Identifiable {
    public var udid: String
    public var name: String
    public var model: String
    public var runtime: String
    public var family: String
    public var state: String
    public var inPool: Bool
    public var poolReason: String?
    public var leasedTaskId: String?

    public var id: String { udid }

    enum CodingKeys: String, CodingKey {
        case udid
        case name
        case model
        case runtime
        case family
        case state
        case inPool = "in_pool"
        case poolReason = "pool_reason"
        case leasedTaskId = "leased_task_id"
    }
}

public struct SettingsDeviceType: Codable, Hashable, Sendable, Identifiable {
    public var identifier: String
    public var name: String
    public var family: String

    public var id: String { identifier }

    enum CodingKeys: String, CodingKey {
        case identifier
        case name
        case family
    }
}

public struct SettingsRuntime: Codable, Hashable, Sendable, Identifiable {
    public var identifier: String
    public var name: String
    public var supportedDeviceTypes: [String]

    public var id: String { identifier }

    enum CodingKeys: String, CodingKey {
        case identifier
        case name
        case supportedDeviceTypes = "supported_device_types"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        identifier = try container.decode(String.self, forKey: .identifier)
        name = try container.decode(String.self, forKey: .name)
        supportedDeviceTypes = try container.decodeIfPresent([String].self, forKey: .supportedDeviceTypes) ?? []
    }

    public func supports(_ deviceType: String) -> Bool {
        supportedDeviceTypes.isEmpty || supportedDeviceTypes.contains(deviceType)
    }
}

public enum IpcAction: String, Codable, Sendable, CaseIterable {
    case ping = "ping"
    case status = "status"
    case subscribe = "subscribe"
    case tick = "tick"
    case refreshTask = "refresh_task"
    case gc = "gc"
    case pause = "pause"
    case resume = "resume"
    case enqueuePr = "enqueue_pr"
    case enqueueIssue = "enqueue_issue"
    case dispatchTask = "dispatch_task"
    case rerunTask = "rerun_task"
    case killTask = "kill_task"
    case captureRex = "capture_rex"
    case focusRex = "focus_rex"
    case reportProgress = "report_progress"
    case skipTask = "skip_task"
    case holdTask = "hold_task"
    case unholdTask = "unhold_task"
    case archiveTask = "archive_task"
    case unarchiveTask = "unarchive_task"
    case cycleProvider = "cycle_provider"
    case cycleEngine = "cycle_engine"
    case setProvider = "set_provider"
    case setEngine = "set_engine"
    case approveDraft = "approve_draft"
    case dismissDraft = "dismiss_draft"
    case regenerateDraft = "regenerate_draft"
    case refreshDecisionSummary = "refresh_decision_summary"
    case implementIssue = "implement_issue"
    case createPrFromIssue = "create_pr_from_issue"
    case createFeatureEval = "create_feature_eval"
    case approveEvaluation = "approve_evaluation"
    case rejectEvaluation = "reject_evaluation"
    case testEvaluation = "test_evaluation"
    case followupTask = "followup_task"
    case getTaskConversation = "get_task_conversation"
    case getTaskRexConversations = "get_task_rex_conversations"
    case getFollowupTranscript = "get_followup_transcript"
    case fixCi = "fix_ci"
    case cancelFixCi = "cancel_fix_ci"
    case approvePrWorkflows = "approve_pr_workflows"
    case mergePr = "merge_pr"
    case mergeLocalTask = "merge_local_task"
    case cancelAutoMerge = "cancel_auto_merge"
    case closeTask = "close_task"
    case installOnDevice = "install_on_device"
    case previewStart = "preview_start"
    case previewStop = "preview_stop"
    case replyReviewThread = "reply_review_thread"
    case triageReviewThreads = "triage_review_threads"
    case setTaskAutonomy = "set_task_autonomy"
    case runIndependentVerify = "run_independent_verify"
    case runInterrogate = "run_interrogate"
    case getDecisionLog = "get_decision_log"
    case restackStack = "restack_stack"
    case shipStack = "ship_stack"
    case auditDisk = "audit_disk"
    case cleanDisk = "clean_disk"
    case memoryList = "memory_list"
    case enqueueLocalBranch = "enqueue_local_branch"
    case dispatchAdhoc = "dispatch_adhoc"
    case scanCommentSlop = "scan_comment_slop"
    case workbenchSend = "workbench_send"
    case workbenchGetSession = "workbench_get_session"
    case workbenchStop = "workbench_stop"
    case workbenchArchive = "workbench_archive"
    case workbenchUnarchive = "workbench_unarchive"
    case workbenchRename = "workbench_rename"
    case workbenchCompact = "workbench_compact"
    case workbenchConfirmAction = "workbench_confirm_action"
    case workbenchCancelAction = "workbench_cancel_action"
    case workbenchCloseQuestion = "workbench_close_question"
    case settingsGet = "settings_get"
    case settingsSet = "settings_set"
    case settingsUpsertProvider = "settings_upsert_provider"
    case settingsRemoveProvider = "settings_remove_provider"
    case settingsUpsertEngine = "settings_upsert_engine"
    case settingsRemoveEngine = "settings_remove_engine"
    case settingsCreateSimulator = "settings_create_simulator"
    case settingsUpsertProject = "settings_upsert_project"
    case settingsRemoveProject = "settings_remove_project"
    case settingsUpsertRepo = "settings_upsert_repo"
    case settingsRemoveRepo = "settings_remove_repo"
    case getProjectDocument = "get_project_document"
    case setProjectDocument = "set_project_document"
    case draftProjectDocument = "draft_project_document"
    case getProjectDocumentDraft = "get_project_document_draft"
    case stopProjectDocumentDraft = "stop_project_document_draft"
    case dismissProjectDocumentDraft = "dismiss_project_document_draft"
    case getApiUsage = "get_api_usage"
    case getTaskApiUsage = "get_task_api_usage"
    case getTaskComments = "get_task_comments"
    case getCommentFeed = "get_comment_feed"
    case translateComments = "translate_comments"
    case summarizeComments = "summarize_comments"
    case setCommentsRead = "set_comments_read"
    case composeGitHubComment = "compose_github_comment"
    case postGitHubComment = "post_github_comment"
    case settingsSetSecret = "settings_set_secret"
    case subscriptionLoginStart = "subscription_login_start"
    case subscriptionLoginRespond = "subscription_login_respond"
    case subscriptionLoginCancel = "subscription_login_cancel"
    case subscriptionLoginGet = "subscription_login_get"
    case subscriptionLogout = "subscription_logout"
    case subscriptionUse = "subscription_use"
    case providerTest = "provider_test"
    case environmentCheck = "environment_check"
    case shutdown = "shutdown"
}

public enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value):
            try container.encode(value)
        case .int(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .bool(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        if case .int(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    public func decoded<T: Decodable>(as type: T.Type) -> T? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

public struct IpcRequest: Encodable, Sendable {
    public let id: String
    public let action: IpcAction
    public let payload: [String: JSONValue]?

    public init(id: String, action: IpcAction, payload: [String: JSONValue]? = nil) {
        self.id = id
        self.action = action
        self.payload = payload
    }
}

public enum IpcEventType: String, Codable, Sendable {
    case response
    case snapshot
    case shutdown
    case log
    case settingsUpdated = "settings_updated"
    case workbenchStream = "workbench_stream"
}

public struct IpcEvent: Decodable, Sendable {
    public let type: IpcEventType
    public let id: String?
    public let ok: Bool?
    public let error: String?
    public let data: JSONValue?
    public let snapshot: ServerSnapshot?
    public let message: String?
    public let stream: WorkbenchStreamEvent?

    func replacingError(_ error: String) -> IpcEvent {
        IpcEvent(type: type, id: id, ok: ok, error: error, data: data, snapshot: snapshot, message: message, stream: stream)
    }
}

public struct IpcTypedEvent<T: Decodable & Sendable>: Decodable, Sendable {
    public let type: IpcEventType
    public let id: String?
    public let ok: Bool?
    public let error: String?
    public let data: T?
    public let snapshot: ServerSnapshot?

    private enum CodingKeys: String, CodingKey {
        case type
        case id
        case ok
        case error
        case data
        case snapshot
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(IpcEventType.self, forKey: .type)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        ok = try container.decodeIfPresent(Bool.self, forKey: .ok)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        data = try? container.decodeIfPresent(T.self, forKey: .data)
        snapshot = try? container.decodeIfPresent(ServerSnapshot.self, forKey: .snapshot)
    }

    private init(type: IpcEventType, id: String?, ok: Bool?, error: String?, data: T?, snapshot: ServerSnapshot?) {
        self.type = type
        self.id = id
        self.ok = ok
        self.error = error
        self.data = data
        self.snapshot = snapshot
    }

    func replacingError(_ error: String) -> IpcTypedEvent<T> {
        IpcTypedEvent(type: type, id: id, ok: ok, error: error, data: data, snapshot: snapshot)
    }
}

public struct K9NavigationLocation: Hashable, Sendable {
    public let tab: K9Tab
    public let taskId: String?
    public let workbenchSessionId: String?
    public let workbenchTaskId: String?
    public var projectScopeId: String? = nil
    public var commentId: String? = nil
}

public enum K9Tab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview
    case comments
    case workbench
    case prs
    case issues
    case evaluations
    case local
    case liveRex
    case runtime
    case settings

    public var id: String { rawValue }

    public var showsTaskList: Bool {
        self != .comments && self != .workbench && self != .liveRex && self != .runtime && self != .settings
    }

    public var isBrowseTab: Bool {
        self == .prs || self == .issues || self == .evaluations || self == .local
    }

    public var isToolTab: Bool {
        self == .liveRex || self == .runtime
    }

    public var title: String {
        switch self {
        case .overview: return String(localized: "tab.overview", defaultValue: "Overview")
        case .comments: return String(localized: "Comments")
        case .workbench: return String(localized: "Workbench")
        case .prs: return String(localized: "Pull Requests")
        case .issues: return String(localized: "Issues")
        case .evaluations: return String(localized: "tab.evaluations", defaultValue: "Evaluations")
        case .local: return String(localized: "Local Branches")
        case .liveRex: return String(localized: "Live Rex")
        case .runtime: return String(localized: "Runtime & Logs")
        case .settings: return String(localized: "Settings")
        }
    }

    public var shortTitle: String {
        switch self {
        case .overview: return String(localized: "tab.overview", defaultValue: "Overview")
        case .comments: return String(localized: "Comments")
        case .workbench: return String(localized: "Workbench")
        case .prs: return String(localized: "PRs")
        case .issues: return String(localized: "Issues")
        case .evaluations: return String(localized: "tab.evaluations", defaultValue: "Evaluations")
        case .local: return String(localized: "Local")
        case .liveRex: return String(localized: "Live Rex")
        case .runtime: return String(localized: "Runtime")
        case .settings: return String(localized: "Settings")
        }
    }

    public var symbolName: String {
        switch self {
        case .overview: return "tray.full"
        case .comments: return "bubble.left.and.bubble.right"
        case .workbench: return "square.grid.2x2"
        case .prs: return "arrow.triangle.pull"
        case .issues: return "exclamationmark.circle"
        case .evaluations: return "lightbulb.max"
        case .local: return "arrow.triangle.branch"
        case .liveRex: return "terminal"
        case .runtime: return "waveform.path.ecg"
        case .settings: return "gearshape"
        }
    }
}

public enum InspectorTab: Hashable, Sendable {
    case overview
    case agent
    case liveRex

    public var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .agent: String(localized: "Agent Follow-up")
        case .liveRex: String(localized: "Live Rex")
        }
    }

    public var symbolName: String {
        switch self {
        case .overview: "doc.text"
        case .agent: "ellipsis.bubble"
        case .liveRex: "terminal"
        }
    }
}

public enum K9FilterMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case active = "active"
    case comments = "comments"
    case needsDecision = "needs_decision"
    case running = "running"
    case ready = "ready"
    case onHold = "on_hold"
    case archived = "archived"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .active: return String(localized: "Active")
        case .comments: return String(localized: "Comments")
        case .needsDecision: return String(localized: "Decision")
        case .running: return String(localized: "Running")
        case .ready: return String(localized: "Ready")
        case .onHold: return String(localized: "On Hold")
        case .archived: return String(localized: "Archived")
        }
    }

    public func matches(_ task: TaskRecord) -> Bool {
        switch self {
        case .active:
            return task.status != .archived && task.status != .onHold
        case .comments:
            return task.status != .archived && task.latestCommentAt != nil
        case .needsDecision:
            return task.status == .needsDecision || task.status == .needsReview
        case .running:
            return task.status == .running || task.status == .awaitingInput || task.status == .queued || task.status == .triaging
        case .ready:
            return task.status == .readyToMerge || task.status == .tookOverAndFixed || task.status == .reproduced || task.status == .fixReadyForPr
        case .onHold:
            return task.status == .onHold
        case .archived:
            return task.status == .archived
        }
    }
}

public struct K9OutdatedServer: Equatable, Sendable {
    public let executable: String?
    public let stillOutdatedAfterRestart: Bool
}

public enum K9ConnectionState: String, Equatable, Sendable {
    case connecting
    case connected
    case disconnected
    case serverStopped

    public var label: String {
        switch self {
        case .connecting: return String(localized: "Connecting")
        case .connected: return String(localized: "Running")
        case .disconnected: return String(localized: "Reconnecting")
        case .serverStopped: return String(localized: "Stopped")
        }
    }

    public var statusLine: String {
        switch self {
        case .connecting: return String(localized: "Connecting…")
        case .connected: return String(localized: "Running")
        case .disconnected: return String(localized: "Reconnecting…")
        case .serverStopped: return String(localized: "Stopped")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .connected: return .green
        case .connecting, .disconnected: return .blue
        case .serverStopped: return .gray
        }
    }

    public var isConnected: Bool {
        self == .connected
    }
}

public enum K9TerminalPaneState: Hashable, Sendable {
    case failed
    case awaitingInput
    case exited
    case controlledElsewhere
    case connected
    case connecting

    public var displayLabel: String {
        switch self {
        case .failed: return String(localized: "Connection Failed")
        case .awaitingInput: return TaskStatus.awaitingInput.displayLabel
        case .exited: return String(localized: "Process Exited")
        case .controlledElsewhere: return String(localized: "Size Controlled Elsewhere")
        case .connected: return String(localized: "Connected")
        case .connecting: return String(localized: "Connecting…")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .failed: return .red
        case .awaitingInput: return .amber
        case .exited, .controlledElsewhere: return .gray
        case .connected: return .green
        case .connecting: return .blue
        }
    }

    public var symbolName: String {
        switch self {
        case .failed: return "exclamationmark.triangle.fill"
        case .awaitingInput: return TaskStatus.awaitingInput.symbolName
        case .exited: return "stop.fill"
        case .controlledElsewhere: return "info.circle"
        case .connected: return "terminal"
        case .connecting: return "arrow.triangle.2.circlepath"
        }
    }
}

public enum K9TurnOwner: Int, CaseIterable, Hashable, Sendable {
    case you
    case k9
    case others

    public var title: String {
        switch self {
        case .you: return String(localized: "Your Turn")
        case .k9: return String(localized: "K9 Is on It")
        case .others: return String(localized: "Waiting on Others")
        }
    }
}

public enum K9TurnSection: Int, CaseIterable, Hashable, Sendable {
    case stuck
    case ready
    case results
    case proposals
    case k9
    case others

    public var owner: K9TurnOwner {
        switch self {
        case .stuck, .ready, .results, .proposals: return .you
        case .k9: return .k9
        case .others: return .others
        }
    }

    public var title: String {
        switch self {
        case .stuck: return String(localized: "Stuck")
        case .ready: return String(localized: "Ready to Merge")
        case .results: return String(localized: "Check the Results")
        case .proposals: return String(localized: "Decide Whether to Start")
        case .k9, .others: return owner.title
        }
    }
}

public enum K9TurnGroup: Int, CaseIterable, Hashable, Sendable {
    case answer
    case device
    case decideAfterRun
    case approveRun
    case issueDirection
    case resolveConflicts
    case merge
    case openPR
    case review
    case evaluation
    case failed
    case working
    case queued
    case autoMerge
    case ciFix
    case fixMerged
    case waitingForInfo
    case tracking

    public var section: K9TurnSection {
        switch self {
        case .answer, .resolveConflicts, .failed:
            return .stuck
        case .merge, .openPR:
            return .ready
        case .device, .decideAfterRun, .review:
            return .results
        case .approveRun, .issueDirection, .evaluation:
            return .proposals
        case .working, .queued, .autoMerge, .ciFix:
            return .k9
        case .fixMerged, .waitingForInfo, .tracking:
            return .others
        }
    }

    public var owner: K9TurnOwner {
        section.owner
    }

    public var tone: K9StatusTone {
        switch self {
        case .working, .autoMerge, .ciFix: return .blue
        default: return owner == .you ? .amber : .gray
        }
    }

    public var title: String {
        switch self {
        case .answer: return String(localized: "Answer the Agent")
        case .device: return String(localized: "Test on a Device")
        case .decideAfterRun: return String(localized: "Decide After the Run")
        case .approveRun: return String(localized: "Approve Before the Run")
        case .issueDirection: return String(localized: "Issue Direction")
        case .resolveConflicts: return String(localized: "Resolve Conflicts")
        case .merge: return String(localized: "turn.merge", defaultValue: "Merge")
        case .openPR: return String(localized: "Create PR")
        case .review: return String(localized: "Review Results")
        case .evaluation: return String(localized: "Evaluation")
        case .failed: return String(localized: "Handle Failures")
        case .working: return String(localized: "Running")
        case .queued: return String(localized: "Queued")
        case .autoMerge: return String(localized: "Auto-Merge")
        case .ciFix: return String(localized: "CI Auto-Fix")
        case .fixMerged: return String(localized: "Fix Merged")
        case .waitingForInfo: return String(localized: "Needs Info")
        case .tracking: return String(localized: "Tracking Only")
        }
    }

    public var headline: String {
        switch self {
        case .answer: return String(localized: "The agent is waiting for your answer.")
        case .device: return String(localized: "Check this on a physical device.")
        case .decideAfterRun: return String(localized: "K9 finished the run. Decide whether to accept it.")
        case .approveRun: return String(localized: "Approve before K9 runs it.")
        case .issueDirection: return String(localized: "Choose a direction for this issue.")
        case .resolveConflicts: return String(localized: "Merge conflicts block this PR. Resolve them before merging.")
        case .merge: return String(localized: "Ready to merge.")
        case .openPR: return String(localized: "The change is ready. Create a PR or merge it locally.")
        case .review: return String(localized: "Review the result.")
        case .evaluation: return String(localized: "Review the evaluation.")
        case .failed: return String(localized: "The run stopped. Rerun it or close it.")
        case .working: return String(localized: "K9 is working on it. Nothing for you to do.")
        case .queued: return String(localized: "Queued. K9 starts it when a slot frees up.")
        case .autoMerge: return String(localized: "K9 merges it as soon as GitHub allows.")
        case .ciFix: return String(localized: "K9 is fixing CI and waiting for the new checks.")
        case .fixMerged: return String(localized: "The fix is merged. Waiting for the author to confirm it.")
        case .waitingForInfo: return String(localized: "Waiting for the author to reply.")
        case .tracking: return String(localized: "Tracking only. K9 does not run it.")
        }
    }

    public static func of(_ task: TaskRecord, diffSummary: WorktreeDiffSummary? = nil) -> K9TurnGroup? {
        guard task.status != .archived, task.status != .onHold else { return nil }
        if task.isWaitingForAutoMerge {
            return .autoMerge
        }
        if task.isWaitingOnCIFixLoopChecks {
            return .ciFix
        }
        let mergeGroup: K9TurnGroup = task.mergeConflictState(diffSummary: diffSummary) == .conflicting ? .resolveConflicts : .merge
        switch task.status {
        case .awaitingInput:
            return .answer
        case .needsDevice:
            return .device
        case .needsDecision:
            if task.isParkedForDecisionAfterRun {
                return .decideAfterRun
            }
            return task.isIssue ? .issueDirection : .approveRun
        case .closeRecommended:
            return .decideAfterRun
        case .readyToMerge, .tookOverAndFixed:
            return task.isPR ? mergeGroup : .openPR
        case .fixReadyForPr:
            return .openPR
        case .reproduced:
            return task.isPR ? mergeGroup : .review
        case .needsReview:
            return task.isFeatureEval ? .evaluation : .review
        case .failed, .stalled, .securityBlocked:
            return .failed
        case .running, .triaging:
            return .working
        case .queued:
            return .queued
        case .needsInfo:
            return task.isFixedByMergedPR ? .fixMerged : .waitingForInfo
        case .tracking, .onHold, .archived:
            return .tracking
        }
    }
}

public enum K9TurnOutcome: Hashable, Sendable {
    case approved
    case merged
    case closed
    case archived
    case held
    case mergeStarted
    case rerunStarted
    case answered
    case handedToK9
    case waitingOnOthers
    case handled

    public var label: String {
        switch self {
        case .approved: return String(localized: "turn.outcome.approved", defaultValue: "Approved")
        case .merged: return String(localized: "turn.outcome.merged", defaultValue: "Merged")
        case .closed: return String(localized: "turn.outcome.closed", defaultValue: "Closed")
        case .archived: return String(localized: "turn.outcome.archived", defaultValue: "Archived")
        case .held: return String(localized: "turn.outcome.held", defaultValue: "Held")
        case .mergeStarted: return String(localized: "turn.outcome.mergeStarted", defaultValue: "Merge Started")
        case .rerunStarted: return String(localized: "turn.outcome.rerunStarted", defaultValue: "Rerun Started")
        case .answered: return String(localized: "turn.outcome.answered", defaultValue: "Answered")
        case .handedToK9: return String(localized: "turn.outcome.handedToK9", defaultValue: "Handed to K9")
        case .waitingOnOthers: return String(localized: "turn.outcome.waitingOnOthers", defaultValue: "Waiting on Others")
        case .handled: return String(localized: "turn.outcome.handled", defaultValue: "Handled")
        }
    }

    public static func after(_ previous: K9TurnGroup, task: TaskRecord?, newGroup: K9TurnGroup?) -> K9TurnOutcome {
        guard let task, task.status != .archived else {
            switch task?.archiveReason {
            case "merged_k9", "auto_merged_k9", "external_merged", "merged_local", "linked_pr_merged":
                return .merged
            case "closed_k9", "external_closed", "rejected":
                return .closed
            case nil:
                return previous == .merge ? .merged : .archived
            default:
                return .archived
            }
        }
        if task.status == .onHold {
            return .held
        }
        switch newGroup?.owner {
        case .k9:
            switch previous {
            case .decideAfterRun, .approveRun, .issueDirection, .evaluation:
                return .approved
            case .merge:
                return .mergeStarted
            case .failed:
                return .rerunStarted
            case .answer:
                return .answered
            default:
                return .handedToK9
            }
        case .others:
            return .waitingOnOthers
        case .you, nil:
            return .handled
        }
    }
}

public struct K9TurnHandoff: Equatable, Sendable {
    public let handled: K9OverviewItem
    public let precedingItemId: String?
    public let outcome: K9TurnOutcome
    public let nextItemId: String
    public var showsHandledRow: Bool

    public var message: String {
        String(localized: "\(outcome.label) \(handled.task.displayNumber). This is the next task waiting on you.")
    }
}

public struct K9OverviewItem: Identifiable, Hashable, Sendable {
    public let task: TaskRecord
    public let group: K9TurnGroup
    public let draftCount: Int

    public var id: String {
        task.id
    }

    public var section: K9TurnSection {
        group.section
    }
}

public enum K9Formatter {
    private static func daysFromCivil(year y0: Int, month m: Int, day d: Int) -> Int64 {
        let y = Int64(m <= 2 ? y0 - 1 : y0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = Int64(m > 2 ? m - 3 : m + 9)
        let doy = (153 * mp + 2) / 5 + Int64(d) - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    private static func maxDay(inMonth month: Int, year: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12:
            return 31
        case 4, 6, 9, 11:
            return 30
        case 2:
            let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
            return isLeap ? 29 : 28
        default:
            return 0
        }
    }

    private static func parseISOFast(_ value: String) -> Date? {
        var copy = value
        return copy.withUTF8 { bytes in
            let count = bytes.count
            guard count >= 20 else { return nil }
            func digit(_ index: Int) -> Int? {
                let b = bytes[index]
                guard b >= 0x30 && b <= 0x39 else { return nil }
                return Int(b - 0x30)
            }
            func twoDigits(_ index: Int) -> Int? {
                guard let a = digit(index), let b = digit(index + 1) else { return nil }
                return a * 10 + b
            }
            guard let y0 = digit(0), let y1 = digit(1), let y2 = digit(2), let y3 = digit(3),
                  bytes[4] == 0x2D,
                  let month = twoDigits(5),
                  bytes[7] == 0x2D,
                  let day = twoDigits(8),
                  (bytes[10] == 0x54 || bytes[10] == 0x74 || bytes[10] == 0x20),
                  let hour = twoDigits(11),
                  bytes[13] == 0x3A,
                  let minute = twoDigits(14),
                  bytes[16] == 0x3A,
                  let second = twoDigits(17)
            else { return nil }
            let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
            guard month >= 1, month <= 12,
                  day >= 1, day <= maxDay(inMonth: month, year: year),
                  hour >= 0, hour <= 23,
                  minute >= 0, minute <= 59,
                  second >= 0, second <= 60
            else { return nil }

            var idx = 19
            var fractionalSeconds: Double = 0
            if idx < count && (bytes[idx] == 0x2E || bytes[idx] == 0x2C) {
                idx += 1
                let fracStart = idx
                var scale: Double = 0.1
                while idx < count, let d = digit(idx) {
                    if idx - fracStart < 9 {
                        fractionalSeconds += Double(d) * scale
                        scale *= 0.1
                    }
                    idx += 1
                }
                guard idx > fracStart else { return nil }
            }

            guard idx < count else { return nil }
            let tzByte = bytes[idx]
            let tzOffsetSeconds: Int64
            if tzByte == 0x5A || tzByte == 0x7A {
                guard idx + 1 == count else { return nil }
                tzOffsetSeconds = 0
            } else if tzByte == 0x2B || tzByte == 0x2D {
                let sign: Int64 = tzByte == 0x2B ? 1 : -1
                idx += 1
                guard idx + 2 <= count, let tzHour = twoDigits(idx), tzHour <= 23 else { return nil }
                idx += 2
                let tzMinute: Int
                if idx == count {
                    tzMinute = 0
                } else if bytes[idx] == 0x3A {
                    guard idx + 3 == count, let m = twoDigits(idx + 1), m <= 59 else { return nil }
                    tzMinute = m
                } else {
                    guard idx + 2 == count, let m = twoDigits(idx), m <= 59 else { return nil }
                    tzMinute = m
                }
                tzOffsetSeconds = sign * Int64(tzHour * 3600 + tzMinute * 60)
            } else {
                return nil
            }

            let days = daysFromCivil(year: year, month: month, day: day)
            let epochSeconds = days * 86400 + Int64(hour * 3600 + minute * 60 + second) - tzOffsetSeconds
            return Date(timeIntervalSince1970: Double(epochSeconds) + fractionalSeconds)
        }
    }

    public static func parseISO(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        if let fast = parseISOFast(value) {
            return fast
        }
        if let parsed = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
            return parsed
        }
        return try? Date.ISO8601FormatStyle().parse(value)
    }

    public static func formatAge(_ date: Date?, relativeTo now: Date = Date()) -> String {
        guard let date else { return "-" }
        let diffSec = max(0, Int(now.timeIntervalSince(date)))
        if diffSec < 60 {
            return "\(diffSec)s"
        }
        let mins = diffSec / 60
        if mins < 60 {
            return "\(mins)m\(diffSec % 60)s"
        }
        let hrs = mins / 60
        if hrs < 24 {
            return "\(hrs)h\(mins % 60)m"
        }
        let days = hrs / 24
        return "\(days)d\(hrs % 24)h"
    }

    public static func formatAge(_ iso: String?, relativeTo now: Date = Date()) -> String {
        formatAge(parseISO(iso), relativeTo: now)
    }

    public static func formatShortTime(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "-" }
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    private static let clockLocale: Locale = {
        var components = Locale.Components(locale: .autoupdatingCurrent)
        components.hourCycle = .zeroToTwentyThree
        return Locale(components: components)
    }()

    public static func formatStamp(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "-" }
        if Calendar.current.isDateInToday(date) {
            return formatTime(date)
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(clockLocale))
    }

    public static func formatTime(_ iso: String?) -> String {
        formatTime(parseISO(iso))
    }

    public static func formatTime(_ date: Date?) -> String {
        guard let date else { return "" }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    public static func formatListStamp(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return formatTime(date)
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        let style = Date.FormatStyle().month(.defaultDigits).day()
        return date.formatted(isInCurrentYear(date) ? style : style.year())
    }

    public static func formatDay(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "" }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return String(localized: "Today")
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        let style = Date.FormatStyle().month(.wide).day()
        return date.formatted(isInCurrentYear(date) ? style : style.year())
    }

    private static func isInCurrentYear(_ date: Date) -> Bool {
        Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
    }

    public static func formatDuration(milliseconds: Int) -> String {
        let duration = Duration.milliseconds(max(0, milliseconds))
        if milliseconds < 1000 {
            return duration.formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 1)))
        }
        return duration.formatted(
            .units(
                allowed: [.hours, .minutes, .seconds],
                width: .narrow,
                maximumUnitCount: 2,
                fractionalPart: .hide(rounded: .down)
            )
        )
    }

    public static func simulatorRuntime(_ identifier: String) -> String {
        guard let prefix = identifier.range(of: "SimRuntime.") else { return identifier }
        let parts = identifier[prefix.upperBound...].split(separator: "-")
        guard let platform = parts.first else { return identifier }
        let name = platform == "xrOS" ? "visionOS" : String(platform)
        let version = parts.dropFirst().joined(separator: ".")
        return version.isEmpty ? name : "\(name) \(version)"
    }

    public static func usd(_ value: Double) -> String {
        guard value != 0, value.isFinite else { return "$0.00" }
        return String(format: abs(value) >= 1 ? "$%.2f" : "$%.4f", value)
    }

    public static func compactCount(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName))
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    public static func formatFileSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: max(0, bytes))
    }

    public static func stripAnsi(_ text: String) -> String {
        let pattern = #"\u{001B}\[[0-9;?]*[A-Za-z]"#
        let stripped = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        return stripped.replacingOccurrences(of: "\r", with: "")
    }
}

public enum K9SideChatDockSide: String, Codable, CaseIterable, Hashable, Sendable {
    case right
    case left
}

public struct K9SideChatContext: Identifiable, Equatable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case liveRex
        case task
        case tab
    }

    public let id: String
    public let kind: Kind
    public let symbolName: String
    public let label: String
    public let detail: String?
    public let taskId: String?
    public let promptPrefix: String

    public init(
        id: String,
        kind: Kind,
        symbolName: String,
        label: String,
        detail: String? = nil,
        taskId: String? = nil,
        promptPrefix: String
    ) {
        self.id = id
        self.kind = kind
        self.symbolName = symbolName
        self.label = label
        self.detail = detail
        self.taskId = taskId
        self.promptPrefix = promptPrefix.split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}

public enum K9SideChatAgentStatus: Equatable, Hashable, Sendable {
    case offline(K9ConnectionState)
    case idle
    case thinking
    case tool(String)
    case compacting
    case writing
    case watching(Int)
    case error(String?)

    public var isBusy: Bool {
        switch self {
        case .thinking, .tool, .compacting, .writing:
            return true
        case .offline, .idle, .watching, .error:
            return false
        }
    }

    public var displayLabel: String {
        switch self {
        case .offline(let state): return state.statusLine
        case .idle: return String(localized: "Ready")
        case .thinking: return String(localized: "Thinking…")
        case .tool(let name): return name
        case .compacting: return String(localized: "Summarizing earlier messages…")
        case .writing: return String(localized: "Replying…")
        case .watching(let count): return String(localized: "Monitoring \(count) Tasks")
        case .error: return String(localized: "Error")
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .offline(let state): return state.tone
        case .idle: return .green
        case .thinking, .tool, .compacting, .writing: return .blue
        case .watching: return .gray
        case .error: return .red
        }
    }
}
