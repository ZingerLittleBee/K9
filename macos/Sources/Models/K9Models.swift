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

    public var isPR: Bool {
        self == .pr
    }

    public var shortLabel: String {
        switch self {
        case .pr: return "PR"
        case .issueBug: return "BUG"
        case .issueFeature: return "FEAT"
        case .issueQuestion: return "Q&A"
        }
    }

    public var displayLabel: String {
        switch self {
        case .pr: return String(localized: "Pull Request")
        case .issueBug: return String(localized: "Bug Issue")
        case .issueFeature: return String(localized: "Feature Issue")
        case .issueQuestion: return String(localized: "Question Issue")
        }
    }

    public var symbolName: String {
        switch self {
        case .pr: return "arrow.triangle.pull"
        case .issueBug: return "ladybug"
        case .issueFeature: return "sparkles"
        case .issueQuestion: return "questionmark.circle"
        }
    }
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
    case prCreated = "pr_created"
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

    public var shortLabel: String {
        switch self {
        case .queued: return String(localized: "queued")
        case .triaging: return String(localized: "triaging")
        case .tracking: return String(localized: "tracking")
        case .running: return String(localized: "running")
        case .awaitingInput: return String(localized: "INPUT!")
        case .needsDecision: return String(localized: "decision")
        case .readyToMerge: return String(localized: "ready")
        case .tookOverAndFixed: return String(localized: "fixed+ready")
        case .needsDevice: return String(localized: "needs-dev")
        case .reproduced: return String(localized: "reproduced")
        case .fixReadyForPr: return String(localized: "pr-ready")
        case .prCreated: return String(localized: "pr-opened")
        case .needsInfo: return String(localized: "needs-info")
        case .needsReview: return String(localized: "review")
        case .closeRecommended: return String(localized: "close-rec")
        case .securityBlocked: return String(localized: "sec-block")
        case .stalled: return String(localized: "stalled")
        case .failed: return String(localized: "failed")
        case .onHold: return String(localized: "on-hold")
        case .archived: return String(localized: "archived")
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
        case .readyToMerge: return String(localized: "Ready to Merge")
        case .tookOverAndFixed: return String(localized: "Fixed & Ready")
        case .needsDevice: return String(localized: "Needs Device")
        case .reproduced: return String(localized: "Reproduced")
        case .fixReadyForPr: return String(localized: "Ready for PR")
        case .prCreated: return String(localized: "PR Created")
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
        case .queued: return "clock.fill"
        case .triaging: return "sparkle.magnifyingglass"
        case .tracking: return "eye.fill"
        case .readyToMerge: return "checkmark.circle.fill"
        case .reproduced: return "checkmark.seal.fill"
        case .fixReadyForPr: return "arrow.up.doc.fill"
        case .prCreated: return "arrow.triangle.pull"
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
        case .running, .queued, .triaging, .prCreated:
            return .blue
        case .needsDecision:
            return .purple
        case .awaitingInput, .needsDevice, .needsInfo, .needsReview:
            return .amber
        case .closeRecommended, .securityBlocked, .stalled, .failed:
            return .red
        case .tracking, .onHold, .archived:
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
    case failing = "failing"
    case none = "none"

    public var shortLabel: String {
        switch self {
        case .passing: return String(localized: "CI Passing")
        case .pending: return String(localized: "CI Running")
        case .failing: return String(localized: "CI Failing")
        case .none: return String(localized: "No CI")
        }
    }

    public var displayLabel: String {
        switch self {
        case .passing: return String(localized: "CI Passed")
        case .pending: return String(localized: "CI Running")
        case .failing: return String(localized: "CI Failed")
        case .none: return String(localized: "No CI Checks")
        }
    }

    public var symbolName: String {
        switch self {
        case .passing: return "checkmark.circle.fill"
        case .pending: return "clock.fill"
        case .failing: return "xmark.circle.fill"
        case .none: return "minus.circle"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .passing: return .green
        case .pending: return .blue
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

    public var id: String {
        "\(workflow ?? "")|\(name)|\(url ?? "")"
    }

    public var isPassing: Bool {
        guard let value = conclusion?.uppercased() else { return false }
        return value == "SUCCESS" || value == "NEUTRAL" || value == "SKIPPED"
    }

    public var isFailing: Bool {
        guard let value = conclusion?.uppercased() else { return false }
        switch value {
        case "FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE", "CANCELLED":
            return true
        default:
            return false
        }
    }

    public var isPending: Bool {
        if isPassing || isFailing {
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
        if isPending { return "clock.fill" }
        if conclusion?.uppercased() == "SKIPPED" { return "slash.circle" }
        if isPassing { return "checkmark.circle.fill" }
        return "circle"
    }

    public var stateLabel: String {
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
        case "ACTION_REQUIRED": return String(localized: "Action Required")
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

public struct TaskRecord: Codable, Identifiable, Hashable, Sendable {
    public let id: String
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
    public let linkedPrUrl: String?
    public let retryCount: Int
    public let maxRetries: Int
    public let lastRetryAt: String?
    public let lastError: String?
    public let lastActivityAt: String?
    public let createdAt: String
    public let updatedAt: String
    public let startedAt: String?
    public let finishedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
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
        case linkedPrUrl = "linked_pr_url"
        case retryCount = "retry_count"
        case maxRetries = "max_retries"
        case lastRetryAt = "last_retry_at"
        case lastError = "last_error"
        case lastActivityAt = "last_activity_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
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
        linkedPrUrl = try container.decodeIfPresent(String.self, forKey: .linkedPrUrl)
        retryCount = (try? container.decodeIfPresent(Int.self, forKey: .retryCount)) ?? 0
        maxRetries = (try? container.decodeIfPresent(Int.self, forKey: .maxRetries)) ?? 3
        lastRetryAt = try container.decodeIfPresent(String.self, forKey: .lastRetryAt)
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
        lastActivityAt = try container.decodeIfPresent(String.self, forKey: .lastActivityAt)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        startedAt = try container.decodeIfPresent(String.self, forKey: .startedAt)
        finishedAt = try container.decodeIfPresent(String.self, forKey: .finishedAt)
    }

    public var needsDevice: Bool {
        needsDeviceRaw != 0
    }

    public var isPR: Bool {
        kind == .pr
    }

    public var isCIFixLoopActive: Bool {
        ciFixLoopActiveRaw != 0
    }

    public var ciFixShortSha: String? {
        guard let sha = ciFixWatchedSha, !sha.isEmpty else { return nil }
        return String(sha.prefix(7))
    }

    public var isWaitingOnCIFixLoopChecks: Bool {
        isCIFixLoopActive && ciFixWatchedSha != nil && !isRunningInRex && status != .queued
    }

    public var displayNumber: String {
        "#\(number)"
    }

    public var shortSha: String? {
        guard let headSha, !headSha.isEmpty else { return nil }
        return String(headSha.prefix(7))
    }

    public var fixes: [String] {
        guard let fixesJson, let data = fixesJson.data(using: .utf8) else { return [] }
        if let list = try? JSONDecoder().decode([String].self, from: data) {
            return list
        }
        return []
    }

    public var ciChecks: [CICheckItem] {
        guard let ciChecksJson, let data = ciChecksJson.data(using: .utf8) else { return [] }
        if let list = try? JSONDecoder().decode([CICheckItem].self, from: data) {
            return list
        }
        return []
    }

    public var ciPassedCount: Int {
        ciChecks.filter(\.isPassing).count
    }

    public var ciFailedCount: Int {
        ciChecks.filter(\.isFailing).count
    }

    public var ciPendingCount: Int {
        ciChecks.filter(\.isPending).count
    }

    public var localMergeClean: Bool? {
        localMergeCleanRaw.map { $0 != 0 }
    }

    public var conflictFiles: [String] {
        guard let conflictFilesJson, let data = conflictFilesJson.data(using: .utf8) else { return [] }
        if let list = try? JSONDecoder().decode([String].self, from: data) {
            return list
        }
        return []
    }

    public var isAutoMergeArmed: Bool {
        guard status != .archived, let autoMergeMethod else { return false }
        return !autoMergeMethod.isEmpty
    }

    public var autoMergeMethodEnum: PRMergeMethod? {
        autoMergeMethod.flatMap(PRMergeMethod.init(rawValue:))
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
        return isPR ? "PR #\(String(number))" : "Issue #\(String(number))"
    }

    public var isFinishedForDecisionCard: Bool {
        !(status == .running || status == .queued || status == .triaging || status == .awaitingInput)
    }

    public var clampedProgress: Int {
        min(100, max(0, progressPercent))
    }

    public var relativeUpdatedAge: String {
        K9Formatter.formatAge(updatedAt)
    }

    public var relativeActivityAge: String {
        K9Formatter.formatAge(lastActivityAt ?? updatedAt)
    }
}

public enum DraftKind: String, Codable, CaseIterable, Hashable, Sendable {
    case comment = "comment"
    case close = "close"
    case merge = "merge"
}

public enum DraftStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case pending = "pending"
    case approved = "approved"
    case dismissed = "dismissed"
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

    public var id: String { udid }
    public var isBusy: Bool { taskId != nil }

    enum CodingKeys: String, CodingKey {
        case udid
        case name
        case taskId = "task_id"
        case leasedAt = "leased_at"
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

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case label
        case activeWindowId = "active_window_id"
        case windows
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
        case .before: return String(localized: "Before Fix (Repro)")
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
        case .mergeAfterDeviceCheck: return "iphone.radiowaves.left.and.right"
        case .needsReview: return "diamond.fill"
        case .close: return "xmark.octagon.fill"
        }
    }

    public var tone: K9StatusTone {
        switch self {
        case .merge: return .green
        case .mergeAfterDeviceCheck: return .amber
        case .needsReview: return .purple
        case .close: return .red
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

public struct DecisionCard: Codable, Hashable, Sendable {
    public let verdict: DecisionVerdict
    public let riskLevel: DecisionRiskLevel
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
        let count = String(fileCount)
        let ins = String(insertions)
        let del = String(deletions)
        if fileCount == 1 {
            return String(localized: "\(count) file · +\(ins) / -\(del)")
        }
        return String(localized: "\(count) files · +\(ins) / -\(del)")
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
        case detailsMarkdown = "details_markdown"
        case draftGithubComment = "draft_github_comment"
        case recommendation
        case decisionCard = "decision_card"
    }
}

public struct TaskScreenshot: Identifiable, Hashable, Sendable {
    public let id: String
    public let filename: String
    public let url: URL
    public let caption: String?
    public let phase: ScreenshotPhase?

    public init(
        filename: String,
        url: URL,
        caption: String? = nil,
        phase: ScreenshotPhase? = nil
    ) {
        self.id = filename
        self.filename = filename
        self.url = url
        self.caption = caption
        self.phase = phase
    }
}

public struct TaskArtifacts: Hashable, Sendable {
    public let taskId: String
    public let runDirectoryURL: URL
    public let runResult: RunResult?
    public let screenshots: [TaskScreenshot]
    public let screenshotChecks: [RunCheckItem]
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
        reportURL: URL?,
        diffSummary: WorktreeDiffSummary? = nil,
        decisionCard: DecisionCard? = nil
    ) {
        self.taskId = taskId
        self.runDirectoryURL = runDirectoryURL
        self.runResult = runResult
        self.screenshots = screenshots
        self.screenshotChecks = screenshotChecks
        self.reportURL = reportURL
        self.diffSummary = diffSummary
        self.decisionCard = decisionCard
    }
}

public struct ServerSnapshot: Codable, Hashable, Sendable {
    public let pid: Int
    public let startedAt: String
    public let lastTickAt: String?
    public let paused: Bool
    public let pollIntervalSeconds: Int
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
    public let worktreeRoot: String?
    public let tasks: [TaskRecord]
    public let archivedCount: Int
    public let drafts: [DraftRecord]
    public let simulators: [SimulatorLease]
    public let rexSessions: [RexSessionInfo]
    public let recentLogs: [String]
    public let lastError: String?

    enum CodingKeys: String, CodingKey {
        case pid
        case startedAt = "started_at"
        case lastTickAt = "last_tick_at"
        case paused
        case pollIntervalSeconds = "poll_interval_seconds"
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
        case worktreeRoot = "worktree_root"
        case tasks
        case archivedCount = "archived_count"
        case drafts
        case simulators
        case rexSessions = "rex_sessions"
        case recentLogs = "recent_logs"
        case lastError = "last_error"
    }

    public var providerChainLabel: String {
        let parts = [activeProvider] + fallbackProviders.filter { $0 != activeProvider }
        return parts.joined(separator: " → ")
    }

    public var engineChainLabel: String {
        let parts = [activeEngine] + fallbackEngines.filter { $0 != activeEngine }
        return parts.joined(separator: " → ")
    }
}

public enum IpcAction: String, Codable, Sendable {
    case ping = "ping"
    case status = "status"
    case subscribe = "subscribe"
    case tick = "tick"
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
    case setWorktreeRoot = "set_worktree_root"
    case approveDraft = "approve_draft"
    case dismissDraft = "dismiss_draft"
    case regenerateDraft = "regenerate_draft"
    case refreshDecisionSummary = "refresh_decision_summary"
    case implementIssue = "implement_issue"
    case createPrFromIssue = "create_pr_from_issue"
    case followupTask = "followup_task"
    case fixCi = "fix_ci"
    case cancelFixCi = "cancel_fix_ci"
    case mergePr = "merge_pr"
    case cancelAutoMerge = "cancel_auto_merge"
    case closeTask = "close_task"
    case installOnDevice = "install_on_device"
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
}

public struct IpcEvent: Decodable, Sendable {
    public let type: IpcEventType
    public let id: String?
    public let ok: Bool?
    public let error: String?
    public let data: JSONValue?
    public let snapshot: ServerSnapshot?
    public let message: String?
}

public enum K9Tab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case prs
    case issues
    case inbox
    case liveRex
    case runtime

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .prs: return String(localized: "Pull Requests")
        case .issues: return String(localized: "Issues")
        case .inbox: return String(localized: "Decisions & Inbox")
        case .liveRex: return String(localized: "Live Rex")
        case .runtime: return String(localized: "Runtime & Logs")
        }
    }

    public var shortTitle: String {
        switch self {
        case .prs: return String(localized: "PRs")
        case .issues: return String(localized: "Issues")
        case .inbox: return String(localized: "Inbox")
        case .liveRex: return String(localized: "Live Rex")
        case .runtime: return String(localized: "Runtime")
        }
    }

    public var symbolName: String {
        switch self {
        case .prs: return "arrow.triangle.pull"
        case .issues: return "exclamationmark.circle"
        case .inbox: return "tray.full"
        case .liveRex: return "terminal.fill"
        case .runtime: return "waveform.path.ecg"
        }
    }
}

public enum K9FilterMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case active = "active"
    case needsDecision = "needs_decision"
    case running = "running"
    case ready = "ready"
    case onHold = "on_hold"
    case archived = "archived"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .active: return String(localized: "Active")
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

    public var isConnected: Bool {
        self == .connected
    }
}

public enum K9InboxItem: Identifiable, Hashable, Sendable {
    case decision(TaskRecord)
    case draft(DraftRecord, TaskRecord?)

    public var id: String {
        switch self {
        case .decision(let task):
            return "decision-\(task.id)"
        case .draft(let draft, _):
            return "draft-\(draft.id)"
        }
    }

    public var task: TaskRecord? {
        switch self {
        case .decision(let task):
            return task
        case .draft(_, let task):
            return task
        }
    }

    public var draft: DraftRecord? {
        switch self {
        case .decision:
            return nil
        case .draft(let draft, _):
            return draft
        }
    }
}

public enum K9InspectorSelection: Equatable, Sendable {
    case task(TaskRecord)
    case draft(DraftRecord, TaskRecord?)
}

public enum K9Formatter {
    private static let isoWithFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoStandard: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    public static func parseISO(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return isoWithFraction.date(from: value) ?? isoStandard.date(from: value)
    }

    public static func formatAge(_ iso: String?, relativeTo now: Date = Date()) -> String {
        guard let date = parseISO(iso) else { return "-" }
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

    public static func formatShortTime(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "-" }
        return shortTimeFormatter.string(from: date)
    }

    public static func stripAnsi(_ text: String) -> String {
        let pattern = #"\u{001B}\[[0-9;?]*[A-Za-z]"#
        let stripped = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        return stripped.replacingOccurrences(of: "\r", with: "")
    }
}
