import AppKit
import Foundation
import Observation
import os

struct K9RunningAction {
    let action: IpcAction
    let taskId: String?
}

private final class K9SnapshotCoalescer: @unchecked Sendable {
    private let lock = NSLock()
    private var latestSnapshot: ServerSnapshot?
    private var isScheduled = false

    func submit(_ snapshot: ServerSnapshot, deliver: @escaping @MainActor @Sendable (ServerSnapshot) -> Void) {
        lock.lock()
        latestSnapshot = snapshot
        let shouldSchedule = !isScheduled
        if shouldSchedule {
            isScheduled = true
        }
        lock.unlock()
        guard shouldSchedule else { return }
        Task { @MainActor in
            while let next = self.takeNext() {
                deliver(next)
            }
        }
    }

    private func takeNext() -> ServerSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        if let next = latestSnapshot {
            latestSnapshot = nil
            return next
        }
        isScheduled = false
        return nil
    }

    func clear() {
        lock.lock()
        latestSnapshot = nil
        lock.unlock()
    }
}

private struct WorkbenchSessionEnvelope: Decodable, Sendable {
    let session: WorkbenchSession?
}

private struct WorkbenchReadMark: Codable {
    let messageId: String
    let at: Date
}

public struct WorkbenchAwayMark: Hashable, Sendable {
    static let minimumAbsence: TimeInterval = 30 * 60

    public let messageId: String
    public let seconds: TimeInterval
}

private struct TaskConversationEnvelope: Decodable, Sendable {
    let messages: [FollowupMessage]?
}

private struct DecisionLogEnvelope: Decodable, Sendable {
    let entries: [DecisionLogEntry]?
}

private struct TaskApiUsageEnvelope: Decodable, Sendable {
    let usage: TaskApiUsage?
}

private struct TaskPatchEnvelope: Decodable, Sendable {
    let task: TaskRecord?
    let refreshed: Bool?
}

@Observable
@MainActor
public final class K9Store {
    public var snapshot: ServerSnapshot?
    public private(set) var serverPid: Int?
    public private(set) var serverStartedAt: String?
    public private(set) var serverLastTickAt: String?
    public private(set) var serverPaused: Bool?
    public private(set) var effectivePollIntervalSeconds: Int?
    public private(set) var repoName: String = ""
    public private(set) var configProblemCount: Int = 0
    public private(set) var activeProvider: String?
    public private(set) var availableProviders: [String] = []
    public private(set) var providerChainLabel: String?
    public private(set) var providerEffort: String?
    public private(set) var activeEngine: String?
    public private(set) var availableEngines: [String] = []
    public private(set) var engineChainLabel: String?
    public private(set) var engineEffort: String?
    public private(set) var simulators: [SimulatorLease] = []
    public private(set) var simulatorLimit: Int?
    public private(set) var simulatorLeaseByUdid: [String: SimulatorLease] = [:]
    public private(set) var busySimulatorCount: Int = 0
    public private(set) var bootedSimulatorCount: Int = 0
    public private(set) var previews: [WebPreview] = []
    public private(set) var scopedPreviews: [WebPreview] = []
    public private(set) var rexSessions: [RexSessionInfo] = []
    public private(set) var openRunsByTaskId: [String: [OpenRun]] = [:]
    public private(set) var autonomyConfig: AutonomyConfig = .default
    public private(set) var isProjectAware: Bool = false
    public private(set) var projects: [ProjectSummary] = []
    public private(set) var allRepos: [RepoSummary] = []
    public private(set) var workbench: WorkbenchState = .empty
    public private(set) var tasks: [TaskRecord] = []
    public private(set) var drafts: [DraftRecord] = []
    public private(set) var allTasks: [TaskRecord] = []
    public private(set) var allDrafts: [DraftRecord] = []
    public private(set) var tasksById: [String: TaskRecord] = [:]
    private(set) var scopedTasksById: [String: TaskRecord] = [:]
    private var workbenchSessionsById: [String: WorkbenchSessionSummary] = [:]
    public private(set) var overviewItems: [K9OverviewItem] = []
    public private(set) var waitingOnYouCount: Int = 0
    public private(set) var filteredPRTasks: [TaskRecord] = []
    public private(set) var filteredIssueTasks: [TaskRecord] = []
    public private(set) var filteredEvaluationTasks: [TaskRecord] = []
    public private(set) var filteredLocalTasks: [TaskRecord] = []
    public private(set) var visibleWorkbenchSessions: [WorkbenchSessionSummary] = []
    private var activeWorkbenchSessionCount: Int = 0
    private var archivedWorkbenchSessionCount: Int = 0
    public private(set) var runningCount: Int = 0
    public private(set) var allAwaitingInputCount: Int = 0
    public private(set) var awaitingInputCount: Int = 0
    public private(set) var unreadCommentTotal: Int = 0
    public private(set) var commentFeedSignature: Int = 0
    public private(set) var prOnHoldCount: Int = 0
    public private(set) var issueOnHoldCount: Int = 0
    public private(set) var localOnHoldCount: Int = 0
    public private(set) var hasOpenPRTasksInScope: Bool = false
    public private(set) var hasOpenIssueTasksInScope: Bool = false
    private var k9RexWindowCount: Int = 0
    public private(set) var projectScopeId: String?
    public private(set) var repoFilterKey: String?
    public private(set) var hasMultipleRepos = false
    public private(set) var activeTaskCountByRepo: [String: Int] = [:]
    public private(set) var activeTaskCountByProject: [String: Int] = [:]
    public private(set) var totalActiveTaskCount: Int = 0
    public var scopeSwitcherToggleRequestId: Int = 0
    public var pendingScopeSwitcherOpen: Bool = false
    public private(set) var draftCountByTaskId: [String: Int] = [:]
    public private(set) var linkedIssuesByPrKey: [String: [TaskRecord]] = [:]
    public private(set) var prFilterCounts: [K9FilterMode: Int] = [:]
    public private(set) var issueFilterCounts: [K9FilterMode: Int] = [:]
    public private(set) var evaluationFilterCounts: [K9FilterMode: Int] = [:]
    public private(set) var localFilterCounts: [K9FilterMode: Int] = [:]
    public var connectionState: K9ConnectionState = .connecting
    public var inspectorTab: InspectorTab = .overview
    public var selectedTab: K9Tab = .overview {
        didSet {
            if oldValue != selectedTab {
                performNavigationTransaction {
                    ensureValidSelection()
                    revealSelectedOverviewTask()
                    noteNavigationChange()
                }
                if selectedTab.showsTaskList || selectedTab == .workbench {
                    refreshVisibleTaskArtifactsIfNeeded()
                }
            }
            if selectedTab == .workbench {
                isSideChatFocused = false
                isSideChatComposerFocused = false
                if let selectedWorkbenchSessionId {
                    unreadWorkbenchSessionIds.remove(selectedWorkbenchSessionId)
                }
            }
        }
    }
    public var filterMode: K9FilterMode = .active {
        didSet {
            if oldValue != filterMode {
                recomputeFilteredLists()
                adjustSelectionQuietly { ensureValidSelection() }
            }
        }
    }
    public var searchQuery: String = "" {
        didSet {
            if oldValue != searchQuery {
                recomputeFilteredLists()
                recomputeOverviewItems()
                adjustSelectionQuietly { ensureValidSelection() }
            }
        }
    }
    public var selectedTaskId: String? {
        didSet {
            if oldValue != selectedTaskId {
                if !isSettingUserOpenedTask && userOpenedTaskId != nil {
                    userOpenedTaskId = nil
                }
                if let commentFocus, commentFocus.taskId != selectedTaskId {
                    self.commentFocus = nil
                }
                revealSelectedOverviewTask()
                handleSelectedTaskChanged()
                noteNavigationChange()
                dropTurnHandoffIfMovedAway()
            }
        }
    }
    public private(set) var overviewOwner: K9TurnOwner = .you
    public private(set) var collapsedOverviewSections: Set<K9TurnSection> = [] {
        didSet {
            guard oldValue != collapsedOverviewSections, !K9DemoMode.isEnabled else { return }
            UserDefaults.standard.set(collapsedOverviewSections.map(\.rawValue).sorted(), forKey: Self.collapsedOverviewSectionsDefaultsKey)
        }
    }
    @ObservationIgnored private var turnAdvanceTaskId: String?
    @ObservationIgnored private var turnAdvanceOrder: [String] = []
    @ObservationIgnored private var turnAdvanceItem: K9OverviewItem?
    @ObservationIgnored private var turnAdvancePrecedingId: String?
    public private(set) var turnHandoff: K9TurnHandoff?
    @ObservationIgnored private var handledRowExpiry: Task<Void, Never>?
    public private(set) var userOpenedTaskId: String? {
        didSet {
            if let userOpenedTaskId, unreadAgentTaskIds.contains(userOpenedTaskId) {
                unreadAgentTaskIds.remove(userOpenedTaskId)
            }
        }
    }
    public internal(set) var agentStatuses: [String: K9AgentStatus] = [:]
    public internal(set) var unreadAgentTaskIds: Set<String> = []
    public internal(set) var liveRexWindowMetaByTabId: [String: K9LiveRexWindowMeta] = [:]
    public internal(set) var mutedLiveRexTabIds: Set<String> = []
    public internal(set) var manualUnreadLiveRexTabIds: Set<String> = []
    public internal(set) var heldUnreadLiveRexTabIds: Set<String> = []
    @ObservationIgnored var agentStatusMonitor: K9AgentStatusMonitor?
    @ObservationIgnored var liveRexMetadataMonitor: K9LiveRexMetadataMonitor?
    public var noticeMessage: String?
    public var outdatedServer: K9OutdatedServer?
    public var errorMessage: String?
    public var isSidebarCollapsed: Bool = false
    public var isSecondarySidebarCollapsed: Bool = false {
        didSet {
            guard oldValue != isSecondarySidebarCollapsed, !K9DemoMode.isEnabled else { return }
            UserDefaults.standard.set(isSecondarySidebarCollapsed, forKey: Self.secondarySidebarCollapsedDefaultsKey)
        }
    }
    public var isWorkbenchPanelCollapsed: Bool = false {
        didSet {
            guard oldValue != isWorkbenchPanelCollapsed, !K9DemoMode.isEnabled else { return }
            UserDefaults.standard.set(isWorkbenchPanelCollapsed, forKey: Self.workbenchPanelCollapsedDefaultsKey)
        }
    }
    public private(set) var navigationBackStack: [K9NavigationLocation] = []
    public private(set) var navigationForwardStack: [K9NavigationLocation] = []
    @ObservationIgnored private var committedNavigationLocation: K9NavigationLocation?
    @ObservationIgnored private var isInNavigationTransaction = false
    @ObservationIgnored private var hasPendingNavigationCommit = false
    @ObservationIgnored private var isAdjustingSelectionQuietly = false
    @ObservationIgnored private var isSettingUserOpenedTask = false
    @ObservationIgnored private var suppressArchivedSessionAutoSelect = false
    private static let navigationHistoryLimit = 50
    public var activeSimulatorUdid: String? = nil
    public var activePreviewTaskId: String? = nil
    public var searchFocusRequestId: Int = 0
    public private(set) var isPerformingAction: Bool = false {
        didSet {
            guard oldValue != isPerformingAction else { return }
            if isPerformingAction {
                clearTurnHandoff()
                armTurnAdvance()
            } else {
                resetTurnAdvance()
            }
        }
    }
    public var isSidebarEffectivelyVisible = true
    public private(set) var activeActionLabel: String?
    private var runningAction: K9RunningAction?
    public var installingTaskId: String?
    public var regeneratingDraftId: Int?
    public private(set) var refreshingSummaryTaskId: String?
    public private(set) var implementingTaskId: String?
    public private(set) var creatingPRTaskId: String?
    public private(set) var mergingLocalTaskId: String?
    public private(set) var approvingEvaluationTaskId: String?
    public private(set) var rejectingEvaluationTaskId: String?
    public private(set) var testingEvaluationTaskId: String?
    public private(set) var sendingFollowupTaskId: String?
    public private(set) var isSendingWorkbenchMessage = false
    public var selectedWorkbenchSessionId: String? {
        didSet {
            if oldValue != selectedWorkbenchSessionId {
                selectedWorkbenchTaskId = nil
            }
            if let selectedWorkbenchSessionId,
               selectedTab == .workbench || isSideChatVisible
            {
                unreadWorkbenchSessionIds.remove(selectedWorkbenchSessionId)
            }
            if oldValue != selectedWorkbenchSessionId {
                loadSelectedWorkbenchSessionIfNeeded()
                noteNavigationChange()
            }
        }
    }
    public var selectedWorkbenchTaskId: String? {
        didSet {
            guard oldValue != selectedWorkbenchTaskId else { return }
            workbenchViewingItem = nil
            isWorkbenchViewingShared = true
            if let selectedWorkbenchTaskId {
                reloadArtifacts(for: selectedWorkbenchTaskId, force: false)
            }
            noteNavigationChange()
        }
    }
    public var workbenchTaskView: WorkbenchTaskView = .result {
        didSet {
            guard oldValue != workbenchTaskView else { return }
            workbenchViewingItem = nil
            isWorkbenchViewingShared = true
        }
    }
    public var workbenchViewingItem: String? {
        didSet {
            if oldValue != workbenchViewingItem {
                isWorkbenchViewingShared = true
            }
        }
    }
    public var isWorkbenchViewingShared = true
    public var isSideChatExpanded: Bool = false {
        didSet {
            guard oldValue != isSideChatExpanded else { return }
            if isSideChatExpanded {
                if let activeId = sideChatSessionId {
                    if unreadWorkbenchSessionIds.contains(activeId) {
                        unreadWorkbenchSessionIds.remove(activeId)
                    }
                    loadWorkbenchSessionIfNeeded(activeId)
                }
            } else {
                isSideChatFocused = false
                isSideChatComposerFocused = false
            }
        }
    }
    public var isSideChatComposingNew: Bool = false
    public var sideChatDockSide: K9SideChatDockSide = .right {
        didSet {
            guard oldValue != sideChatDockSide, !K9DemoMode.isEnabled else { return }
            UserDefaults.standard.set(sideChatDockSide.rawValue, forKey: Self.sideChatDockSideDefaultsKey)
        }
    }
    public var sideChatDockVerticalOffset: Double = 0 {
        didSet {
            guard oldValue != sideChatDockVerticalOffset, !K9DemoMode.isEnabled else { return }
            UserDefaults.standard.set(sideChatDockVerticalOffset, forKey: Self.sideChatDockVerticalOffsetDefaultsKey)
        }
    }
    public var sideChatPillWidth: Double = 0
    public var isSideChatPillInActionBar: Bool {
        !isSideChatSuppressed && sideChatDockSide == .right && sideChatDockVerticalOffset < 1
    }
    public var sideChatFloatingWidth: Double = 380 {
        didSet {
            guard oldValue != sideChatFloatingWidth, !K9DemoMode.isEnabled else { return }
            UserDefaults.standard.set(sideChatFloatingWidth, forKey: Self.sideChatFloatingWidthDefaultsKey)
        }
    }
    public var sideChatFloatingHeight: Double = 520 {
        didSet {
            guard oldValue != sideChatFloatingHeight, !K9DemoMode.isEnabled else { return }
            UserDefaults.standard.set(sideChatFloatingHeight, forKey: Self.sideChatFloatingHeightDefaultsKey)
        }
    }
    public var isSideChatComposerFocused: Bool = false {
        didSet {
            if isSideChatComposerFocused {
                isSideChatFocused = true
            }
        }
    }
    public var isSideChatFocused: Bool = false {
        didSet {
            terminalManager.isFocusSuspendedBySideChat = isSideChatFocused
        }
    }
    public var sideChatFocusRequestId: Int = 0
    public var pendingArchiveConfirmation: TaskRecord? = nil
    public var sideChatDismissedContextId: String? = nil
    public private(set) var pendingWorkbenchTargetSessionId: String? = nil
    public var showsArchivedWorkbenchSessions = false {
        didSet {
            if oldValue != showsArchivedWorkbenchSessions {
                recomputeVisibleWorkbenchSessions()
                if !suppressArchivedSessionAutoSelect {
                    selectedWorkbenchSessionId = visibleWorkbenchSessions.first?.id
                }
            }
        }
    }
    public private(set) var workbenchMessagesBySessionId: [String: [WorkbenchMessage]] = [:]
    public private(set) var workbenchPlansBySessionId: [String: [WorkbenchPlanStep]] = [:]
    public private(set) var workbenchContextBySessionId: [String: WorkbenchContextUsage] = [:]
    public private(set) var workbenchAwayMarks: [String: WorkbenchAwayMark] = [:]
    private var workbenchReadMarks: [String: WorkbenchReadMark] = [:]
    public var workbenchQuestionDrafts: [String: [Int: String]] = [:]
    public private(set) var workbenchStreamsBySessionId: [String: WorkbenchLiveStream] = [:]
    public private(set) var unreadWorkbenchSessionIds: Set<String> = []
    public var renamingWorkbenchSessionId: String?
    public var workbenchDrafts: [String: WorkbenchDraft] = [:]
    public private(set) var queuedWorkbenchMessages: [String: WorkbenchOutgoing] = [:]
    public private(set) var pendingWorkbenchMessage: String?
    public private(set) var pendingWorkbenchImages: [WorkbenchMessageImage] = []
    public private(set) var workbenchSessionLoadErrors: [String: String] = [:]
    public private(set) var compactingWorkbenchSessionIds: Set<String> = []
    @ObservationIgnored private var workbenchLoadedRevisions: [String: String] = [:]
    @ObservationIgnored private var workbenchLoadingIds: Set<String> = []
    public private(set) var resolvingWorkbenchActionIds: Set<String> = []
    public private(set) var fixingCITaskId: String?
    public private(set) var approvingCIWorkflowsTaskId: String?
    public private(set) var triagingThreadsTaskId: String?
    public private(set) var replyingThreadId: String?
    public private(set) var verifyingTaskId: String?
    public private(set) var interrogatingTaskId: String?
    public private(set) var scanningSlopTaskId: String?
    public private(set) var restackingId: String?
    public private(set) var shippingStackId: String?
    public private(set) var loadingDecisionLogTaskId: String?
    public private(set) var isAuditingDisk: Bool = false
    public private(set) var isCleaningDisk: Bool = false
    public var decisionLogByTaskId: [String: [DecisionLogEntry]] = [:]
    public private(set) var decisionLogLoadErrors: [String: String] = [:]
    public var taskApiUsageByTaskId: [String: TaskApiUsage] = [:]
    public internal(set) var taskCommentsByTaskId: [String: TaskCommentsResponse] = [:]
    var reviewReplyDraftByThreadId: [String: String] = [:]
    public private(set) var taskCommentsLoadErrors: [String: String] = [:]
    @ObservationIgnored private var commentsReadRequests: [String: String] = [:]
    public internal(set) var commentFeed: [CommentFeedItem] = []
    public internal(set) var hasLoadedCommentFeed = false
    public internal(set) var commentFeedLoadError: String?
    public var commentSearchQuery: String = ""
    public var commentFilter: K9CommentFilter = .all {
        didSet {
            guard oldValue != commentFilter else { return }
            keptUnreadCommentIds.removeAll()
            guard !K9DemoMode.isEnabled else { return }
            UserDefaults.standard.set(commentFilter.rawValue, forKey: Self.commentFilterDefaultsKey)
        }
    }
    public internal(set) var selectedCommentId: String? {
        didSet {
            if oldValue != selectedCommentId {
                noteNavigationChange()
            }
        }
    }
    public internal(set) var commentFocus: K9CommentFocus?
    public internal(set) var commentTranslations: [String: K9CommentTranslationState] = [:]
    public internal(set) var commentSummaries: [String: K9CommentSummaryState] = [:]
    public internal(set) var originalCommentIds: Set<String> = []
    public internal(set) var githubCommentDrafts: [String: K9GitHubCommentDraft] = [:]
    @ObservationIgnored var commentNeedsTranslation: [String: Bool] = [:]
    @ObservationIgnored var keptUnreadCommentIds: Set<String> = []
    @ObservationIgnored var commentFeedLoadedSignature: Int?
    @ObservationIgnored var isFetchingCommentFeed = false
    @ObservationIgnored var commentFocusRequestCounter = 0
    public private(set) var refreshingTaskIds: Set<String> = []
    public var taskConversationByTaskId: [String: [FollowupMessage]] = [:]
    public private(set) var conversationLoadErrors: [String: String] = [:]
    public var rexConversationsByTaskId: [String: TaskRexConversationsResponse] = [:]
    public var followupTranscriptsByMessageId: [String: FollowupTranscript] = [:]
    public private(set) var followupTranscriptErrors: [String: String] = [:]
    public var followupDraftTexts: [String: String] = [:] {
        didSet {
            if oldValue != followupDraftTexts {
                scheduleFollowupDraftPersistence()
            }
        }
    }
    public var followupDraftAttachments: [String: [K9ComposerAttachment]] = [:]
    public var followupDraftEngine: [String: String] = [:] {
        didSet {
            if oldValue != followupDraftEngine {
                scheduleFollowupDraftPersistence()
            }
        }
    }
    public var restoredFollowupDrafts: [String: String] = [:] {
        didSet {
            if oldValue != restoredFollowupDrafts {
                scheduleFollowupDraftPersistence()
            }
        }
    }
    public var followupDraftOpenInRex: [String: Bool] = [:]
    public var followupComposerFocusRequestTaskId: String?
    public var diskAuditReport: DiskAuditReport?
    public var lastDiskCleanupResult: DiskCleanupResult?
    public var agentMemory: AgentMemoryReport?
    public var agentMemoryLoadError: String?
    public var settings: SettingsPayload?
    public var pendingOriginUpdate: OriginUpdate?
    public var isLoadingSettings: Bool = false
    public var settingsLoadError: String?
    var settingsScrollRequest: SettingsScrollTarget?
    public var editingDocumentProject: ProjectSummary?
    var previewedFile: K9FilePreviewTarget?
    public var setupGuidePresented = false
    public var setupGuideStep: SetupGuideStep = .welcome
    public let projectDraftCenter = ProjectDraftCenter()
    public let setupCenter: K9SetupCenter
    public var liveLogs: [String] = []
    public var artifactsByTaskId: [String: TaskArtifacts] = [:]

    public let client: K9SocketClient
    public let terminalManager = K9TerminalManager()

    private struct RexWindowKey: Hashable {
        let sessionId: String
        let windowId: String
    }

    private struct PendingRexWindowRename {
        let expectedLabel: String
        let isResetToDefault: Bool
        let expiresAt: Date
    }

    private struct PendingRexWindowOrder {
        let orderedWindowIds: [String]
        let expiresAt: Date
    }

    private struct PendingRexWindowTransfer {
        let fromSessionId: String
        let toSessionId: String
        let window: RexWindowInfo
        let expiresAt: Date
    }

    @ObservationIgnored internal var tasksVersion: Int = 0
    @ObservationIgnored internal var rexSessionsVersion: Int = 0
    @ObservationIgnored private var snapshotRexSessions: [RexSessionInfo] = []
    @ObservationIgnored private var optimisticRexSessions: [RexSessionInfo] = []
    @ObservationIgnored private var closedRexTabIds: Set<String> = []
    @ObservationIgnored private var pendingRexWindowRenames: [RexWindowKey: PendingRexWindowRename] = [:]
    @ObservationIgnored private var pendingRexWindowOrders: [String: PendingRexWindowOrder] = [:]
    @ObservationIgnored private var pendingRexWindowTransfers: [String: PendingRexWindowTransfer] = [:]
    @ObservationIgnored private var inFlightRexWindowTransfers: Set<RexWindowKey> = []
    @ObservationIgnored private var rexSnapshotRefreshTask: Task<Void, Never>?
    @ObservationIgnored private let snapshotCoalescer = K9SnapshotCoalescer()
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var didRestartOutdatedServer = false
    @ObservationIgnored private var restartedForOutdatedServer = false
    @ObservationIgnored private var settingsMutationGeneration = 0
    @ObservationIgnored private var needsSettingsReload = false
    @ObservationIgnored private var isRefreshingSettings = false
    @ObservationIgnored private var settingsLoadTask: Task<Void, Never>?
    @ObservationIgnored private var lastSettingsLoadedAt: Date?
    @ObservationIgnored private var lastSettingsProbedGitHub = false
    @ObservationIgnored private var lastLoadedSignatureByTaskId: [String: String] = [:]
    @ObservationIgnored private var artifactReloadGenerationByTaskId: [String: Int] = [:]
    @ObservationIgnored private var diffSummaryByTaskId: [String: WorktreeDiffSummary] = [:]
    @ObservationIgnored private var diffLoadingSignatures: Set<String> = []
    @ObservationIgnored private var diffLoadedTaskIds: Set<String> = []
    @ObservationIgnored private var diffLoadTokenCounter = 0
    private var diffLoadTokensByTaskId: [String: Int] = [:]
    @ObservationIgnored private var worktreeDiffDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTaskDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var lastTaskRefreshAttemptByTaskId: [String: Date] = [:]
    @ObservationIgnored private var artifactPrefetchTask: Task<Void, Never>?
    @ObservationIgnored private var didPrefetchInitialArtifacts = false
    @ObservationIgnored private var didPrefetchWorkbenchSessions = false
    @ObservationIgnored private var conversationLoadedKeyByTaskId: [String: String] = [:]
    @ObservationIgnored private var inFlightConversationTaskIds: Set<String> = []
    @ObservationIgnored private var apiUsageLoadedKeyByTaskId: [String: String] = [:]
    @ObservationIgnored private var inFlightApiUsageTaskIds: Set<String> = []
    @ObservationIgnored private var commentsLoadedKeyByTaskId: [String: String] = [:]
    @ObservationIgnored private var inFlightCommentsTaskIds: Set<String> = []
    @ObservationIgnored private var openRunsList: [OpenRun] = []
    @ObservationIgnored private var followupDraftPersistTask: Task<Void, Never>?
    @ObservationIgnored private var didRestoreScope = false

    private static let logger = Logger(subsystem: "dev.bybee.k9", category: "server")
    private static let followupDraftTextsDefaultsKey = "k9.followup.draftTexts.v1"
    private static let followupDraftEnginesDefaultsKey = "k9.followup.draftEngines.v1"
    private static let restoredFollowupDraftsDefaultsKey = "k9.followup.restoredDrafts.v1"
    private static let scopeDefaultsKey = "k9.projectScope.v1"
    private static let secondarySidebarCollapsedDefaultsKey = "k9.secondarySidebarCollapsed"
    private static let workbenchPanelCollapsedDefaultsKey = "k9.workbenchPanelCollapsed"
    private static let workbenchReadMarksDefaultsKey = "k9.workbenchReadMarks"
    private static let sideChatDockSideDefaultsKey = "k9.sideChat.dockSide"
    private static let sideChatDockVerticalOffsetDefaultsKey = "k9.sideChat.dockVerticalOffset"
    private static let sideChatFloatingWidthDefaultsKey = "k9.sideChat.floatingWidth"
    private static let sideChatFloatingHeightDefaultsKey = "k9.sideChat.floatingHeight"
    private static let collapsedOverviewSectionsDefaultsKey = "k9.collapsedOverviewSections"
    private static let commentFilterDefaultsKey = "k9.comments.filter"
    static let liveRexMutedTabIdsDefaultsKey = "k9.liveRex.mutedTabIds"
    static let liveRexManualUnreadTabIdsDefaultsKey = "k9.liveRex.manualUnreadTabIds"
    static let liveRexHeldUnreadTabIdsDefaultsKey = "k9.liveRex.heldUnreadTabIds"
    private static let optimisticRexOverrideTTL: TimeInterval = 12

    public init(client: K9SocketClient = K9SocketClient()) {
        self.client = client
        self.setupCenter = K9SetupCenter(homePath: client.k9HomeURL.path)
        guard !K9DemoMode.isEnabled else { return }
        self.isSecondarySidebarCollapsed = UserDefaults.standard.bool(forKey: Self.secondarySidebarCollapsedDefaultsKey)
        self.isWorkbenchPanelCollapsed = UserDefaults.standard.bool(forKey: Self.workbenchPanelCollapsedDefaultsKey)
        if let data = UserDefaults.standard.data(forKey: Self.workbenchReadMarksDefaultsKey) {
            self.workbenchReadMarks = (try? JSONDecoder().decode([String: WorkbenchReadMark].self, from: data)) ?? [:]
        }
        if let savedDockSide = UserDefaults.standard.string(forKey: Self.sideChatDockSideDefaultsKey).flatMap(K9SideChatDockSide.init(rawValue:)) {
            self.sideChatDockSide = savedDockSide
        }
        if UserDefaults.standard.object(forKey: Self.sideChatDockVerticalOffsetDefaultsKey) != nil {
            self.sideChatDockVerticalOffset = max(0, UserDefaults.standard.double(forKey: Self.sideChatDockVerticalOffsetDefaultsKey))
        }
        let savedSideChatWidth = UserDefaults.standard.double(forKey: Self.sideChatFloatingWidthDefaultsKey)
        if savedSideChatWidth >= 300 {
            self.sideChatFloatingWidth = savedSideChatWidth
        }
        let savedSideChatHeight = UserDefaults.standard.double(forKey: Self.sideChatFloatingHeightDefaultsKey)
        if savedSideChatHeight >= 320 {
            self.sideChatFloatingHeight = savedSideChatHeight
        }
        if let savedFilter = UserDefaults.standard.string(forKey: Self.commentFilterDefaultsKey).flatMap(K9CommentFilter.init(rawValue:)) {
            self.commentFilter = savedFilter
        }
        if let savedSections = UserDefaults.standard.array(forKey: Self.collapsedOverviewSectionsDefaultsKey) as? [Int] {
            self.collapsedOverviewSections = Set(savedSections.compactMap(K9TurnSection.init(rawValue:)))
        }
        if let savedTexts = UserDefaults.standard.dictionary(forKey: Self.followupDraftTextsDefaultsKey) as? [String: String] {
            self.followupDraftTexts = savedTexts.filter { !$0.value.isEmpty }
        }
        if let savedEngines = UserDefaults.standard.dictionary(forKey: Self.followupDraftEnginesDefaultsKey) as? [String: String] {
            self.followupDraftEngine = savedEngines.filter { !$0.value.isEmpty }
        }
        if let savedRestored = UserDefaults.standard.dictionary(forKey: Self.restoredFollowupDraftsDefaultsKey) as? [String: String] {
            self.restoredFollowupDrafts = savedRestored
        }
        if let savedMuted = UserDefaults.standard.array(forKey: Self.liveRexMutedTabIdsDefaultsKey) as? [String] {
            self.mutedLiveRexTabIds = Set(savedMuted)
        }
        if let savedManualUnread = UserDefaults.standard.array(forKey: Self.liveRexManualUnreadTabIdsDefaultsKey) as? [String] {
            self.manualUnreadLiveRexTabIds = Set(savedManualUnread)
        }
        if let savedHeldUnread = UserDefaults.standard.array(forKey: Self.liveRexHeldUnreadTabIdsDefaultsKey) as? [String] {
            self.heldUnreadLiveRexTabIds = Set(savedHeldUnread).intersection(self.manualUnreadLiveRexTabIds)
        }
    }

    private func scheduleFollowupDraftPersistence() {
        guard !K9DemoMode.isEnabled else { return }
        followupDraftPersistTask?.cancel()
        let textsToSave = followupDraftTexts.filter { !$0.value.isEmpty }
        let enginesToSave = followupDraftEngine.filter { !$0.value.isEmpty }
        let restoredToSave = restoredFollowupDrafts
        followupDraftPersistTask = Task { [textsToSave, enginesToSave, restoredToSave] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            UserDefaults.standard.set(textsToSave, forKey: Self.followupDraftTextsDefaultsKey)
            UserDefaults.standard.set(enginesToSave, forKey: Self.followupDraftEnginesDefaultsKey)
            UserDefaults.standard.set(restoredToSave, forKey: Self.restoredFollowupDraftsDefaultsKey)
        }
    }

    public func clearFollowupDraft(for taskId: String) {
        followupDraftTexts.removeValue(forKey: taskId)
        followupDraftAttachments.removeValue(forKey: taskId)
        restoredFollowupDrafts.removeValue(forKey: taskId)
    }

    public func isTypedFollowup(_ message: String, for taskId: String) -> Bool {
        let restoredLines = (restoredFollowupDrafts[taskId] ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return !restoredLines.contains { !$0.isEmpty && message.contains($0) }
    }

    public func resolveFollowupAttachmentURL(taskId: String, attachment: String) -> URL? {
        let trimmed = attachment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fm = FileManager.default
        let runDir = client.runsDirectoryURL.appendingPathComponent(taskId, isDirectory: true)
        if trimmed.hasPrefix("/") {
            let expanded = URL(fileURLWithPath: trimmed).standardizedFileURL
            if fm.fileExists(atPath: expanded.path) {
                return expanded
            }
            if expanded.deletingLastPathComponent().standardizedFileURL == runDir.standardizedFileURL {
                return resolveArchivedAttachmentURL(in: runDir, filename: expanded.lastPathComponent)
            }
            return nil
        }
        var rel = trimmed
        while rel.hasPrefix("./") {
            rel = String(rel.dropFirst(2))
        }
        while rel.hasPrefix("/") {
            rel = String(rel.dropFirst())
        }
        let parts = rel.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains("..") else { return nil }

        var candidates: [URL] = [
            parts.reduce(runDir) { $0.appendingPathComponent($1) }
        ]
        var archiveFilename: String?
        if parts.count == 1 {
            archiveFilename = parts[0]
            candidates.append(
                runDir
                    .appendingPathComponent("attachments", isDirectory: true)
                    .appendingPathComponent(parts[0])
            )
        } else if parts.first == "attachments", let last = parts.last {
            archiveFilename = last
            candidates.append(runDir.appendingPathComponent(last))
        }

        for candidate in candidates {
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        if let archiveFilename {
            return resolveArchivedAttachmentURL(in: runDir, filename: archiveFilename)
        }
        return nil
    }

    private func resolveArchivedAttachmentURL(in runDir: URL, filename: String) -> URL? {
        let fm = FileManager.default
        let historyDir = runDir.appendingPathComponent("history", isDirectory: true)
        let supersededCandidate = historyDir
            .appendingPathComponent("superseded", isDirectory: true)
            .appendingPathComponent(filename)
        if fm.fileExists(atPath: supersededCandidate.path) {
            return supersededCandidate
        }
        guard let subdirs = try? fm.contentsOfDirectory(
            at: historyDir,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let rankedDirs: [(url: URL, runId: Int?, mtime: TimeInterval, name: String)] = subdirs.compactMap { url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard values?.isDirectory == true else { return nil }
            let name = url.lastPathComponent
            if name == "superseded" { return nil }
            let runId = Self.parseHistoryRunId(name)
            let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            return (url, runId, mtime, name)
        }.sorted { lhs, rhs in
            if lhs.runId != rhs.runId {
                if let l = lhs.runId, let r = rhs.runId {
                    return l > r
                }
                return lhs.runId != nil
            }
            if lhs.mtime != rhs.mtime {
                return lhs.mtime > rhs.mtime
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
        }
        for entry in rankedDirs {
            let candidate = entry.url.appendingPathComponent(filename)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private nonisolated static func parseHistoryRunId(_ folderName: String) -> Int? {
        guard let dashIdx = folderName.firstIndex(of: "-") else {
            return Int(folderName)
        }
        let prefix = String(folderName[..<dashIdx])
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
        return Int(prefix)
    }

    public var showsProjectSwitcher: Bool { projects.count >= 2 }
    public var scopeProject: ProjectSummary? { projects.first { $0.id == projectScopeId } }
    public var scopeRepos: [RepoSummary] { scopeProject?.repos ?? allRepos }
    public var canOpenScopeSwitcher: Bool { showsProjectSwitcher || scopeRepos.count > 1 }
    public var hasIOSRepo: Bool { allRepos.contains(where: \.isIOS) }

    public func requestToggleScopeSwitcher() {
        guard canOpenScopeSwitcher else { return }
        scopeSwitcherToggleRequestId += 1
    }

    public func activeTaskCount(forRepoKey key: String) -> Int {
        activeTaskCountByRepo[key] ?? 0
    }

    public var activeTaskCountInCurrentProjectScope: Int {
        if let projectScopeId {
            return activeTaskCountByProject[projectScopeId] ?? 0
        }
        return totalActiveTaskCount
    }

    public var scopeHasIOSRepo: Bool { scopeHasRepo(where: \.isIOS) }
    public var scopeHasWebRepo: Bool { scopeHasRepo(where: \.isWeb) }
    public var scopeHasGitHubRepo: Bool { !isProjectAware || scopeHasRepo(where: \.githubSync) }
    public var anyRepoHasGitHubSync: Bool { !isProjectAware || allRepos.contains(where: \.githubSync) }

    public func isTabVisible(_ tab: K9Tab) -> Bool {
        switch tab {
        case .prs:
            return scopeHasGitHubRepo || hasOpenPRTasksInScope
        case .issues:
            return scopeHasGitHubRepo || hasOpenIssueTasksInScope
        case .comments:
            return scopeHasGitHubRepo || hasOpenPRTasksInScope || hasOpenIssueTasksInScope
        case .overview, .workbench, .evaluations, .local, .liveRex, .runtime, .settings:
            return true
        }
    }

    private func scopeHasRepo(where matches: (RepoSummary) -> Bool) -> Bool {
        if let repoFilterKey {
            return allRepos.first { $0.key == repoFilterKey }.map(matches) ?? false
        }
        return scopeRepos.contains(where: matches)
    }

    public func preview(forTaskId taskId: String) -> WebPreview? {
        previews.first { $0.taskId == taskId }
    }

    public var isSidePanelOpen: Bool { activeSimulatorUdid != nil || activePreviewTaskId != nil }

    public var scopeTitle: String? {
        if let project = scopeProject {
            return project.name
        }
        if projects.count == 1 {
            return projects[0].name
        }
        return showsProjectSwitcher ? String(localized: "All Projects") : nil
    }

    public func repo(for task: TaskRecord) -> RepoSummary? {
        task.repoKey.flatMap { key in allRepos.first { $0.key == key } }
    }

    public func repositoryName(forKey key: String) -> String {
        allRepos.first { $0.key == key }?.shortName ?? key
    }

    public func inheritedAutonomy(for task: TaskRecord) -> (level: AutonomyLevel, source: PolicySource) {
        guard let repo = repo(for: task), let level = repo.effectiveAutonomyLevel else {
            return (autonomyConfig.defaultLevel, .global)
        }
        return (level, repo.autonomyLevelSource)
    }

    public func defaultEngine(for task: TaskRecord) -> String? {
        repo(for: task)?.effectiveEngine ?? activeEngine
    }

    public func isInScope(_ task: TaskRecord) -> Bool {
        if let repoFilterKey {
            return task.repoKey == repoFilterKey
        }
        guard let projectScopeId else { return true }
        return task.projectId == projectScopeId || !task.repoConfigured
    }

    public func repoTag(for task: TaskRecord?) -> String? {
        guard let task else { return nil }
        if !task.repoConfigured {
            return String(localized: "No Repository")
        }
        return hasMultipleRepos ? task.repoKey : nil
    }

    public func repoSlug(for task: TaskRecord?) -> String? {
        guard hasMultipleRepos, let task, !task.repoSlug.isEmpty else { return nil }
        return task.repoSlug
    }

    public func targetLabel(for draft: DraftRecord) -> String {
        draft.targetLabel + (task(for: draft.taskId)?.repoLabelSuffix ?? "")
    }

    public var defaultEnqueueRepoKey: String? {
        if let repoFilterKey { return repoFilterKey }
        if let key = selectedTask?.repoKey, scopeRepos.contains(where: { $0.key == key }) {
            return key
        }
        return scopeRepos.count == 1 ? scopeRepos[0].key : nil
    }

    private func recomputeFilteredLists() {
        let query = normalizedSearchQuery
        var prs: [TaskRecord] = []
        var issues: [TaskRecord] = []
        var evals: [TaskRecord] = []
        var locals: [TaskRecord] = []
        for task in tasks {
            guard filterMode.matches(task), matchesSearch(task, query: query) else { continue }
            switch task.kind {
            case .pr:
                prs.append(task)
            case .issueBug, .issueFeature, .issueQuestion:
                issues.append(task)
            case .featureEval:
                evals.append(task)
            case .local:
                locals.append(task)
            }
        }
        let sortedPRs = sortedForFilterMode(prs, by: Self.newestFirstOrder)
        let sortedIssues = sortedForFilterMode(issues, by: Self.newestFirstOrder)
        let sortedEvals = sortedForFilterMode(evals, by: Self.stableEvaluationOrder)
        let sortedLocals = sortedForFilterMode(locals, by: Self.stableTaskOrder)
        if filteredPRTasks != sortedPRs {
            filteredPRTasks = sortedPRs
        }
        if filteredIssueTasks != sortedIssues {
            filteredIssueTasks = sortedIssues
        }
        if filteredEvaluationTasks != sortedEvals {
            filteredEvaluationTasks = sortedEvals
        }
        if filteredLocalTasks != sortedLocals {
            filteredLocalTasks = sortedLocals
        }
    }

    private func recomputeOverviewItems() {
        let next = buildOverviewItems(applyingSearch: true)
        if overviewItems != next {
            overviewItems = next
        }
    }

    private func recomputeVisibleWorkbenchSessions() {
        var visible: [WorkbenchSessionSummary] = []
        var activeCount = 0
        var archivedCount = 0
        for session in workbench.sessions where isWorkbenchSessionInScope(session) {
            if session.isArchived {
                archivedCount += 1
            } else {
                activeCount += 1
            }
            if session.isArchived == showsArchivedWorkbenchSessions {
                visible.append(session)
            }
        }
        if visibleWorkbenchSessions != visible {
            visibleWorkbenchSessions = visible
        }
        if activeWorkbenchSessionCount != activeCount {
            activeWorkbenchSessionCount = activeCount
        }
        if archivedWorkbenchSessionCount != archivedCount {
            archivedWorkbenchSessionCount = archivedCount
        }
    }

    private func recomputeScopedPreviews() {
        let next = previews.filter { preview in
            task(for: preview.taskId).map { isInScope($0) && $0.status != .archived } ?? false
        }
        if scopedPreviews != next {
            scopedPreviews = next
        }
    }

    private func sortedForFilterMode(
        _ list: [TaskRecord],
        by order: (TaskRecord, TaskRecord) -> Bool
    ) -> [TaskRecord] {
        guard filterMode == .comments else { return list.sorted(by: order) }
        return list.sorted { lhs, rhs in
            let left = lhs.latestCommentAtDate ?? .distantPast
            let right = rhs.latestCommentAtDate ?? .distantPast
            if left != right {
                return left > right
            }
            return order(lhs, rhs)
        }
    }

    public func filterCount(for tab: K9Tab, mode: K9FilterMode) -> Int {
        switch tab {
        case .prs:
            return prFilterCounts[mode] ?? 0
        case .issues:
            return issueFilterCounts[mode] ?? 0
        case .evaluations:
            return evaluationFilterCounts[mode] ?? 0
        case .local:
            return localFilterCounts[mode] ?? 0
        case .overview, .comments, .workbench, .liveRex, .runtime, .settings:
            return 0
        }
    }

    public func workbenchSessionCount(archived: Bool) -> Int {
        archived ? archivedWorkbenchSessionCount : activeWorkbenchSessionCount
    }

    public func isWorkbenchSessionInScope(_ session: WorkbenchSessionSummary) -> Bool {
        projectScopeId == nil || session.projectId == nil || session.projectId == projectScopeId
    }

    public func newWorkbenchProjectId(taskIds: [String]) -> String? {
        guard isProjectAware else { return nil }
        if let projectScopeId { return projectScopeId }
        let attached = Set(taskIds.compactMap { task(for: $0)?.projectId })
        if attached.count == 1, let id = attached.first {
            return id
        }
        return projects.count == 1 ? projects[0].id : nil
    }

    public var selectedWorkbenchSession: WorkbenchSessionSummary? {
        guard let selectedWorkbenchSessionId else { return nil }
        return workbenchSessionsById[selectedWorkbenchSessionId]
    }

    public var selectedWorkbenchMessages: [WorkbenchMessage]? {
        selectedWorkbenchSessionId.flatMap { workbenchMessagesBySessionId[$0] }
    }

    public var selectedWorkbenchStream: WorkbenchLiveStream? {
        selectedWorkbenchSessionId.flatMap { workbenchStreamsBySessionId[$0] }
    }

    public func workbenchContextUsage(for sessionId: String?) -> WorkbenchContextUsage? {
        guard let sessionId else { return nil }
        if let summary = workbenchSessionsById[sessionId], summary.busy, let live = summary.context {
            return live
        }
        return workbenchContextBySessionId[sessionId] ?? workbenchSessionsById[sessionId]?.context
    }

    public var isSideChatSuppressed: Bool {
        selectedTab == .workbench
    }

    public var isSideChatVisible: Bool {
        !isSideChatSuppressed && isSideChatExpanded
    }

    public var sideChatSessions: [WorkbenchSessionSummary] {
        workbench.sessions.filter { !$0.isArchived && isWorkbenchSessionInScope($0) }
    }

    public var sideChatSessionId: String? {
        guard !isSideChatComposingNew else { return nil }
        if let selectedWorkbenchSessionId,
           let session = workbenchSessionsById[selectedWorkbenchSessionId],
           !session.isArchived,
           isWorkbenchSessionInScope(session)
        {
            return selectedWorkbenchSessionId
        }
        return sideChatSessions.first?.id
    }

    public var sideChatSession: WorkbenchSessionSummary? {
        sideChatSessionId.flatMap { workbenchSessionsById[$0] }
    }

    public var sideChatMessages: [WorkbenchMessage]? {
        sideChatSessionId.flatMap { workbenchMessagesBySessionId[$0] }
    }

    public var sideChatStream: WorkbenchLiveStream? {
        sideChatSessionId.flatMap { workbenchStreamsBySessionId[$0] }
    }

    public var activeViewedWorkbenchSessionId: String? {
        if selectedTab == .workbench {
            return selectedWorkbenchSessionId
        }
        if isSideChatVisible {
            return sideChatSessionId
        }
        return nil
    }

    public var isSideChatUnread: Bool {
        guard let id = sideChatSessionId else { return false }
        return unreadWorkbenchSessionIds.contains(id)
    }

    public var activeSideChatContext: K9SideChatContext? {
        switch selectedTab {
        case .workbench:
            return nil
        case .liveRex:
            if let descriptor = terminalManager.activeDescriptor(in: self), !descriptor.isRemote {
                let title = terminalManager.currentEditableTitle(for: descriptor, store: self)
                let resolvedTitle = title.isEmpty ? descriptor.title : title
                let rawCwd = terminalManager.activeSession?.viewState.workingDirectory
                let detail = abbreviatePath(rawCwd) ?? (descriptor.subtitle.isEmpty ? nil : descriptor.subtitle)
                let label = "\(K9Tab.liveRex.title) · \(resolvedTitle)"
                let prefixDetail = detail.map { " (\($0))" } ?? ""
                return K9SideChatContext(
                    id: "liveRex:\(descriptor.id):\(resolvedTitle)",
                    kind: .liveRex,
                    symbolName: "terminal",
                    label: label,
                    detail: detail,
                    taskId: descriptor.matchedTaskId,
                    promptPrefix: "[Context: \(label)\(prefixDetail)]"
                )
            }
            return K9SideChatContext(
                id: "tab:liveRex",
                kind: .liveRex,
                symbolName: "terminal",
                label: K9Tab.liveRex.title,
                detail: nil,
                taskId: nil,
                promptPrefix: "[Context: \(K9Tab.liveRex.title)]"
            )
        case .overview, .prs, .issues, .evaluations, .local:
            if let task = activeInspectorTask ?? selectedTask {
                let ref = task.workbenchReferenceLabel
                let label = "\(ref) · \(task.title)"
                let detail = task.status.displayLabel
                return K9SideChatContext(
                    id: "task:\(task.id)",
                    kind: .task,
                    symbolName: task.status.symbolName,
                    label: label,
                    detail: detail,
                    taskId: task.id,
                    promptPrefix: "[Context: \(ref) — \(task.title) (\(detail))]"
                )
            }
            return K9SideChatContext(
                id: "tab:\(selectedTab.rawValue)",
                kind: .tab,
                symbolName: selectedTab.symbolName,
                label: selectedTab.title,
                detail: nil,
                taskId: nil,
                promptPrefix: "[Context: \(selectedTab.title)]"
            )
        case .comments:
            if let selectedCommentId,
               let item = commentFeed.first(where: { $0.id == selectedCommentId }),
               let task = task(for: item.taskId)
            {
                let ref = task.workbenchReferenceLabel
                let label = "\(K9Tab.comments.title) · \(ref)"
                return K9SideChatContext(
                    id: "comment:\(selectedCommentId)",
                    kind: .task,
                    symbolName: "bubble.left.and.bubble.right",
                    label: label,
                    detail: task.title,
                    taskId: task.id,
                    promptPrefix: "[Context: \(label) — \(task.title)]"
                )
            }
            return K9SideChatContext(
                id: "tab:comments",
                kind: .tab,
                symbolName: K9Tab.comments.symbolName,
                label: K9Tab.comments.title,
                detail: nil,
                taskId: nil,
                promptPrefix: "[Context: \(K9Tab.comments.title)]"
            )
        case .runtime, .settings:
            return K9SideChatContext(
                id: "tab:\(selectedTab.rawValue)",
                kind: .tab,
                symbolName: selectedTab.symbolName,
                label: selectedTab.title,
                detail: nil,
                taskId: nil,
                promptPrefix: "[Context: \(selectedTab.title)]"
            )
        }
    }

    private func abbreviatePath(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let home = NSHomeDirectory()
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    public func toggleSideChat(focusComposer: Bool = true) {
        guard !isSideChatSuppressed else { return }
        if isSideChatExpanded {
            dockSideChat()
            returnKeyboardToLiveRexTerminal()
        } else {
            expandSideChat(focusComposer: focusComposer)
        }
    }

    public func returnKeyboardToLiveRexTerminal() {
        guard selectedTab == .liveRex, let tabId = terminalManager.activeTabId else { return }
        terminalManager.focusedSession(forTabId: tabId)?.focusTerminal()
    }

    public func expandSideChat(focusComposer: Bool = true) {
        guard !isSideChatSuppressed else { return }
        isSideChatExpanded = true
        if focusComposer {
            isSideChatFocused = true
            sideChatFocusRequestId += 1
        }
    }

    public func dockSideChat() {
        isSideChatExpanded = false
        isSideChatFocused = false
        isSideChatComposerFocused = false
    }

    public func selectSideChatSession(_ session: WorkbenchSessionSummary) {
        isSideChatComposingNew = false
        adjustSelectionQuietly {
            selectedWorkbenchSessionId = session.id
        }
        unreadWorkbenchSessionIds.remove(session.id)
        loadWorkbenchSessionIfNeeded(session.id)
    }

    public func startSideChatNewConversation() {
        isSideChatComposingNew = true
        adjustSelectionQuietly {
            selectedWorkbenchSessionId = nil
        }
        sideChatFocusRequestId += 1
    }

    public func openSideChatInWorkbench() {
        let target = sideChatSession
        dockSideChat()
        if let target {
            selectWorkbenchSession(target)
        } else {
            isSideChatComposingNew = false
            startWorkbenchConversation()
        }
    }

    private static func statusSortBucket(_ status: TaskStatus) -> Int {
        switch status {
        case .awaitingInput:
            return 0
        case .running, .triaging:
            return 1
        case .needsDecision, .queued:
            return 2
        case .readyToMerge, .tookOverAndFixed, .fixReadyForPr, .reproduced, .needsDevice, .needsReview, .needsInfo, .tracking, .closeRecommended:
            return 3
        case .failed, .stalled, .securityBlocked:
            return 4
        case .onHold:
            return 5
        case .archived:
            return 6
        }
    }

    private static func newestFirstOrder(_ lhs: TaskRecord, _ rhs: TaskRecord) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        if lhs.number != rhs.number {
            return lhs.number > rhs.number
        }
        return lhs.id < rhs.id
    }

    private static func stableTaskOrder(_ lhs: TaskRecord, _ rhs: TaskRecord) -> Bool {
        let leftBucket = statusSortBucket(lhs.status)
        let rightBucket = statusSortBucket(rhs.status)
        if leftBucket != rightBucket {
            return leftBucket < rightBucket
        }
        if lhs.number != rhs.number {
            return lhs.number > rhs.number
        }
        return lhs.id < rhs.id
    }

    private static func stableEvaluationOrder(_ lhs: TaskRecord, _ rhs: TaskRecord) -> Bool {
        let leftGroup = lhs.status == .archived ? 2 : (lhs.status == .onHold ? 1 : 0)
        let rightGroup = rhs.status == .archived ? 2 : (rhs.status == .onHold ? 1 : 0)
        if leftGroup != rightGroup {
            return leftGroup < rightGroup
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        if lhs.number != rhs.number {
            return lhs.number > rhs.number
        }
        return lhs.id < rhs.id
    }

    public func turnGroup(for task: TaskRecord) -> K9TurnGroup? {
        K9TurnGroup.of(task)
    }

    public func visibleOverviewItems(_ items: [K9OverviewItem]) -> [K9OverviewItem] {
        items.filter { $0.section.owner == overviewOwner && !collapsedOverviewSections.contains($0.section) }
    }

    private func waitingItemsInOrder(_ items: [K9OverviewItem]) -> [K9OverviewItem] {
        let waiting = items.filter { $0.group.owner == .you }
        let open = waiting.filter { !collapsedOverviewSections.contains($0.section) }
        return open.isEmpty ? waiting : open
    }

    public func isSelected(_ item: K9OverviewItem) -> Bool {
        selectedTaskId == item.task.id
    }

    public func nextWaitingItem(after taskId: String) -> K9OverviewItem? {
        let waiting = waitingItemsInOrder(overviewItems)
        guard let index = waiting.firstIndex(where: { $0.task.id == taskId }) else {
            return waiting.first { $0.task.id != taskId }
        }
        return waiting[(index + 1)...].first ?? waiting[..<index].first
    }

    private func buildOverviewItems(applyingSearch: Bool) -> [K9OverviewItem] {
        var items: [K9OverviewItem] = []
        for task in tasks {
            guard let group = K9TurnGroup.of(task) else { continue }
            if applyingSearch {
                let haystack = "\(task.id) \(githubNumberSearchTerm(task)) \(task.title) \(task.author) \(task.summary ?? "")\(repoSearchTerm(task))"
                guard matchesSearch(haystack) else { continue }
            }
            items.append(K9OverviewItem(task: task, group: group, draftCount: pendingDraftCount(for: task.id)))
        }
        items.sort { lhs, rhs in
            if lhs.section != rhs.section {
                return lhs.section.rawValue < rhs.section.rawValue
            }
            if lhs.section.owner != .you, lhs.group != rhs.group {
                return lhs.group.rawValue < rhs.group.rawValue
            }
            if lhs.task.number != rhs.task.number {
                return lhs.task.number > rhs.task.number
            }
            if lhs.task.createdAt != rhs.task.createdAt {
                return lhs.task.createdAt > rhs.task.createdAt
            }
            return lhs.task.id < rhs.task.id
        }
        return items
    }

    private func armTurnAdvance() {
        guard selectedTab == .overview,
              let task = selectedTask,
              turnGroup(for: task)?.owner == .you
        else {
            resetTurnAdvance()
            return
        }
        let items = overviewItems
        turnAdvanceTaskId = task.id
        turnAdvanceOrder = waitingItemsInOrder(items).map(\.id)
        if let index = items.firstIndex(where: { $0.task.id == task.id }) {
            let item = items[index]
            turnAdvanceItem = item
            turnAdvancePrecedingId = index > 0 && items[index - 1].section == item.section ? items[index - 1].id : nil
        } else {
            turnAdvanceItem = nil
            turnAdvancePrecedingId = nil
        }
    }

    private func resetTurnAdvance() {
        turnAdvanceTaskId = nil
        turnAdvanceOrder = []
        turnAdvanceItem = nil
        turnAdvancePrecedingId = nil
    }

    private func advanceTurnIfHandled(_ items: [K9OverviewItem]) -> Bool {
        guard let taskId = turnAdvanceTaskId, selectedTaskId == taskId else { return false }
        let stillYours = items.contains { $0.task.id == taskId && $0.group.owner == .you }
        guard !stillYours else { return false }
        let order = turnAdvanceOrder
        let handled = turnAdvanceItem
        let precedingId = turnAdvancePrecedingId
        resetTurnAdvance()
        let waiting = waitingItemsInOrder(items).filter { $0.task.id != taskId }
        var next: K9OverviewItem?
        if let index = order.firstIndex(of: taskId) {
            next = order[(index + 1)...].lazy.compactMap { id in waiting.first { $0.id == id } }.first
        }
        guard let target = next ?? waiting.first else { return false }
        applyOverviewSelection(target)
        if let handled {
            let newGroup = items.first { $0.task.id == taskId }?.group
            showTurnHandoff(
                K9TurnHandoff(
                    handled: handled,
                    precedingItemId: precedingId,
                    outcome: K9TurnOutcome.after(handled.group, task: task(for: taskId), newGroup: newGroup),
                    nextItemId: target.id,
                    showsHandledRow: true
                )
            )
        }
        return true
    }

    private func showTurnHandoff(_ handoff: K9TurnHandoff) {
        handledRowExpiry?.cancel()
        turnHandoff = handoff
        handledRowExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, self.turnHandoff?.showsHandledRow == true else { return }
            self.turnHandoff?.showsHandledRow = false
        }
    }

    private func clearTurnHandoff() {
        handledRowExpiry?.cancel()
        handledRowExpiry = nil
        turnHandoff = nil
    }

    private func dropTurnHandoffIfMovedAway() {
        guard let handoff = turnHandoff else { return }
        if selectedTaskId != handoff.nextItemId {
            clearTurnHandoff()
        }
    }

    private func beginAction(_ action: IpcAction?, on taskId: String?, label: String) {
        runningAction = action.map { K9RunningAction(action: $0, taskId: taskId) }
        activeActionLabel = label
        isPerformingAction = true
    }

    private func endAction() {
        isPerformingAction = false
        activeActionLabel = nil
        runningAction = nil
    }

    public func isPerforming(_ action: IpcAction, on taskId: String? = nil) -> Bool {
        guard let runningAction, runningAction.action == action else { return false }
        return taskId == nil || runningAction.taskId == taskId
    }

    public var offlineReason: String? {
        switch connectionState {
        case .connected:
            return nil
        case .connecting, .disconnected:
            return String(localized: "Connecting to the K9 server…")
        case .serverStopped:
            return String(localized: "K9 server is stopped")
        }
    }

    func displayNumber(of taskId: String) -> String {
        task(for: taskId)?.displayNumber ?? taskId
    }

    public var selectedTask: TaskRecord? {
        guard let selectedTaskId else { return nil }
        return scopedTasksById[selectedTaskId]
    }

    public var activeInspectorTask: TaskRecord? {
        selectedTab.showsTaskList ? selectedTask : nil
    }

    public var selectedTaskArtifacts: TaskArtifacts? {
        guard let taskId = selectedTask?.id else { return nil }
        return artifacts(for: taskId)
    }

    public func task(for id: String) -> TaskRecord? {
        tasksById[id]
    }

    public func drafts(for taskId: String) -> [DraftRecord] {
        drafts.filter { $0.taskId == taskId }
    }

    public func pendingDraftCount(for taskId: String) -> Int {
        draftCountByTaskId[taskId] ?? 0
    }

    public func simulator(for udid: String?) -> SimulatorLease? {
        guard let udid, !udid.isEmpty else { return nil }
        return simulatorLeaseByUdid[udid]
    }

    public func followupMessages(for task: TaskRecord) -> [FollowupMessage] {
        let snapshotMessages = task.followupMessages
        guard let cached = taskConversationByTaskId[task.id], !cached.isEmpty else {
            return snapshotMessages
        }
        if snapshotMessages.isEmpty {
            return cached
        }
        var updatedById: [String: FollowupMessage] = [:]
        for msg in snapshotMessages {
            updatedById[msg.id] = msg
        }
        var merged: [FollowupMessage] = cached.map { updatedById[$0.id] ?? $0 }
        let existingIds = Set(merged.map(\.id))
        for msg in snapshotMessages where !existingIds.contains(msg.id) {
            merged.append(msg)
        }
        return merged
    }

    private func conversationCacheKey(for taskId: String) -> String? {
        guard let task = task(for: taskId) else { return nil }
        if task.status.isRunningLike || !(openRunsByTaskId[taskId]?.isEmpty ?? true) {
            return nil
        }
        return "\(task.updatedAt)|\(task.status.rawValue)|\(task.followupMessages.count)"
    }

    public func fetchTaskConversation(for taskId: String) async {
        guard connectionState.isConnected else { return }
        let cacheKey = conversationCacheKey(for: taskId)
        if let cacheKey,
           taskConversationByTaskId[taskId] != nil,
           conversationLoadedKeyByTaskId[taskId] == cacheKey
        {
            return
        }
        guard !inFlightConversationTaskIds.contains(taskId) else { return }
        inFlightConversationTaskIds.insert(taskId)
        defer { inFlightConversationTaskIds.remove(taskId) }
        let failure = String(localized: "Couldn't load the conversation.")
        setLoadError(nil, for: taskId, in: \.conversationLoadErrors)
        do {
            let response = try await client.send(
                action: .getTaskConversation,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0,
                decoding: TaskConversationEnvelope.self
            )
            guard response.ok == true, let messages = response.data?.messages else {
                setLoadError(
                    K9Failure.message(failure, reason: response.error),
                    for: taskId,
                    in: \.conversationLoadErrors
                )
                return
            }
            if taskConversationByTaskId[taskId] != messages {
                taskConversationByTaskId[taskId] = messages
            }
            if let cacheKey {
                conversationLoadedKeyByTaskId[taskId] = cacheKey
            }
        } catch {
            guard !(error is CancellationError) else { return }
            setLoadError(
                K9Failure.message(failure, reason: error.localizedDescription),
                for: taskId,
                in: \.conversationLoadErrors
            )
        }
    }

    private func setLoadError(
        _ message: String?,
        for id: String,
        in errors: ReferenceWritableKeyPath<K9Store, [String: String]>
    ) {
        guard self[keyPath: errors][id] != message else { return }
        self[keyPath: errors][id] = message
    }

    public func rexConversations(for taskId: String) -> TaskRexConversationsResponse? {
        rexConversationsByTaskId[taskId]
    }

    @discardableResult
    public func fetchTaskRexConversations(for taskId: String) async -> TaskRexConversationsResponse? {
        guard connectionState.isConnected else { return rexConversationsByTaskId[taskId] }
        do {
            let response = try await client.send(
                action: .getTaskRexConversations,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0,
                decoding: TaskRexConversationsResponse.self
            )
            if response.ok == true, let decoded = response.data {
                if rexConversationsByTaskId[taskId] != decoded {
                    rexConversationsByTaskId[taskId] = decoded
                }
                return decoded
            }
        } catch {}
        return rexConversationsByTaskId[taskId]
    }

    public func fetchFollowupTranscript(taskId: String, messageId: String) async {
        guard connectionState.isConnected else { return }
        let failure = String(localized: "Couldn't load the log of this run.")
        do {
            let response = try await client.send(
                action: .getFollowupTranscript,
                payload: ["task_id": .string(taskId), "message_id": .string(messageId)],
                timeoutSeconds: 15.0,
                decoding: FollowupTranscript.self
            )
            guard response.ok == true else {
                setLoadError(
                    K9Failure.message(failure, reason: response.error),
                    for: messageId,
                    in: \.followupTranscriptErrors
                )
                return
            }
            setLoadError(nil, for: messageId, in: \.followupTranscriptErrors)
            if let transcript = response.data, followupTranscriptsByMessageId[messageId] != transcript {
                followupTranscriptsByMessageId[messageId] = transcript
            }
        } catch {
            guard !(error is CancellationError) else { return }
            setLoadError(
                K9Failure.message(failure, reason: error.localizedDescription),
                for: messageId,
                in: \.followupTranscriptErrors
            )
        }
    }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        connectionState = .connecting

        K9ShellEnvironment.shared.prefetch()
        Task { [weak self] in
            guard let self else { return }
            if let server = await self.client.ping() {
                await self.restartServerIfOutdated(server)
            } else {
                self.noticeMessage = String(localized: "Starting the K9 server…")
                do {
                    try await self.client.startServer()
                } catch {
                    self.connectionState = .serverStopped
                    self.errorMessage = K9Failure.message(
                        String(localized: "Couldn't start the K9 server."),
                        reason: error.localizedDescription
                    )
                }
            }
            let coalescer = self.snapshotCoalescer
            self.client.startSubscription { [weak self] event in
                switch event {
                case .snapshot(let incoming):
                    coalescer.submit(incoming) { [weak self] latest in
                        self?.handleStreamEvent(.snapshot(latest))
                    }
                case .serverShutdown, .serverStopped, .disconnected:
                    coalescer.clear()
                    Task { @MainActor [weak self] in
                        self?.handleStreamEvent(event)
                    }
                default:
                    Task { @MainActor [weak self] in
                        self?.handleStreamEvent(event)
                    }
                }
            }
        }
    }

    private func restartServerIfOutdated(_ server: K9ServerInfo) async {
        guard !didRestartOutdatedServer,
              let bundledExecutable = K9SocketClient.bundledK9Executable,
              server.standalone == true,
              let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else {
            return
        }
        let notice: String
        if server.version != appVersion {
            let serverVersion = server.version ?? "unknown"
            Self.logger.notice("Restarting K9 server \(serverVersion, privacy: .public) to match app \(appVersion, privacy: .public)")
            notice = String(localized: "Restarting the K9 server: it runs version \(serverVersion), this app is version \(appVersion).")
        } else if let serverExecutable = server.executable,
                  Self.resolvedPath(serverExecutable) != Self.resolvedPath(bundledExecutable) {
            Self.logger.notice("Restarting K9 server running from \(serverExecutable, privacy: .public) to use \(bundledExecutable, privacy: .public)")
            let serverApp = Self.appBundlePath(ofHelper: serverExecutable)
            notice = String(localized: "Restarting the K9 server: it was started from another copy of K9 at \(serverApp).")
        } else if !server.missingActions.isEmpty {
            Self.logger.notice("Restarting K9 server that lacks \(server.missingActions.count) actions this app uses")
            notice = String(localized: "Restarting the K9 server: it is older than this app.")
        } else {
            return
        }
        didRestartOutdatedServer = true
        noticeMessage = notice
        do {
            try await client.stopServer()
            try await client.startServer()
        } catch {
            Self.logger.error("Restarting the K9 server failed: \(error.localizedDescription, privacy: .public)")
            connectionState = .serverStopped
            errorMessage = K9Failure.message(
                String(localized: "Couldn't restart the K9 server."),
                reason: error.localizedDescription
            )
        }
    }

    private func checkServerCompatibility() async {
        guard let server = await client.ping() else { return }
        let missing = server.missingActions
        guard !missing.isEmpty else {
            outdatedServer = nil
            restartedForOutdatedServer = false
            return
        }
        let executable = server.executable ?? "unknown"
        let names = missing.map(\.rawValue).joined(separator: ", ")
        Self.logger.notice("K9 server at \(executable, privacy: .public) lacks actions this app uses: \(names, privacy: .public)")
        outdatedServer = K9OutdatedServer(
            executable: server.executable,
            stillOutdatedAfterRestart: restartedForOutdatedServer
        )
    }

    public func restartOutdatedServer() async {
        restartedForOutdatedServer = true
        outdatedServer = nil
        await restartServer()
    }

    private static func resolvedPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func appBundlePath(ofHelper path: String) -> String {
        let bundle = URL(fileURLWithPath: path)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return bundle.pathExtension == "app" ? bundle.path : path
    }

    public var liveRexTabCount: Int {
        k9RexWindowCount + terminalManager.localTabs.count
    }

    public func stop() {
        agentStatusMonitor?.stop()
        agentStatusMonitor = nil
        liveRexMetadataMonitor?.stop()
        liveRexMetadataMonitor = nil
        snapshotCoalescer.clear()
        refreshTaskDebounceTask?.cancel()
        refreshTaskDebounceTask = nil
        worktreeDiffDebounceTask?.cancel()
        worktreeDiffDebounceTask = nil
        artifactPrefetchTask?.cancel()
        artifactPrefetchTask = nil
        rexSnapshotRefreshTask?.cancel()
        rexSnapshotRefreshTask = nil
        terminalManager.shutdownAll()
        client.stopSubscription()
        hasStarted = false
    }

    public func selectTab(_ tab: K9Tab) {
        performNavigationTransaction {
            selectedTab = tab
        }
    }

    func openSettings(at target: SettingsScrollTarget) {
        settingsScrollRequest = target
        selectTab(.settings)
    }

    public func selectTask(_ taskId: String?) {
        performNavigationTransaction {
            isSettingUserOpenedTask = true
            defer { isSettingUserOpenedTask = false }
            selectedTaskId = taskId
            if userOpenedTaskId != taskId {
                userOpenedTaskId = taskId
            }
        }
    }

    public func selectOverviewItem(_ item: K9OverviewItem) {
        performNavigationTransaction {
            isSettingUserOpenedTask = true
            defer { isSettingUserOpenedTask = false }
            applyOverviewSelection(item)
            if selectedTaskId == item.task.id, userOpenedTaskId != item.task.id {
                userOpenedTaskId = item.task.id
            }
        }
    }

    public func selectOverviewOwner(_ owner: K9TurnOwner) {
        guard owner != overviewOwner else { return }
        performNavigationTransaction {
            overviewOwner = owner
            let items = overviewItems.filter { $0.group.owner == owner }
            if let first = visibleOverviewItems(items).first {
                applyOverviewSelection(first)
            } else {
                selectedTaskId = nil
            }
        }
    }

    public func toggleOverviewSection(_ section: K9TurnSection) {
        if collapsedOverviewSections.contains(section) {
            collapsedOverviewSections.remove(section)
        } else {
            collapsedOverviewSections.insert(section)
        }
    }

    public func setOverviewSections(_ sections: [K9TurnSection], collapsed: Bool) {
        if collapsed {
            collapsedOverviewSections.formUnion(sections)
        } else {
            collapsedOverviewSections.subtract(sections)
        }
    }

    private func revealSelectedOverviewTask() {
        guard selectedTab == .overview,
              let task = selectedTask,
              let group = turnGroup(for: task)
        else { return }
        reveal(group.section)
    }

    private func reveal(_ section: K9TurnSection) {
        collapsedOverviewSections.remove(section)
        overviewOwner = section.owner
    }

    private func applyOverviewSelection(_ item: K9OverviewItem) {
        reveal(item.section)
        selectedTaskId = item.task.id
    }

    private func applyScope(_ id: String?) {
        guard id != projectScopeId else { return }
        projectScopeId = id
        repoFilterKey = nil
        storeScopeId(id)
        recomputeScopedLists()
        recomputeVisibleWorkbenchSessions()
        recomputeScopedPreviews()
        clearWorkbenchSelectionIfOutOfScope()
        closeStaleSidePanels()
    }

    public func setProjectScope(_ id: String?) {
        guard id != projectScopeId else { return }
        performNavigationTransaction {
            applyScope(id)
            ensureValidSelection()
            noteNavigationChange()
        }
    }

    public func setRepoFilter(_ key: String?) {
        guard key != repoFilterKey else { return }
        repoFilterKey = key
        recomputeScopedLists()
        recomputeScopedPreviews()
        closeStaleSidePanels()
        adjustSelectionQuietly { ensureValidSelection() }
    }

    public func selectRepoScope(_ repo: RepoSummary) {
        if let projectScopeId, !repo.projectId.isEmpty, projectScopeId != repo.projectId {
            performNavigationTransaction {
                applyScope(showsProjectSwitcher ? repo.projectId : nil)
                repoFilterKey = scopeRepos.count > 1 ? repo.key : nil
                recomputeScopedLists()
                recomputeScopedPreviews()
                closeStaleSidePanels()
                ensureValidSelection()
                noteNavigationChange()
            }
        } else {
            setRepoFilter(scopeRepos.count > 1 ? repo.key : nil)
        }
    }

    private func clearWorkbenchSelectionIfOutOfScope() {
        guard let id = selectedWorkbenchSessionId,
              let session = workbenchSessionsById[id],
              !isWorkbenchSessionInScope(session) else { return }
        selectedWorkbenchSessionId = nil
    }

    public func showTasks(forRepoKey key: String) {
        guard let repo = allRepos.first(where: { $0.key == key }) else { return }
        performNavigationTransaction {
            setProjectScope(showsProjectSwitcher ? repo.projectId : nil)
            setRepoFilter(scopeRepos.count > 1 ? key : nil)
            filterMode = .active
            selectedTab = repo.githubSync ? .prs : .local
        }
    }

    public func toggleSidebar() {
        isSidebarCollapsed.toggle()
    }

    public var canToggleSecondarySidebar: Bool {
        if selectedTab == .workbench || selectedTab == .liveRex {
            return true
        }
        return selectedTab.showsTaskList && selectedTask != nil
    }

    public var isSecondarySidebarEffectivelyCollapsed: Bool {
        if selectedTab == .liveRex {
            return terminalManager.isRailCollapsed
        }
        if selectedTab == .workbench {
            return isWorkbenchPanelCollapsed && selectedWorkbenchTaskId == nil
        }
        if selectedTab.showsTaskList {
            return isSecondarySidebarCollapsed && selectedTask != nil
        }
        return false
    }

    public func toggleSecondarySidebar() {
        guard canToggleSecondarySidebar else { return }
        if selectedTab == .liveRex {
            terminalManager.isRailCollapsed.toggle()
        } else if selectedTab == .workbench {
            if selectedWorkbenchTaskId == nil {
                isWorkbenchPanelCollapsed.toggle()
            } else {
                hideWorkbenchSidePane()
            }
        } else if selectedTab.showsTaskList {
            isSecondarySidebarCollapsed.toggle()
        }
    }

    public var canGoBack: Bool {
        !navigationBackStack.isEmpty
    }

    public var canGoForward: Bool {
        !navigationForwardStack.isEmpty
    }

    public func goBack() {
        flushNavigationCommit()
        let current = currentNavigationLocation
        while let target = navigationBackStack.popLast() {
            if target != current, isReachable(target) {
                navigationForwardStack.append(current)
                restoreNavigation(target)
                return
            }
        }
    }

    public func goForward() {
        flushNavigationCommit()
        let current = currentNavigationLocation
        while let target = navigationForwardStack.popLast() {
            if target != current, isReachable(target) {
                navigationBackStack.append(current)
                restoreNavigation(target)
                return
            }
        }
    }

    private var currentNavigationLocation: K9NavigationLocation {
        K9NavigationLocation(
            tab: selectedTab,
            taskId: selectedTab.showsTaskList ? selectedTaskId : nil,
            workbenchSessionId: selectedTab == .workbench ? selectedWorkbenchSessionId : nil,
            workbenchTaskId: selectedTab == .workbench ? selectedWorkbenchTaskId : nil,
            projectScopeId: projectScopeId,
            commentId: selectedTab == .comments ? selectedCommentId : nil
        )
    }

    func performNavigationTransaction(_ body: () -> Void) {
        let wasInTransaction = isInNavigationTransaction
        isInNavigationTransaction = true
        body()
        isInNavigationTransaction = wasInTransaction
        if !wasInTransaction, hasPendingNavigationCommit {
            commitNavigationNow()
        }
    }

    private func noteNavigationChange() {
        guard !isAdjustingSelectionQuietly else { return }
        if isInNavigationTransaction {
            hasPendingNavigationCommit = true
            return
        }
        commitNavigationNow()
    }

    private func flushNavigationCommit() {
        guard hasPendingNavigationCommit else { return }
        commitNavigationNow()
    }

    private func commitNavigationNow() {
        hasPendingNavigationCommit = false
        let current = currentNavigationLocation
        defer { committedNavigationLocation = current }
        guard let previous = committedNavigationLocation, previous != current else { return }
        navigationBackStack.append(previous)
        if navigationBackStack.count > Self.navigationHistoryLimit {
            navigationBackStack.removeFirst(navigationBackStack.count - Self.navigationHistoryLimit)
        }
        if !navigationForwardStack.isEmpty {
            navigationForwardStack.removeAll()
        }
    }

    private func adjustSelectionQuietly(_ body: () -> Void) {
        let wasQuiet = isAdjustingSelectionQuietly
        isAdjustingSelectionQuietly = true
        body()
        isAdjustingSelectionQuietly = wasQuiet
        if !wasQuiet, !hasPendingNavigationCommit {
            committedNavigationLocation = currentNavigationLocation
        }
    }

    private func restoreNavigation(_ location: K9NavigationLocation) {
        let changesScope = location.projectScopeId != projectScopeId
        adjustSelectionQuietly {
            applyScope(location.projectScopeId)
            selectedTab = location.tab
            switch location.tab {
            case .workbench:
                let session = location.workbenchSessionId.flatMap { workbenchSessionsById[$0] }
                let targetArchived = session?.isArchived ?? false
                if showsArchivedWorkbenchSessions != targetArchived {
                    suppressArchivedSessionAutoSelect = true
                    showsArchivedWorkbenchSessions = targetArchived
                    suppressArchivedSessionAutoSelect = false
                }
                selectedWorkbenchSessionId = location.workbenchSessionId
                selectedWorkbenchTaskId = location.workbenchTaskId
            case .overview, .prs, .issues, .evaluations, .local:
                isSettingUserOpenedTask = true
                selectedTaskId = location.taskId
                isSettingUserOpenedTask = false
            case .comments:
                selectedCommentId = location.commentId
            case .liveRex, .runtime, .settings:
                break
            }
            if changesScope {
                ensureValidSelection()
            }
        }
        if location.tab.showsTaskList, let taskId = selectedTaskId, location.taskId == taskId {
            if userOpenedTaskId != taskId {
                userOpenedTaskId = taskId
            }
        } else if userOpenedTaskId != nil {
            userOpenedTaskId = nil
        }
    }

    private func isReachable(_ location: K9NavigationLocation) -> Bool {
        if location.projectScopeId != projectScopeId {
            if let id = location.projectScopeId, !(showsProjectSwitcher && projects.contains(where: { $0.id == id })) {
                return false
            }
            if let taskId = location.taskId, tasksById[taskId] == nil {
                return false
            }
            if let sessionId = location.workbenchSessionId, workbenchSessionsById[sessionId] == nil {
                return false
            }
            return true
        }
        func listed(_ tasks: [TaskRecord]) -> Bool {
            guard let taskId = location.taskId else { return true }
            return tasks.contains { $0.id == taskId }
        }
        switch location.tab {
        case .workbench:
            if let taskId = location.workbenchTaskId, task(for: taskId) == nil {
                return false
            }
            guard let sessionId = location.workbenchSessionId else { return true }
            return workbenchSessionsById[sessionId] != nil
        case .overview:
            guard let taskId = location.taskId else { return true }
            return overviewItems.contains { $0.task.id == taskId }
        case .prs:
            return listed(filteredPRTasks)
        case .issues:
            return listed(filteredIssueTasks)
        case .evaluations:
            return listed(filteredEvaluationTasks)
        case .local:
            return listed(filteredLocalTasks)
        case .comments:
            guard let commentId = location.commentId else { return true }
            return commentFeed.contains { $0.id == commentId }
        case .liveRex, .runtime, .settings:
            return true
        }
    }

    public func openSimulator(_ udid: String) {
        activePreviewTaskId = nil
        activeSimulatorUdid = udid
    }

    public func toggleSimulator(_ udid: String) {
        if let current = activeSimulatorUdid, current.caseInsensitiveCompare(udid) == .orderedSame {
            activeSimulatorUdid = nil
        } else {
            openSimulator(udid)
        }
    }

    public func closeSimulator() {
        activeSimulatorUdid = nil
    }

    public func openPreview(taskId: String) {
        activeSimulatorUdid = nil
        activePreviewTaskId = taskId
    }

    public func closePreview() {
        activePreviewTaskId = nil
    }

    private func closeStaleSidePanels() {
        if !scopeHasIOSRepo {
            activeSimulatorUdid = nil
        }
        if let taskId = activePreviewTaskId,
           !(task(for: taskId).map { isInScope($0) && $0.status != .archived } ?? false) {
            activePreviewTaskId = nil
        }
    }

    @discardableResult
    public func startPreview(_ task: TaskRecord) async -> Bool {
        let started = await performIPCAction(
            label: String(localized: "Starting the preview of \(task.displayNumber)…"),
            action: .previewStart,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Starting the preview of \(task.displayNumber)"),
            failure: String(localized: "Couldn't start the preview of \(task.displayNumber).")
        )
        if started {
            openPreview(taskId: task.id)
        }
        return started
    }

    @discardableResult
    public func stopPreview(_ task: TaskRecord) async -> Bool {
        await performIPCAction(
            label: String(localized: "Stopping the preview of \(task.displayNumber)…"),
            action: .previewStop,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Stopped the preview of \(task.displayNumber)"),
            failure: String(localized: "Couldn't stop the preview of \(task.displayNumber).")
        )
    }

    public func jumpToTaskDetail(_ task: TaskRecord) {
        performNavigationTransaction {
            if selectedTab == .liveRex && inspectorTab == .liveRex {
                inspectorTab = .overview
            }
            if !isInScope(task) {
                if projectScopeId != nil, task.repoConfigured, task.projectId != projectScopeId {
                    applyScope(task.projectId)
                }
                if repoFilterKey != nil {
                    repoFilterKey = nil
                    recomputeScopedLists()
                    recomputeScopedPreviews()
                }
            }
            if task.isLocal {
                selectedTab = .local
            } else if task.isPR {
                selectedTab = .prs
            } else if task.isFeatureEval {
                selectedTab = .evaluations
            } else {
                selectedTab = .issues
            }
            if !filterMode.matches(task) {
                if task.status == .archived {
                    filterMode = .archived
                } else if task.status == .onHold {
                    filterMode = .onHold
                } else {
                    filterMode = .active
                }
            }
            isSettingUserOpenedTask = true
            selectedTaskId = task.id
            isSettingUserOpenedTask = false
            if userOpenedTaskId != task.id {
                userOpenedTaskId = task.id
            }
        }
    }

    public func refreshSnapshot() async {
        guard connectionState.isConnected else { return }
        do {
            let response = try await client.send(action: .status, timeoutSeconds: 10.0)
            if response.ok == true, let snap = response.snapshot {
                applySnapshot(snap)
            }
        } catch {}
    }

    public func openTaskInLiveRex(_ task: TaskRecord) async {
        selectedTab = .liveRex
        terminalManager.syncWithStore(self)

        let existingDescriptors = terminalManager.descriptors(from: self)
        if let matched = existingDescriptors.first(where: { $0.matchedTaskId == task.id }) {
            terminalManager.selectDescriptor(matched)
            return
        }

        if let wt = task.worktreePath, FileManager.default.fileExists(atPath: wt), connectionState.isConnected {
            do {
                let response = try await client.send(
                    action: .focusRex,
                    payload: [
                        "task_id": .string(task.id),
                        "open_external": .bool(false),
                        "prefer_primary": .bool(true),
                    ],
                    timeoutSeconds: 20.0
                )
                if response.ok == true {
                    if let updated = response.snapshot {
                        applySnapshot(updated)
                    }
                    terminalManager.syncWithStore(self)
                    if let sid = response.data?["sessionId"]?.stringValue,
                       let wid = response.data?["windowId"]?.stringValue
                    {
                        let bid = response.data?["blockId"]?.stringValue ?? ""
                        let lbl = response.data?["label"]?.stringValue ?? task.rexDisplayTabLabel
                        terminalManager.selectRexWindow(
                            sessionId: sid,
                            sessionLabel: "k9",
                            windowId: wid,
                            blockId: bid,
                            label: lbl,
                            matchedTaskId: task.id
                        )
                        return
                    }
                    if let matched = terminalManager.descriptors(from: self).first(where: { $0.matchedTaskId == task.id }) {
                        terminalManager.selectDescriptor(matched)
                        return
                    }
                }
            } catch {
                errorMessage = K9Failure.message(
                    String(localized: "Couldn't open the Rex tab of \(task.displayNumber)."),
                    reason: error.localizedDescription
                )
            }
            terminalManager.openLocalShell(
                title: task.rexDisplayTabLabel,
                workingDirectory: wt,
                matchedTaskId: task.id
            )
            return
        }

        noticeMessage = String(localized: "\(task.displayNumber) has no Rex tab")
    }

    public func attachTaskRexInInspector(
        _ task: TaskRecord,
        runId: Int? = nil,
        preferPrimary: Bool = true
    ) async -> (descriptor: K9TerminalDescriptor?, runId: Int?, error: String?) {
        if K9DemoMode.isEnabled {
            terminalManager.syncWithStore(self)
            if let existing = terminalManager.descriptor(forTaskId: task.id, in: self) {
                _ = terminalManager.ensureSession(for: existing)
                return (existing, runId, nil)
            }
            return (nil, nil, K9DemoMode.unavailableMessage)
        }

        guard connectionState.isConnected else {
            return (nil, nil, String(localized: "Lost the connection to the K9 server."))
        }

        var payload: [String: JSONValue] = [
            "task_id": .string(task.id),
            "open_external": .bool(false),
        ]
        if let runId {
            payload["run_id"] = .int(runId)
        } else if preferPrimary {
            payload["prefer_primary"] = .bool(true)
        }

        let failure = String(localized: "Couldn't open the Rex terminal of this task.")
        do {
            let response = try await client.send(
                action: .focusRex,
                payload: payload,
                timeoutSeconds: 30.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                terminalManager.syncWithStore(self)
                let resolvedRunId = response.data?["runId"]?.intValue ?? runId
                let descriptor: K9TerminalDescriptor? = {
                    if let sid = response.data?["sessionId"]?.stringValue,
                       let wid = response.data?["windowId"]?.stringValue
                    {
                        let targetId = K9TerminalTabKind.rexTabId(sessionId: sid, windowId: wid)
                        if let existing = terminalManager.descriptors(from: self).first(where: { $0.id == targetId }) {
                            _ = terminalManager.ensureSession(for: existing)
                            return existing
                        }
                        let bid = response.data?["blockId"]?.stringValue ?? ""
                        let lbl = response.data?["label"]?.stringValue ?? task.rexDisplayTabLabel
                        return terminalManager.ensureRexWindowSession(
                            sessionId: sid,
                            sessionLabel: "k9",
                            windowId: wid,
                            blockId: bid,
                            label: lbl,
                            matchedTaskId: task.id
                        )
                    }
                    if let matched = terminalManager.descriptor(forTaskId: task.id, in: self) {
                        _ = terminalManager.ensureSession(for: matched)
                        return matched
                    }
                    return nil
                }()
                _ = await fetchTaskRexConversations(for: task.id)
                if let descriptor {
                    return (descriptor, resolvedRunId, nil)
                }
                return (nil, resolvedRunId, String(localized: "Couldn't connect to the Rex terminal of this task."))
            }
            return (nil, nil, K9Failure.message(failure, reason: response.error))
        } catch {
            return (nil, nil, K9Failure.message(failure, reason: error.localizedDescription))
        }
    }

    public func expandTaskToSidebarLiveRex(descriptor: K9TerminalDescriptor?, task: TaskRecord) async {
        if let descriptor {
            terminalManager.selectDescriptor(descriptor)
            selectedTab = .liveRex
            return
        }
        await openTaskInLiveRex(task)
    }

    public func openRexWindowInExternalApp(
        sessionId: String,
        windowId: String,
        label: String
    ) async {
        let failure = String(localized: "Couldn't open \(label) in Rex.")
        errorMessage = nil
        do {
            let response = try await client.send(
                action: .focusRex,
                payload: [
                    "session_id": .string(sessionId),
                    "window_id": .string(windowId),
                    "label": .string(label),
                    "open_external": .bool(true),
                ],
                timeoutSeconds: 15.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                activateRexApp()
                noticeMessage = String(localized: "Switched Rex to \(label)")
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    public func clearNotice() {
        noticeMessage = nil
    }

    public func openRuns(for taskId: String) -> [OpenRun] {
        openRunsByTaskId[taskId] ?? []
    }

    public func activeResolveConflictsRun(for taskId: String) -> OpenRun? {
        openRuns(for: taskId).first(where: \.isResolveConflicts)
    }

    public func hasLoadedArtifacts(for taskId: String) -> Bool {
        artifactsByTaskId[taskId] != nil
    }

    public func isLoadingDiff(for taskId: String) -> Bool {
        diffLoadTokensByTaskId[taskId] != nil
    }

    public func artifacts(for taskId: String) -> TaskArtifacts {
        if let cached = artifactsByTaskId[taskId] {
            return cached
        }
        let runDir = client.runsDirectoryURL.appendingPathComponent(taskId, isDirectory: true)
        return TaskArtifacts(
            taskId: taskId,
            runDirectoryURL: runDir,
            runResult: nil,
            screenshots: [],
            reportURL: nil,
            diffSummary: diffSummaryByTaskId[taskId],
            decisionCard: nil
        )
    }

    public func reloadArtifacts(for taskId: String) {
        reloadArtifacts(for: taskId, force: true)
    }

    private func reloadArtifacts(for taskId: String, force: Bool, scheduleDiff: Bool = true) {
        let taskRecord = task(for: taskId)
        let runsDir = client.runsDirectoryURL
        let existingCached = artifactsByTaskId[taskId]
        let existingRunResult = existingCached?.runResult
        let lastSig = lastLoadedSignatureByTaskId[taskId]
        let diffSummary = diffSummaryByTaskId[taskId]
        let generation = (artifactReloadGenerationByTaskId[taskId] ?? 0) + 1
        artifactReloadGenerationByTaskId[taskId] = generation

        Task.detached(priority: scheduleDiff ? .userInitiated : .utility) { [weak self] in
            let sig = taskRecord.map { Self.artifactSignature(for: $0, runsDirectoryURL: runsDir) }
            if !force, existingCached != nil, let sig, lastSig == sig {
                if scheduleDiff {
                    await MainActor.run { [weak self] in
                        guard let self, self.artifactReloadGenerationByTaskId[taskId] == generation else { return }
                        if let resolvedTask = self.task(for: taskId) ?? taskRecord {
                            self.scheduleWorktreeDiffLoadIfNeeded(for: resolvedTask)
                        }
                    }
                }
                return
            }
            let loaded = Self.loadArtifactsFromDisk(
                taskId: taskId,
                task: taskRecord,
                runsDirectoryURL: runsDir,
                existingRunResult: existingRunResult,
                diffSummary: diffSummary
            )
            await MainActor.run { [weak self] in
                guard let self, self.artifactReloadGenerationByTaskId[taskId] == generation else { return }
                if self.artifactsByTaskId[taskId] != loaded {
                    self.artifactsByTaskId[taskId] = loaded
                }
                if let sig {
                    self.lastLoadedSignatureByTaskId[taskId] = sig
                }
                if scheduleDiff, let resolvedTask = self.task(for: taskId) ?? taskRecord {
                    self.scheduleWorktreeDiffLoadIfNeeded(for: resolvedTask)
                }
            }
        }
    }

    private func finishEnqueue(_ response: IpcEvent, tab: K9Tab, label: String, repoKey: String?, notice: String) {
        if let updated = response.snapshot {
            applySnapshot(updated)
        }
        let taskId = response.data?["task"]?["id"]?.stringValue
            ?? response.data?["task_id"]?.stringValue
        if let task = taskId.flatMap(task(for:)) {
            jumpToTaskDetail(task)
        } else {
            selectedTab = tab
        }
        if hasMultipleRepos, let repoKey {
            let repository = repositoryName(forKey: repoKey)
            noticeMessage = String(localized: "Added \(label) to \(repository)")
        } else {
            noticeMessage = notice
        }
    }

    @discardableResult
    public func enqueuePR(number: Int, repoKey: String? = nil, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["number": .int(number)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        if isProjectAware, let repoKey {
            payload["repo"] = .string(repoKey)
        }
        let numberText = String(number)

        let failure = String(localized: "Couldn't add PR #\(numberText).")
        errorMessage = nil
        beginAction(.enqueuePr, on: nil, label: String(localized: "Adding PR #\(numberText)…"))
        defer {
            endAction()
        }

        do {
            let response = try await client.send(
                action: .enqueuePr,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                finishEnqueue(
                    response,
                    tab: .prs,
                    label: "PR #\(numberText)",
                    repoKey: repoKey,
                    notice: String(localized: "Added PR #\(numberText)")
                )
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func enqueueIssue(number: Int, repoKey: String? = nil, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["number": .int(number)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        if isProjectAware, let repoKey {
            payload["repo"] = .string(repoKey)
        }
        let numberText = String(number)

        let failure = String(localized: "Couldn't add Issue #\(numberText).")
        errorMessage = nil
        beginAction(.enqueueIssue, on: nil, label: String(localized: "Adding Issue #\(numberText)…"))
        defer {
            endAction()
        }

        do {
            let response = try await client.send(
                action: .enqueueIssue,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                finishEnqueue(
                    response,
                    tab: .issues,
                    label: "Issue #\(numberText)",
                    repoKey: repoKey,
                    notice: String(localized: "Added Issue #\(numberText)")
                )
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func enqueueLocalBranch(
        branch: String,
        guidance: String? = nil,
        repoKey: String? = nil,
        engine: String? = nil
    ) async -> Bool {
        let trimmedBranch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBranch.isEmpty else { return false }
        var payload: [String: JSONValue] = ["branch": .string(trimmedBranch)]
        if let guidance {
            let trimmedGuidance = guidance.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedGuidance.isEmpty {
                payload["guidance"] = .string(trimmedGuidance)
            }
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        if isProjectAware, let repoKey {
            payload["repo"] = .string(repoKey)
        }

        let failure = String(localized: "Couldn't add local branch \(trimmedBranch).")
        errorMessage = nil
        beginAction(.enqueueLocalBranch, on: nil, label: String(localized: "Adding local branch \(trimmedBranch)…"))
        defer {
            endAction()
        }

        do {
            let response = try await client.send(
                action: .enqueueLocalBranch,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                finishEnqueue(
                    response,
                    tab: .local,
                    label: trimmedBranch,
                    repoKey: repoKey,
                    notice: String(localized: "Added local branch \(trimmedBranch)")
                )
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func dispatchAdhocTask(
        title: String,
        instructions: String,
        repoKey: String? = nil,
        engine: String? = nil,
        baseBranch: String? = nil,
        needSimulator: Bool = false
    ) async -> String? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return nil }
        let effectiveInstructions = trimmedInstructions.isEmpty ? trimmedTitle : trimmedInstructions
        var payload: [String: JSONValue] = [
            "title": .string(trimmedTitle),
            "instructions": .string(effectiveInstructions)
        ]
        if isProjectAware, let repoKey {
            payload["repo"] = .string(repoKey)
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        if let baseBranch {
            let trimmedBase = baseBranch.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedBase.isEmpty {
                payload["base_branch"] = .string(trimmedBase)
            }
        }
        if needSimulator {
            payload["need_simulator"] = .bool(true)
        }

        let failure = String(localized: "Couldn't start task \(trimmedTitle).")
        errorMessage = nil
        beginAction(.dispatchAdhoc, on: nil, label: String(localized: "Starting task \(trimmedTitle)…"))
        defer {
            endAction()
        }

        do {
            let response = try await client.send(
                action: .dispatchAdhoc,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                finishEnqueue(
                    response,
                    tab: .local,
                    label: trimmedTitle,
                    repoKey: repoKey,
                    notice: String(localized: "Started task \(trimmedTitle)")
                )
                return response.data?["task_id"]?.stringValue
                    ?? response.data?["task"]?["id"]?.stringValue
                    ?? ""
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return nil
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return nil
        }
    }

    public func mergeLocalTask(
        taskId: String,
        method: LocalMergeMethod = .squash,
        message: String? = nil,
        deleteBranch: Bool? = nil
    ) async -> (ok: Bool, error: String?, commitSha: String?) {
        var payload: [String: JSONValue] = [
            "task_id": .string(taskId),
            "method": .string(method.rawValue)
        ]
        if let message {
            let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedMessage.isEmpty {
                payload["message"] = .string(trimmedMessage)
            }
        }
        if let deleteBranch {
            payload["delete_branch"] = .bool(deleteBranch)
        }

        let failure = String(localized: "Couldn't merge \(displayNumber(of: taskId)) locally.")
        errorMessage = nil
        mergingLocalTaskId = taskId
        beginAction(.mergeLocalTask, on: taskId, label: String(localized: "Merging \(displayNumber(of: taskId)) locally…"))
        defer {
            mergingLocalTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .mergeLocalTask,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                diffLoadingSignatures.removeAll()
                diffSummaryByTaskId.removeAll()
                diffLoadedTaskIds.removeAll()
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                if let current = selectedTask {
                    scheduleWorktreeDiffLoadIfNeeded(for: current)
                }
                let commitSha = response.data?["commit_sha"]?.stringValue
                let baseBranch = response.data?["base_branch"]?.stringValue ?? "main"
                if let commitSha, !commitSha.isEmpty {
                    let shortSha = String(commitSha.prefix(7))
                    noticeMessage = String(localized: "Merged into \(baseBranch) (\(shortSha))")
                } else {
                    noticeMessage = String(localized: "Merged into \(baseBranch)")
                }
                return (true, nil, commitSha)
            } else {
                let messageText = K9Failure.message(failure, reason: response.error)
                errorMessage = messageText
                return (false, messageText, nil)
            }
        } catch {
            let messageText = K9Failure.message(failure, reason: error.localizedDescription)
            errorMessage = messageText
            return (false, messageText, nil)
        }
    }

    public func approveAndRunTask(_ taskId: String, engine: String? = nil) async {
        var payload: [String: JSONValue] = ["task_id": .string(taskId)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        await performIPCAction(
            label: String(localized: "Starting \(displayNumber(of: taskId))…"),
            action: .dispatchTask,
            payload: payload,
            successNotice: String(localized: "Started \(displayNumber(of: taskId))"),
            failure: String(localized: "Couldn't start \(displayNumber(of: taskId)).")
        )
    }

    public func approveTaskAfterRun(_ taskId: String) async {
        await performIPCAction(
            label: String(localized: "Approving \(displayNumber(of: taskId))…"),
            action: .dispatchTask,
            payload: ["task_id": .string(taskId)],
            successNotice: String(localized: "Approved \(displayNumber(of: taskId)); K9 continues"),
            failure: String(localized: "Couldn't approve \(displayNumber(of: taskId)).")
        )
    }

    public func rerunTask(_ taskId: String, engine: String? = nil) async {
        var payload: [String: JSONValue] = ["task_id": .string(taskId)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        await performIPCAction(
            label: String(localized: "Rerunning \(displayNumber(of: taskId))…"),
            action: .rerunTask,
            payload: payload,
            successNotice: String(localized: "Rerunning \(displayNumber(of: taskId))"),
            failure: String(localized: "Couldn't rerun \(displayNumber(of: taskId)).")
        )
    }

    public func killTask(_ taskId: String) async {
        await performIPCAction(
            label: String(localized: "Stopping the run of \(displayNumber(of: taskId))…"),
            action: .killTask,
            payload: ["task_id": .string(taskId)],
            successNotice: String(localized: "Stopped the run of \(displayNumber(of: taskId))"),
            failure: String(localized: "Couldn't stop the run of \(displayNumber(of: taskId)).")
        )
    }

    @discardableResult
    public func holdTask(_ task: TaskRecord, reason: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["reason"] = .string(reason.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return await performIPCAction(
            label: String(localized: "Putting \(task.displayNumber) on hold…"),
            action: .holdTask,
            payload: payload,
            successNotice: String(localized: "Put \(task.displayNumber) on hold"),
            failure: String(localized: "Couldn't put \(task.displayNumber) on hold.")
        )
    }

    @discardableResult
    public func unholdTask(_ task: TaskRecord) async -> Bool {
        return await performIPCAction(
            label: String(localized: "Resuming \(task.displayNumber)…"),
            action: .unholdTask,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Resumed \(task.displayNumber)"),
            failure: String(localized: "Couldn't resume \(task.displayNumber).")
        )
    }

    public func archiveDiscardsLocalWork(_ task: TaskRecord) -> Bool {
        guard task.repoConfigured, let worktreePath = task.worktreePath, !worktreePath.isEmpty else {
            return false
        }
        guard let repo = repo(for: task) else { return true }
        let worktree = Self.standardizedPath(worktreePath)
        return worktree != Self.standardizedPath(repo.repoPath)
            && worktree.hasPrefix(Self.standardizedPath(repo.worktreeRoot) + "/")
    }

    private static func standardizedPath(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
    }

    public func requestArchive(_ task: TaskRecord) {
        if archiveDiscardsLocalWork(task) || task.rexSessionId != nil {
            pendingArchiveConfirmation = task
        } else {
            Task { await archiveTask(task) }
        }
    }

    public func archiveConfirmationMessage(for task: TaskRecord) -> String {
        var parts: [String] = []
        if task.rexSessionId != nil {
            parts.append(String(localized: "The Rex tab of this task will be closed."))
        }
        if archiveDiscardsLocalWork(task) {
            if let branch = task.branchName, branch.hasPrefix("k9/") {
                parts.append(String(localized: "The worktree and the local branch \(branch) will be deleted, together with any changes that are not committed or not pushed."))
            } else {
                parts.append(String(localized: "The worktree will be deleted, together with any changes that are not committed."))
            }
            parts.append(String(localized: "Restore brings back the task, not the code."))
        }
        return parts.joined(separator: "\n")
    }

    @discardableResult
    public func archiveTask(_ task: TaskRecord, reason: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["reason"] = .string(reason.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return await performIPCAction(
            label: String(localized: "Archiving \(task.displayNumber)…"),
            action: .archiveTask,
            payload: payload,
            successNotice: String(localized: "Archived \(task.displayNumber)"),
            failure: String(localized: "Couldn't archive \(task.displayNumber).")
        )
    }

    @discardableResult
    public func unarchiveTask(_ task: TaskRecord) async -> Bool {
        return await performIPCAction(
            label: String(localized: "Restoring \(task.displayNumber)…"),
            action: .unarchiveTask,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Restored \(task.displayNumber)"),
            failure: String(localized: "Couldn't restore \(task.displayNumber).")
        )
    }

    @discardableResult
    public func approveDraft(_ draftId: Int, editedBody: String? = nil) async -> Bool {
        let draftIdText = String(draftId)
        var payload: [String: JSONValue] = ["id": .int(draftId)]
        if let editedBody, !editedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["body"] = .string(editedBody.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return await performIPCAction(
            label: String(localized: "Publishing draft #\(draftIdText)…"),
            action: .approveDraft,
            payload: payload,
            successNotice: String(localized: "Published draft #\(draftIdText)"),
            failure: String(localized: "Couldn't publish draft #\(draftIdText).")
        )
    }

    @discardableResult
    public func approveDraft(_ draft: DraftRecord, editedBody: String? = nil) async -> Bool {
        await approveDraft(draft.id, editedBody: editedBody)
    }

    public func dismissDraft(_ draftId: Int) async {
        let draftIdText = String(draftId)
        await performIPCAction(
            label: String(localized: "Dismissing draft #\(draftIdText)…"),
            action: .dismissDraft,
            payload: ["id": .int(draftId)],
            successNotice: String(localized: "Dismissed draft #\(draftIdText)"),
            failure: String(localized: "Couldn't dismiss draft #\(draftIdText).")
        )
    }

    @discardableResult
    public func regenerateDraft(_ draft: DraftRecord, instruction: String? = nil) async -> Bool {
        let draftIdText = String(draft.id)
        var payload: [String: JSONValue] = ["id": .int(draft.id)]
        if let instruction, !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["instruction"] = .string(instruction.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let failure = String(localized: "Couldn't regenerate draft #\(draftIdText).")
        errorMessage = nil
        regeneratingDraftId = draft.id
        beginAction(.regenerateDraft, on: draft.taskId, label: String(localized: "Regenerating draft #\(draftIdText)…"))
        defer {
            regeneratingDraftId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .regenerateDraft,
                payload: payload,
                timeoutSeconds: 45.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Regenerated draft #\(draftIdText)")
                apiUsageLoadedKeyByTaskId.removeValue(forKey: draft.taskId)
                await fetchTaskApiUsage(for: draft.taskId)
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                apiUsageLoadedKeyByTaskId.removeValue(forKey: draft.taskId)
                await fetchTaskApiUsage(for: draft.taskId)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func refreshDecisionSummary(for task: TaskRecord) async -> Bool {
        let failure = String(localized: "Couldn't refresh the summary of \(task.displayNumber).")
        errorMessage = nil
        refreshingSummaryTaskId = task.id
        beginAction(.refreshDecisionSummary, on: task.id, label: String(localized: "Refreshing the summary of \(task.displayNumber)…"))
        defer {
            refreshingSummaryTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .refreshDecisionSummary,
                payload: ["task_id": .string(task.id)],
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                reloadArtifacts(for: task.id)
                apiUsageLoadedKeyByTaskId.removeValue(forKey: task.id)
                await fetchTaskApiUsage(for: task.id)
                noticeMessage = String(localized: "Refreshed the summary of \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func implementIssue(
        _ task: TaskRecord,
        guidance: String? = nil,
        engine: String? = nil
    ) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let guidance, !guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["guidance"] = .string(guidance.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }

        let failure = String(localized: "Couldn't start implementing \(task.displayNumber).")
        errorMessage = nil
        implementingTaskId = task.id
        beginAction(.implementIssue, on: task.id, label: String(localized: "Implementing \(task.displayNumber)…"))
        defer {
            implementingTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .implementIssue,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Started implementing \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func fixCI(
        for task: TaskRecord,
        guidance: String? = nil,
        engine: String? = nil,
        attempt: Int? = nil
    ) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let guidance, !guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["guidance"] = .string(guidance.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        if let attempt {
            payload["attempt"] = .int(attempt)
        }

        let isConflict = task.mergeConflictState() == .conflicting

        let failure = isConflict
            ? String(localized: "Couldn't start conflict resolution for \(task.displayNumber).")
            : String(localized: "Couldn't start the CI fix for \(task.displayNumber).")
        errorMessage = nil
        fixingCITaskId = task.id
        beginAction(
            .fixCi,
            on: task.id,
            label: isConflict
                ? String(localized: "Starting conflict resolution for \(task.displayNumber)…")
                : String(localized: "Starting the CI fix for \(task.displayNumber)…")
        )
        defer {
            fixingCITaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .fixCi,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = isConflict
                    ? String(localized: "Started conflict resolution for \(task.displayNumber)")
                    : String(localized: "Started the CI fix for \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func cancelFixCILoop(for task: TaskRecord) async -> Bool {
        let isConflict = task.isResolvingConflicts(openRuns: openRuns(for: task.id))

        let failure = isConflict
            ? String(localized: "Couldn't stop conflict resolution for \(task.displayNumber).")
            : String(localized: "Couldn't stop the CI fix for \(task.displayNumber).")
        errorMessage = nil
        beginAction(
            .cancelFixCi,
            on: task.id,
            label: isConflict
                ? String(localized: "Stopping conflict resolution for \(task.displayNumber)…")
                : String(localized: "Stopping the CI fix for \(task.displayNumber)…")
        )
        defer {
            endAction()
        }

        do {
            let response = try await client.send(
                action: .cancelFixCi,
                payload: ["task_id": .string(task.id)],
                timeoutSeconds: 20.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = isConflict
                    ? String(localized: "Stopped conflict resolution for \(task.displayNumber)")
                    : String(localized: "Stopped the CI fix for \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func createPRFromIssue(
        _ task: TaskRecord,
        title: String,
        body: String,
        isDraft: Bool = false
    ) async -> String? {
        let payload: [String: JSONValue] = [
            "task_id": .string(task.id),
            "title": .string(title),
            "body": .string(body),
            "draft": .bool(isDraft)
        ]

        let failure = String(localized: "Couldn't create a PR from \(task.displayNumber).")
        errorMessage = nil
        creatingPRTaskId = task.id
        beginAction(.createPrFromIssue, on: task.id, label: String(localized: "Creating PR from \(task.displayNumber)…"))
        defer {
            creatingPRTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .createPrFromIssue,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                let prTaskId = response.data?["pr_task_id"]?.stringValue
                if let prNumber = response.data?["pr_number"]?.intValue {
                    let numberText = String(prNumber)
                    noticeMessage = String(localized: "Created PR #\(numberText)")
                } else {
                    noticeMessage = String(localized: "Created the PR")
                }
                if let prTaskId {
                    selectedTab = .prs
                    selectTask(prTaskId)
                    reloadArtifacts(for: prTaskId)
                }
                return prTaskId
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return nil
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return nil
        }
    }

    @discardableResult
    public func createFeatureEval(
        title: String? = nil,
        description: String? = nil,
        issueNumber: Int? = nil,
        repoKey: String? = nil,
        engine: String? = nil
    ) async -> Bool {
        var payload: [String: JSONValue] = [:]
        if let title {
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty {
                payload["title"] = .string(trimmedTitle)
            }
        }
        if let description {
            let trimmedDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedDesc.isEmpty {
                payload["description"] = .string(trimmedDesc)
            }
        }
        if let issueNumber, issueNumber > 0 {
            payload["issue_number"] = .int(issueNumber)
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        if isProjectAware, let repoKey {
            payload["repo"] = .string(repoKey)
        }

        let label: String = {
            if let issueNumber, issueNumber > 0 {
                return "Issue #\(String(issueNumber))"
            }
            if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return title.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return String(localized: "Evaluation")
        }()

        let failure = String(localized: "Couldn't create the evaluation.")
        errorMessage = nil
        beginAction(.createFeatureEval, on: nil, label: String(localized: "Creating the evaluation…"))
        defer {
            endAction()
        }

        do {
            let response = try await client.send(
                action: .createFeatureEval,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                finishEnqueue(
                    response,
                    tab: .evaluations,
                    label: label,
                    repoKey: repoKey,
                    notice: String(localized: "Created evaluation: \(label)")
                )
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func approveEvaluation(
        _ task: TaskRecord,
        guidance: String? = nil,
        engine: String? = nil,
        isDraft: Bool = false,
        force: Bool = false
    ) async -> Bool {
        var payload: [String: JSONValue] = [
            "task_id": .string(task.id),
            "draft": .bool(isDraft)
        ]
        if force {
            payload["force"] = .bool(true)
        }
        if let guidance, !guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["guidance"] = .string(guidance.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }

        let failure = String(localized: "Couldn't approve \(task.displayNumber).")
        errorMessage = nil
        approvingEvaluationTaskId = task.id
        beginAction(.approveEvaluation, on: task.id, label: String(localized: "Approving \(task.displayNumber)…"))
        defer {
            approvingEvaluationTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .approveEvaluation,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Approved \(task.displayNumber). K9 is implementing it now.")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func rejectEvaluation(_ task: TaskRecord, reason: String) async -> Bool {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = String(localized: "Enter a reason for the rejection.")
            return false
        }

        let failure = String(localized: "Couldn't reject \(task.displayNumber).")
        errorMessage = nil
        rejectingEvaluationTaskId = task.id
        beginAction(.rejectEvaluation, on: task.id, label: String(localized: "Rejecting \(task.displayNumber)…"))
        defer {
            rejectingEvaluationTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .rejectEvaluation,
                payload: [
                    "task_id": .string(task.id),
                    "reason": .string(trimmed)
                ],
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Rejected and archived \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func testEvaluation(
        _ task: TaskRecord,
        guidance: String? = nil,
        engine: String? = nil,
        needSimulator: Bool? = nil
    ) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let guidance, !guidance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["guidance"] = .string(guidance.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        if let needSimulator {
            payload["need_simulator"] = .bool(needSimulator)
        }

        let failure = String(localized: "Couldn't start the hands-on test for \(task.displayNumber).")
        errorMessage = nil
        testingEvaluationTaskId = task.id
        beginAction(.testEvaluation, on: task.id, label: String(localized: "Starting the hands-on test for \(task.displayNumber)…"))
        defer {
            testingEvaluationTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .testEvaluation,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Started the hands-on test for \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    public func openLinkedPR(for task: TaskRecord) {
        if let prNumber = task.linkedPrNumber,
           let prTask = allTasks.first(where: { $0.kind == .pr && $0.repoKey == task.repoKey && $0.number == prNumber }) {
            jumpToTaskDetail(prTask)
            return
        }
        if let url = task.linkedPrUrl, !url.isEmpty {
            openURL(url)
        }
    }

    public func hasLocalPRTask(number: Int, repoKey: String?) -> Bool {
        allTasks.contains { $0.kind == .pr && $0.repoKey == repoKey && $0.number == number }
    }

    public func openRelatedPR(_ pr: RelatedPRRecord, for task: TaskRecord) {
        if let prTask = allTasks.first(where: { $0.kind == .pr && $0.repoKey == task.repoKey && $0.number == pr.number }) {
            jumpToTaskDetail(prTask)
            return
        }
        if !pr.url.isEmpty {
            openURL(pr.url)
        }
    }

    public func linkedIssues(for pr: TaskRecord) -> [TaskRecord] {
        guard pr.isPR else { return [] }
        return linkedIssuesByPrKey["\(pr.repoKey ?? "")#\(pr.number)"] ?? []
    }

    @discardableResult
    public func followupTask(
        _ task: TaskRecord,
        message: String,
        screenshots: [String] = [],
        attachments: [String] = [],
        openInRex: Bool = false,
        engine: String? = nil,
        workbenchSessionId: String? = nil,
        typed: Bool = false
    ) async -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanScreenshots = screenshots
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let cleanAttachments = attachments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmed.isEmpty || !cleanScreenshots.isEmpty || !cleanAttachments.isEmpty else {
            errorMessage = String(localized: "Enter a message first.")
            return false
        }

        var payload: [String: JSONValue] = [
            "task_id": .string(task.id),
            "message": .string(trimmed),
            "screenshots": .array(cleanScreenshots.map { .string($0) }),
            "open_in_rex": .bool(openInRex)
        ]
        if !cleanAttachments.isEmpty {
            payload["attachments"] = .array(cleanAttachments.map { .string($0) })
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        if let workbenchSessionId {
            payload["workbench_session_id"] = .string(workbenchSessionId)
        }
        if typed {
            payload["typed"] = .bool(true)
        }

        let tabLabel = task.rexDisplayTabLabel
        let failure = String(localized: "Couldn't send the follow-up to \(tabLabel).")
        errorMessage = nil
        sendingFollowupTaskId = task.id
        beginAction(.followupTask, on: task.id, label: String(localized: "Sending follow-up to \(tabLabel)…"))
        resetTurnAdvance()
        defer {
            sendingFollowupTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .followupTask,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                let wasQueued = response.data?["queued"]?.boolValue == true
                if let messages = response.data?["messages"]?.decoded(as: [FollowupMessage].self) {
                    taskConversationByTaskId[task.id] = messages
                }
                conversationLoadedKeyByTaskId.removeValue(forKey: task.id)
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                if openInRex && !wasQueued {
                    activateRexApp()
                }
                let imageCount = cleanScreenshots.count + cleanAttachments.count
                if wasQueued {
                    if imageCount == 0 {
                        noticeMessage = String(localized: "Queued follow-up for \(tabLabel)")
                    } else {
                        noticeMessage = String(localized: "Queued follow-up with \(imageCount) images for \(tabLabel)")
                    }
                } else if imageCount == 0 {
                    noticeMessage = String(localized: "Sent follow-up to \(tabLabel)")
                } else {
                    noticeMessage = String(localized: "Sent follow-up with \(imageCount) images to \(tabLabel)")
                }
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    public func workbenchDraftKey(_ sessionId: String?) -> String {
        sessionId ?? "new:\(projectScopeId ?? "all")"
    }

    public func sendWorkbenchMessage(_ outgoing: WorkbenchOutgoing, to sessionId: String?, now: Bool = false) async -> Bool {
        guard !outgoing.isEmpty,
              connectionState.isConnected,
              sessionId.map({ !compactingWorkbenchSessionIds.contains($0) }) ?? true
        else { return false }
        let message = outgoing.messageText
        let taskIds = outgoing.messageTaskIds
        var payload: [String: JSONValue] = [
            "message": .string(message)
        ]
        if now {
            payload["now"] = .bool(true)
        }
        if !outgoing.images.isEmpty {
            payload["images"] = .array(outgoing.images.map { image in
                .object(["path": .string(image.path), "name": .string(image.name)])
            })
        }
        if !taskIds.isEmpty {
            payload["task_ids"] = .array(taskIds.map { .string($0) })
        }
        if let reply = outgoing.reply {
            payload["answer"] = .object([
                "question_id": .string(reply.questionId),
                "option": .int(reply.option),
                "changes": .array(reply.changes.map { change in
                    .object(["item": .int(change.item), "note": .string(change.note)])
                })
            ])
        }
        if let viewing = outgoing.viewing {
            var fields: [String: JSONValue] = [
                "task_id": .string(viewing.taskId),
                "view": .string(viewing.view.rawValue)
            ]
            if let item = viewing.item {
                fields["item"] = .string(item)
            }
            payload["viewing"] = .object(fields)
        }
        if let sessionId {
            payload["session_id"] = .string(sessionId)
        } else if let projectId = newWorkbenchProjectId(taskIds: taskIds) {
            payload["project_id"] = .string(projectId)
        }
        let isForeground = sessionId == selectedWorkbenchSessionId
            || (isSideChatVisible && sessionId == sideChatSessionId)
        let failure = String(localized: "Couldn't send your message.")
        errorMessage = nil
        if isForeground {
            isSendingWorkbenchMessage = true
            pendingWorkbenchMessage = message
            pendingWorkbenchImages = outgoing.images
            pendingWorkbenchTargetSessionId = sessionId
        }
        defer {
            if isForeground {
                isSendingWorkbenchMessage = false
                pendingWorkbenchMessage = nil
                pendingWorkbenchImages = []
                pendingWorkbenchTargetSessionId = nil
            }
        }
        do {
            let response = try await client.send(
                action: .workbenchSend,
                payload: payload,
                timeoutSeconds: outgoing.images.isEmpty ? 15.0 : 60.0
            )
            if response.ok == true {
                if let targetId = response.data?["session_id"]?.decoded(as: String.self) {
                    if now {
                        keepInterruptedReply(in: targetId)
                    }
                    workbenchMessagesBySessionId[targetId, default: []].append(
                        .pending(
                            role: "user",
                            text: message,
                            images: outgoing.images,
                            taskIds: taskIds,
                            answers: outgoing.reply?.questionId
                        )
                    )
                    workbenchLoadedRevisions[targetId] = nil
                    workbenchAwayMarks[targetId] = nil
                    if let reply = outgoing.reply {
                        workbenchQuestionDrafts[reply.questionId] = nil
                    }
                    if isForeground {
                        isSideChatComposingNew = false
                        adjustSelectionQuietly {
                            showsArchivedWorkbenchSessions = false
                            selectedWorkbenchSessionId = targetId
                        }
                        if activeViewedWorkbenchSessionId == targetId {
                            unreadWorkbenchSessionIds.remove(targetId)
                        }
                    }
                }
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                loadSelectedWorkbenchSessionIfNeeded()
                return true
            }
            errorMessage = K9Failure.message(failure, reason: response.error)
            return false
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    private func keepInterruptedReply(in sessionId: String) {
        guard let live = workbenchStreamsBySessionId.removeValue(forKey: sessionId), !live.text.isEmpty,
              workbenchMessagesBySessionId[sessionId]?.contains(where: { $0.id == live.awaitingMessageId }) != true
        else { return }
        workbenchMessagesBySessionId[sessionId, default: []].append(
            .pending(role: "assistant", text: live.text, code: "interrupted")
        )
    }

    public func queueWorkbenchMessage(_ outgoing: WorkbenchOutgoing, for sessionId: String) {
        let isBusy = workbench.sessions.first { $0.id == sessionId }?.busy ?? false
        guard isBusy else {
            Task { _ = await sendWorkbenchMessage(outgoing, to: sessionId) }
            return
        }
        queuedWorkbenchMessages[sessionId] = outgoing
    }

    @discardableResult
    public func cancelQueuedWorkbenchMessage(for sessionId: String) -> WorkbenchOutgoing? {
        queuedWorkbenchMessages.removeValue(forKey: sessionId)
    }

    public func sendQueuedWorkbenchMessage(for sessionId: String, now: Bool) {
        guard connectionState.isConnected, let outgoing = queuedWorkbenchMessages.removeValue(forKey: sessionId) else { return }
        Task {
            let sent = await sendWorkbenchMessage(outgoing, to: sessionId, now: now)
            if !sent, queuedWorkbenchMessages[sessionId] == nil {
                queuedWorkbenchMessages[sessionId] = outgoing
            }
        }
    }

    private func flushWorkbenchQueue(_ finished: Set<String>) {
        for sessionId in finished {
            sendQueuedWorkbenchMessage(for: sessionId, now: false)
        }
    }

    public func stopWorkbench(sessionId: String? = nil) async {
        guard connectionState.isConnected, let targetId = sessionId ?? selectedWorkbenchSessionId else { return }
        let failure = String(localized: "Couldn't stop K9 Agent.")
        do {
            let response = try await client.send(
                action: .workbenchStop,
                payload: ["session_id": .string(targetId)],
                timeoutSeconds: 10.0
            )
            if response.ok != true {
                errorMessage = K9Failure.message(failure, reason: response.error)
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func setWorkbenchSessionArchived(_ sessionId: String, archived: Bool) async {
        guard connectionState.isConnected else { return }
        let action: IpcAction = archived ? .workbenchArchive : .workbenchUnarchive
        let failure = archived
            ? String(localized: "Couldn't archive the conversation.")
            : String(localized: "Couldn't restore the conversation.")
        do {
            let response = try await client.send(
                action: action,
                payload: ["session_id": .string(sessionId)],
                timeoutSeconds: 10.0
            )
            guard response.ok == true else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return
            }
            if let updated = response.snapshot {
                applySnapshot(updated)
            }
            adjustSelectionQuietly {
                if archived {
                    if selectedWorkbenchSessionId == sessionId {
                        selectedWorkbenchSessionId = nil
                    }
                } else {
                    showsArchivedWorkbenchSessions = false
                    selectedWorkbenchSessionId = sessionId
                    selectedWorkbenchTaskId = nil
                }
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func resolveWorkbenchAction(_ actionId: String, in sessionId: String, confirm: Bool) async {
        guard connectionState.isConnected, !resolvingWorkbenchActionIds.contains(actionId) else { return }
        resolvingWorkbenchActionIds.insert(actionId)
        defer { resolvingWorkbenchActionIds.remove(actionId) }
        let action: IpcAction = confirm ? .workbenchConfirmAction : .workbenchCancelAction
        let failure = confirm
            ? String(localized: "Couldn't confirm this action.")
            : String(localized: "Couldn't cancel this action.")
        do {
            let response = try await client.send(
                action: action,
                payload: ["session_id": .string(sessionId), "action_id": .string(actionId)],
                timeoutSeconds: 15.0
            )
            guard response.ok == true else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return
            }
            if let updated = response.snapshot {
                applySnapshot(updated)
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func closeWorkbenchQuestion(_ questionId: String, in sessionId: String) async {
        guard connectionState.isConnected else { return }
        let failure = String(localized: "Couldn't close the question.")
        do {
            let response = try await client.send(
                action: .workbenchCloseQuestion,
                payload: ["session_id": .string(sessionId), "question_id": .string(questionId)],
                timeoutSeconds: 10.0
            )
            guard response.ok == true else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return
            }
            workbenchQuestionDrafts[questionId] = nil
            if let updated = response.snapshot {
                applySnapshot(updated)
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func arriveAtWorkbenchSession(_ sessionId: String) {
        guard let messages = workbenchMessagesBySessionId[sessionId], let last = messages.last else { return }
        if let mark = workbenchReadMarks[sessionId],
           mark.messageId != last.id,
           let index = messages.firstIndex(where: { $0.id == mark.messageId }),
           messages[(index + 1)...].contains(where: { $0.role == "event" }),
           !messages[(index + 1)...].contains(where: { $0.role == "user" }) {
            let away = Date().timeIntervalSince(mark.at)
            if away >= WorkbenchAwayMark.minimumAbsence {
                workbenchAwayMarks[sessionId] = WorkbenchAwayMark(messageId: mark.messageId, seconds: away)
            }
        }
        noteWorkbenchSessionRead(sessionId)
    }

    public func clearWorkbenchAwayMark(_ sessionId: String) {
        if workbenchAwayMarks[sessionId] != nil {
            workbenchAwayMarks[sessionId] = nil
        }
    }

    public func noteWorkbenchSessionRead(_ sessionId: String) {
        guard let last = workbenchMessagesBySessionId[sessionId]?.last, !last.id.hasPrefix("pending-") else { return }
        workbenchReadMarks[sessionId] = WorkbenchReadMark(messageId: last.id, at: Date())
        guard !K9DemoMode.isEnabled, let data = try? JSONEncoder().encode(workbenchReadMarks) else { return }
        UserDefaults.standard.set(data, forKey: Self.workbenchReadMarksDefaultsKey)
    }

    public func startWorkbenchConversation() {
        performNavigationTransaction {
            selectedTab = .workbench
            if showsArchivedWorkbenchSessions {
                suppressArchivedSessionAutoSelect = true
                showsArchivedWorkbenchSessions = false
                suppressArchivedSessionAutoSelect = false
            }
            selectedWorkbenchSessionId = nil
            selectedWorkbenchTaskId = nil
            renamingWorkbenchSessionId = nil
        }
    }

    public func selectWorkbenchSession(_ session: WorkbenchSessionSummary) {
        performNavigationTransaction {
            selectedTab = .workbench
            if showsArchivedWorkbenchSessions != session.isArchived {
                suppressArchivedSessionAutoSelect = true
                showsArchivedWorkbenchSessions = session.isArchived
                suppressArchivedSessionAutoSelect = false
            }
            selectedWorkbenchSessionId = session.id
            selectedWorkbenchTaskId = nil
            if renamingWorkbenchSessionId != session.id {
                renamingWorkbenchSessionId = nil
            }
        }
    }

    public func openWorkbenchTask(_ taskId: String, view: WorkbenchTaskView? = nil) {
        guard let task = task(for: taskId) else { return }
        renamingWorkbenchSessionId = nil
        if let view {
            workbenchTaskView = view
        } else if selectedWorkbenchTaskId != taskId {
            workbenchTaskView = task.status.isRunningLike ? .chat : .result
        }
        selectedWorkbenchTaskId = taskId
    }

    public func closeWorkbenchTask() {
        selectedWorkbenchTaskId = nil
    }

    public func hideWorkbenchSidePane() {
        isWorkbenchPanelCollapsed = true
        selectedWorkbenchTaskId = nil
    }

    public func loadWorkbenchArtifacts(for taskIds: [String]) {
        for taskId in taskIds {
            reloadArtifacts(for: taskId, force: false, scheduleDiff: false)
        }
    }

    public var workbenchViewing: WorkbenchViewing? {
        guard isWorkbenchViewingShared, let selectedWorkbenchTaskId else { return nil }
        return WorkbenchViewing(taskId: selectedWorkbenchTaskId, view: workbenchTaskView, item: workbenchViewingItem)
    }

    public func openInWorkbench(_ task: TaskRecord) {
        let key = workbenchDraftKey(nil)
        var draft = workbenchDrafts[key] ?? WorkbenchDraft()
        if draft.isEmpty {
            draft.taskIds = [task.id]
        } else if !draft.taskIds.contains(task.id) {
            draft.taskIds.append(task.id)
        }
        workbenchDrafts[key] = draft
        startWorkbenchConversation()
    }

    public func renameWorkbenchSession(_ sessionId: String, title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard connectionState.isConnected, !trimmed.isEmpty else { return }
        let failure = String(localized: "Couldn't rename the conversation.")
        do {
            let response = try await client.send(
                action: .workbenchRename,
                payload: ["session_id": .string(sessionId), "title": .string(trimmed)],
                timeoutSeconds: 10.0
            )
            guard response.ok == true else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return
            }
            if let updated = response.snapshot {
                applySnapshot(updated)
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func compactWorkbenchSession(sessionId: String, focus: String? = nil) async {
        guard connectionState.isConnected,
              !compactingWorkbenchSessionIds.contains(sessionId),
              !isSendingWorkbenchMessage,
              workbenchSessionsById[sessionId]?.isArchived != true,
              workbenchSessionsById[sessionId]?.busy != true
        else { return }
        let failure = String(localized: "Couldn't summarize earlier messages.")
        errorMessage = nil
        compactingWorkbenchSessionIds.insert(sessionId)
        defer {
            compactingWorkbenchSessionIds.remove(sessionId)
        }
        var payload: [String: JSONValue] = [
            "session_id": .string(sessionId)
        ]
        let trimmedFocus = focus?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedFocus, !trimmedFocus.isEmpty {
            payload["focus"] = .string(trimmedFocus)
        }
        do {
            let response = try await client.send(
                action: .workbenchCompact,
                payload: payload,
                timeoutSeconds: 180.0,
                decoding: WorkbenchCompactResponse.self
            )
            guard response.ok == true, let data = response.data else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return
            }
            applyWorkbenchSession(data.session)
            setLoadError(nil, for: sessionId, in: \.workbenchSessionLoadErrors)
            if let updated = response.snapshot {
                if let summary = updated.workbench.sessions.first(where: { $0.id == sessionId }),
                   summary.messageCount == data.session.messages.count {
                    workbenchLoadedRevisions[sessionId] = summary.revision
                }
                applySnapshot(updated)
            } else {
                workbenchLoadedRevisions[sessionId] = nil
            }
            if !data.compacted && data.stopped != true {
                noticeMessage = String(localized: "Nothing earlier to summarize yet.")
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    private func applyWorkbenchSession(_ session: WorkbenchSession, expectedRevision: String? = nil) {
        let sessionId = session.id
        if workbenchMessagesBySessionId[sessionId] != session.messages {
            workbenchMessagesBySessionId[sessionId] = session.messages
        }
        let plan = session.plan ?? []
        if workbenchPlansBySessionId[sessionId] ?? [] != plan {
            workbenchPlansBySessionId[sessionId] = plan
        }
        let canUpdateContext = expectedRevision == nil
            || workbenchSessionsById[sessionId]?.revision == expectedRevision
            || workbenchContextBySessionId[sessionId] == nil
        if canUpdateContext {
            if let context = session.context {
                if workbenchContextBySessionId[sessionId] != context {
                    workbenchContextBySessionId[sessionId] = context
                }
            } else if workbenchSessionsById[sessionId]?.context == nil {
                workbenchContextBySessionId.removeValue(forKey: sessionId)
            }
        }
        if let live = workbenchStreamsBySessionId[sessionId] {
            let isBusy = workbenchSessionsById[sessionId]?.busy == true
            if let awaitingId = live.awaitingMessageId,
               session.messages.contains(where: { $0.id == awaitingId }) {
                workbenchStreamsBySessionId.removeValue(forKey: sessionId)
            } else if !isBusy {
                workbenchStreamsBySessionId.removeValue(forKey: sessionId)
            }
        }
    }

    private func trackFinishedWorkbenchTurns(_ incoming: ServerSnapshot) -> Set<String> {
        guard let previous = snapshot?.workbench.sessions else { return [] }
        let wasBusy = Set(previous.filter(\.busy).map(\.id))
        let watching = activeViewedWorkbenchSessionId
        var finished: Set<String> = []
        for session in incoming.workbench.sessions where wasBusy.contains(session.id) && !session.busy {
            finished.insert(session.id)
            if session.id != watching && queuedWorkbenchMessages[session.id] == nil {
                unreadWorkbenchSessionIds.insert(session.id)
            }
        }
        let known = Set(incoming.workbench.sessions.map(\.id))
        if !unreadWorkbenchSessionIds.isSubset(of: known) {
            unreadWorkbenchSessionIds.formIntersection(known)
        }
        return finished
    }

    public func loadWorkbenchSessionIfNeeded(_ sessionId: String?) {
        guard let sessionId, let session = workbenchSessionsById[sessionId] else { return }
        let revision = session.revision
        guard workbenchLoadedRevisions[session.id] != revision, !workbenchLoadingIds.contains(session.id) else {
            return
        }
        workbenchLoadingIds.insert(session.id)
        Task { await fetchWorkbenchSession(session.id, revision: revision) }
    }

    private func loadSelectedWorkbenchSessionIfNeeded() {
        if let selectedId = selectedWorkbenchSession?.id {
            loadWorkbenchSessionIfNeeded(selectedId)
        }
        if let sideChatId = sideChatSession?.id, sideChatId != selectedWorkbenchSession?.id {
            loadWorkbenchSessionIfNeeded(sideChatId)
        }
    }

    private func prefetchRecentWorkbenchSessionsIfNeeded() {
        guard !didPrefetchWorkbenchSessions, connectionState.isConnected else { return }
        let candidates = workbench.sessions
            .filter { !$0.isArchived && isWorkbenchSessionInScope($0) }
            .prefix(5)
        guard !candidates.isEmpty else { return }
        didPrefetchWorkbenchSessions = true
        let pairs = candidates.map { ($0.id, $0.revision) }
        Task(priority: .utility) { [weak self] in
            for (sessionId, revision) in pairs {
                guard let self, self.connectionState.isConnected else { return }
                guard self.workbenchLoadedRevisions[sessionId] != revision,
                      !self.workbenchLoadingIds.contains(sessionId)
                else { continue }
                self.workbenchLoadingIds.insert(sessionId)
                await self.fetchWorkbenchSession(sessionId, revision: revision, triggerSelectedReload: false)
            }
        }
    }

    public func reloadWorkbenchSession(_ sessionId: String) {
        workbenchLoadedRevisions[sessionId] = nil
        setLoadError(nil, for: sessionId, in: \.workbenchSessionLoadErrors)
        loadWorkbenchSessionIfNeeded(sessionId)
    }

    private func retryFailedWorkbenchSessionLoads() {
        for sessionId in workbenchSessionLoadErrors.keys {
            workbenchLoadedRevisions[sessionId] = nil
        }
        workbenchSessionLoadErrors.removeAll()
        loadSelectedWorkbenchSessionIfNeeded()
    }

    private func fetchWorkbenchSession(_ sessionId: String, revision: String, triggerSelectedReload: Bool = true) async {
        var loadError: String?
        do {
            let response = try await client.send(
                action: .workbenchGetSession,
                payload: ["session_id": .string(sessionId)],
                timeoutSeconds: 10.0,
                decoding: WorkbenchSessionEnvelope.self
            )
            if response.ok == true, let session = response.data?.session {
                applyWorkbenchSession(session, expectedRevision: revision)
            } else {
                loadError = response.error ?? String(localized: "The K9 server sent an unexpected reply.")
            }
        } catch {
            loadError = error.localizedDescription
        }
        if loadError == nil || triggerSelectedReload {
            workbenchLoadedRevisions[sessionId] = revision
            setLoadError(loadError, for: sessionId, in: \.workbenchSessionLoadErrors)
        }
        workbenchLoadingIds.remove(sessionId)
        if triggerSelectedReload {
            loadSelectedWorkbenchSessionIfNeeded()
        }
    }

    public func cycleProvider() async {
        await performIPCAction(
            label: String(localized: "Switching the API provider…"),
            action: .cycleProvider,
            payload: nil,
            successNotice: String(localized: "Switched the API provider"),
            failure: String(localized: "Couldn't switch the API provider.")
        )
    }

    public func cycleEngine() async {
        await performIPCAction(
            label: String(localized: "Switching the engine…"),
            action: .cycleEngine,
            payload: nil,
            successNotice: String(localized: "Switched the engine"),
            failure: String(localized: "Couldn't switch the engine.")
        )
    }

    public func setProvider(_ provider: String) async {
        guard snapshot?.activeProvider != provider else { return }
        await performIPCAction(
            label: String(localized: "Switching the API provider…"),
            action: .setProvider,
            payload: ["provider": .string(provider)],
            successNotice: String(localized: "Switched the API provider to \(K9HarnessMark.displayTitle(for: provider))"),
            failure: String(localized: "Couldn't switch the API provider.")
        )
    }

    public func setEngine(_ engine: String) async {
        guard snapshot?.activeEngine != engine else { return }
        await performIPCAction(
            label: String(localized: "Switching the engine…"),
            action: .setEngine,
            payload: ["engine": .string(engine)],
            successNotice: String(localized: "Switched the engine to \(K9HarnessMark.displayTitle(for: engine))"),
            failure: String(localized: "Couldn't switch the engine.")
        )
    }

    public func pausePolling() async {
        await performIPCAction(
            label: String(localized: "Pausing polling…"),
            action: .pause,
            payload: nil,
            successNotice: String(localized: "Polling paused"),
            failure: String(localized: "Couldn't pause polling.")
        )
    }

    public func resumePolling() async {
        await performIPCAction(
            label: String(localized: "Resuming polling…"),
            action: .resume,
            payload: nil,
            successNotice: String(localized: "Polling resumed"),
            failure: String(localized: "Couldn't resume polling.")
        )
    }

    public func togglePausePolling() async {
        if snapshot?.paused == true {
            await resumePolling()
        } else {
            await pausePolling()
        }
    }

    public func syncNow() async {
        let taskId = selectedTask?.id
        await performIPCAction(
            label: String(localized: "Syncing with GitHub…"),
            action: .tick,
            payload: nil,
            successNotice: String(localized: "Sync started"),
            failure: String(localized: "Couldn't sync with GitHub.")
        )
        if let taskId {
            await refreshTaskFromGitHub(taskId, force: true)
        }
    }

    public func runGC() async {
        await performIPCAction(
            label: String(localized: "Archiving the finished tasks…"),
            action: .gc,
            payload: nil,
            successNotice: String(localized: "Archived the finished tasks"),
            failure: String(localized: "Couldn't archive the finished tasks.")
        )
    }

    @discardableResult
    public func mergePR(
        _ task: TaskRecord,
        method: PRMergeMethod = .merge,
        pushFixes: Bool = false,
        ciWait: MergeCIWait = .required,
        publishingDrafts drafts: [DraftRecord] = []
    ) async -> Bool {
        for draft in drafts {
            guard await approveDraft(draft) else { return false }
        }
        let payload: [String: JSONValue] = [
            "task_id": .string(task.id),
            "method": .string(method.rawValue),
            "push_fixes": .bool(pushFixes),
            "wait_for_ci": .string(ciWait.rawValue)
        ]
        let numberText = String(task.number)
        let mergesAtOnce = task.mergesAtOnce(ciWait: ciWait, pushFixes: pushFixes)
        let label: String
        if pushFixes && !mergesAtOnce {
            label = String(localized: "Pushing the fixes and turning on auto-merge for PR #\(numberText)…")
        } else if pushFixes {
            label = String(localized: "Pushing the fixes and merging PR #\(numberText)…")
        } else if !mergesAtOnce {
            label = String(localized: "Turning on auto-merge for PR #\(numberText)…")
        } else {
            label = String(localized: "Merging PR #\(numberText)…")
        }

        let failure = mergesAtOnce
            ? String(localized: "Couldn't merge PR #\(numberText).")
            : String(localized: "Couldn't turn on auto-merge for PR #\(numberText).")
        errorMessage = nil
        beginAction(.mergePr, on: task.id, label: label)
        defer {
            endAction()
        }

        do {
            let response = try await client.send(action: .mergePr, payload: payload)
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                let methodTitle = method.title
                if response.data?["armed"]?.boolValue == true {
                    noticeMessage = String(localized: "Turned on auto-merge for PR #\(numberText) (\(methodTitle))")
                } else {
                    noticeMessage = String(localized: "Merged PR #\(numberText) (\(methodTitle))")
                }
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func cancelAutoMerge(_ task: TaskRecord) async -> Bool {
        let numberText = String(task.number)
        return await performIPCAction(
            label: String(localized: "Cancelling auto-merge for PR #\(numberText)…"),
            action: .cancelAutoMerge,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Cancelled auto-merge for PR #\(numberText)"),
            failure: String(localized: "Couldn't cancel auto-merge for PR #\(numberText).")
        )
    }

    @discardableResult
    public func approvePRWorkflows(_ task: TaskRecord) async -> Bool {
        let numberText = String(task.number)
        let failure = String(localized: "Couldn't approve the GitHub Actions workflows of PR #\(numberText).")
        errorMessage = nil
        approvingCIWorkflowsTaskId = task.id
        beginAction(.approvePrWorkflows, on: task.id, label: String(localized: "Approving the GitHub Actions workflows of PR #\(numberText)…"))
        defer {
            approvingCIWorkflowsTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .approvePrWorkflows,
                payload: ["task_id": .string(task.id)],
                timeoutSeconds: 30.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Approved the GitHub Actions workflows of PR #\(numberText)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func closeTask(_ task: TaskRecord, comment: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let comment, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["comment"] = .string(comment.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return await performIPCAction(
            label: String(localized: "Closing \(task.displayNumber) on GitHub…"),
            action: .closeTask,
            payload: payload,
            successNotice: String(localized: "Closed \(task.displayNumber) on GitHub"),
            failure: String(localized: "Couldn't close \(task.displayNumber) on GitHub.")
        )
    }

    @discardableResult
    public func installOnDevice(_ task: TaskRecord) async -> Bool {
        let failure = String(localized: "Couldn't install \(task.displayNumber) on the iPhone.")
        errorMessage = nil
        installingTaskId = task.id
        beginAction(.installOnDevice, on: task.id, label: String(localized: "Installing \(task.displayNumber) on the iPhone…"))
        defer {
            installingTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .installOnDevice,
                payload: ["task_id": .string(task.id)],
                timeoutSeconds: 250.0
            )
            if response.ok == true {
                noticeMessage = String(localized: "Installed \(task.displayNumber) on the iPhone")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func replyReviewThread(
        task: TaskRecord,
        thread: ReviewThreadItem,
        body: String,
        resolve: Bool
    ) async -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        var payload: [String: JSONValue] = [
            "task_id": .string(task.id),
            "thread_id": .string(thread.id),
            "body": .string(trimmed),
            "resolve": .bool(resolve)
        ]
        if let commentId = thread.commentId, !commentId.isEmpty {
            payload["comment_id"] = .string(commentId)
        }

        let failure = String(localized: "Couldn't reply to the review thread.")
        errorMessage = nil
        replyingThreadId = thread.id
        beginAction(
            .replyReviewThread,
            on: task.id,
            label: resolve
                ? String(localized: "Replying and resolving the review thread…")
                : String(localized: "Replying to the review thread…")
        )
        defer {
            replyingThreadId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .replyReviewThread,
                payload: payload,
                timeoutSeconds: 30.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = resolve
                    ? String(localized: "Replied and resolved the review thread")
                    : String(localized: "Replied to the review thread")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func triageReviewThreads(_ task: TaskRecord, guidance: String? = nil, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let guidance {
            let trimmed = guidance.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                payload["guidance"] = .string(trimmed)
            }
        }
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }

        let failure = String(localized: "Couldn't triage the review threads.")
        errorMessage = nil
        triagingThreadsTaskId = task.id
        beginAction(.triageReviewThreads, on: task.id, label: String(localized: "Triaging the review threads of \(task.displayNumber)…"))
        defer {
            triagingThreadsTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .triageReviewThreads,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Started triaging the review threads of \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func setTaskAutonomy(_ task: TaskRecord, level: AutonomyLevel?) async -> Bool {
        let levelValue: JSONValue = level.map { .string($0.rawValue) } ?? .null
        let levelLabel = level?.displayLabel ?? String(localized: "Global Default")
        return await performIPCAction(
            label: String(localized: "Changing the autonomy of \(task.displayNumber)…"),
            action: .setTaskAutonomy,
            payload: [
                "task_id": .string(task.id),
                "level": levelValue
            ],
            successNotice: String(localized: "Set the autonomy of \(task.displayNumber) to \(levelLabel)"),
            failure: String(localized: "Couldn't change the autonomy of \(task.displayNumber).")
        )
    }

    @discardableResult
    public func runIndependentVerify(_ task: TaskRecord, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }

        let failure = String(localized: "Couldn't start the independent verification.")
        errorMessage = nil
        verifyingTaskId = task.id
        beginAction(.runIndependentVerify, on: task.id, label: String(localized: "Starting the independent verification of \(task.displayNumber)…"))
        defer {
            verifyingTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .runIndependentVerify,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Started the independent verification of \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func runInterrogate(_ task: TaskRecord, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }

        let failure = String(localized: "Couldn't start the adversarial review.")
        errorMessage = nil
        interrogatingTaskId = task.id
        beginAction(.runInterrogate, on: task.id, label: String(localized: "Starting the adversarial review of \(task.displayNumber)…"))
        defer {
            interrogatingTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .runInterrogate,
                payload: payload,
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = String(localized: "Started the adversarial review of \(task.displayNumber)")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func scanCommentSlop(_ task: TaskRecord) async -> Bool {
        let failure = String(localized: "Couldn't check the comments in this change.")
        errorMessage = nil
        scanningSlopTaskId = task.id
        beginAction(.scanCommentSlop, on: task.id, label: String(localized: "Checking the comments in \(task.displayNumber)…"))
        defer {
            scanningSlopTaskId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .scanCommentSlop,
                payload: ["task_id": .string(task.id)],
                timeoutSeconds: 60.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                if let report = response.data?["report"]?.decoded(as: CommentSlopReport.self) {
                    if report.passed {
                        noticeMessage = String(localized: "Checked \(report.scannedFiles) files, no comments to clean up")
                    } else {
                        noticeMessage = String(localized: "Found \(report.totalFindings) comments to clean up")
                    }
                } else {
                    noticeMessage = String(localized: "Checked the comments in \(task.displayNumber)")
                }
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    public func fetchDecisionLog(for taskId: String) async {
        guard connectionState.isConnected else { return }
        loadingDecisionLogTaskId = taskId
        defer {
            if loadingDecisionLogTaskId == taskId {
                loadingDecisionLogTaskId = nil
            }
        }
        let failure = String(localized: "Couldn't load the decision log.")
        setLoadError(nil, for: taskId, in: \.decisionLogLoadErrors)

        do {
            let response = try await client.send(
                action: .getDecisionLog,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0,
                decoding: DecisionLogEnvelope.self
            )
            guard response.ok == true, let entries = response.data?.entries else {
                setLoadError(
                    K9Failure.message(failure, reason: response.error),
                    for: taskId,
                    in: \.decisionLogLoadErrors
                )
                return
            }
            if decisionLogByTaskId[taskId] != entries {
                decisionLogByTaskId[taskId] = entries
            }
        } catch {
            guard !(error is CancellationError) else { return }
            setLoadError(
                K9Failure.message(failure, reason: error.localizedDescription),
                for: taskId,
                in: \.decisionLogLoadErrors
            )
        }
    }

    private func commentsCacheKey(for taskId: String) -> String? {
        guard let task = task(for: taskId) else { return nil }
        return "\(task.latestCommentAt ?? "")|\(task.unreadCommentCount)|\(task.commentsReadAt ?? "")|\(task.githubSyncedAt ?? "")"
    }

    @discardableResult
    public func fetchTaskComments(for taskId: String) async -> Bool {
        guard connectionState.isConnected else { return false }
        let cacheKey = commentsCacheKey(for: taskId)
        if let cacheKey,
           taskCommentsByTaskId[taskId] != nil,
           commentsLoadedKeyByTaskId[taskId] == cacheKey
        {
            return true
        }
        guard !inFlightCommentsTaskIds.contains(taskId) else {
            return taskCommentsByTaskId[taskId] != nil
        }
        inFlightCommentsTaskIds.insert(taskId)
        defer { inFlightCommentsTaskIds.remove(taskId) }
        let failure = String(localized: "Couldn't load the comments.")
        setLoadError(nil, for: taskId, in: \.taskCommentsLoadErrors)
        do {
            let response = try await client.send(
                action: .getTaskComments,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0,
                decoding: TaskCommentsResponse.self
            )
            guard response.ok == true, let comments = response.data else {
                setLoadError(
                    K9Failure.message(failure, reason: response.error),
                    for: taskId,
                    in: \.taskCommentsLoadErrors
                )
                return false
            }
            if taskCommentsByTaskId[taskId] != comments {
                taskCommentsByTaskId[taskId] = comments
            }
            if let cacheKey {
                commentsLoadedKeyByTaskId[taskId] = cacheKey
            }
            return true
        } catch {
            guard !(error is CancellationError) else { return false }
            setLoadError(
                K9Failure.message(failure, reason: error.localizedDescription),
                for: taskId,
                in: \.taskCommentsLoadErrors
            )
            return false
        }
    }

    public func markAllCommentsRead(_ task: TaskRecord) async {
        await markCommentsRead(task, through: task.latestCommentAt)
        if taskCommentsByTaskId[task.id] != nil {
            commentsLoadedKeyByTaskId.removeValue(forKey: task.id)
            _ = await fetchTaskComments(for: task.id)
        }
    }

    public func refreshTaskFromGitHub(_ taskId: String, force: Bool = false) async {
        guard connectionState.isConnected,
              !refreshingTaskIds.contains(taskId),
              let task = task(for: taskId),
              task.hasGitHubItem,
              task.status != .archived else { return }
        let now = Date()
        if !force {
            if let lastAttempt = lastTaskRefreshAttemptByTaskId[taskId],
               now.timeIntervalSince(lastAttempt) < 60.0
            {
                return
            }
            if let syncedAt = task.githubSyncedAtDate,
               now.timeIntervalSince(syncedAt) < 60.0
            {
                lastTaskRefreshAttemptByTaskId[taskId] = now
                return
            }
        }
        lastTaskRefreshAttemptByTaskId[taskId] = now
        refreshingTaskIds.insert(taskId)
        defer { refreshingTaskIds.remove(taskId) }
        var payload: [String: JSONValue] = ["task_id": .string(taskId)]
        if force {
            payload["force"] = .bool(true)
        }
        do {
            let response = try await client.send(
                action: .refreshTask,
                payload: payload,
                timeoutSeconds: 60.0,
                decoding: TaskPatchEnvelope.self
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                } else if let updatedTask = response.data?.task {
                    patchTask(updatedTask)
                }
            }
        } catch {}
    }

    public func markCommentsRead(_ task: TaskRecord, through: String?) async {
        guard connectionState.isConnected else { return }
        let marker = through ?? ""
        guard commentsReadRequests[task.id] != marker else { return }
        commentsReadRequests[task.id] = marker
        defer {
            if commentsReadRequests[task.id] == marker {
                commentsReadRequests[task.id] = nil
            }
        }
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let through, !through.isEmpty {
            payload["through"] = .string(through)
        }
        do {
            let response = try await client.send(
                action: .setCommentsRead,
                payload: payload,
                timeoutSeconds: 15.0,
                decoding: TaskPatchEnvelope.self
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                } else if let updatedTask = response.data?.task {
                    patchTask(updatedTask)
                }
            }
        } catch {}
    }

    private func apiUsageCacheKey(for taskId: String) -> String? {
        guard let task = task(for: taskId) else { return nil }
        if task.status.isRunningLike || !(openRunsByTaskId[taskId]?.isEmpty ?? true) {
            return nil
        }
        return "\(task.updatedAt)|\(task.status.rawValue)|\(task.issueBriefJson?.count ?? 0)"
    }

    public func fetchTaskApiUsage(for taskId: String) async {
        guard connectionState.isConnected else { return }
        let cacheKey = apiUsageCacheKey(for: taskId)
        if let cacheKey,
           taskApiUsageByTaskId[taskId] != nil,
           apiUsageLoadedKeyByTaskId[taskId] == cacheKey
        {
            return
        }
        guard !inFlightApiUsageTaskIds.contains(taskId) else { return }
        inFlightApiUsageTaskIds.insert(taskId)
        defer { inFlightApiUsageTaskIds.remove(taskId) }
        do {
            let response = try await client.send(
                action: .getTaskApiUsage,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0,
                decoding: TaskApiUsageEnvelope.self
            )
            if response.ok == true, let usage = response.data?.usage {
                if taskApiUsageByTaskId[taskId] != usage {
                    taskApiUsageByTaskId[taskId] = usage
                }
                if let cacheKey {
                    apiUsageLoadedKeyByTaskId[taskId] = cacheKey
                }
            }
        } catch {}
    }

    @discardableResult
    public func restackStack(for task: TaskRecord) async -> Bool {
        let key = task.stackId ?? task.id
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let stackId = task.stackId, !stackId.isEmpty {
            payload["stack_id"] = .string(stackId)
        }

        let failure = String(localized: "Couldn't restack the PR stack.")
        errorMessage = nil
        restackingId = key
        beginAction(.restackStack, on: task.id, label: String(localized: "Restacking the PRs of \(task.displayNumber)…"))
        defer {
            restackingId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .restackStack,
                payload: payload,
                timeoutSeconds: 90.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                let results = response.data?["results"]?.arrayValue ?? []
                let okCount = results.filter { $0["ok"]?.boolValue == true }.count
                let retainedCount = results.filter { $0["verdictRetained"]?.boolValue == true }.count
                let restacked = okCount == results.count
                    ? String(localized: "Restacked \(okCount) PRs")
                    : String(localized: "Restacked \(String(okCount)) of \(String(results.count)) PRs")
                if retainedCount > 0 {
                    let kept = String(localized: "\(retainedCount) verification results kept")
                    noticeMessage = "\(restacked) · \(kept)"
                } else {
                    noticeMessage = restacked
                }
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func shipStack(for task: TaskRecord, method: PRMergeMethod = .merge) async -> Bool {
        let key = task.stackId ?? task.id
        var payload: [String: JSONValue] = [
            "task_id": .string(task.id),
            "method": .string(method.rawValue)
        ]
        if let stackId = task.stackId, !stackId.isEmpty {
            payload["stack_id"] = .string(stackId)
        }

        let failure = String(localized: "Couldn't merge the PR stack.")
        errorMessage = nil
        shippingStackId = key
        beginAction(.shipStack, on: task.id, label: String(localized: "Merging the PR stack…"))
        defer {
            shippingStackId = nil
            endAction()
        }

        do {
            let response = try await client.send(
                action: .shipStack,
                payload: payload,
                timeoutSeconds: 120.0
            )
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                let shippedCount = response.data?["shipped"]?.arrayValue?.count ?? 0
                let isStopped = response.data?["stoppedAt"]?.stringValue != nil
                guard isStopped else {
                    noticeMessage = String(localized: "Merged \(shippedCount) PRs of the stack")
                    return true
                }
                let reason = response.data?["reason"]?.stringValue
                guard shippedCount > 0 else {
                    errorMessage = K9Failure.message(failure, reason: reason)
                    return false
                }
                noticeMessage = K9Failure.message(
                    String(localized: "Merged \(shippedCount) PRs of the stack, then stopped."),
                    reason: reason
                )
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func auditDisk() async -> Bool {
        guard connectionState.isConnected else { return false }
        let failure = String(localized: "Couldn't check the disk usage.")
        errorMessage = nil
        isAuditingDisk = true
        defer {
            isAuditingDisk = false
        }

        do {
            let response = try await client.send(
                action: .auditDisk,
                payload: [:],
                timeoutSeconds: 60.0
            )
            if response.ok == true,
               let report = response.data?["report"]?.decoded(as: DiskAuditReport.self)
            {
                diskAuditReport = report
                noticeMessage = String(localized: "Checked the disk usage. \(K9Formatter.formatBytes(report.reclaimableBytes)) can be freed.")
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func cleanDisk(
        cleanWorktrees: Bool = true,
        cleanUnavailableSimulators: Bool = true,
        cleanOrphanDerivedData: Bool = true
    ) async -> Bool {
        guard connectionState.isConnected else { return false }
        let failure = String(localized: "Couldn't clean up the disk.")
        errorMessage = nil
        isCleaningDisk = true
        beginAction(.cleanDisk, on: nil, label: String(localized: "Cleaning up the disk…"))
        defer {
            isCleaningDisk = false
            endAction()
        }

        do {
            let response = try await client.send(
                action: .cleanDisk,
                payload: [
                    "clean_worktrees": .bool(cleanWorktrees),
                    "clean_unavailable_simulators": .bool(cleanUnavailableSimulators),
                    "clean_orphan_derived_data": .bool(cleanOrphanDerivedData)
                ],
                timeoutSeconds: 90.0
            )
            if response.ok == true {
                if let report = response.data?["report"]?.decoded(as: DiskAuditReport.self) {
                    diskAuditReport = report
                }
                if let cleanup = response.data?["cleanup"]?.decoded(as: DiskCleanupResult.self) {
                    lastDiskCleanupResult = cleanup
                    noticeMessage = String(localized: "Freed \(K9Formatter.formatBytes(cleanup.reclaimedBytes))")
                } else {
                    noticeMessage = String(localized: "Cleaned up the disk")
                }
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    public func openInRex(for task: TaskRecord) {
        guard task.canOpenInRex else {
            errorMessage = String(localized: "Couldn't open \(task.rexDisplayTabLabel) in Rex. It has no Rex tab and no worktree.")
            return
        }
        let label = task.rexDisplayTabLabel
        let failure = String(localized: "Couldn't open \(label) in Rex.")
        errorMessage = nil

        Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await self.client.send(
                    action: .focusRex,
                    payload: ["task_id": .string(task.id)],
                    timeoutSeconds: 20.0
                )
                if response.ok == true {
                    if let updated = response.snapshot {
                        self.applySnapshot(updated)
                    }
                    self.activateRexApp()
                    let tabLabel = response.data?["label"]?.stringValue ?? label
                    if response.data?["openedFresh"]?.boolValue == true {
                        self.noticeMessage = String(localized: "Opened \(tabLabel) in Rex")
                    } else {
                        self.noticeMessage = String(localized: "Switched Rex to \(tabLabel)")
                    }
                } else {
                    self.errorMessage = K9Failure.message(failure, reason: response.error)
                }
            } catch {
                self.errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            }
        }
    }

    private func activateRexApp() {
        let workspace = NSWorkspace.shared
        let appURL = workspace.urlForApplication(withBundleIdentifier: "com.superlogical.rex")
            ?? (FileManager.default.fileExists(atPath: "/Applications/Rex.app")
                ? URL(fileURLWithPath: "/Applications/Rex.app")
                : nil)

        if let appURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            workspace.openApplication(at: appURL, configuration: config) { _, _ in }
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", "Rex"]
        try? proc.run()
    }

    public func startServer() async {
        let failure = String(localized: "Couldn't start the K9 server.")
        errorMessage = nil
        beginAction(nil, on: nil, label: String(localized: "Starting the K9 server…"))
        connectionState = .connecting
        defer {
            endAction()
        }

        do {
            try await client.startServer()
            noticeMessage = String(localized: "K9 server started")
            client.reconnectNow()
        } catch {
            connectionState = .serverStopped
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func stopServer() async {
        let failure = String(localized: "Couldn't stop the K9 server.")
        errorMessage = nil
        beginAction(nil, on: nil, label: String(localized: "Stopping the K9 server…"))
        defer {
            endAction()
        }

        do {
            try await client.stopServer()
            connectionState = .serverStopped
            noticeMessage = String(localized: "K9 server stopped")
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
    }

    public func restartServer() async {
        await stopServer()
        await startServer()
    }

    private func triggerSettingsLoad() {
        guard connectionState.isConnected else { return }
        if isLoadingSettings || isRefreshingSettings || settingsLoadTask != nil {
            needsSettingsReload = true
            return
        }
        settingsLoadTask = Task { [weak self] in
            guard let self else { return }
            await self.loadSettings()
            self.settingsLoadTask = nil
            if self.needsSettingsReload {
                self.needsSettingsReload = false
                self.triggerSettingsLoad()
            }
        }
    }

    public func loadSettings(force: Bool = false) async {
        guard connectionState.isConnected else { return }
        let wantsGitHubProbe = selectedTab == .settings
        if !force,
           settings != nil,
           settingsLoadError == nil,
           let lastLoaded = lastSettingsLoadedAt,
           Date().timeIntervalSince(lastLoaded) < 15.0,
           (!wantsGitHubProbe || lastSettingsProbedGitHub)
        {
            return
        }
        if isLoadingSettings || isRefreshingSettings {
            needsSettingsReload = true
            return
        }
        isRefreshingSettings = true
        let shouldShowLoading = settings == nil || settingsLoadError != nil || force
        if shouldShowLoading && !isLoadingSettings {
            isLoadingSettings = true
        }
        defer {
            isRefreshingSettings = false
            if isLoadingSettings {
                isLoadingSettings = false
            }
            needsSettingsReload = false
        }

        while connectionState.isConnected {
            needsSettingsReload = false
            let generation = settingsMutationGeneration
            let probeGitHub = selectedTab == .settings
            do {
                let response = try await client.sendStrict(
                    action: .settingsGet,
                    payload: ["probe_github": .bool(probeGitHub)],
                    timeoutSeconds: 20.0,
                    decoding: SettingsPayload.self
                )
                if generation == settingsMutationGeneration {
                    if response.ok, let decoded = response.data {
                        if settings != decoded {
                            settings = decoded
                        }
                        if settingsLoadError != nil {
                            settingsLoadError = nil
                        }
                        lastSettingsLoadedAt = Date()
                        lastSettingsProbedGitHub = probeGitHub
                        evaluateSetupGuideAutoPresentation(decoded)
                    } else {
                        let message = response.error ?? String(localized: "The K9 server sent an unexpected reply.")
                        if settingsLoadError != message {
                            settingsLoadError = message
                        }
                    }
                }
            } catch {
                if generation == settingsMutationGeneration {
                    let message = Self.describeSettingsError(error)
                    if settingsLoadError != message {
                        settingsLoadError = message
                    }
                }
            }
            guard needsSettingsReload else { break }
        }
    }

    @discardableResult
    public func applySettings(_ changes: [String: JSONValue]) async -> Bool {
        guard !changes.isEmpty else { return true }
        if changes.keys.contains(where: { $0.hasPrefix("memory.") }) {
            setupCenter.markMemoryNoticeSeen()
        }
        let entries: [JSONValue] = changes.keys.sorted().map { key in
            .object(["key": .string(key), "value": changes[key] ?? .null])
        }
        return await sendSettingsMutation(
            action: .settingsSet,
            payload: ["changes": .array(entries)],
            failureMessage: String(localized: "Couldn't save the settings.")
        )
    }

    @discardableResult
    public func upsertProject(id: String, create: Bool, fields: [String: JSONValue]) async -> Bool {
        var payload: [String: JSONValue] = fields
        payload["id"] = .string(id)
        if create {
            payload["create"] = .bool(true)
        }
        return await sendSettingsMutation(
            action: .settingsUpsertProject,
            payload: payload,
            failureMessage: String(localized: "Couldn't save the project.")
        )
    }

    @discardableResult
    public func removeProject(id: String, archiveOpenTasks: Bool) async -> Bool {
        var payload: [String: JSONValue] = ["id": .string(id)]
        if archiveOpenTasks {
            payload["archive_open_tasks"] = .bool(true)
        }
        return await sendSettingsMutation(
            action: .settingsRemoveProject,
            payload: payload,
            failureMessage: String(localized: "Couldn't remove the project."),
            timeoutSeconds: 60.0
        )
    }

    @discardableResult
    public func upsertRepo(projectId: String, key: String, create: Bool, fields: [String: JSONValue]) async -> Bool {
        var payload: [String: JSONValue] = fields
        payload["project_id"] = .string(projectId)
        payload["key"] = .string(key)
        if create {
            payload["create"] = .bool(true)
        }
        return await sendSettingsMutation(
            action: .settingsUpsertRepo,
            payload: payload,
            failureMessage: String(localized: "Couldn't save the repository."),
            timeoutSeconds: 60.0
        )
    }

    @discardableResult
    public func removeRepo(key: String, archiveOpenTasks: Bool) async -> Bool {
        var payload: [String: JSONValue] = ["key": .string(key)]
        if archiveOpenTasks {
            payload["archive_open_tasks"] = .bool(true)
        }
        return await sendSettingsMutation(
            action: .settingsRemoveRepo,
            payload: payload,
            failureMessage: String(localized: "Couldn't remove the repository."),
            timeoutSeconds: 60.0
        )
    }

    public func loadProjectDocument(projectId: String) async -> ProjectDocumentPayload? {
        await sendProjectDocumentRequest(
            action: .getProjectDocument,
            payload: ["project_id": .string(projectId)],
            failureMessage: String(localized: "Couldn't load the shared document.")
        )
    }

    public func saveProjectDocument(projectId: String, text: String, baseRevision: String?) async -> ProjectDocumentPayload? {
        var payload: [String: JSONValue] = [
            "project_id": .string(projectId),
            "text": .string(text)
        ]
        if let baseRevision {
            payload["base_revision"] = .string(baseRevision)
        }
        let document = await sendProjectDocumentRequest(
            action: .setProjectDocument,
            payload: payload,
            failureMessage: String(localized: "Couldn't save the shared document.")
        )
        if document != nil {
            await loadSettings()
        }
        return document
    }

    private func sendProjectDocumentRequest(
        action: IpcAction,
        payload: [String: JSONValue],
        failureMessage: String
    ) async -> ProjectDocumentPayload? {
        do {
            let response = try await client.send(action: action, payload: payload, timeoutSeconds: 15.0)
            if response.ok == true, let document = response.data?.decoded(as: ProjectDocumentPayload.self) {
                return document
            }
            errorMessage = K9Failure.message(failureMessage, reason: response.error)
            return nil
        } catch {
            errorMessage = K9Failure.message(failureMessage, reason: error.localizedDescription)
            return nil
        }
    }

    @discardableResult
    public func upsertProvider(
        originalName: String?,
        name: String,
        type: String,
        model: String,
        auth: String,
        apiKeyEnv: String,
        baseURL: String?,
        billing: ProviderBilling
    ) async -> Bool {
        var payload: [String: JSONValue] = [
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "type": .string(type),
            "model": .string(model.trimmingCharacters(in: .whitespacesAndNewlines)),
            "auth": .string(auth)
        ]
        if auth != ProviderAuth.subscription {
            payload["api_key_env"] = .string(apiKeyEnv.trimmingCharacters(in: .whitespacesAndNewlines))
            payload["base_url"] = .string(baseURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            for (key, value) in billing.payloadValues {
                payload[key] = value.map(JSONValue.double) ?? .null
            }
        }
        if let originalName, !originalName.isEmpty {
            payload["original_name"] = .string(originalName)
        }
        return await sendSettingsMutation(
            action: .settingsUpsertProvider,
            payload: payload,
            failureMessage: String(localized: "Couldn't save the API provider.")
        )
    }

    @discardableResult
    public func removeProvider(_ name: String) async -> Bool {
        await sendSettingsMutation(
            action: .settingsRemoveProvider,
            payload: ["name": .string(name)],
            failureMessage: String(localized: "Couldn't remove the API provider.")
        )
    }

    @discardableResult
    public func upsertEngine(
        originalName: String?,
        name: String,
        command: String,
        args: [String],
        promptMode: String
    ) async -> Bool {
        var payload: [String: JSONValue] = [
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "command": .string(command.trimmingCharacters(in: .whitespacesAndNewlines)),
            "args": .array(args.map { .string($0) }),
            "prompt_mode": .string(promptMode)
        ]
        if let originalName, !originalName.isEmpty {
            payload["original_name"] = .string(originalName)
        }
        return await sendSettingsMutation(
            action: .settingsUpsertEngine,
            payload: payload,
            failureMessage: String(localized: "Couldn't save the engine.")
        )
    }

    @discardableResult
    public func removeEngine(_ name: String) async -> Bool {
        await sendSettingsMutation(
            action: .settingsRemoveEngine,
            payload: ["name": .string(name)],
            failureMessage: String(localized: "Couldn't remove the engine.")
        )
    }

    @discardableResult
    public func createSimulator(name: String, deviceType: String, runtime: String, addToPool: Bool) async -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        beginAction(.settingsCreateSimulator, on: nil, label: String(localized: "Creating the simulator…"))
        defer {
            endAction()
        }
        let created = await sendSettingsMutation(
            action: .settingsCreateSimulator,
            payload: [
                "name": .string(trimmedName),
                "device_type": .string(deviceType),
                "runtime": .string(runtime),
                "add_to_pool": .bool(addToPool)
            ],
            failureMessage: String(localized: "Couldn't create the simulator."),
            timeoutSeconds: 120.0
        )
        if created {
            noticeMessage = String(localized: "Created simulator \(trimmedName)")
        }
        return created
    }

    func sendSettingsMutation(
        action: IpcAction,
        payload: [String: JSONValue],
        failureMessage: String,
        timeoutSeconds: TimeInterval = 30.0
    ) async -> Bool {
        errorMessage = nil
        settingsMutationGeneration += 1
        do {
            let response = try await client.send(action: action, payload: payload, timeoutSeconds: timeoutSeconds)
            settingsMutationGeneration += 1
            guard response.ok == true else {
                errorMessage = K9Failure.message(failureMessage, reason: response.error)
                return false
            }
            if let updated = response.snapshot {
                applySnapshot(updated)
            }
            if let updatedSettings = try? await Self.decodeSettingsPayloadOffMain(response.data) {
                if settings != updatedSettings {
                    settings = updatedSettings
                }
                pendingOriginUpdate = updatedSettings.originUpdate
                if settingsLoadError != nil {
                    settingsLoadError = nil
                }
                lastSettingsLoadedAt = Date()
            } else {
                lastSettingsLoadedAt = nil
                await loadSettings(force: true)
            }
            return true
        } catch {
            settingsMutationGeneration += 1
            errorMessage = K9Failure.message(failureMessage, reason: error.localizedDescription)
            return false
        }
    }

    private nonisolated static func decodeSettingsPayload(_ value: JSONValue?) throws -> SettingsPayload {
        guard let value else {
            throw DecodingError.valueNotFound(
                SettingsPayload.self,
                DecodingError.Context(codingPath: [], debugDescription: "Missing settings payload")
            )
        }
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(SettingsPayload.self, from: data)
    }

    private static func decodeSettingsPayloadOffMain(_ value: JSONValue?) async throws -> SettingsPayload {
        try await Task.detached(priority: .userInitiated) {
            try Self.decodeSettingsPayload(value)
        }.value
    }

    private static func describeSettingsError(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return error.localizedDescription
        }
        let codingPath: [CodingKey]
        switch decodingError {
        case .keyNotFound(let key, let context):
            codingPath = context.codingPath + [key]
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            codingPath = context.codingPath
        @unknown default:
            codingPath = []
        }
        let path = codingPath
            .map { key in key.intValue.map { String($0) } ?? key.stringValue }
            .joined(separator: ".")
        guard !path.isEmpty else {
            return String(localized: "The K9 server sent an unexpected reply.")
        }
        return String(localized: "The K9 server sent an unexpected value for \(path).")
    }

    public func openHTMLReport(for task: TaskRecord) {
        if let reportPath = task.reportPath, FileManager.default.fileExists(atPath: reportPath) {
            NSWorkspace.shared.open(URL(fileURLWithPath: reportPath))
            return
        }
        let defaultReport = client.runsDirectoryURL
            .appendingPathComponent(task.id, isDirectory: true)
            .appendingPathComponent("index.html")
        if FileManager.default.fileExists(atPath: defaultReport.path) {
            NSWorkspace.shared.open(defaultReport)
        } else {
            errorMessage = String(localized: "Couldn't open the report of \(task.displayNumber). The file is missing.")
        }
    }

    public func openGitHubURL(for task: TaskRecord) {
        openURL(task.url)
    }

    public func openURL(_ urlString: String) {
        guard let url = URL(string: urlString) else {
            errorMessage = String(localized: "Couldn't open the link \(urlString).")
            return
        }
        NSWorkspace.shared.open(url)
    }

    func candidateFileRoots(
        taskId: String? = nil,
        projectId: String? = nil,
        workingDirectory: String? = nil
    ) -> [URL] {
        candidateFileRoots(
            taskIds: taskId.map { [$0] } ?? [],
            projectId: projectId,
            workingDirectory: workingDirectory
        )
    }

    func candidateFileRoots(
        taskIds: [String],
        projectId: String? = nil,
        workingDirectory: String? = nil
    ) -> [URL] {
        var roots: [URL] = []
        var seen: Set<String> = []
        func appendPath(_ raw: String?) {
            guard let raw else { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let expanded = (trimmed as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
            if seen.insert(url.path).inserted {
                roots.append(url)
            }
        }

        var taskProjectIds: [String] = []
        for id in taskIds {
            guard let task = task(for: id) else { continue }
            appendPath(task.worktreePath)
            appendPath(repo(for: task)?.repoPath)
            if let pid = task.projectId {
                taskProjectIds.append(pid)
            }
        }
        appendPath(workingDirectory)
        if let projectId, let project = projects.first(where: { $0.id == projectId }) {
            for repo in project.repos {
                appendPath(repo.repoPath)
            }
        }
        for pid in taskProjectIds where pid != projectId {
            if let project = projects.first(where: { $0.id == pid }) {
                for repo in project.repos {
                    appendPath(repo.repoPath)
                }
            }
        }
        for repo in scopeRepos {
            appendPath(repo.repoPath)
        }
        for repo in allRepos {
            appendPath(repo.repoPath)
        }
        return roots
    }

    func openFileInK9(_ target: K9FilePreviewTarget) {
        guard FileManager.default.fileExists(atPath: target.url.path) else {
            errorMessage = String(localized: "File not found.")
            return
        }
        let mainWindow = NSApp.windows.first(where: { $0.isVisible && !$0.isSheet && $0.canBecomeMain })
        if previewedFile == nil {
            guard mainWindow?.attachedSheet == nil,
                  editingDocumentProject == nil,
                  !setupGuidePresented
            else {
                return
            }
        }
        previewedFile = target
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    func openPathInK9(_ rawPath: String, baseRoots: [URL], lineRange: K9FileLineRange? = nil) {
        guard let resolved = K9AgentLinkResolver.resolvePathString(
            rawPath,
            baseRoots: baseRoots,
            requireExisting: true
        ) else {
            errorMessage = String(localized: "File not found.")
            return
        }
        let target: K9FilePreviewTarget
        if let lineRange, resolved.lineRange == nil {
            target = K9FilePreviewTarget(
                url: resolved.url,
                displayPath: resolved.displayPath,
                lineRange: lineRange,
                baseRoots: resolved.baseRoots
            )
        } else {
            target = resolved
        }
        openFileInK9(target)
    }

    @discardableResult
    func openAgentURL(
        _ url: URL,
        baseRoots: [URL],
        onOpenTask: ((String) -> Void)? = nil,
        onOpenView: ((String) -> Void)? = nil
    ) -> Bool {
        guard let resolved = K9AgentLinkResolver.resolveURL(url, baseRoots: baseRoots) else {
            return true
        }
        switch resolved {
        case .task(let taskId):
            if let onOpenTask {
                onOpenTask(taskId)
            } else if let task = task(for: taskId) {
                jumpToTaskDetail(task)
            }
            return true
        case .view(let viewRaw):
            onOpenView?(viewRaw)
            return onOpenView != nil
        case .file(let target):
            openFileInK9(target)
            return true
        case .externalURL(let externalURL):
            if !K9ExternalOpener.openExternalURL(externalURL) {
                errorMessage = String(localized: "Couldn't open the link \(externalURL.absoluteString).")
            }
            return true
        }
    }

    public func revealWorktreeInFinder(for task: TaskRecord) {
        guard let worktreePath = task.worktreePath, !worktreePath.isEmpty else {
            errorMessage = String(localized: "\(task.displayNumber) has no worktree.")
            return
        }
        guard FileManager.default.fileExists(atPath: worktreePath) else {
            errorMessage = String(localized: "Couldn't show the worktree. The folder \(worktreePath) is missing.")
            return
        }
        let url = URL(fileURLWithPath: worktreePath, isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func revealRunDirectoryInFinder(for taskId: String) {
        let dir = client.runsDirectoryURL.appendingPathComponent(taskId, isDirectory: true)
        guard FileManager.default.fileExists(atPath: dir.path) else {
            errorMessage = String(localized: "Couldn't show the run folder of \(displayNumber(of: taskId)). It doesn't exist yet.")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    public func openServerLog() {
        guard FileManager.default.fileExists(atPath: client.logFileURL.path) else {
            errorMessage = String(localized: "Couldn't open the server log. The file is missing.")
            return
        }
        NSWorkspace.shared.open(client.logFileURL)
    }

    public func openConfigFile() {
        let url = settings.map { URL(fileURLWithPath: ($0.configPath as NSString).expandingTildeInPath) }
            ?? client.configFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = String(localized: "Couldn't open the config file. The file is missing.")
            return
        }
        if NSWorkspace.shared.open(url) {
            return
        }
        if let textEditURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") {
            NSWorkspace.shared.open(
                [url],
                withApplicationAt: textEditURL,
                configuration: NSWorkspace.OpenConfiguration(),
                completionHandler: nil
            )
        }
    }

    public func openNotificationSettings() {
        openURL("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    }

    public func relaunchApp() {
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        let bundleURL = Bundle.main.bundleURL
        let pid = ProcessInfo.processInfo.processIdentifier
        let k9Home = ProcessInfo.processInfo.environment["K9_HOME"]

        let script = """
        i=0
        while kill -0 "$1" 2>/dev/null && [ "$i" -lt 200 ]; do
          sleep 0.05
          i=$((i + 1))
        done
        if kill -0 "$1" 2>/dev/null; then
          exit 0
        fi
        shift
        exec /usr/bin/open "$@"
        """

        var arguments = ["-c", script, "k9-relaunch", String(pid), "-n"]
        if let k9Home, !k9Home.isEmpty {
            arguments.append(contentsOf: ["--env", "K9_HOME=\(k9Home)"])
        }
        arguments.append(bundleURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
            NSApp.terminate(nil)
        } catch {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = true
            if let k9Home, !k9Home.isEmpty {
                configuration.environment = ["K9_HOME": k9Home]
            }
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, _ in
                Task { @MainActor in
                    NSApp.terminate(nil)
                }
            }
        }
    }

    public func chooseDirectory(title: String, message: String, current: String?) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = String(localized: "Select")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let current, !current.isEmpty {
            let expanded = (current as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: expanded) {
                panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
            }
        }
        guard panel.runModal() == .OK, let selectedURL = panel.url else {
            return nil
        }
        return Self.abbreviatingHome(selectedURL.path)
    }

    public func revealPathInFinder(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var url = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private static func abbreviatingHome(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    @discardableResult
    private func performIPCAction(
        label: String,
        action: IpcAction,
        payload: [String: JSONValue]?,
        successNotice: String,
        failure: String
    ) async -> Bool {
        let taskId = payload?["task_id"]?.stringValue
            ?? payload?["id"]?.intValue.flatMap { draftId in allDrafts.first { $0.id == draftId }?.taskId }
        errorMessage = nil
        beginAction(action, on: taskId, label: label)
        defer {
            endAction()
        }

        do {
            let response = try await client.send(action: action, payload: payload)
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                noticeMessage = successNotice
                return true
            } else {
                errorMessage = K9Failure.message(failure, reason: response.error)
                return false
            }
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
            return false
        }
    }

    private func handleStreamEvent(_ event: K9StreamEvent) {
        switch event {
        case .connecting:
            if connectionState != .serverStopped {
                connectionState = .connecting
            }
        case .connected:
            connectionState = .connected
            errorMessage = nil
            lastSettingsLoadedAt = nil
            noticeMessage = String(localized: "Connected to the K9 server")
            retryFailedWorkbenchSessionLoads()
            triggerSettingsLoad()
            Task { [weak self] in await self?.checkServerCompatibility() }
            if let taskId = selectedTaskId {
                Task { [weak self] in await self?.refreshTaskFromGitHub(taskId) }
            }
        case .snapshot(let incoming):
            if connectionState != .connected {
                connectionState = .connected
            }
            applySnapshot(incoming)
            if settings == nil && !isLoadingSettings && !isRefreshingSettings && settingsLoadTask == nil {
                triggerSettingsLoad()
            }
        case .settingsUpdated:
            lastSettingsLoadedAt = nil
            triggerSettingsLoad()
        case .workbenchStream(let stream):
            applyWorkbenchStream(stream)
        case .log(let message):
            liveLogs.append(message)
            if liveLogs.count > 200 {
                liveLogs.removeFirst(liveLogs.count - 200)
            }
        case .serverShutdown(let reason):
            connectionState = .serverStopped
            outdatedServer = nil
            lastSettingsLoadedAt = nil
            didPrefetchWorkbenchSessions = false
            didPrefetchInitialArtifacts = false
            workbenchStreamsBySessionId.removeAll()
            terminalManager.forceTearDownAllRexSessions()
            noticeMessage = reason
        case .serverStopped:
            connectionState = .serverStopped
            outdatedServer = nil
            lastSettingsLoadedAt = nil
            didPrefetchWorkbenchSessions = false
            didPrefetchInitialArtifacts = false
            workbenchStreamsBySessionId.removeAll()
            terminalManager.forceTearDownAllRexSessions()
        case .disconnected(let reason):
            if connectionState != .serverStopped {
                connectionState = .disconnected
                lastSettingsLoadedAt = nil
                workbenchStreamsBySessionId.removeAll()
                noticeMessage = reason
            }
        }
    }

    private func rebuildGlobalTaskIndexes(for newTasks: [TaskRecord]) {
        var byId: [String: TaskRecord] = [:]
        byId.reserveCapacity(newTasks.count)
        let repoProjectByKey = Dictionary(
            allRepos.map { ($0.key, $0.projectId) },
            uniquingKeysWith: { first, _ in first }
        )
        var running = 0
        var awaiting = 0
        var activeByRepo: [String: Int] = [:]
        var activeByProject: [String: Int] = [:]
        var totalActive = 0
        for task in newTasks {
            byId[task.id] = task
            if task.status == .running || task.status == .awaitingInput {
                running += 1
            }
            if task.status == .awaitingInput {
                awaiting += 1
            }
            if K9FilterMode.active.matches(task) {
                totalActive += 1
                if let repoKey = task.repoKey, !repoKey.isEmpty {
                    activeByRepo[repoKey, default: 0] += 1
                }
                let resolvedProjectId: String?
                if let projectId = task.projectId, !projectId.isEmpty {
                    resolvedProjectId = projectId
                } else if let repoKey = task.repoKey {
                    resolvedProjectId = repoProjectByKey[repoKey]
                } else {
                    resolvedProjectId = nil
                }
                if let resolvedProjectId, !resolvedProjectId.isEmpty {
                    activeByProject[resolvedProjectId, default: 0] += 1
                }
            }
        }
        tasksById = byId
        if runningCount != running {
            runningCount = running
        }
        if allAwaitingInputCount != awaiting {
            allAwaitingInputCount = awaiting
        }
        if activeTaskCountByRepo != activeByRepo {
            activeTaskCountByRepo = activeByRepo
        }
        if activeTaskCountByProject != activeByProject {
            activeTaskCountByProject = activeByProject
        }
        if totalActiveTaskCount != totalActive {
            totalActiveTaskCount = totalActive
        }
    }

    private func patchTask(_ rawTask: TaskRecord) {
        let stamped = isProjectAware ? rawTask.stamped(repo: repo(for: rawTask)) : rawTask
        if tasksById[stamped.id] == stamped {
            return
        }
        var updatedAll = allTasks
        if let idx = updatedAll.firstIndex(where: { $0.id == stamped.id }) {
            updatedAll[idx] = stamped
        } else {
            updatedAll.append(stamped)
        }
        allTasks = updatedAll
        tasksVersion += 1
        rebuildGlobalTaskIndexes(for: updatedAll)
        recomputeScopedLists()
        recomputeScopedPreviews()
        if stamped.id == selectedTaskId || stamped.id == selectedWorkbenchTaskId {
            refreshVisibleTaskArtifactsIfNeeded()
        }
    }

    func applySnapshot(_ incoming: ServerSnapshot) {
        let finishedWorkbenchTurns = trackFinishedWorkbenchTurns(incoming)
        projectDraftCenter.observe(incoming, store: self)
        let wasChannelReady = setupCenter.apiChannelReady
        setupCenter.observe(incoming)
        if settings != nil, wasChannelReady != setupCenter.apiChannelReady {
            lastSettingsLoadedAt = nil
            Task { [weak self] in await self?.loadSettings(force: true) }
        }
        if snapshot != incoming {
            snapshot = incoming
        }
        syncSnapshotSlices(from: incoming)
        let newlyMergedLocally = incoming.tasks.contains { incomingTask in
            incomingTask.isMergedLocally
                && tasksById[incomingTask.id]?.isMergedLocally != true
        }
        if newlyMergedLocally {
            diffLoadingSignatures.removeAll()
            diffSummaryByTaskId.removeAll()
            diffLoadedTaskIds.removeAll()
        }
        if allTasks != incoming.tasks {
            allTasks = incoming.tasks
            tasksVersion += 1
            rebuildGlobalTaskIndexes(for: incoming.tasks)
            syncAgentBindings()
        }
        if allDrafts != incoming.drafts {
            allDrafts = incoming.drafts
        }
        validateScope(against: incoming)
        recomputeScopedLists()
        recomputeVisibleWorkbenchSessions()
        recomputeScopedPreviews()
        closeStaleSidePanels()
        flushWorkbenchQueue(finishedWorkbenchTurns)
        if liveLogs.isEmpty {
            liveLogs = incoming.recentLogs
        } else {
            for line in incoming.recentLogs where !liveLogs.contains(line) {
                liveLogs.append(line)
            }
            if liveLogs.count > 200 {
                liveLogs.removeFirst(liveLogs.count - 200)
            }
        }
        adjustSelectionQuietly { ensureValidSelection() }
        loadSelectedWorkbenchSessionIfNeeded()
        prefetchRecentWorkbenchSessionsIfNeeded()
        if !didPrefetchInitialArtifacts && !overviewItems.isEmpty {
            didPrefetchInitialArtifacts = true
            prefetchArtifacts(for: overviewItems.prefix(3).map(\.task.id))
        }
        reconcileWorkbenchStreams(against: incoming)
        if selectedTab.showsTaskList || selectedTab == .workbench {
            refreshVisibleTaskArtifactsIfNeeded()
            if newlyMergedLocally, let current = selectedTask {
                scheduleWorktreeDiffLoadIfNeeded(for: current)
            }
        }
    }

    private func applyWorkbenchStream(_ stream: WorkbenchStreamEvent) {
        if stream.phase == "clear" {
            if let persistedId = stream.persistedMessageId,
               let existing = workbenchStreamsBySessionId[stream.sessionId],
               !existing.text.isEmpty,
               workbenchMessagesBySessionId[stream.sessionId]?.contains(where: { $0.id == persistedId }) != true {
                workbenchStreamsBySessionId[stream.sessionId] = WorkbenchLiveStream(
                    phase: existing.phase,
                    text: existing.text,
                    thinking: existing.thinking,
                    step: existing.step,
                    awaitingMessageId: persistedId
                )
                return
            }
            workbenchStreamsBySessionId.removeValue(forKey: stream.sessionId)
            return
        }
        workbenchStreamsBySessionId[stream.sessionId] = WorkbenchLiveStream(
            phase: stream.phase,
            text: stream.text,
            thinking: stream.thinking,
            step: stream.step,
            awaitingMessageId: nil
        )
    }

    private func reconcileWorkbenchStreams(against incoming: ServerSnapshot) {
        guard !workbenchStreamsBySessionId.isEmpty else { return }
        let sessionsById = Dictionary(uniqueKeysWithValues: incoming.workbench.sessions.map { ($0.id, $0) })
        for sessionId in Array(workbenchStreamsBySessionId.keys) {
            guard let session = sessionsById[sessionId] else {
                workbenchStreamsBySessionId.removeValue(forKey: sessionId)
                continue
            }
            guard !session.busy else { continue }
            let isTrackedSession = sessionId == selectedWorkbenchSessionId
                || (isSideChatVisible && sessionId == sideChatSessionId)
            if !isTrackedSession
                || (workbenchLoadedRevisions[sessionId] == session.revision && !workbenchLoadingIds.contains(sessionId)) {
                workbenchStreamsBySessionId.removeValue(forKey: sessionId)
            }
        }
    }

    private func syncSnapshotSlices(from incoming: ServerSnapshot) {
        if serverPid != incoming.pid {
            serverPid = incoming.pid
        }
        if serverStartedAt != incoming.startedAt {
            serverStartedAt = incoming.startedAt
        }
        if serverLastTickAt != incoming.lastTickAt {
            serverLastTickAt = incoming.lastTickAt
        }
        if serverPaused != incoming.paused {
            serverPaused = incoming.paused
        }
        if effectivePollIntervalSeconds != incoming.pollIntervalEffectiveSeconds {
            effectivePollIntervalSeconds = incoming.pollIntervalEffectiveSeconds
        }
        if repoName != incoming.repo {
            repoName = incoming.repo
        }
        let nextProblemCount = incoming.configProblems.count
        if configProblemCount != nextProblemCount {
            configProblemCount = nextProblemCount
        }
        if activeProvider != incoming.activeProvider {
            activeProvider = incoming.activeProvider
        }
        if availableProviders != incoming.availableProviders {
            availableProviders = incoming.availableProviders
        }
        let nextProviderChain = incoming.providerChainLabel
        if providerChainLabel != nextProviderChain {
            providerChainLabel = nextProviderChain
        }
        if providerEffort != incoming.providerEffort {
            providerEffort = incoming.providerEffort
        }
        if activeEngine != incoming.activeEngine {
            activeEngine = incoming.activeEngine
        }
        if availableEngines != incoming.availableEngines {
            availableEngines = incoming.availableEngines
        }
        let nextEngineChain = incoming.engineChainLabel
        if engineChainLabel != nextEngineChain {
            engineChainLabel = nextEngineChain
        }
        if engineEffort != incoming.engineEffort {
            engineEffort = incoming.engineEffort
        }
        if simulators != incoming.simulators {
            simulators = incoming.simulators
            simulatorLeaseByUdid = Dictionary(
                incoming.simulators.map { ($0.udid, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            let busy = incoming.simulators.reduce(0) { $0 + ($1.isBusy ? 1 : 0) }
            let booted = incoming.simulators.reduce(0) { $0 + ($1.booted == true ? 1 : 0) }
            if busySimulatorCount != busy {
                busySimulatorCount = busy
            }
            if bootedSimulatorCount != booted {
                bootedSimulatorCount = booted
            }
        }
        if simulatorLimit != incoming.simulatorLimit {
            simulatorLimit = incoming.simulatorLimit
        }
        if previews != incoming.previews {
            previews = incoming.previews
        }
        snapshotRexSessions = incoming.rexSessions
        let snapshotTabIds = Set(incoming.rexSessions.flatMap(\.tabIds))
        if !closedRexTabIds.isEmpty {
            closedRexTabIds.formIntersection(snapshotTabIds)
        }
        if !optimisticRexSessions.isEmpty {
            optimisticRexSessions = optimisticRexSessions.compactMap { session in
                let remaining = session.removingTabs(snapshotTabIds)
                return remaining.windowList.isEmpty ? nil : remaining
            }
        }
        prunePendingRexMutations(against: incoming.rexSessions)
        recomputeRexSessions()
        if openRunsList != incoming.openRuns {
            openRunsList = incoming.openRuns
            var groupedRuns: [String: [OpenRun]] = [:]
            for run in incoming.openRuns {
                groupedRuns[run.taskId, default: []].append(run)
            }
            openRunsByTaskId = groupedRuns
        }
        if autonomyConfig != incoming.autonomy {
            autonomyConfig = incoming.autonomy
        }
        let nextProjectAware = incoming.projects != nil
        if isProjectAware != nextProjectAware {
            isProjectAware = nextProjectAware
        }
        let nextProjects = incoming.projects ?? []
        if projects != nextProjects {
            projects = nextProjects
        }
        let nextRepos = incoming.allRepos
        if allRepos != nextRepos {
            allRepos = nextRepos
        }
        if workbench != incoming.workbench {
            let previousSessionsById = workbenchSessionsById
            workbench = incoming.workbench
            workbenchSessionsById = Dictionary(
                incoming.workbench.sessions.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            if incoming.workbench.provider == nil {
                if !workbenchContextBySessionId.isEmpty {
                    workbenchContextBySessionId.removeAll()
                }
            } else {
                let validIds = Set(workbenchSessionsById.keys)
                var nextContext = workbenchContextBySessionId.filter { validIds.contains($0.key) }
                for session in incoming.workbench.sessions {
                    if let context = session.context {
                        nextContext[session.id] = context
                    } else if previousSessionsById[session.id]?.context != nil {
                        nextContext.removeValue(forKey: session.id)
                    }
                }
                if workbenchContextBySessionId != nextContext {
                    workbenchContextBySessionId = nextContext
                }
            }
        }
    }

    func upsertRexWindow(
        sessionId: String,
        sessionLabel: String,
        windowId: String,
        windowLabel: String,
        focusedBlockId: String?
    ) {
        let tabId = K9TerminalTabKind.rexTabId(sessionId: sessionId, windowId: windowId)
        closedRexTabIds.remove(tabId)
        let window = RexWindowInfo(
            windowId: windowId,
            label: windowLabel,
            focusedBlockId: focusedBlockId
        )
        if let idx = optimisticRexSessions.firstIndex(where: { $0.sessionId == sessionId }) {
            let existing = optimisticRexSessions[idx]
            let effectiveLabel = sessionLabel.isEmpty ? existing.label : sessionLabel
            let updatedWindows = existing.windowList.filter { $0.windowId != windowId } + [window]
            optimisticRexSessions[idx] = RexSessionInfo(
                sessionId: sessionId,
                label: effectiveLabel,
                activeWindowId: windowId,
                windows: updatedWindows
            )
        } else {
            optimisticRexSessions.append(
                RexSessionInfo(
                    sessionId: sessionId,
                    label: sessionLabel,
                    activeWindowId: windowId,
                    windows: [window]
                )
            )
        }
        recomputeRexSessions()
    }

    func hideClosedRexTabs(_ tabIds: Set<String>) {
        let filtered = tabIds.filter { !isRexTabTransferInFlight($0) }
        guard !filtered.isEmpty else { return }
        closedRexTabIds.formUnion(filtered)
        if !optimisticRexSessions.isEmpty {
            optimisticRexSessions = optimisticRexSessions.compactMap { session in
                let remaining = session.removingTabs(filtered)
                return remaining.windowList.isEmpty ? nil : remaining
            }
        }
        if !pendingRexWindowTransfers.isEmpty {
            pendingRexWindowTransfers = pendingRexWindowTransfers.filter { windowId, transfer in
                !filtered.contains(K9TerminalTabKind.rexTabId(sessionId: transfer.toSessionId, windowId: windowId))
            }
        }
        if !pendingRexWindowRenames.isEmpty {
            pendingRexWindowRenames = pendingRexWindowRenames.filter { key, _ in
                !filtered.contains(K9TerminalTabKind.rexTabId(sessionId: key.sessionId, windowId: key.windowId))
            }
        }
        let mutedBefore = mutedLiveRexTabIds.count
        mutedLiveRexTabIds.subtract(filtered)
        if mutedLiveRexTabIds.count != mutedBefore {
            persistLiveRexMutedTabIds()
        }
        let manualBefore = manualUnreadLiveRexTabIds.count
        let heldBefore = heldUnreadLiveRexTabIds.count
        manualUnreadLiveRexTabIds.subtract(filtered)
        heldUnreadLiveRexTabIds.subtract(filtered)
        if manualUnreadLiveRexTabIds.count != manualBefore || heldUnreadLiveRexTabIds.count != heldBefore {
            persistLiveRexUnreadTabIds()
        }
        recomputeRexSessions()
    }

    public func optimisticRenameRexWindow(sessionId: String, windowId: String, label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReset = trimmed.isEmpty
        let effectiveLabel = isReset ? Self.defaultRexWindowLabel(for: windowId) : trimmed
        applyPendingRexWindowRename(
            sessionId: sessionId,
            windowId: windowId,
            effectiveLabel: effectiveLabel,
            isResetToDefault: isReset,
            notifyMonitor: true,
            scheduleRefresh: true
        )
    }

    func applyLiveRexWindowLabel(sessionId: String, windowId: String, label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let isReset = trimmed.isEmpty || trimmed == Self.defaultRexWindowLabel(for: windowId)
        let effectiveLabel = isReset ? Self.defaultRexWindowLabel(for: windowId) : trimmed
        if let current = rexSessions
            .first(where: { $0.sessionId == sessionId })?
            .windowList
            .first(where: { $0.windowId == windowId }),
           current.label == effectiveLabel
        {
            return
        }
        applyPendingRexWindowRename(
            sessionId: sessionId,
            windowId: windowId,
            effectiveLabel: effectiveLabel,
            isResetToDefault: isReset,
            notifyMonitor: false,
            scheduleRefresh: false
        )
    }

    private func applyPendingRexWindowRename(
        sessionId: String,
        windowId: String,
        effectiveLabel: String,
        isResetToDefault: Bool,
        notifyMonitor: Bool,
        scheduleRefresh: Bool
    ) {
        pendingRexWindowRenames[RexWindowKey(sessionId: sessionId, windowId: windowId)] = PendingRexWindowRename(
            expectedLabel: effectiveLabel,
            isResetToDefault: isResetToDefault,
            expiresAt: Date().addingTimeInterval(Self.optimisticRexOverrideTTL)
        )
        if let transfer = pendingRexWindowTransfers[windowId], transfer.toSessionId == sessionId {
            let updatedWindow = RexWindowInfo(
                windowId: transfer.window.windowId,
                label: effectiveLabel,
                focusedBlockId: transfer.window.focusedBlockId
            )
            pendingRexWindowTransfers[windowId] = PendingRexWindowTransfer(
                fromSessionId: transfer.fromSessionId,
                toSessionId: transfer.toSessionId,
                window: updatedWindow,
                expiresAt: transfer.expiresAt
            )
        }
        if let idx = optimisticRexSessions.firstIndex(where: { $0.sessionId == sessionId }) {
            let existing = optimisticRexSessions[idx]
            let updatedWindows = existing.windowList.map { win in
                win.windowId == windowId
                    ? RexWindowInfo(windowId: win.windowId, label: effectiveLabel, focusedBlockId: win.focusedBlockId)
                    : win
            }
            optimisticRexSessions[idx] = RexSessionInfo(
                sessionId: existing.sessionId,
                label: existing.label,
                activeWindowId: existing.activeWindowId,
                windows: updatedWindows
            )
        }
        recomputeRexSessions()
        if notifyMonitor {
            liveRexMetadataMonitor?.applyOptimisticWindowLabel(
                sessionId: sessionId,
                windowId: windowId,
                label: effectiveLabel
            )
        }
        if scheduleRefresh {
            scheduleRexSnapshotRefresh()
        }
    }

    public func optimisticMoveRexWindow(sessionId: String, windowId: String, beforeWindowId: String?) {
        guard beforeWindowId != windowId else { return }
        guard let session = rexSessions.first(where: { $0.sessionId == sessionId }) else { return }
        var orderedIds = session.windowList.map(\.windowId)
        guard let fromIndex = orderedIds.firstIndex(of: windowId) else { return }
        orderedIds.remove(at: fromIndex)
        if let beforeWindowId, !beforeWindowId.isEmpty, let targetIndex = orderedIds.firstIndex(of: beforeWindowId) {
            orderedIds.insert(windowId, at: targetIndex)
        } else {
            orderedIds.append(windowId)
        }
        pendingRexWindowOrders[sessionId] = PendingRexWindowOrder(
            orderedWindowIds: orderedIds,
            expiresAt: Date().addingTimeInterval(Self.optimisticRexOverrideTTL)
        )
        recomputeRexSessions()
        scheduleRexSnapshotRefresh()
    }

    public func optimisticTransferRexWindow(fromSessionId: String, windowId: String, toSessionId: String) {
        guard fromSessionId != toSessionId else { return }
        let existingWindow = rexSessions
            .first(where: { $0.sessionId == fromSessionId })?
            .windowList
            .first(where: { $0.windowId == windowId })
            ?? RexWindowInfo(
                windowId: windowId,
                label: Self.defaultRexWindowLabel(for: windowId),
                focusedBlockId: nil
            )
        let oldTabId = K9TerminalTabKind.rexTabId(sessionId: fromSessionId, windowId: windowId)
        let newTabId = K9TerminalTabKind.rexTabId(sessionId: toSessionId, windowId: windowId)
        closedRexTabIds.remove(newTabId)

        let oldRenameKey = RexWindowKey(sessionId: fromSessionId, windowId: windowId)
        if let pendingRename = pendingRexWindowRenames.removeValue(forKey: oldRenameKey) {
            pendingRexWindowRenames[RexWindowKey(sessionId: toSessionId, windowId: windowId)] = pendingRename
        }
        if let sourceOrder = pendingRexWindowOrders[fromSessionId] {
            let filtered = sourceOrder.orderedWindowIds.filter { $0 != windowId }
            pendingRexWindowOrders[fromSessionId] = PendingRexWindowOrder(
                orderedWindowIds: filtered,
                expiresAt: sourceOrder.expiresAt
            )
        }
        if let destOrder = pendingRexWindowOrders[toSessionId] {
            var nextIds = destOrder.orderedWindowIds.filter { $0 != windowId }
            nextIds.append(windowId)
            pendingRexWindowOrders[toSessionId] = PendingRexWindowOrder(
                orderedWindowIds: nextIds,
                expiresAt: destOrder.expiresAt
            )
        }
        if !optimisticRexSessions.isEmpty {
            optimisticRexSessions = optimisticRexSessions.compactMap { session in
                guard session.sessionId == fromSessionId else { return session }
                let remaining = session.removingTabs([oldTabId])
                return remaining.windowList.isEmpty ? nil : remaining
            }
        }
        pendingRexWindowTransfers[windowId] = PendingRexWindowTransfer(
            fromSessionId: fromSessionId,
            toSessionId: toSessionId,
            window: existingWindow,
            expiresAt: Date().addingTimeInterval(Self.optimisticRexOverrideTTL)
        )
        recomputeRexSessions()
        liveRexMetadataMonitor?.migrateTabState(from: oldTabId, to: newTabId)
        liveRexMetadataMonitor?.syncSessions(rexSessions)
        scheduleRexSnapshotRefresh()
    }

    public func beginRexWindowTransfer(fromSessionId: String, windowId: String) {
        inFlightRexWindowTransfers.insert(RexWindowKey(sessionId: fromSessionId, windowId: windowId))
    }

    public func endRexWindowTransfer(fromSessionId: String, windowId: String) {
        inFlightRexWindowTransfers.remove(RexWindowKey(sessionId: fromSessionId, windowId: windowId))
    }

    public func isRexWindowTransferInFlight(fromSessionId: String, windowId: String) -> Bool {
        inFlightRexWindowTransfers.contains(RexWindowKey(sessionId: fromSessionId, windowId: windowId))
    }

    private func isRexTabTransferInFlight(_ tabId: String) -> Bool {
        inFlightRexWindowTransfers.contains { key in
            K9TerminalTabKind.rexTabId(sessionId: key.sessionId, windowId: key.windowId) == tabId
        }
    }

    private static func defaultRexWindowLabel(for windowId: String) -> String {
        "Window \(String(windowId.suffix(8)))"
    }

    private func scheduleRexSnapshotRefresh() {
        rexSnapshotRefreshTask?.cancel()
        rexSnapshotRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await self?.refreshSnapshot()
        }
    }

    private func prunePendingRexMutations(against incoming: [RexSessionInfo]) {
        let now = Date()
        if !pendingRexWindowTransfers.isEmpty {
            let sessionsById = Dictionary(incoming.map { ($0.sessionId, $0) }, uniquingKeysWith: { first, _ in first })
            pendingRexWindowTransfers = pendingRexWindowTransfers.filter { windowId, transfer in
                guard now < transfer.expiresAt else { return false }
                let inFrom = sessionsById[transfer.fromSessionId]?.windowList.contains(where: { $0.windowId == windowId }) == true
                let inTo = sessionsById[transfer.toSessionId]?.windowList.contains(where: { $0.windowId == windowId }) == true
                if inTo && !inFrom {
                    return false
                }
                return true
            }
        }
        if !pendingRexWindowRenames.isEmpty {
            let sessionsById = Dictionary(incoming.map { ($0.sessionId, $0) }, uniquingKeysWith: { first, _ in first })
            pendingRexWindowRenames = pendingRexWindowRenames.filter { key, pending in
                guard now < pending.expiresAt else { return false }
                guard let window = sessionsById[key.sessionId]?.windowList.first(where: { $0.windowId == key.windowId }) else {
                    return true
                }
                if pending.isResetToDefault {
                    return !(window.label.isEmpty || window.label == Self.defaultRexWindowLabel(for: key.windowId))
                }
                return window.label != pending.expectedLabel
            }
        }
        if !pendingRexWindowOrders.isEmpty {
            let sessionsById = Dictionary(incoming.map { ($0.sessionId, $0) }, uniquingKeysWith: { first, _ in first })
            pendingRexWindowOrders = pendingRexWindowOrders.filter { sessionId, pending in
                guard now < pending.expiresAt else { return false }
                guard let session = sessionsById[sessionId] else { return false }
                let incomingIds = session.windowList.map(\.windowId)
                let incomingSet = Set(incomingIds)
                let pendingSet = Set(pending.orderedWindowIds)
                let expectedCommon = pending.orderedWindowIds.filter { incomingSet.contains($0) }
                let actualCommon = incomingIds.filter { pendingSet.contains($0) }
                return expectedCommon != actualCommon
            }
        }
    }

    private func recomputeRexSessions() {
        var merged = snapshotRexSessions
        for opt in optimisticRexSessions {
            if let idx = merged.firstIndex(where: { $0.sessionId == opt.sessionId }) {
                merged[idx] = merged[idx].mergingWindows(opt.windowList, activeWindowId: opt.activeWindowId)
            } else {
                merged.append(opt)
            }
        }
        if !pendingRexWindowTransfers.isEmpty {
            for (windowId, transfer) in pendingRexWindowTransfers {
                if let fromIdx = merged.firstIndex(where: { $0.sessionId == transfer.fromSessionId }) {
                    let fromSession = merged[fromIdx]
                    let remaining = fromSession.windowList.filter { $0.windowId != windowId }
                    merged[fromIdx] = RexSessionInfo(
                        sessionId: fromSession.sessionId,
                        label: fromSession.label,
                        activeWindowId: fromSession.activeWindowId == windowId ? remaining.first?.windowId : fromSession.activeWindowId,
                        windows: remaining
                    )
                }
                if let toIdx = merged.firstIndex(where: { $0.sessionId == transfer.toSessionId }) {
                    merged[toIdx] = merged[toIdx].mergingWindows([transfer.window])
                }
            }
        }
        var next = closedRexTabIds.isEmpty ? merged : merged.map { $0.removingTabs(closedRexTabIds) }
        if !pendingRexWindowRenames.isEmpty || !pendingRexWindowOrders.isEmpty {
            next = next.map { session in
                var windows = session.windowList
                if !pendingRexWindowRenames.isEmpty {
                    windows = windows.map { window in
                        let key = RexWindowKey(sessionId: session.sessionId, windowId: window.windowId)
                        guard let rename = pendingRexWindowRenames[key] else { return window }
                        return RexWindowInfo(
                            windowId: window.windowId,
                            label: rename.expectedLabel,
                            focusedBlockId: window.focusedBlockId
                        )
                    }
                }
                if let pendingOrder = pendingRexWindowOrders[session.sessionId] {
                    let byId = Dictionary(windows.map { ($0.windowId, $0) }, uniquingKeysWith: { first, _ in first })
                    var reordered: [RexWindowInfo] = []
                    reordered.reserveCapacity(windows.count)
                    var seen: Set<String> = []
                    for wid in pendingOrder.orderedWindowIds {
                        if let window = byId[wid], seen.insert(wid).inserted {
                            reordered.append(window)
                        }
                    }
                    for window in windows where seen.insert(window.windowId).inserted {
                        reordered.append(window)
                    }
                    windows = reordered
                }
                return RexSessionInfo(
                    sessionId: session.sessionId,
                    label: session.label,
                    activeWindowId: session.activeWindowId,
                    windows: windows
                )
            }
        }
        guard rexSessions != next else { return }
        rexSessions = next
        rexSessionsVersion += 1
        let k9Windows = next
            .filter { $0.label == "k9" }
            .reduce(0) { $0 + $1.windowList.count }
        if k9RexWindowCount != k9Windows {
            k9RexWindowCount = k9Windows
        }
    }

    private func refreshVisibleTaskArtifactsIfNeeded() {
        let target: TaskRecord?
        if selectedTab == .workbench {
            target = selectedWorkbenchTaskId.flatMap(task(for:))
        } else if selectedTab.showsTaskList {
            target = selectedTask
        } else {
            target = nil
        }
        guard let target else { return }
        reloadArtifacts(for: target.id, force: false)
    }

    private func recomputeScopedLists() {
        let multiple = allRepos.count > 1
        let multipleChanged = hasMultipleRepos != multiple
        if multipleChanged {
            hasMultipleRepos = multiple
        }
        let unscoped = projectScopeId == nil && repoFilterKey == nil
        let scopedTasks = unscoped ? allTasks : allTasks.filter(isInScope)
        var tasksChanged = false
        if tasks != scopedTasks {
            tasks = scopedTasks
            scopedTasksById = unscoped
                ? tasksById
                : Dictionary(scopedTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            rebuildTaskIndexes(for: scopedTasks)
            tasksChanged = true
        } else if unscoped && scopedTasksById.count != tasksById.count {
            scopedTasksById = tasksById
        }
        let scopedDrafts: [DraftRecord]
        if unscoped {
            scopedDrafts = allDrafts
        } else {
            scopedDrafts = allDrafts.filter { scopedTasksById[$0.taskId] != nil }
        }
        var draftsChanged = false
        if drafts != scopedDrafts {
            drafts = scopedDrafts
            rebuildDraftIndexes(for: scopedDrafts)
            draftsChanged = true
        }
        if tasksChanged || multipleChanged {
            recomputeFilteredLists()
        }
        if tasksChanged || draftsChanged || multipleChanged {
            recomputeOverviewItems()
        }
    }

    private func storedScopeId() -> String? {
        let map = UserDefaults.standard.dictionary(forKey: Self.scopeDefaultsKey) as? [String: String]
        guard let id = map?[client.k9HomeURL.path], !id.isEmpty else { return nil }
        return id
    }

    private func storeScopeId(_ id: String?) {
        var map = (UserDefaults.standard.dictionary(forKey: Self.scopeDefaultsKey) as? [String: String]) ?? [:]
        map[client.k9HomeURL.path] = id ?? ""
        UserDefaults.standard.set(map, forKey: Self.scopeDefaultsKey)
    }

    private func validateScope(against incoming: ServerSnapshot) {
        guard let projects = incoming.projects else {
            if projectScopeId != nil {
                projectScopeId = nil
            }
            if repoFilterKey != nil {
                repoFilterKey = nil
            }
            return
        }
        var scope = projectScopeId
        if !didRestoreScope {
            didRestoreScope = true
            scope = storedScopeId()
        }
        if let id = scope, projects.count < 2 || !projects.contains(where: { $0.id == id }) {
            if projects.count >= 2 {
                noticeMessage = String(localized: "The selected project is no longer configured. Showing all projects.")
            }
            scope = nil
            storeScopeId(nil)
        }
        if projectScopeId != scope {
            projectScopeId = scope
        }
        let repos = projects.first { $0.id == scope }?.repos ?? projects.flatMap(\.repos)
        if let key = repoFilterKey, repos.count < 2 || !repos.contains(where: { $0.key == key }) {
            repoFilterKey = nil
        }
    }

    private func ensureValidSelection() {
        if !isTabVisible(selectedTab) {
            selectedTab = .local
            return
        }
        switch selectedTab {
        case .prs:
            keepTaskSelection(within: filteredPRTasks)
        case .issues:
            keepTaskSelection(within: filteredIssueTasks)
        case .evaluations:
            keepTaskSelection(within: filteredEvaluationTasks)
        case .local:
            keepTaskSelection(within: filteredLocalTasks)
        case .overview:
            let all = overviewItems
            if advanceTurnIfHandled(all) {
                return
            }
            if let current = all.first(where: { isSelected($0) }) {
                overviewOwner = current.group.owner
                return
            }
            if let first = visibleOverviewItems(all).first {
                applyOverviewSelection(first)
            } else {
                selectedTaskId = nil
            }
        case .workbench:
            clearWorkbenchSelectionIfOutOfScope()
            if let taskId = selectedWorkbenchTaskId, task(for: taskId) == nil {
                selectedWorkbenchTaskId = nil
            }
        case .comments, .liveRex, .runtime, .settings:
            break
        }
    }

    private func keepTaskSelection(within list: [TaskRecord]) {
        if let current = selectedTaskId, list.contains(where: { $0.id == current }) {
            return
        }
        selectedTaskId = list.first?.id
    }

    private func handleSelectedTaskChanged() {
        refreshTaskDebounceTask?.cancel()
        refreshTaskDebounceTask = nil
        artifactPrefetchTask?.cancel()
        artifactPrefetchTask = nil
        worktreeDiffDebounceTask?.cancel()
        worktreeDiffDebounceTask = nil

        guard let taskId = selectedTaskId else { return }
        reloadArtifacts(for: taskId, force: false)

        refreshTaskDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, self.selectedTaskId == taskId else { return }
            await self.refreshTaskFromGitHub(taskId)
        }

        artifactPrefetchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self, self.selectedTaskId == taskId else { return }
            self.prefetchAdjacentArtifacts(around: taskId)
        }
    }

    private func currentVisibleTaskIds() -> [String] {
        switch selectedTab {
        case .overview:
            return visibleOverviewItems(overviewItems).map(\.task.id)
        case .prs:
            return filteredPRTasks.map(\.id)
        case .issues:
            return filteredIssueTasks.map(\.id)
        case .evaluations:
            return filteredEvaluationTasks.map(\.id)
        case .local:
            return filteredLocalTasks.map(\.id)
        case .comments, .workbench, .liveRex, .runtime, .settings:
            return []
        }
    }

    private func prefetchAdjacentArtifacts(around taskId: String) {
        let ids = currentVisibleTaskIds()
        guard let index = ids.firstIndex(of: taskId) else { return }
        let lower = max(0, index - 2)
        let upper = min(ids.count - 1, index + 2)
        var neighbors: [String] = []
        for idx in lower...upper where idx != index {
            neighbors.append(ids[idx])
        }
        prefetchArtifacts(for: neighbors)
    }

    private func prefetchArtifacts(for taskIds: [String]) {
        for taskId in taskIds where artifactsByTaskId[taskId] == nil {
            reloadArtifacts(for: taskId, force: false, scheduleDiff: false)
        }
    }

    private nonisolated static func loadArtifactsFromDisk(
        taskId: String,
        task: TaskRecord?,
        runsDirectoryURL: URL,
        existingRunResult: RunResult?,
        diffSummary: WorktreeDiffSummary?
    ) -> TaskArtifacts {
        let fm = FileManager.default
        let runDir = runsDirectoryURL.appendingPathComponent(taskId, isDirectory: true)
        let resultURL = runDir.appendingPathComponent("result.json")
        let reportFileURL = runDir.appendingPathComponent("index.html")
        let decoder = JSONDecoder()

        var parsedResult: RunResult? = (try? Data(contentsOf: resultURL)).flatMap {
            try? decoder.decode(RunResult.self, from: $0)
        }
        if parsedResult == nil, let task, task.isFeatureEval {
            parsedResult = latestPriorRunResult(in: runDir)
            if parsedResult == nil,
               task.status == .running
                || task.status == .queued
                || task.evalStageEnum == .testing
                || task.evalStageEnum == .implementing {
                parsedResult = existingRunResult
            }
        }

        let manifest: ScreenshotManifest? = (try? Data(contentsOf: runDir.appendingPathComponent(screenshotManifestFilename)))
            .flatMap { try? decoder.decode(ScreenshotManifest.self, from: $0) }

        let screenshots: [TaskScreenshot]
        var screenshotPairs: [TaskScreenshotPair] = []
        if let manifest {
            var seenPaths = Set<String>()
            screenshots = manifest.screenshots.compactMap { shot in
                guard let path = normalizedRunRelativePath(shot.path),
                      !seenPaths.contains(path) else {
                    return nil
                }
                let url = path.split(separator: "/").reduce(runDir) { $0.appendingPathComponent(String($1)) }
                guard fm.fileExists(atPath: url.path) else { return nil }
                seenPaths.insert(path)
                return TaskScreenshot(
                    path: path,
                    url: url,
                    caption: nonEmptyTrimmed(shot.caption),
                    notes: nonEmptyTrimmed(shot.notes),
                    phase: shot.phase.flatMap { ScreenshotPhase(rawValue: $0) }
                )
            }
            var shotByPath: [String: TaskScreenshot] = [:]
            for shot in screenshots {
                shotByPath[shot.path] = shot
            }
            var seenPairIds = Set<String>()
            for pair in manifest.pairs {
                guard let beforePath = normalizedRunRelativePath(pair.before),
                      let afterPath = normalizedRunRelativePath(pair.after),
                      beforePath != afterPath,
                      let before = shotByPath[beforePath],
                      let after = shotByPath[afterPath] else {
                    continue
                }
                let label = nonEmptyTrimmed(pair.label).flatMap { label in
                    label == "\(before.path) -> \(after.path)" || label == "\(before.filename) -> \(after.filename)"
                        ? nil
                        : label
                }
                let resolved = TaskScreenshotPair(before: before, after: after, label: label)
                guard !seenPairIds.contains(resolved.id) else { continue }
                seenPairIds.insert(resolved.id)
                screenshotPairs.append(resolved)
            }
        } else {
            let entries = (try? fm.contentsOfDirectory(
                at: runDir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            screenshots = entries
                .filter { url in
                    let ext = url.pathExtension.lowercased()
                    guard ext == "png" || ext == "jpg" || ext == "jpeg" else { return false }
                    return (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile != false
                }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                .map { TaskScreenshot(path: $0.lastPathComponent, url: $0) }
        }

        let noVisualChange = manifest?.visualChange == false
        let resolvedReportURL: URL? = fm.fileExists(atPath: reportFileURL.path) ? reportFileURL : nil
        let decisionCard = Self.resolveDecisionCard(
            task: task,
            runResult: parsedResult,
            screenshots: screenshots,
            diffSummary: diffSummary
        )

        return TaskArtifacts(
            taskId: taskId,
            runDirectoryURL: runDir,
            runResult: parsedResult,
            screenshots: screenshots,
            screenshotChecks: manifest?.checks ?? [],
            screenshotPairs: screenshotPairs,
            noVisualChange: noVisualChange,
            visualSkipReason: noVisualChange ? nonEmptyTrimmed(manifest?.visualSkipReason) : nil,
            baselineSkipReason: nonEmptyTrimmed(manifest?.baselineSkipReason),
            missingBaseline: manifest?.missingBaseline ?? false,
            reportURL: resolvedReportURL,
            diffSummary: diffSummary,
            decisionCard: decisionCard
        )
    }

    private nonisolated static let screenshotManifestFilename = "screenshots.json"

    private nonisolated static func normalizedRunRelativePath(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { return nil }
        let parts = trimmed
            .split(separator: "/")
            .map(String.init)
            .filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.joined(separator: "/")
    }

    private nonisolated static func nonEmptyTrimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func scheduleWorktreeDiffLoadIfNeeded(for task: TaskRecord) {
        guard !K9DemoMode.isEnabled,
              let worktreePath = task.worktreePath,
              !worktreePath.isEmpty else {
            return
        }
        let baseBranch = task.effectiveBaseBranch
        let isPR = task.isPR
        let repoGitHubSync = task.repoGitHubSync
        let sig = "\(task.id)|\(worktreePath)|\(task.updatedAt)|\(task.headSha ?? "")|\(baseBranch)|\(repoGitHubSync)"
        if diffLoadingSignatures.contains(sig) {
            return
        }

        let taskId = task.id
        let headSha = task.headSha
        worktreeDiffDebounceTask?.cancel()
        let loadToken = beginDiffLoad(for: taskId)
        worktreeDiffDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self else { return }
            guard !Task.isCancelled else {
                self.endDiffLoad(for: taskId, token: loadToken, isFinished: false)
                return
            }
            let isActiveTarget = (self.selectedTab == .workbench && self.selectedWorkbenchTaskId == taskId)
                || (self.selectedTab.showsTaskList && self.selectedTaskId == taskId)
            guard isActiveTarget, !self.diffLoadingSignatures.contains(sig) else {
                self.endDiffLoad(for: taskId, token: loadToken, isFinished: false)
                return
            }
            self.diffLoadingSignatures.insert(sig)
            Task.detached(priority: .utility) { [weak self] in
                guard FileManager.default.fileExists(atPath: worktreePath) else {
                    await self?.endDiffLoad(for: taskId, token: loadToken, isFinished: true)
                    return
                }
                let summary = Self.computeWorktreeDiffSummary(
                    worktreePath: worktreePath,
                    headSha: headSha,
                    baseBranch: baseBranch,
                    isPR: isPR,
                    repoGitHubSync: repoGitHubSync
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if let summary, self.diffSummaryByTaskId[taskId] != summary {
                        self.diffSummaryByTaskId[taskId] = summary
                        if let existing = self.artifactsByTaskId[taskId] {
                            let updatedCard = Self.resolveDecisionCard(
                                task: self.task(for: taskId),
                                runResult: existing.runResult,
                                screenshots: existing.screenshots,
                                diffSummary: summary
                            )
                            let updated = existing.replacing(
                                diffSummary: summary,
                                decisionCard: updatedCard
                            )
                            if existing != updated {
                                self.artifactsByTaskId[taskId] = updated
                            }
                        }
                    }
                    self.endDiffLoad(for: taskId, token: loadToken, isFinished: true)
                }
            }
        }
    }

    private func beginDiffLoad(for taskId: String) -> Int {
        diffLoadTokenCounter += 1
        if !diffLoadedTaskIds.contains(taskId) {
            diffLoadTokensByTaskId[taskId] = diffLoadTokenCounter
        }
        return diffLoadTokenCounter
    }

    private func endDiffLoad(for taskId: String, token: Int, isFinished: Bool) {
        if isFinished {
            diffLoadedTaskIds.insert(taskId)
        }
        if diffLoadTokensByTaskId[taskId] == token {
            diffLoadTokensByTaskId.removeValue(forKey: taskId)
        }
    }

    private nonisolated static func resolveDiffBaseRef(
        in worktreePath: String,
        baseBranch: String,
        isPR: Bool,
        repoGitHubSync: Bool
    ) -> String {
        let localRef = "refs/heads/\(baseBranch)"
        let remoteRef = "refs/remotes/origin/\(baseBranch)"
        let localSha = runGit(in: worktreePath, args: ["rev-parse", "--verify", "--quiet", localRef])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let remoteSha = runGit(in: worktreePath, args: ["rev-parse", "--verify", "--quiet", remoteRef])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if isPR, repoGitHubSync, remoteSha != nil {
            return remoteRef
        }
        if let localSha, let remoteSha {
            if localSha != remoteSha,
               runGit(in: worktreePath, args: ["merge-base", "--is-ancestor", localRef, remoteRef]) != nil {
                return remoteRef
            }
            return localRef
        }
        if localSha != nil {
            return localRef
        }
        if remoteSha != nil {
            return remoteRef
        }
        return "origin/\(baseBranch)"
    }

    private nonisolated static func computeWorktreeDiffSummary(
        worktreePath: String,
        headSha: String?,
        baseBranch: String,
        isPR: Bool,
        repoGitHubSync: Bool
    ) -> WorktreeDiffSummary? {
        let diffBase = resolveDiffBaseRef(
            in: worktreePath,
            baseBranch: baseBranch,
            isPR: isPR,
            repoGitHubSync: repoGitHubSync
        )
        let numstat = runGit(in: worktreePath, args: ["diff", "--numstat", "\(diffBase)...HEAD"])
            ?? runGit(in: worktreePath, args: ["diff", "--numstat", "FETCH_HEAD...HEAD"])

        var files: [String] = []
        var insertions = 0
        var deletions = 0

        if let numstat {
            for rawLine in numstat.split(separator: "\n") {
                let parts = rawLine.split(separator: "\t", maxSplits: 2)
                guard parts.count == 3 else { continue }
                let ins = Int(parts[0]) ?? 0
                let del = Int(parts[1]) ?? 0
                let path = String(parts[2]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty {
                    insertions += ins
                    deletions += del
                    files.append(path)
                }
            }
        }

        var aheadCommits: [String] = []
        let baseRef = (headSha != nil && !(headSha?.isEmpty ?? true)) ? headSha! : diffBase
        if let logOut = runGit(
            in: worktreePath,
            args: ["log", "--oneline", "--first-parent", "\(baseRef)..HEAD"]
        ) {
            aheadCommits = logOut
                .split(separator: "\n")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        if files.isEmpty && aheadCommits.isEmpty {
            return nil
        }

        return WorktreeDiffSummary(
            fileCount: files.count,
            insertions: insertions,
            deletions: deletions,
            files: files,
            aheadCommits: aheadCommits
        )
    }

    private nonisolated static func runGit(in directory: String, args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", directory] + args
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    private nonisolated static func resolveDecisionCard(
        task: TaskRecord?,
        runResult: RunResult?,
        screenshots: [TaskScreenshot],
        diffSummary: WorktreeDiffSummary?
    ) -> DecisionCard? {
        if let explicit = runResult?.decisionCard {
            let resolvedFiles = explicit.filesChanged.isEmpty ? (diffSummary?.files ?? []) : explicit.filesChanged
            let resolvedScope = explicit.scopeSummary.isEmpty ? (diffSummary?.statLabel ?? "") : explicit.scopeSummary
            return DecisionCard(
                verdict: explicit.verdict,
                riskLevel: explicit.riskLevel,
                riskReason: explicit.riskReason,
                problemSolved: explicit.problemSolved,
                solutionSummary: explicit.solutionSummary,
                problemAndImpact: explicit.problemAndImpact,
                scopeSummary: resolvedScope,
                filesChanged: resolvedFiles,
                verifiedHighlights: explicit.verifiedHighlights,
                unverifiedGaps: explicit.unverifiedGaps,
                reviewCaveats: explicit.reviewCaveats
            )
        }

        guard let task,
              task.isFinishedForDecisionCard || (task.isFeatureEval && runResult != nil),
              task.status != .tracking else {
            return nil
        }
        if task.status == .archived && runResult == nil {
            return nil
        }
        guard runResult != nil || !(task.summary ?? "").isEmpty else {
            return nil
        }

        let needsDevice = runResult?.needsPhysicalDevice == true || task.needsDevice
        let verdict: DecisionVerdict
        if task.status == .closeRecommended
            || task.status == .securityBlocked
            || runResult?.status == "close_recommended"
            || runResult?.status == "security_blocked" {
            verdict = .close
        } else if needsDevice && (task.status == .readyToMerge || task.status == .tookOverAndFixed || task.status == .needsDevice) {
            verdict = .mergeAfterDeviceCheck
        } else if task.status == .readyToMerge || task.status == .tookOverAndFixed {
            verdict = .merge
        } else {
            verdict = .needsReview
        }

        let checks = runResult?.checks ?? []
        let nonLintFailures = checks.filter { check in
            guard !check.passed else { return false }
            let lowerName = check.name.lowercased()
            let lowerNotes = (check.notes ?? "").lowercased()
            if lowerName.contains("lint") && (lowerNotes.contains("no js/ts") || lowerNotes.contains("not installed")) {
                return false
            }
            return true
        }

        let riskLevel: DecisionRiskLevel
        if task.status == .securityBlocked
            || task.status == .failed
            || task.status == .closeRecommended
            || nonLintFailures.count >= 2 {
            riskLevel = .high
        } else if nonLintFailures.count == 1
            || task.status == .tookOverAndFixed
            || task.status == .needsDecision
            || task.status == .needsReview
            || (task.isFeatureEval && runResult?.status == "needs_review") {
            riskLevel = .medium
        } else {
            riskLevel = .low
        }

        let problemAndImpact: String
        if let summary = runResult?.summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problemAndImpact = summary
        } else if let summary = task.summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            problemAndImpact = summary
        } else {
            problemAndImpact = task.title
        }

        let scopeSummary: String
        if let diffSummary, diffSummary.fileCount > 0 {
            scopeSummary = diffSummary.statLabel
        } else if !checks.isEmpty {
            let passedCount = checks.filter(\.passed).count
            let totalText = String(checks.count)
            scopeSummary = passedCount == checks.count
                ? String(localized: "\(passedCount) checks passed")
                : String(localized: "\(String(passedCount)) of \(totalText) checks passed")
        } else {
            scopeSummary = ""
        }

        let filesChanged: [String]
        if let diffFiles = diffSummary?.files, !diffFiles.isEmpty {
            filesChanged = diffFiles
        } else {
            filesChanged = extractMentionedFiles(from: runResult?.detailsMarkdown)
        }

        var verifiedHighlights: [String] = []
        let passedChecks = checks.filter(\.passed)
        let prioritizedChecks = passedChecks.filter {
            $0.screenshot != nil
                || $0.name.lowercased().contains("e2e")
                || $0.name.lowercased().contains("simulator")
                || $0.name.lowercased().contains("suite")
        }
        let orderedChecks = prioritizedChecks + passedChecks.filter { candidate in
            !prioritizedChecks.contains(where: { $0.id == candidate.id })
        }
        for check in orderedChecks.prefix(5) {
            verifiedHighlights.append(check.name)
        }
        if verifiedHighlights.isEmpty && !screenshots.isEmpty {
            verifiedHighlights.append(
                task.isWebRepo
                    ? String(localized: "Captured \(screenshots.count) browser screenshots")
                    : String(localized: "Captured \(screenshots.count) Simulator screenshots")
            )
        }

        var unverifiedGaps: [String] = []
        for check in checks where !check.passed {
            if let notes = check.notes, !notes.isEmpty {
                let firstSentence = notes.split(separator: ".").first.map(String.init) ?? notes
                unverifiedGaps.append("\(check.name): \(firstSentence)")
            } else {
                unverifiedGaps.append(String(localized: "\(check.name) didn't pass"))
            }
        }
        if needsDevice {
            if let deviceNote = extractMarkdownLine(matching: "Physical Device Note", from: runResult?.detailsMarkdown) {
                unverifiedGaps.append(deviceNote)
            } else {
                unverifiedGaps.append(String(localized: "Not checked on a physical device yet, only in the Simulator"))
            }
        }
        if (task.kind == .pr || task.kind == .issueBug)
            && screenshots.isEmpty
            && (task.status != .needsDecision || task.isParkedForDecisionAfterRun)
            && task.status != .onHold
            && task.isIOSRepo {
            unverifiedGaps.append(String(localized: "No Simulator screenshots"))
        }

        var reviewCaveats: [String] = []
        if let observation = extractMarkdownLine(matching: "Minor", from: runResult?.detailsMarkdown) {
            reviewCaveats.append(observation)
        }
        if task.status == .tookOverAndFixed {
            if let ahead = diffSummary?.aheadCommits, !ahead.isEmpty {
                reviewCaveats.append(
                    String(localized: "\(ahead.count) local commits by the Agent, to push before the merge")
                )
            } else {
                let fixCount = runResult?.fixesAppliedByAgent?.count ?? task.fixes.count
                if fixCount > 0 {
                    reviewCaveats.append(
                        String(localized: "\(fixCount) fixes by the Agent on this branch")
                    )
                }
            }
        }

        return DecisionCard(
            verdict: verdict,
            riskLevel: riskLevel,
            problemSolved: "",
            solutionSummary: "",
            problemAndImpact: problemAndImpact,
            scopeSummary: scopeSummary,
            filesChanged: filesChanged,
            verifiedHighlights: verifiedHighlights,
            unverifiedGaps: unverifiedGaps,
            reviewCaveats: reviewCaveats
        )
    }

    private nonisolated static func extractMarkdownLine(matching keyword: String, from markdown: String?) -> String? {
        guard let markdown, !markdown.isEmpty else { return nil }
        for rawLine in markdown.split(separator: "\n") {
            let trimmed = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.localizedCaseInsensitiveContains(keyword) {
                var cleaned = trimmed
                if cleaned.hasPrefix("- ") || cleaned.hasPrefix("* ") {
                    cleaned = String(cleaned.dropFirst(2))
                }
                cleaned = cleaned.replacingOccurrences(of: "**", with: "")
                cleaned = cleaned.replacingOccurrences(of: "`", with: "")
                return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private nonisolated static func extractMentionedFiles(from markdown: String?) -> [String] {
        guard let markdown, !markdown.isEmpty else { return [] }
        let pattern = #"`([A-Za-z0-9_.\-/]+\.[A-Za-z0-9]+)`"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = markdown as NSString
        let matches = regex.matches(in: markdown, range: NSRange(location: 0, length: nsText.length))
        var seen = Set<String>()
        var files: [String] = []
        for match in matches {
            guard match.numberOfRanges >= 2 else { continue }
            let value = nsText.substring(with: match.range(at: 1))
            if (value.contains("/") || value == "CHANGELOG.md") && !seen.contains(value) {
                seen.insert(value)
                files.append(value)
            }
        }
        return Array(files.prefix(20))
    }

    private nonisolated static func latestPriorRunResult(in runDir: URL) -> RunResult? {
        let fm = FileManager.default
        var candidates: [(url: URL, mtime: TimeInterval, sortKey: String)] = []

        func appendCandidate(_ url: URL, sortKey: String) {
            guard fm.fileExists(atPath: url.path) else { return }
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
            candidates.append((url: url, mtime: mtime, sortKey: sortKey))
        }

        let priorResultURL = runDir.appendingPathComponent("result-prior.json")
        appendCandidate(priorResultURL, sortKey: "")

        let historyDir = runDir.appendingPathComponent("history", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(
            at: historyDir,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in entries {
                let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                if isDir {
                    appendCandidate(
                        entry.appendingPathComponent("result.json"),
                        sortKey: entry.lastPathComponent
                    )
                } else {
                    let lower = entry.lastPathComponent.lowercased()
                    if lower.contains("result") && lower.hasSuffix(".json") {
                        appendCandidate(entry, sortKey: entry.lastPathComponent)
                    }
                }
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.mtime != rhs.mtime {
                return lhs.mtime > rhs.mtime
            }
            return lhs.sortKey.localizedStandardCompare(rhs.sortKey) == .orderedDescending
        }

        for candidate in candidates {
            if let data = try? Data(contentsOf: candidate.url),
               let decoded = try? JSONDecoder().decode(RunResult.self, from: data) {
                return decoded
            }
        }
        return nil
    }

    private nonisolated static func artifactSignature(for task: TaskRecord, runsDirectoryURL: URL) -> String {
        let runDir = runsDirectoryURL.appendingPathComponent(task.id, isDirectory: true)
        let resultMtime = (try? runDir.appendingPathComponent("result.json").resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        let manifestValues = try? runDir
            .appendingPathComponent(screenshotManifestFilename)
            .resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let manifestMtime = manifestValues?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let manifestSize = manifestValues?.fileSize ?? -1
        return "\(task.updatedAt)|\(task.screenshotCount)|\(task.status.rawValue)|\(task.evalStage ?? "")|\(resultMtime)|\(manifestMtime)|\(manifestSize)"
    }

    private func rebuildTaskIndexes(for newTasks: [TaskRecord]) {
        var linked: [String: [TaskRecord]] = [:]
        var prCounts: [K9FilterMode: Int] = [:]
        var issueCounts: [K9FilterMode: Int] = [:]
        var evalCounts: [K9FilterMode: Int] = [:]
        var localCounts: [K9FilterMode: Int] = [:]
        var waiting = 0
        var awaiting = 0
        var unreadComments = 0
        var commentHasher = Hasher()
        var prHold = 0
        var issueHold = 0
        var localHold = 0
        var openPR = false
        var openIssue = false

        for task in newTasks {
            if let group = K9TurnGroup.of(task), group.owner == .you {
                waiting += 1
            }
            if task.status == .awaitingInput {
                awaiting += 1
            }
            if task.hasUnreadComments {
                unreadComments += task.unreadCommentCount
            }
            if let latestCommentAt = task.latestCommentAt {
                commentHasher.combine(task.id)
                commentHasher.combine(latestCommentAt)
                commentHasher.combine(task.unreadCommentCount)
                commentHasher.combine(task.commentsReadAt)
                commentHasher.combine(task.status)
            }
            if !task.isPR, let prNumber = task.linkedPrNumber {
                linked["\(task.repoKey ?? "")#\(prNumber)", default: []].append(task)
            }
            switch task.kind {
            case .pr:
                if task.status == .onHold { prHold += 1 }
                if task.status != .archived { openPR = true }
                for mode in K9FilterMode.allCases where mode.matches(task) {
                    prCounts[mode, default: 0] += 1
                }
            case .issueBug, .issueFeature, .issueQuestion:
                if task.status == .onHold { issueHold += 1 }
                if task.status != .archived { openIssue = true }
                for mode in K9FilterMode.allCases where mode.matches(task) {
                    issueCounts[mode, default: 0] += 1
                }
            case .featureEval:
                for mode in K9FilterMode.allCases where mode.matches(task) {
                    evalCounts[mode, default: 0] += 1
                }
            case .local:
                if task.status == .onHold { localHold += 1 }
                for mode in K9FilterMode.allCases where mode.matches(task) {
                    localCounts[mode, default: 0] += 1
                }
            }
        }
        for prKey in linked.keys {
            linked[prKey]?.sort { $0.number < $1.number }
        }

        if linkedIssuesByPrKey != linked {
            linkedIssuesByPrKey = linked
        }
        if prFilterCounts != prCounts {
            prFilterCounts = prCounts
        }
        if issueFilterCounts != issueCounts {
            issueFilterCounts = issueCounts
        }
        if evaluationFilterCounts != evalCounts {
            evaluationFilterCounts = evalCounts
        }
        if localFilterCounts != localCounts {
            localFilterCounts = localCounts
        }
        if waitingOnYouCount != waiting {
            waitingOnYouCount = waiting
        }
        if awaitingInputCount != awaiting {
            awaitingInputCount = awaiting
        }
        if unreadCommentTotal != unreadComments {
            unreadCommentTotal = unreadComments
        }
        let feedSignature = commentHasher.finalize()
        if commentFeedSignature != feedSignature {
            commentFeedSignature = feedSignature
        }
        if prOnHoldCount != prHold {
            prOnHoldCount = prHold
        }
        if issueOnHoldCount != issueHold {
            issueOnHoldCount = issueHold
        }
        if localOnHoldCount != localHold {
            localOnHoldCount = localHold
        }
        if hasOpenPRTasksInScope != openPR {
            hasOpenPRTasksInScope = openPR
        }
        if hasOpenIssueTasksInScope != openIssue {
            hasOpenIssueTasksInScope = openIssue
        }
    }

    private func rebuildDraftIndexes(for newDrafts: [DraftRecord]) {
        var counts: [String: Int] = [:]
        for draft in newDrafts {
            counts[draft.taskId, default: 0] += 1
        }
        if draftCountByTaskId != counts {
            draftCountByTaskId = counts
        }
    }

    private var normalizedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func taskHaystack(_ task: TaskRecord) -> String {
        let haystack = "\(task.id) \(githubNumberSearchTerm(task)) \(task.title) \(task.author) \(task.status.rawValue) \(task.summary ?? "") \(task.archiveNote ?? "")"
        guard hasMultipleRepos else { return haystack }
        return "\(haystack) \(task.repoKey ?? "") \(task.repoSlug)"
    }

    private func githubNumberSearchTerm(_ task: TaskRecord) -> String {
        task.hasGitHubItem ? "#\(task.number)" : ""
    }

    private func repoSearchTerm(_ task: TaskRecord?) -> String {
        guard hasMultipleRepos, let repoKey = task?.repoKey else { return "" }
        return " \(repoKey)"
    }

    private func matchesSearch(_ task: TaskRecord, query: String) -> Bool {
        if query.isEmpty {
            return true
        }
        return taskHaystack(task).localizedCaseInsensitiveContains(query)
    }

    private func matchesSearch(_ haystack: String) -> Bool {
        let query = normalizedSearchQuery
        if query.isEmpty {
            return true
        }
        return haystack.localizedCaseInsensitiveContains(query)
    }
}
