import AppKit
import Foundation
import Observation
import os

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
    public private(set) var simulatorLeaseByUdid: [String: SimulatorLease] = [:]
    public private(set) var previews: [WebPreview] = []
    public private(set) var rexSessions: [RexSessionInfo] = []
    public private(set) var autonomyConfig: AutonomyConfig = .default
    public private(set) var isProjectAware: Bool = false
    public private(set) var projects: [ProjectSummary] = []
    public private(set) var allRepos: [RepoSummary] = []
    public private(set) var workbench: WorkbenchState = .empty
    public private(set) var tasks: [TaskRecord] = []
    public private(set) var drafts: [DraftRecord] = []
    public private(set) var allTasks: [TaskRecord] = []
    public private(set) var allDrafts: [DraftRecord] = []
    public private(set) var projectScopeId: String?
    public private(set) var repoFilterKey: String?
    public private(set) var hasMultipleRepos = false
    public private(set) var draftCountByTaskId: [String: Int] = [:]
    public private(set) var linkedIssuesByPrKey: [String: [TaskRecord]] = [:]
    public private(set) var prFilterCounts: [K9FilterMode: Int] = [:]
    public private(set) var issueFilterCounts: [K9FilterMode: Int] = [:]
    public private(set) var evaluationFilterCounts: [K9FilterMode: Int] = [:]
    public private(set) var localFilterCounts: [K9FilterMode: Int] = [:]
    public var connectionState: K9ConnectionState = .connecting
    public var selectedTab: K9Tab = .prs {
        didSet {
            if oldValue != selectedTab {
                settledInProgressTaskId = nil
                ensureValidSelection()
                noteNavigationChange()
                if selectedTab.showsTaskList || selectedTab == .workbench {
                    refreshVisibleTaskArtifactsIfNeeded()
                }
            }
            if selectedTab == .workbench, selectedWorkbenchTaskId == nil, let selectedWorkbenchSessionId {
                unreadWorkbenchSessionIds.remove(selectedWorkbenchSessionId)
            }
        }
    }
    public var filterMode: K9FilterMode = .active {
        didSet {
            if oldValue != filterMode {
                adjustSelectionQuietly { ensureValidSelection() }
            }
        }
    }
    public var searchQuery: String = "" {
        didSet {
            if oldValue != searchQuery {
                adjustSelectionQuietly { ensureValidSelection() }
            }
        }
    }
    public var selectedTaskId: String? {
        didSet {
            if oldValue != selectedTaskId {
                settledInProgressTaskId = nil
                userOpenedTaskId = nil
                handleSelectedTaskChanged()
                noteNavigationChange()
            }
        }
    }
    private var settledInProgressTaskId: String?
    public private(set) var userOpenedTaskId: String?
    public var selectedDraftId: Int? {
        didSet {
            if oldValue != selectedDraftId {
                noteNavigationChange()
                if let draft = selectedDraft {
                    if selectedTaskId != draft.taskId {
                        selectedTaskId = draft.taskId
                    } else {
                        reloadArtifacts(for: draft.taskId)
                    }
                }
            }
        }
    }
    public var noticeMessage: String?
    public var outdatedServer: K9OutdatedServer?
    public var errorMessage: String?
    public var isSidebarCollapsed: Bool = false
    public private(set) var navigationBackStack: [K9NavigationLocation] = []
    public private(set) var navigationForwardStack: [K9NavigationLocation] = []
    private var committedNavigationLocation: K9NavigationLocation?
    private var isNavigationCommitScheduled = false
    private var isAdjustingSelectionQuietly = false
    private static let navigationHistoryLimit = 50
    public var activeSimulatorUdid: String? = nil
    public var activePreviewTaskId: String? = nil
    public var searchFocusRequestId: Int = 0
    public var isPerformingAction: Bool = false
    public var activeActionLabel: String?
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
            if selectedWorkbenchTaskId == nil, let selectedWorkbenchSessionId {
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
            if let selectedWorkbenchTaskId {
                reloadArtifacts(for: selectedWorkbenchTaskId)
            } else if selectedTab == .workbench, let selectedWorkbenchSessionId {
                unreadWorkbenchSessionIds.remove(selectedWorkbenchSessionId)
            }
            noteNavigationChange()
        }
    }
    public var showsArchivedWorkbenchSessions = false {
        didSet {
            if oldValue != showsArchivedWorkbenchSessions {
                selectedWorkbenchSessionId = visibleWorkbenchSessions.first?.id
            }
        }
    }
    public private(set) var workbenchMessagesBySessionId: [String: [WorkbenchMessage]] = [:]
    public private(set) var workbenchStreamsBySessionId: [String: WorkbenchLiveStream] = [:]
    public private(set) var unreadWorkbenchSessionIds: Set<String> = []
    public var renamingWorkbenchSessionId: String?
    public var workbenchDrafts: [String: WorkbenchDraft] = [:]
    public private(set) var queuedWorkbenchMessages: [String: WorkbenchOutgoing] = [:]
    public private(set) var pendingWorkbenchMessage: String?
    public private(set) var pendingWorkbenchImages: [WorkbenchMessageImage] = []
    private var workbenchLoadedRevisions: [String: String] = [:]
    private var workbenchLoadingIds: Set<String> = []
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
    public private(set) var isRunningReflect: Bool = false
    public var decisionLogByTaskId: [String: [DecisionLogEntry]] = [:]
    public var taskApiUsageByTaskId: [String: TaskApiUsage] = [:]
    public private(set) var taskCommentsByTaskId: [String: TaskCommentsResponse] = [:]
    private var commentsReadRequests: [String: String] = [:]
    public var taskConversationByTaskId: [String: [FollowupMessage]] = [:]
    public var followupTranscriptsByMessageId: [String: FollowupTranscript] = [:]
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
    public var followupDraftOpenInRex: [String: Bool] = [:]
    public var diskAuditReport: DiskAuditReport?
    public var lastDiskCleanupResult: DiskCleanupResult?
    public var reflectReport: ReflectReport?
    public var settings: SettingsPayload?
    public var isLoadingSettings: Bool = false
    public var settingsLoadError: String?
    public var editingDocumentProject: ProjectSummary?
    public var setupGuidePresented = false
    public var setupGuideStep: SetupGuideStep = .welcome
    public let projectDraftCenter = ProjectDraftCenter()
    public let setupCenter: K9SetupCenter
    public var liveLogs: [String] = []
    public var artifactsByTaskId: [String: TaskArtifacts] = [:]

    public let client: K9SocketClient
    public let terminalManager = K9TerminalManager()

    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var didRestartOutdatedServer = false
    @ObservationIgnored private var restartedForOutdatedServer = false
    @ObservationIgnored private var settingsMutationGeneration = 0
    @ObservationIgnored private var needsSettingsReload = false
    @ObservationIgnored private var isRefreshingSettings = false
    @ObservationIgnored private var settingsLoadTask: Task<Void, Never>?
    @ObservationIgnored private var lastLoadedSignatureByTaskId: [String: String] = [:]
    @ObservationIgnored private var artifactReloadGenerationByTaskId: [String: Int] = [:]
    @ObservationIgnored private var diffSummaryByTaskId: [String: WorktreeDiffSummary] = [:]
    @ObservationIgnored private var diffLoadingSignatures: Set<String> = []
    @ObservationIgnored private var followupDraftPersistTask: Task<Void, Never>?
    @ObservationIgnored private var didRestoreScope = false

    private static let logger = Logger(subsystem: "dev.bybee.k9", category: "server")
    private static let followupDraftTextsDefaultsKey = "k9.followup.draftTexts.v1"
    private static let followupDraftEnginesDefaultsKey = "k9.followup.draftEngines.v1"
    private static let scopeDefaultsKey = "k9.projectScope.v1"

    public init(client: K9SocketClient = K9SocketClient()) {
        self.client = client
        self.setupCenter = K9SetupCenter(homePath: client.k9HomeURL.path)
        guard !K9DemoMode.isEnabled else { return }
        if let savedTexts = UserDefaults.standard.dictionary(forKey: Self.followupDraftTextsDefaultsKey) as? [String: String] {
            self.followupDraftTexts = savedTexts.filter { !$0.value.isEmpty }
        }
        if let savedEngines = UserDefaults.standard.dictionary(forKey: Self.followupDraftEnginesDefaultsKey) as? [String: String] {
            self.followupDraftEngine = savedEngines.filter { !$0.value.isEmpty }
        }
    }

    private func scheduleFollowupDraftPersistence() {
        guard !K9DemoMode.isEnabled else { return }
        followupDraftPersistTask?.cancel()
        let textsToSave = followupDraftTexts.filter { !$0.value.isEmpty }
        let enginesToSave = followupDraftEngine.filter { !$0.value.isEmpty }
        followupDraftPersistTask = Task { [textsToSave, enginesToSave] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            UserDefaults.standard.set(textsToSave, forKey: Self.followupDraftTextsDefaultsKey)
            UserDefaults.standard.set(enginesToSave, forKey: Self.followupDraftEnginesDefaultsKey)
        }
    }

    public func clearFollowupDraft(for taskId: String) {
        followupDraftTexts.removeValue(forKey: taskId)
        followupDraftAttachments.removeValue(forKey: taskId)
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
            let runId = Self.parseHistoryRunFolder(name).runId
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

    private nonisolated static func parseHistoryRunFolder(_ folderName: String) -> (runId: Int?, runKind: String?) {
        guard let dashIdx = folderName.firstIndex(of: "-") else {
            return (Int(folderName), nil)
        }
        let prefix = String(folderName[..<dashIdx])
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber), let runId = Int(prefix) else {
            return (nil, nil)
        }
        let suffix = String(folderName[folderName.index(after: dashIdx)...]).lowercased()
        return (runId, suffix.isEmpty ? nil : suffix)
    }

    private nonisolated static func isBeforeScreenshotFilename(_ filename: String) -> Bool {
        let lower = filename.lowercased()
        return lower.hasPrefix("before-")
            || lower.hasPrefix("before_")
            || lower.hasPrefix("repro-")
            || lower.hasPrefix("repro_")
    }

    public var showsProjectSwitcher: Bool { projects.count >= 2 }
    public var scopeProject: ProjectSummary? { projects.first { $0.id == projectScopeId } }
    public var scopeRepos: [RepoSummary] { scopeProject?.repos ?? allRepos }
    public var hasIOSRepo: Bool { allRepos.contains(where: \.isIOS) }

    public var scopeHasIOSRepo: Bool { scopeHasRepo(where: \.isIOS) }
    public var scopeHasWebRepo: Bool { scopeHasRepo(where: \.isWeb) }
    public var scopeHasGitHubRepo: Bool { !isProjectAware || scopeHasRepo(where: \.githubSync) }
    public var anyRepoHasGitHubSync: Bool { !isProjectAware || allRepos.contains(where: \.githubSync) }
    public var hasOpenPRTasksInScope: Bool { tasks.contains { $0.kind == .pr && $0.status != .archived } }
    public var hasOpenIssueTasksInScope: Bool { tasks.contains { $0.isIssue && $0.status != .archived } }

    public func isTabVisible(_ tab: K9Tab) -> Bool {
        switch tab {
        case .prs:
            return scopeHasGitHubRepo || hasOpenPRTasksInScope
        case .issues:
            return scopeHasGitHubRepo || hasOpenIssueTasksInScope
        case .inbox:
            return scopeHasGitHubRepo || inboxCount > 0
        case .workbench, .inProgress, .evaluations, .local, .liveRex, .runtime, .settings:
            return true
        }
    }

    private func scopeHasRepo(where matches: (RepoSummary) -> Bool) -> Bool {
        if let repoFilterKey {
            return allRepos.first { $0.key == repoFilterKey }.map(matches) ?? false
        }
        return scopeRepos.contains(where: matches)
    }

    public var scopedPreviews: [WebPreview] {
        previews.filter { preview in
            task(for: preview.taskId).map { isInScope($0) && $0.status != .archived } ?? false
        }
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
            return String(localized: "No repository")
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

    public var filteredPRTasks: [TaskRecord] {
        let query = normalizedSearchQuery
        let matching = tasks
            .filter { task in
                task.kind == .pr
                    && filterMode.matches(task)
                    && matchesSearch(task, query: query)
            }
        return sortedForFilterMode(matching, by: Self.newestFirstOrder)
    }

    public var filteredIssueTasks: [TaskRecord] {
        let query = normalizedSearchQuery
        let matching = tasks
            .filter { task in
                task.isIssue
                    && filterMode.matches(task)
                    && matchesSearch(task, query: query)
            }
        return sortedForFilterMode(matching, by: Self.newestFirstOrder)
    }

    public var filteredEvaluationTasks: [TaskRecord] {
        let query = normalizedSearchQuery
        let matching = tasks
            .filter { task in
                task.isFeatureEval
                    && filterMode.matches(task)
                    && matchesSearch(task, query: query)
            }
        return sortedForFilterMode(matching, by: Self.stableEvaluationOrder)
    }

    public var filteredLocalTasks: [TaskRecord] {
        let query = normalizedSearchQuery
        let matching = tasks
            .filter { task in
                task.isLocal
                    && filterMode.matches(task)
                    && matchesSearch(task, query: query)
            }
        return sortedForFilterMode(matching, by: Self.stableTaskOrder)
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

    public var inProgressTasks: [TaskRecord] {
        let query = normalizedSearchQuery
        return tasks
            .filter { task in
                (K9FilterMode.running.matches(task)
                    || (task.id == settledInProgressTaskId && task.status != .archived))
                    && matchesSearch(task, query: query)
            }
            .sorted(by: Self.stableTaskOrder)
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
        case .workbench, .inProgress, .inbox, .liveRex, .runtime, .settings:
            return 0
        }
    }

    public var visibleWorkbenchSessions: [WorkbenchSessionSummary] {
        workbench.sessions.filter { $0.isArchived == showsArchivedWorkbenchSessions && isWorkbenchSessionInScope($0) }
    }

    public func workbenchSessionCount(archived: Bool) -> Int {
        workbench.sessions.filter { $0.isArchived == archived && isWorkbenchSessionInScope($0) }.count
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
        return workbench.sessions.first { $0.id == selectedWorkbenchSessionId }
    }

    public var selectedWorkbenchMessages: [WorkbenchMessage]? {
        selectedWorkbenchSessionId.flatMap { workbenchMessagesBySessionId[$0] }
    }

    public var selectedWorkbenchStream: WorkbenchLiveStream? {
        selectedWorkbenchSessionId.flatMap { workbenchStreamsBySessionId[$0] }
    }

    public var inProgressCount: Int {
        tasks.filter { K9FilterMode.running.matches($0) }.count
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

    public var inboxItems: [K9InboxItem] {
        var result: [K9InboxItem] = []
        let lookup = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        let decisionTasks = tasks
            .filter { $0.status == .needsDecision }
            .sorted { lhs, rhs in
                if lhs.number != rhs.number {
                    return lhs.number > rhs.number
                }
                return lhs.id < rhs.id
            }
        for task in decisionTasks {
            let haystack = "\(task.id) \(githubNumberSearchTerm(task)) \(task.title) \(task.author) \(task.summary ?? "")\(repoSearchTerm(task))"
            if matchesSearch(haystack) {
                result.append(.decision(task))
            }
        }
        let sortedDrafts = drafts.sorted { $0.id > $1.id }
        for draft in sortedDrafts {
            let relatedTask = lookup[draft.taskId]
            if relatedTask?.status == .onHold {
                continue
            }
            let haystack = "\(draft.taskId) #\(draft.targetNumber) \(draft.body) \(relatedTask?.title ?? "")\(repoSearchTerm(relatedTask))"
            if matchesSearch(haystack) {
                result.append(.draft(draft, relatedTask))
            }
        }
        return result
    }

    public var prActiveCount: Int {
        tasks.filter { $0.kind == .pr && $0.status != .archived && $0.status != .onHold }.count
    }

    public var issueActiveCount: Int {
        tasks.filter { $0.isIssue && $0.status != .archived && $0.status != .onHold }.count
    }

    public var hasUnreadPRComments: Bool {
        tasks.contains { $0.kind == .pr && $0.hasUnreadComments }
    }

    public var hasUnreadIssueComments: Bool {
        tasks.contains { $0.isIssue && $0.hasUnreadComments }
    }

    public var evaluationActiveCount: Int {
        tasks.filter { $0.isFeatureEval && $0.status != .archived && $0.status != .onHold }.count
    }

    public var evaluationPendingReviewCount: Int {
        tasks.filter { $0.isFeatureEval && ($0.status == .needsReview || $0.status == .needsDecision) }.count
    }

    public var localActiveCount: Int {
        tasks.filter { $0.isLocal && $0.status != .archived && $0.status != .onHold }.count
    }

    public var prOnHoldCount: Int {
        tasks.filter { $0.kind == .pr && $0.status == .onHold }.count
    }

    public var issueOnHoldCount: Int {
        tasks.filter { $0.isIssue && $0.status == .onHold }.count
    }

    public var localOnHoldCount: Int {
        tasks.filter { $0.isLocal && $0.status == .onHold }.count
    }

    public var decisionCount: Int {
        tasks.filter { $0.status == .needsDecision }.count
    }

    public var pendingDraftCount: Int {
        let onHoldIds = Set(tasks.filter { $0.status == .onHold }.map(\.id))
        return drafts.filter { !onHoldIds.contains($0.taskId) }.count
    }

    public var inboxCount: Int {
        decisionCount + pendingDraftCount
    }

    public var runningCount: Int {
        allTasks.filter { $0.status == .running || $0.status == .awaitingInput }.count
    }

    public var allAwaitingInputCount: Int {
        allTasks.filter { $0.status == .awaitingInput }.count
    }

    public var awaitingInputCount: Int {
        tasks.filter { $0.status == .awaitingInput }.count
    }

    public var busySimulatorCount: Int {
        simulators.filter(\.isBusy).count
    }

    public var selectedDraft: DraftRecord? {
        guard let selectedDraftId else { return nil }
        return drafts.first { $0.id == selectedDraftId }
    }

    public var selectedTask: TaskRecord? {
        if let selectedTaskId, let found = tasks.first(where: { $0.id == selectedTaskId }) {
            return found
        }
        if let draft = selectedDraft {
            return tasks.first { $0.id == draft.taskId }
        }
        return nil
    }

    public var inspectorSelection: K9InspectorSelection? {
        if selectedTab == .inbox, let draft = selectedDraft {
            return .draft(draft, tasks.first { $0.id == draft.taskId })
        }
        if let task = selectedTask {
            return .task(task)
        }
        if let draft = selectedDraft {
            return .draft(draft, tasks.first { $0.id == draft.taskId })
        }
        return nil
    }

    public var selectedTaskArtifacts: TaskArtifacts? {
        guard let taskId = selectedTask?.id else { return nil }
        return artifacts(for: taskId)
    }

    public func task(for id: String) -> TaskRecord? {
        allTasks.first { $0.id == id }
    }

    public func drafts(for taskId: String) -> [DraftRecord] {
        drafts.filter { $0.taskId == taskId }
    }

    public func pendingDraftCount(for taskId: String) -> Int {
        draftCountByTaskId[taskId] ?? 0
    }

    public func simulator(for udid: String?) -> SimulatorLease? {
        guard let udid, !udid.isEmpty else { return nil }
        return simulators.first { $0.udid == udid }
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

    public func fetchTaskConversation(for taskId: String) async {
        guard connectionState.isConnected else { return }
        var messages: [FollowupMessage]?
        do {
            let response = try await client.send(
                action: .getTaskConversation,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0
            )
            if response.ok == true {
                messages = response.data?["messages"]?.decoded(as: [FollowupMessage].self)
            }
        } catch {}
        if let messages {
            if taskConversationByTaskId[taskId] != messages {
                taskConversationByTaskId[taskId] = messages
            }
        } else if taskConversationByTaskId[taskId] == nil {
            taskConversationByTaskId[taskId] = []
        }
    }

    public func fetchFollowupTranscript(taskId: String, messageId: String) async {
        guard connectionState.isConnected else { return }
        do {
            let response = try await client.send(
                action: .getFollowupTranscript,
                payload: ["task_id": .string(taskId), "message_id": .string(messageId)],
                timeoutSeconds: 15.0
            )
            if response.ok == true,
               let transcript = response.data?.decoded(as: FollowupTranscript.self),
               followupTranscriptsByMessageId[messageId] != transcript
            {
                followupTranscriptsByMessageId[messageId] = transcript
            }
        } catch {}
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
                self.noticeMessage = String(localized: "Starting K9 server...")
                do {
                    try await self.client.startServer()
                } catch {
                    self.connectionState = .serverStopped
                    self.errorMessage = error.localizedDescription
                }
            }
            self.client.startSubscription { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.handleStreamEvent(event)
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
            errorMessage = error.localizedDescription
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
        let k9Windows = rexSessions
            .filter { $0.label == "k9" }
            .reduce(0) { $0 + $1.windowList.count }
        return k9Windows + terminalManager.localTabs.count
    }

    public func stop() {
        terminalManager.shutdownAll()
        client.stopSubscription()
        hasStarted = false
    }

    public func selectTab(_ tab: K9Tab) {
        selectedTab = tab
    }

    public func selectTask(_ taskId: String?) {
        selectedDraftId = nil
        selectedTaskId = taskId
        userOpenedTaskId = taskId
    }

    public func selectDraft(_ draftId: Int?) {
        selectedDraftId = draftId
    }

    public func selectInboxItem(_ item: K9InboxItem) {
        applyInboxSelection(item)
        let taskId: String
        switch item {
        case .decision(let task):
            taskId = task.id
        case .draft(let draft, _):
            taskId = draft.taskId
        }
        if selectedTaskId == taskId {
            userOpenedTaskId = taskId
        }
    }

    private func applyInboxSelection(_ item: K9InboxItem) {
        switch item {
        case .decision(let task):
            selectedDraftId = nil
            selectedTaskId = task.id
        case .draft(let draft, _):
            selectDraft(draft.id)
        }
    }

    private func applyScope(_ id: String?) {
        guard id != projectScopeId else { return }
        projectScopeId = id
        repoFilterKey = nil
        storeScopeId(id)
        recomputeScopedLists()
        clearWorkbenchSelectionIfOutOfScope()
        closeStaleSidePanels()
    }

    public func setProjectScope(_ id: String?) {
        guard id != projectScopeId else { return }
        applyScope(id)
        ensureValidSelection()
        noteNavigationChange()
    }

    public func setRepoFilter(_ key: String?) {
        guard key != repoFilterKey else { return }
        repoFilterKey = key
        recomputeScopedLists()
        closeStaleSidePanels()
        adjustSelectionQuietly { ensureValidSelection() }
    }

    private func clearWorkbenchSelectionIfOutOfScope() {
        guard let id = selectedWorkbenchSessionId,
              let session = workbench.sessions.first(where: { $0.id == id }),
              !isWorkbenchSessionInScope(session) else { return }
        selectedWorkbenchSessionId = nil
    }

    public func showTasks(forRepoKey key: String) {
        guard let repo = allRepos.first(where: { $0.key == key }) else { return }
        setProjectScope(showsProjectSwitcher ? repo.projectId : nil)
        setRepoFilter(scopeRepos.count > 1 ? key : nil)
        filterMode = .active
        selectedTab = repo.githubSync ? .prs : .local
    }

    public func toggleSidebar() {
        isSidebarCollapsed.toggle()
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
            draftId: selectedTab == .inbox ? selectedDraftId : nil,
            workbenchSessionId: selectedTab == .workbench ? selectedWorkbenchSessionId : nil,
            workbenchTaskId: selectedTab == .workbench ? selectedWorkbenchTaskId : nil,
            projectScopeId: projectScopeId
        )
    }

    private func noteNavigationChange() {
        guard !isAdjustingSelectionQuietly, !isNavigationCommitScheduled else { return }
        isNavigationCommitScheduled = true
        Task { @MainActor [weak self] in
            self?.flushNavigationCommit()
        }
    }

    private func flushNavigationCommit() {
        guard isNavigationCommitScheduled else { return }
        isNavigationCommitScheduled = false
        let current = currentNavigationLocation
        defer { committedNavigationLocation = current }
        guard let previous = committedNavigationLocation, previous != current else { return }
        navigationBackStack.append(previous)
        if navigationBackStack.count > Self.navigationHistoryLimit {
            navigationBackStack.removeFirst(navigationBackStack.count - Self.navigationHistoryLimit)
        }
        navigationForwardStack.removeAll()
    }

    private func adjustSelectionQuietly(_ body: () -> Void) {
        let wasQuiet = isAdjustingSelectionQuietly
        isAdjustingSelectionQuietly = true
        body()
        isAdjustingSelectionQuietly = wasQuiet
        if !wasQuiet, !isNavigationCommitScheduled {
            committedNavigationLocation = currentNavigationLocation
        }
    }

    private func restoreNavigation(_ location: K9NavigationLocation) {
        let keepsUnread = location.tab == .workbench
            && location.workbenchTaskId != nil
            && location.workbenchSessionId.map { unreadWorkbenchSessionIds.contains($0) } == true
        let changesScope = location.projectScopeId != projectScopeId
        adjustSelectionQuietly {
            applyScope(location.projectScopeId)
            selectedTab = location.tab
            switch location.tab {
            case .workbench:
                let session = location.workbenchSessionId.flatMap { id in
                    workbench.sessions.first { $0.id == id }
                }
                showsArchivedWorkbenchSessions = session?.isArchived ?? false
                selectedWorkbenchSessionId = location.workbenchSessionId
                selectedWorkbenchTaskId = location.workbenchTaskId
            case .inbox:
                if let draftId = location.draftId {
                    selectedDraftId = draftId
                } else {
                    selectedDraftId = nil
                    selectedTaskId = location.taskId
                }
            case .inProgress, .prs, .issues, .evaluations, .local:
                selectedDraftId = nil
                selectedTaskId = location.taskId
            case .liveRex, .runtime, .settings:
                break
            }
            if changesScope {
                ensureValidSelection()
            }
        }
        if location.tab.showsTaskList,
           let taskId = selectedTaskId,
           location.taskId == taskId || (location.draftId != nil && location.draftId == selectedDraftId)
        {
            userOpenedTaskId = taskId
        }
        if keepsUnread, let sessionId = location.workbenchSessionId, selectedWorkbenchTaskId != nil {
            unreadWorkbenchSessionIds.insert(sessionId)
        }
    }

    private func isReachable(_ location: K9NavigationLocation) -> Bool {
        if location.projectScopeId != projectScopeId {
            if let id = location.projectScopeId, !(showsProjectSwitcher && projects.contains(where: { $0.id == id })) {
                return false
            }
            if let taskId = location.taskId, !allTasks.contains(where: { $0.id == taskId }) {
                return false
            }
            if let draftId = location.draftId, !allDrafts.contains(where: { $0.id == draftId }) {
                return false
            }
            if let sessionId = location.workbenchSessionId, !workbench.sessions.contains(where: { $0.id == sessionId }) {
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
            return workbench.sessions.contains { $0.id == sessionId }
        case .inbox:
            if let draftId = location.draftId {
                return inboxItems.contains { $0.draft?.id == draftId }
            }
            guard let taskId = location.taskId else { return true }
            return inboxItems.contains { $0.draft == nil && $0.task?.id == taskId }
        case .inProgress:
            return listed(inProgressTasks)
        case .prs:
            return listed(filteredPRTasks)
        case .issues:
            return listed(filteredIssueTasks)
        case .evaluations:
            return listed(filteredEvaluationTasks)
        case .local:
            return listed(filteredLocalTasks)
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
            label: String(localized: "Starting the preview of \(task.id)..."),
            action: .previewStart,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Starting the preview of \(task.id)")
        )
        if started {
            openPreview(taskId: task.id)
        }
        return started
    }

    @discardableResult
    public func stopPreview(_ task: TaskRecord) async -> Bool {
        await performIPCAction(
            label: String(localized: "Stopping the preview of \(task.id)..."),
            action: .previewStop,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Stopped the preview of \(task.id)")
        )
    }

    public func jumpToTaskDetail(_ task: TaskRecord) {
        if !isInScope(task) {
            if projectScopeId != nil, task.repoConfigured, task.projectId != projectScopeId {
                applyScope(task.projectId)
            }
            if repoFilterKey != nil {
                repoFilterKey = nil
                recomputeScopedLists()
            }
        }
        selectedDraftId = nil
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
        selectedTaskId = task.id
        userOpenedTaskId = task.id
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
                errorMessage = error.localizedDescription
            }
            terminalManager.openLocalShell(
                title: task.rexDisplayTabLabel,
                workingDirectory: wt,
                matchedTaskId: task.id
            )
            return
        }

        noticeMessage = String(localized: "Switched to Live Rex tab")
    }

    public func openRexWindowInExternalApp(
        sessionId: String,
        windowId: String,
        label: String
    ) async {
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
                errorMessage = response.error ?? String(localized: "Rex session \"\(label)\" is no longer active")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func clearError() {
        errorMessage = nil
    }

    public func clearNotice() {
        noticeMessage = nil
    }

    public func openRuns(for taskId: String) -> [OpenRun] {
        snapshot?.openRuns.filter { $0.taskId == taskId } ?? []
    }

    public func artifacts(for taskId: String) -> TaskArtifacts {
        if let cached = artifactsByTaskId[taskId] {
            if let task = task(for: taskId) {
                scheduleWorktreeDiffLoadIfNeeded(for: task)
            }
            return cached
        }
        let taskRecord = task(for: taskId)
        let loaded = Self.loadArtifactsFromDisk(
            taskId: taskId,
            task: taskRecord,
            runsDirectoryURL: client.runsDirectoryURL,
            existingRunResult: nil,
            diffSummary: diffSummaryByTaskId[taskId]
        )
        artifactsByTaskId[taskId] = loaded
        if let taskRecord {
            scheduleWorktreeDiffLoadIfNeeded(for: taskRecord)
        }
        return loaded
    }

    public func reloadArtifacts(for taskId: String) {
        let taskRecord = task(for: taskId)
        let runsDir = client.runsDirectoryURL
        let existingRunResult = artifactsByTaskId[taskId]?.runResult
        let diffSummary = diffSummaryByTaskId[taskId]
        let generation = (artifactReloadGenerationByTaskId[taskId] ?? 0) + 1
        artifactReloadGenerationByTaskId[taskId] = generation

        Task.detached(priority: .userInitiated) { [weak self] in
            let loaded = Self.loadArtifactsFromDisk(
                taskId: taskId,
                task: taskRecord,
                runsDirectoryURL: runsDir,
                existingRunResult: existingRunResult,
                diffSummary: diffSummary
            )
            let sig = taskRecord.map { Self.artifactSignature(for: $0, runsDirectoryURL: runsDir) }
            await MainActor.run { [weak self] in
                guard let self, self.artifactReloadGenerationByTaskId[taskId] == generation else { return }
                if self.artifactsByTaskId[taskId] != loaded {
                    self.artifactsByTaskId[taskId] = loaded
                }
                if let sig {
                    self.lastLoadedSignatureByTaskId[taskId] = sig
                }
                if let resolvedTask = self.task(for: taskId) ?? taskRecord {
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
            noticeMessage = String(localized: "Enqueued \(label) in \(repoKey)")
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

        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = String(localized: "Enqueuing PR #\(numberText)...")
        defer {
            isPerformingAction = false
            activeActionLabel = nil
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
                    notice: String(localized: "Enqueued PR #\(numberText)")
                )
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.enqueuePr.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = String(localized: "Enqueuing Issue #\(numberText)...")
        defer {
            isPerformingAction = false
            activeActionLabel = nil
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
                    notice: String(localized: "Enqueued Issue #\(numberText)")
                )
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.enqueueIssue.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = String(localized: "Enqueuing local branch \(trimmedBranch)...")
        defer {
            isPerformingAction = false
            activeActionLabel = nil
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
                    notice: String(localized: "Enqueued local branch \(trimmedBranch)")
                )
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to enqueue local branch \(trimmedBranch)")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = String(localized: "Dispatching task \(trimmedTitle)...")
        defer {
            isPerformingAction = false
            activeActionLabel = nil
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
                    notice: String(localized: "Dispatched task \(trimmedTitle)")
                )
                return response.data?["task_id"]?.stringValue
                    ?? response.data?["task"]?["id"]?.stringValue
                    ?? ""
            } else {
                errorMessage = response.error ?? String(localized: "Failed to dispatch task \(trimmedTitle)")
                return nil
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        mergingLocalTaskId = taskId
        isPerformingAction = true
        activeActionLabel = String(localized: "Merging \(taskId) locally...")
        defer {
            mergingLocalTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                let messageText = response.error ?? String(localized: "Failed to merge \(taskId) locally")
                errorMessage = messageText
                return (false, messageText, nil)
            }
        } catch {
            let messageText = error.localizedDescription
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
            label: String(localized: "Dispatching \(taskId) to Rex..."),
            action: .dispatchTask,
            payload: payload,
            successNotice: String(localized: "Dispatched \(taskId) to Rex")
        )
    }

    public func rerunTask(_ taskId: String, engine: String? = nil) async {
        var payload: [String: JSONValue] = ["task_id": .string(taskId)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        await performIPCAction(
            label: String(localized: "Rerunning \(taskId)..."),
            action: .rerunTask,
            payload: payload,
            successNotice: String(localized: "Rerunning \(taskId)")
        )
    }

    public func killTask(_ taskId: String) async {
        await performIPCAction(
            label: String(localized: "Stopping Rex for \(taskId)..."),
            action: .killTask,
            payload: ["task_id": .string(taskId)],
            successNotice: String(localized: "Stopped Rex session for \(taskId)")
        )
    }

    public func skipTask(_ taskId: String) async {
        await performIPCAction(
            label: String(localized: "Skipping \(taskId)..."),
            action: .skipTask,
            payload: ["task_id": .string(taskId)],
            successNotice: String(localized: "Skipped \(taskId)")
        )
    }

    @discardableResult
    public func holdTask(_ task: TaskRecord, reason: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["reason"] = .string(reason.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return await performIPCAction(
            label: String(localized: "Putting \(task.id) on hold..."),
            action: .holdTask,
            payload: payload,
            successNotice: String(localized: "Put \(task.id) on hold")
        )
    }

    @discardableResult
    public func unholdTask(_ task: TaskRecord) async -> Bool {
        return await performIPCAction(
            label: String(localized: "Resuming \(task.id)..."),
            action: .unholdTask,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Resumed \(task.id)")
        )
    }

    @discardableResult
    public func archiveTask(_ task: TaskRecord, reason: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let reason, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["reason"] = .string(reason.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return await performIPCAction(
            label: String(localized: "Archiving \(task.id)..."),
            action: .archiveTask,
            payload: payload,
            successNotice: String(localized: "Archived \(task.id)")
        )
    }

    @discardableResult
    public func unarchiveTask(_ task: TaskRecord) async -> Bool {
        return await performIPCAction(
            label: String(localized: "Restoring \(task.id)..."),
            action: .unarchiveTask,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Restored \(task.id) from archive")
        )
    }

    public func approveDraft(_ draftId: Int, editedBody: String? = nil) async {
        let draftIdText = String(draftId)
        var payload: [String: JSONValue] = ["id": .int(draftId)]
        if let editedBody, !editedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["body"] = .string(editedBody.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        await performIPCAction(
            label: String(localized: "Publishing draft #\(draftIdText)..."),
            action: .approveDraft,
            payload: payload,
            successNotice: String(localized: "Approved and published draft #\(draftIdText)")
        )
    }

    public func approveDraft(_ draft: DraftRecord, editedBody: String? = nil) async {
        await approveDraft(draft.id, editedBody: editedBody)
    }

    public func dismissDraft(_ draftId: Int) async {
        let draftIdText = String(draftId)
        await performIPCAction(
            label: String(localized: "Dismissing draft #\(draftIdText)..."),
            action: .dismissDraft,
            payload: ["id": .int(draftId)],
            successNotice: String(localized: "Dismissed draft #\(draftIdText)")
        )
    }

    @discardableResult
    public func regenerateDraft(_ draft: DraftRecord, instruction: String? = nil) async -> Bool {
        let draftIdText = String(draft.id)
        var payload: [String: JSONValue] = ["id": .int(draft.id)]
        if let instruction, !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload["instruction"] = .string(instruction.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        errorMessage = nil
        regeneratingDraftId = draft.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Regenerating draft #\(draftIdText)...")
        defer {
            regeneratingDraftId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                await fetchTaskApiUsage(for: draft.taskId)
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.regenerateDraft.rawValue) failed")
                await fetchTaskApiUsage(for: draft.taskId)
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func refreshDecisionSummary(for task: TaskRecord) async -> Bool {
        errorMessage = nil
        refreshingSummaryTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Refreshing summary for \(task.id)...")
        defer {
            refreshingSummaryTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                await fetchTaskApiUsage(for: task.id)
                noticeMessage = String(localized: "Refreshed summary for \(task.id)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.refreshDecisionSummary.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        implementingTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Dispatching \(task.id) for fix & PR...")
        defer {
            implementingTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Dispatched \(task.id) to Rex for implementation")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.implementIssue.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        fixingCITaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Fetching failed CI logs & dispatching \(task.id)...")
        defer {
            fixingCITaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Started CI auto-fix loop for \(task.id)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.fixCi.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func cancelFixCILoop(for task: TaskRecord) async -> Bool {
        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = String(localized: "Stopping CI auto-fix for \(task.id)...")
        defer {
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Stopped CI auto-fix loop for \(task.id)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.cancelFixCi.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        creatingPRTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Creating PR from \(task.id)...")
        defer {
            creatingPRTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                    noticeMessage = String(localized: "Created PR #\(numberText) and handed off to PR queue")
                } else {
                    noticeMessage = String(localized: "Created PR and handed off to PR queue")
                }
                if let prTaskId {
                    selectedTab = .prs
                    selectTask(prTaskId)
                    reloadArtifacts(for: prTaskId)
                }
                return prTaskId
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.createPrFromIssue.rawValue) failed")
                return nil
            }
        } catch {
            errorMessage = error.localizedDescription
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
            return String(localized: "Feature Evaluation")
        }()

        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = String(localized: "Creating feature evaluation...")
        defer {
            isPerformingAction = false
            activeActionLabel = nil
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
                    notice: String(localized: "Created feature evaluation: \(label)")
                )
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.createFeatureEval.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        approvingEvaluationTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Approving \(task.id) for implementation & auto-PR...")
        defer {
            approvingEvaluationTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Approved \(task.id). Implementing and creating PR automatically.")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.approveEvaluation.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func rejectEvaluation(_ task: TaskRecord, reason: String) async -> Bool {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = String(localized: "Rejection reason cannot be empty")
            return false
        }

        errorMessage = nil
        rejectingEvaluationTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Rejecting \(task.id)...")
        defer {
            rejectingEvaluationTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Rejected and archived \(task.id)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.rejectEvaluation.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        testingEvaluationTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Starting hands-on test for \(task.id)...")
        defer {
            testingEvaluationTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Started hands-on test for \(task.id)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.testEvaluation.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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
        workbenchSessionId: String? = nil
    ) async -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanScreenshots = screenshots
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let cleanAttachments = attachments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmed.isEmpty || !cleanScreenshots.isEmpty || !cleanAttachments.isEmpty else {
            errorMessage = String(localized: "Follow-up message cannot be empty")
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

        let tabLabel = task.rexDisplayTabLabel
        errorMessage = nil
        sendingFollowupTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Sending follow-up to \(tabLabel)...")
        defer {
            sendingFollowupTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                    } else if imageCount == 1 {
                        noticeMessage = String(localized: "Queued follow-up with 1 image for \(tabLabel)")
                    } else {
                        let countText = String(imageCount)
                        noticeMessage = String(localized: "Queued follow-up with \(countText) images for \(tabLabel)")
                    }
                } else if imageCount == 0 {
                    noticeMessage = String(localized: "Sent follow-up to \(tabLabel)")
                } else if cleanAttachments.isEmpty {
                    if cleanScreenshots.count == 1 {
                        noticeMessage = String(localized: "Sent follow-up with 1 screenshot to \(tabLabel)")
                    } else {
                        let countText = String(cleanScreenshots.count)
                        noticeMessage = String(localized: "Sent follow-up with \(countText) screenshots to \(tabLabel)")
                    }
                } else if imageCount == 1 {
                    noticeMessage = String(localized: "Sent follow-up with 1 image to \(tabLabel)")
                } else {
                    let countText = String(imageCount)
                    noticeMessage = String(localized: "Sent follow-up with \(countText) images to \(tabLabel)")
                }
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.followupTask.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func workbenchDraftKey(_ sessionId: String?) -> String {
        sessionId ?? "new:\(projectScopeId ?? "all")"
    }

    public func sendWorkbenchMessage(_ outgoing: WorkbenchOutgoing, to sessionId: String?) async -> Bool {
        guard !outgoing.isEmpty, connectionState.isConnected else { return false }
        let trimmed = outgoing.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: JSONValue] = [
            "message": .string(trimmed)
        ]
        if !outgoing.images.isEmpty {
            payload["images"] = .array(outgoing.images.map { image in
                .object(["path": .string(image.path), "name": .string(image.name)])
            })
        }
        if !outgoing.taskIds.isEmpty {
            payload["task_ids"] = .array(outgoing.taskIds.map { .string($0) })
        }
        if let sessionId {
            payload["session_id"] = .string(sessionId)
        } else if let projectId = newWorkbenchProjectId(taskIds: outgoing.taskIds) {
            payload["project_id"] = .string(projectId)
        }
        let isForeground = sessionId == selectedWorkbenchSessionId
        errorMessage = nil
        if isForeground {
            isSendingWorkbenchMessage = true
            pendingWorkbenchMessage = trimmed
            pendingWorkbenchImages = outgoing.images
        }
        defer {
            if isForeground {
                isSendingWorkbenchMessage = false
                pendingWorkbenchMessage = nil
                pendingWorkbenchImages = []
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
                    let optimistic = WorkbenchMessage(
                        id: "pending-\(UUID().uuidString)",
                        role: "user",
                        text: trimmed,
                        images: outgoing.images.isEmpty ? nil : outgoing.images,
                        toolName: nil,
                        toolOk: nil,
                        taskId: nil,
                        taskIds: outgoing.taskIds.isEmpty ? nil : outgoing.taskIds,
                        taskStatus: nil,
                        detail: nil,
                        durationMs: nil,
                        code: nil,
                        createdAt: ISO8601DateFormatter().string(from: Date())
                    )
                    workbenchMessagesBySessionId[targetId, default: []].append(optimistic)
                    workbenchLoadedRevisions[targetId] = nil
                    if isForeground {
                        adjustSelectionQuietly {
                            showsArchivedWorkbenchSessions = false
                            selectedWorkbenchSessionId = targetId
                        }
                    }
                }
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                loadSelectedWorkbenchSessionIfNeeded()
                return true
            }
            errorMessage = response.error ?? String(localized: "Action \(IpcAction.workbenchSend.rawValue) failed")
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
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

    private func flushWorkbenchQueue(_ finished: Set<String>) {
        for sessionId in finished {
            guard let outgoing = queuedWorkbenchMessages.removeValue(forKey: sessionId) else { continue }
            Task { _ = await sendWorkbenchMessage(outgoing, to: sessionId) }
        }
    }

    public func stopWorkbench() async {
        guard connectionState.isConnected, let sessionId = selectedWorkbenchSessionId else { return }
        do {
            let response = try await client.send(
                action: .workbenchStop,
                payload: ["session_id": .string(sessionId)],
                timeoutSeconds: 10.0
            )
            if response.ok != true {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.workbenchStop.rawValue) failed")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func setWorkbenchSessionArchived(_ sessionId: String, archived: Bool) async {
        guard connectionState.isConnected else { return }
        let action: IpcAction = archived ? .workbenchArchive : .workbenchUnarchive
        do {
            let response = try await client.send(
                action: action,
                payload: ["session_id": .string(sessionId)],
                timeoutSeconds: 10.0
            )
            guard response.ok == true else {
                errorMessage = response.error ?? String(localized: "Action \(action.rawValue) failed")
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
            errorMessage = error.localizedDescription
        }
    }

    public func startWorkbenchConversation() {
        selectedTab = .workbench
        showsArchivedWorkbenchSessions = false
        selectedWorkbenchSessionId = nil
        selectedWorkbenchTaskId = nil
        renamingWorkbenchSessionId = nil
    }

    public func openWorkbenchSubConversation(_ taskId: String) {
        guard task(for: taskId) != nil else { return }
        renamingWorkbenchSessionId = nil
        selectedWorkbenchTaskId = taskId
    }

    public func closeWorkbenchSubConversation() {
        selectedWorkbenchTaskId = nil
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
        do {
            let response = try await client.send(
                action: .workbenchRename,
                payload: ["session_id": .string(sessionId), "title": .string(trimmed)],
                timeoutSeconds: 10.0
            )
            guard response.ok == true else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.workbenchRename.rawValue) failed")
                return
            }
            if let updated = response.snapshot {
                applySnapshot(updated)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func trackFinishedWorkbenchTurns(_ incoming: ServerSnapshot) -> Set<String> {
        guard let previous = snapshot?.workbench.sessions else { return [] }
        let wasBusy = Set(previous.filter(\.busy).map(\.id))
        let watching = selectedTab == .workbench && selectedWorkbenchTaskId == nil ? selectedWorkbenchSessionId : nil
        var finished: Set<String> = []
        for session in incoming.workbench.sessions where wasBusy.contains(session.id) && !session.busy {
            finished.insert(session.id)
            if session.id != watching && queuedWorkbenchMessages[session.id] == nil {
                unreadWorkbenchSessionIds.insert(session.id)
            }
        }
        let known = Set(incoming.workbench.sessions.map(\.id))
        unreadWorkbenchSessionIds.formIntersection(known)
        return finished
    }

    private func loadSelectedWorkbenchSessionIfNeeded() {
        guard let session = selectedWorkbenchSession else { return }
        let revision = session.revision
        guard workbenchLoadedRevisions[session.id] != revision, !workbenchLoadingIds.contains(session.id) else {
            return
        }
        workbenchLoadingIds.insert(session.id)
        Task { await fetchWorkbenchSession(session.id, revision: revision) }
    }

    private func fetchWorkbenchSession(_ sessionId: String, revision: String) async {
        do {
            let response = try await client.send(
                action: .workbenchGetSession,
                payload: ["session_id": .string(sessionId)],
                timeoutSeconds: 10.0
            )
            if response.ok == true, let session = response.data?["session"]?.decoded(as: WorkbenchSession.self) {
                workbenchMessagesBySessionId[sessionId] = session.messages
                if let live = workbenchStreamsBySessionId[sessionId] {
                    let isBusy = workbench.sessions.first(where: { $0.id == sessionId })?.busy == true
                    if let awaitingId = live.awaitingMessageId,
                       session.messages.contains(where: { $0.id == awaitingId }) {
                        workbenchStreamsBySessionId.removeValue(forKey: sessionId)
                    } else if !isBusy {
                        workbenchStreamsBySessionId.removeValue(forKey: sessionId)
                    }
                }
            }
        } catch {}
        workbenchLoadedRevisions[sessionId] = revision
        workbenchLoadingIds.remove(sessionId)
        loadSelectedWorkbenchSessionIfNeeded()
    }

    public func cycleProvider() async {
        let ok = await performIPCAction(
            label: String(localized: "Switching API provider..."),
            action: .cycleProvider,
            payload: nil,
            successNotice: String(localized: "Switched active API provider")
        )
        await reloadSettingsIfVisible(after: ok)
    }

    public func cycleEngine() async {
        let ok = await performIPCAction(
            label: String(localized: "Switching Rex engine..."),
            action: .cycleEngine,
            payload: nil,
            successNotice: String(localized: "Switched active Rex engine")
        )
        await reloadSettingsIfVisible(after: ok)
    }

    public func setProvider(_ provider: String) async {
        guard snapshot?.activeProvider != provider else { return }
        let ok = await performIPCAction(
            label: String(localized: "Switching API provider..."),
            action: .setProvider,
            payload: ["provider": .string(provider)],
            successNotice: String(localized: "Switched API provider to \(K9HarnessMark.displayTitle(for: provider))")
        )
        await reloadSettingsIfVisible(after: ok)
    }

    public func setEngine(_ engine: String) async {
        guard snapshot?.activeEngine != engine else { return }
        let ok = await performIPCAction(
            label: String(localized: "Switching Rex engine..."),
            action: .setEngine,
            payload: ["engine": .string(engine)],
            successNotice: String(localized: "Switched Rex engine to \(K9HarnessMark.displayTitle(for: engine))")
        )
        await reloadSettingsIfVisible(after: ok)
    }

    private func reloadSettingsIfVisible(after ok: Bool) async {
        if ok, selectedTab == .settings {
            await loadSettings()
        }
    }

    public func pausePolling() async {
        await performIPCAction(
            label: String(localized: "Pausing polling..."),
            action: .pause,
            payload: nil,
            successNotice: String(localized: "Polling paused")
        )
    }

    public func resumePolling() async {
        await performIPCAction(
            label: String(localized: "Resuming polling..."),
            action: .resume,
            payload: nil,
            successNotice: String(localized: "Polling resumed")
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
        await performIPCAction(
            label: String(localized: "Syncing with GitHub..."),
            action: .tick,
            payload: nil,
            successNotice: String(localized: "Triggered sync")
        )
    }

    public func runGC() async {
        await performIPCAction(
            label: String(localized: "Running garbage collection..."),
            action: .gc,
            payload: nil,
            successNotice: String(localized: "GC completed")
        )
    }

    @discardableResult
    public func mergePR(
        _ task: TaskRecord,
        method: PRMergeMethod = .merge,
        pushFixes: Bool = false,
        waitForCI: Bool = true
    ) async -> Bool {
        let payload: [String: JSONValue] = [
            "task_id": .string(task.id),
            "method": .string(method.rawValue),
            "push_fixes": .bool(pushFixes),
            "wait_for_ci": .bool(waitForCI)
        ]
        let numberText = String(task.number)
        let label: String
        if pushFixes && waitForCI {
            label = String(localized: "Pushing fixes and arming auto-merge for PR #\(numberText)...")
        } else if pushFixes {
            label = String(localized: "Pushing fixes and merging PR #\(numberText)...")
        } else if waitForCI {
            label = String(localized: "Arming auto-merge for PR #\(numberText)...")
        } else {
            label = String(localized: "Merging PR #\(numberText)...")
        }

        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = label
        defer {
            isPerformingAction = false
            activeActionLabel = nil
        }

        do {
            let response = try await client.send(action: .mergePr, payload: payload)
            if response.ok == true {
                if let updated = response.snapshot {
                    applySnapshot(updated)
                }
                let methodTitle = method.title
                if response.data?["armed"]?.boolValue == true {
                    noticeMessage = String(localized: "Armed auto-merge for PR #\(numberText) (\(methodTitle))")
                } else {
                    noticeMessage = String(localized: "Merged PR #\(numberText) (\(methodTitle))")
                }
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.mergePr.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func cancelAutoMerge(_ task: TaskRecord) async -> Bool {
        let numberText = String(task.number)
        return await performIPCAction(
            label: String(localized: "Cancelling auto-merge for PR #\(numberText)..."),
            action: .cancelAutoMerge,
            payload: ["task_id": .string(task.id)],
            successNotice: String(localized: "Cancelled auto-merge for PR #\(numberText)")
        )
    }

    @discardableResult
    public func approvePRWorkflows(_ task: TaskRecord) async -> Bool {
        let numberText = String(task.number)
        errorMessage = nil
        approvingCIWorkflowsTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Approving GitHub Actions workflows for PR #\(numberText)...")
        defer {
            approvingCIWorkflowsTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Approved GitHub Actions workflows for PR #\(numberText)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Action \(IpcAction.approvePrWorkflows.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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
            label: String(localized: "Closing \(task.id) on GitHub..."),
            action: .closeTask,
            payload: payload,
            successNotice: String(localized: "Closed \(task.id) on GitHub")
        )
    }

    @discardableResult
    public func installOnDevice(_ task: TaskRecord) async -> Bool {
        errorMessage = nil
        installingTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Installing \(task.id) on iPhone...")
        defer {
            installingTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
        }

        do {
            let response = try await client.send(
                action: .installOnDevice,
                payload: ["task_id": .string(task.id)],
                timeoutSeconds: 250.0
            )
            if response.ok == true {
                noticeMessage = String(localized: "Installed \(task.id) on iPhone")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to install \(task.id) on iPhone")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        replyingThreadId = thread.id
        isPerformingAction = true
        activeActionLabel = resolve
            ? String(localized: "Replying & resolving review thread...")
            : String(localized: "Replying to review thread...")
        defer {
            replyingThreadId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                    ? String(localized: "Replied and resolved review thread")
                    : String(localized: "Replied to review thread")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to reply to review thread")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        triagingThreadsTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Triaging review threads for \(task.displayBadgeTag)...")
        defer {
            triagingThreadsTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Dispatched review thread triage for \(task.displayBadgeTag)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to triage review threads")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func setTaskAutonomy(_ task: TaskRecord, level: AutonomyLevel?) async -> Bool {
        let levelValue: JSONValue = level.map { .string($0.rawValue) } ?? .null
        let levelLabel = level?.displayLabel ?? String(localized: "Global Default")
        return await performIPCAction(
            label: String(localized: "Updating autonomy for \(task.displayBadgeTag)..."),
            action: .setTaskAutonomy,
            payload: [
                "task_id": .string(task.id),
                "level": levelValue
            ],
            successNotice: String(localized: "Set \(task.displayBadgeTag) autonomy to \(levelLabel)")
        )
    }

    @discardableResult
    public func runIndependentVerify(_ task: TaskRecord, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }

        errorMessage = nil
        verifyingTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Dispatching independent verification for \(task.displayBadgeTag)...")
        defer {
            verifyingTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Started independent verification for \(task.displayBadgeTag)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to start independent verification")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func runInterrogate(_ task: TaskRecord, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["task_id": .string(task.id)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }

        errorMessage = nil
        interrogatingTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Dispatching adversarial interrogate for \(task.displayBadgeTag)...")
        defer {
            interrogatingTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                noticeMessage = String(localized: "Started adversarial interrogate for \(task.displayBadgeTag)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to start adversarial interrogate")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func scanCommentSlop(_ task: TaskRecord) async -> Bool {
        errorMessage = nil
        scanningSlopTaskId = task.id
        isPerformingAction = true
        activeActionLabel = String(localized: "Scanning diff comments for \(task.displayBadgeTag)...")
        defer {
            scanningSlopTaskId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                        noticeMessage = String(localized: "Comment scan clean (\(String(report.scannedFiles)) files)")
                    } else {
                        noticeMessage = String(localized: "Found \(String(report.totalFindings)) comment findings (\(String(report.mustKillCount)) must-kill)")
                    }
                } else {
                    noticeMessage = String(localized: "Completed comment scan for \(task.displayBadgeTag)")
                }
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to scan diff comments")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        do {
            let response = try await client.send(
                action: .getDecisionLog,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0
            )
            if response.ok == true,
               let entries = response.data?["entries"]?.decoded(as: [DecisionLogEntry].self)
            {
                decisionLogByTaskId[taskId] = entries
            }
        } catch {}
    }

    @discardableResult
    public func fetchTaskComments(for taskId: String) async -> Bool {
        guard connectionState.isConnected else { return false }
        do {
            let response = try await client.send(
                action: .getTaskComments,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0
            )
            guard response.ok == true,
                  let comments = response.data?.decoded(as: TaskCommentsResponse.self)
            else {
                return false
            }
            if taskCommentsByTaskId[taskId] != comments {
                taskCommentsByTaskId[taskId] = comments
            }
            return true
        } catch {
            return false
        }
    }

    public func markAllCommentsRead(_ task: TaskRecord) async {
        await markCommentsRead(task, through: task.latestCommentAt)
        if taskCommentsByTaskId[task.id] != nil {
            _ = await fetchTaskComments(for: task.id)
        }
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
                timeoutSeconds: 15.0
            )
            if response.ok == true, let updated = response.snapshot {
                applySnapshot(updated)
            }
        } catch {}
    }

    public func fetchTaskApiUsage(for taskId: String) async {
        guard connectionState.isConnected else { return }
        do {
            let response = try await client.send(
                action: .getTaskApiUsage,
                payload: ["task_id": .string(taskId)],
                timeoutSeconds: 15.0
            )
            if response.ok == true,
               let usage = response.data?["usage"]?.decoded(as: TaskApiUsage.self),
               taskApiUsageByTaskId[taskId] != usage
            {
                taskApiUsageByTaskId[taskId] = usage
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

        errorMessage = nil
        restackingId = key
        isPerformingAction = true
        activeActionLabel = String(localized: "Cascading restack for \(task.displayBadgeTag)...")
        defer {
            restackingId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                if retainedCount > 0 {
                    noticeMessage = String(localized: "Restacked \(String(okCount))/\(String(results.count)) PRs (\(String(retainedCount)) verdicts retained)")
                } else {
                    noticeMessage = String(localized: "Restacked \(String(okCount))/\(String(results.count)) PRs")
                }
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to restack PR stack")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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

        errorMessage = nil
        shippingStackId = key
        isPerformingAction = true
        activeActionLabel = String(localized: "Shipping stack bottom-up...")
        defer {
            shippingStackId = nil
            isPerformingAction = false
            activeActionLabel = nil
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
                let reason = response.data?["reason"]?.stringValue ?? ""
                if !reason.isEmpty {
                    noticeMessage = String(localized: "Shipped \(String(shippedCount)) PRs: \(reason)")
                } else {
                    noticeMessage = String(localized: "Shipped \(String(shippedCount)) PRs in stack")
                }
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to ship PR stack")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func auditDisk() async -> Bool {
        guard connectionState.isConnected else { return false }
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
                noticeMessage = String(localized: "Disk audit completed (\(K9Formatter.formatBytes(report.reclaimableBytes)) reclaimable)")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to audit disk usage")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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
        errorMessage = nil
        isCleaningDisk = true
        isPerformingAction = true
        activeActionLabel = String(localized: "Cleaning safe worktrees & caches...")
        defer {
            isCleaningDisk = false
            isPerformingAction = false
            activeActionLabel = nil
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
                    noticeMessage = String(localized: "Reclaimed \(K9Formatter.formatBytes(cleanup.reclaimedBytes)) safely")
                } else {
                    noticeMessage = String(localized: "Safe disk cleanup completed")
                }
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to clean disk")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func loadReflectLessons() async {
        guard connectionState.isConnected else { return }
        do {
            let response = try await client.send(
                action: .getReflectLessons,
                payload: [:],
                timeoutSeconds: 20.0
            )
            if response.ok == true,
               let report = response.data?["report"]?.decoded(as: ReflectReport.self)
            {
                reflectReport = report
            }
        } catch {}
    }

    @discardableResult
    public func runReflect() async -> Bool {
        guard connectionState.isConnected else { return false }
        errorMessage = nil
        isRunningReflect = true
        defer {
            isRunningReflect = false
        }

        do {
            let response = try await client.send(
                action: .runReflect,
                payload: [:],
                timeoutSeconds: 60.0
            )
            if response.ok == true,
               let report = response.data?["report"]?.decoded(as: ReflectReport.self)
            {
                reflectReport = report
                noticeMessage = String(localized: "Distilled \(String(report.summary.totalLessons)) lessons from \(String(report.tasksAnalyzed)) tasks")
                return true
            } else {
                errorMessage = response.error ?? String(localized: "Failed to run lessons reflection")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func openInRex(for task: TaskRecord) {
        guard task.canOpenInRex else {
            errorMessage = String(localized: "No active Rex tab or local worktree for \(task.rexDisplayTabLabel)")
            return
        }
        let label = task.rexDisplayTabLabel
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
                    self.errorMessage = response.error ?? String(localized: "Rex session \"\(label)\" is no longer active")
                }
            } catch {
                self.errorMessage = error.localizedDescription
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
        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = String(localized: "Starting K9 server...")
        connectionState = .connecting
        defer {
            isPerformingAction = false
            activeActionLabel = nil
        }

        do {
            try await client.startServer()
            noticeMessage = String(localized: "K9 server started")
            client.reconnectNow()
        } catch {
            connectionState = .serverStopped
            errorMessage = error.localizedDescription
        }
    }

    public func stopServer() async {
        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = String(localized: "Stopping K9 server...")
        defer {
            isPerformingAction = false
            activeActionLabel = nil
        }

        do {
            try await client.stopServer()
            connectionState = .serverStopped
            noticeMessage = String(localized: "K9 server stopped")
        } catch {
            errorMessage = error.localizedDescription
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
            do {
                let response = try await client.send(
                    action: .settingsGet,
                    payload: ["probe_github": .bool(selectedTab == .settings)],
                    timeoutSeconds: 20.0
                )
                if generation == settingsMutationGeneration {
                    if response.ok == true {
                        let decoded = try await Self.decodeSettingsPayloadOffMain(response.data)
                        if generation == settingsMutationGeneration {
                            if settings != decoded {
                                settings = decoded
                            }
                            if settingsLoadError != nil {
                                settingsLoadError = nil
                            }
                            evaluateSetupGuideAutoPresentation(decoded)
                        }
                    } else {
                        let message = response.error ?? String(localized: "Failed to load settings")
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
        let entries: [JSONValue] = changes.keys.sorted().map { key in
            .object(["key": .string(key), "value": changes[key] ?? .null])
        }
        return await sendSettingsMutation(
            action: .settingsSet,
            payload: ["changes": .array(entries)],
            failureMessage: String(localized: "Failed to save settings")
        )
    }

    @discardableResult
    public func upsertProject(id: String, create: Bool, name: String, description: String) async -> Bool {
        var payload: [String: JSONValue] = [
            "id": .string(id),
            "name": .string(name),
            "description": .string(description)
        ]
        if create {
            payload["create"] = .bool(true)
        }
        return await sendSettingsMutation(
            action: .settingsUpsertProject,
            payload: payload,
            failureMessage: String(localized: "Failed to save project")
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
            failureMessage: String(localized: "Failed to remove project"),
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
            failureMessage: String(localized: "Failed to save repository"),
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
            failureMessage: String(localized: "Failed to remove repository"),
            timeoutSeconds: 60.0
        )
    }

    public func loadProjectDocument(projectId: String) async -> ProjectDocumentPayload? {
        await sendProjectDocumentRequest(
            action: .getProjectDocument,
            payload: ["project_id": .string(projectId)],
            failureMessage: String(localized: "Failed to load the shared document")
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
            failureMessage: String(localized: "Failed to save the shared document")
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
            errorMessage = response.error ?? failureMessage
            return nil
        } catch {
            errorMessage = error.localizedDescription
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
            failureMessage: String(localized: "Failed to save API provider")
        )
    }

    @discardableResult
    public func removeProvider(_ name: String) async -> Bool {
        await sendSettingsMutation(
            action: .settingsRemoveProvider,
            payload: ["name": .string(name)],
            failureMessage: String(localized: "Failed to remove API provider")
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
            failureMessage: String(localized: "Failed to save Rex engine")
        )
    }

    @discardableResult
    public func removeEngine(_ name: String) async -> Bool {
        await sendSettingsMutation(
            action: .settingsRemoveEngine,
            payload: ["name": .string(name)],
            failureMessage: String(localized: "Failed to remove Rex engine")
        )
    }

    @discardableResult
    public func createSimulator(name: String, deviceType: String, runtime: String, addToPool: Bool) async -> Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        isPerformingAction = true
        activeActionLabel = String(localized: "Creating simulator...")
        defer {
            isPerformingAction = false
            activeActionLabel = nil
        }
        let created = await sendSettingsMutation(
            action: .settingsCreateSimulator,
            payload: [
                "name": .string(trimmedName),
                "device_type": .string(deviceType),
                "runtime": .string(runtime),
                "add_to_pool": .bool(addToPool)
            ],
            failureMessage: String(localized: "Failed to create simulator"),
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
                errorMessage = response.error ?? failureMessage
                return false
            }
            if let updated = response.snapshot {
                applySnapshot(updated)
            }
            if let updatedSettings = try? await Self.decodeSettingsPayloadOffMain(response.data) {
                if settings != updatedSettings {
                    settings = updatedSettings
                }
                if settingsLoadError != nil {
                    settingsLoadError = nil
                }
            } else {
                await loadSettings()
            }
            return true
        } catch {
            settingsMutationGeneration += 1
            errorMessage = error.localizedDescription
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
        return String(localized: "Unexpected settings response at \(path.isEmpty ? "root" : path)")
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
            errorMessage = String(localized: "HTML report not found for \(task.id)")
        }
    }

    public func openGitHubURL(for task: TaskRecord) {
        openURL(task.url)
    }

    public func openURL(_ urlString: String) {
        guard let url = URL(string: urlString) else {
            errorMessage = String(localized: "Invalid URL: \(urlString)")
            return
        }
        NSWorkspace.shared.open(url)
    }

    public func revealWorktreeInFinder(for task: TaskRecord) {
        guard let worktreePath = task.worktreePath, !worktreePath.isEmpty else {
            errorMessage = String(localized: "No worktree path recorded for \(task.id)")
            return
        }
        guard FileManager.default.fileExists(atPath: worktreePath) else {
            errorMessage = String(localized: "Worktree path does not exist: \(worktreePath)")
            return
        }
        let url = URL(fileURLWithPath: worktreePath, isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func revealRunDirectoryInFinder(for taskId: String) {
        let dir = client.runsDirectoryURL.appendingPathComponent(taskId, isDirectory: true)
        guard FileManager.default.fileExists(atPath: dir.path) else {
            errorMessage = String(localized: "Run directory does not exist for \(taskId)")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    public func openServerLog() {
        guard FileManager.default.fileExists(atPath: client.logFileURL.path) else {
            errorMessage = String(localized: "Server log file not found")
            return
        }
        NSWorkspace.shared.open(client.logFileURL)
    }

    public func openConfigFile() {
        let url = settings.map { URL(fileURLWithPath: ($0.configPath as NSString).expandingTildeInPath) }
            ?? client.configFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = String(localized: "Config file not found")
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
        successNotice: String
    ) async -> Bool {
        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = label
        defer {
            isPerformingAction = false
            activeActionLabel = nil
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
                errorMessage = response.error ?? String(localized: "Action \(action.rawValue) failed")
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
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
            noticeMessage = String(localized: "Connected to K9 server")
            triggerSettingsLoad()
            Task { [weak self] in await self?.checkServerCompatibility() }
        case .snapshot(let incoming):
            if connectionState != .connected {
                connectionState = .connected
            }
            applySnapshot(incoming)
            if settings == nil && !isLoadingSettings && !isRefreshingSettings && settingsLoadTask == nil {
                triggerSettingsLoad()
            }
        case .settingsUpdated:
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
            workbenchStreamsBySessionId.removeAll()
            noticeMessage = reason
        case .serverStopped:
            connectionState = .serverStopped
            outdatedServer = nil
            workbenchStreamsBySessionId.removeAll()
        case .disconnected(let reason):
            if connectionState != .serverStopped {
                connectionState = .disconnected
                workbenchStreamsBySessionId.removeAll()
                noticeMessage = reason
            }
        }
    }

    private func applySnapshot(_ incoming: ServerSnapshot) {
        if selectedTab == .inProgress,
           let current = selectedTaskId.flatMap(task(for:)),
           K9FilterMode.running.matches(current),
           let updated = incoming.tasks.first(where: { $0.id == current.id }),
           !K9FilterMode.running.matches(updated) {
            settledInProgressTaskId = current.id
        }
        let finishedWorkbenchTurns = trackFinishedWorkbenchTurns(incoming)
        projectDraftCenter.observe(incoming, store: self)
        let wasChannelReady = setupCenter.apiChannelReady
        setupCenter.observe(incoming)
        if settings != nil, wasChannelReady != setupCenter.apiChannelReady {
            Task { [weak self] in await self?.loadSettings() }
        }
        if reflectReport != nil, let previous = snapshot, previous.autonomy.commentGate != incoming.autonomy.commentGate {
            Task { [weak self] in await self?.loadReflectLessons() }
        }
        if snapshot != incoming {
            snapshot = incoming
        }
        syncSnapshotSlices(from: incoming)
        let newlyMergedLocally = incoming.tasks.contains { incomingTask in
            incomingTask.isMergedLocally
                && allTasks.first(where: { $0.id == incomingTask.id })?.isMergedLocally != true
        }
        if newlyMergedLocally {
            diffLoadingSignatures.removeAll()
            diffSummaryByTaskId.removeAll()
        }
        if allTasks != incoming.tasks {
            allTasks = incoming.tasks
        }
        if allDrafts != incoming.drafts {
            allDrafts = incoming.drafts
        }
        validateScope(against: incoming)
        recomputeScopedLists()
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
            if sessionId != selectedWorkbenchSessionId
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
        }
        if previews != incoming.previews {
            previews = incoming.previews
        }
        if rexSessions != incoming.rexSessions {
            rexSessions = incoming.rexSessions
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
            workbench = incoming.workbench
        }
    }

    private func refreshVisibleTaskArtifactsIfNeeded() {
        let workbenchTask = selectedTab == .workbench ? selectedWorkbenchTaskId.flatMap(task(for:)) : nil
        let targets = [selectedTask, workbenchTask].compactMap { $0 }
        guard !targets.isEmpty else { return }
        let runsDir = client.runsDirectoryURL
        for task in targets {
            let lastSig = lastLoadedSignatureByTaskId[task.id]
            let hasCached = artifactsByTaskId[task.id] != nil
            Task.detached(priority: .utility) { [weak self] in
                let sig = Self.artifactSignature(for: task, runsDirectoryURL: runsDir)
                guard !hasCached || lastSig != sig else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.lastLoadedSignatureByTaskId[task.id] != sig || self.artifactsByTaskId[task.id] == nil {
                        self.reloadArtifacts(for: task.id)
                    }
                }
            }
        }
    }

    private func recomputeScopedLists() {
        let multiple = allRepos.count > 1
        if hasMultipleRepos != multiple {
            hasMultipleRepos = multiple
        }
        let unscoped = projectScopeId == nil && repoFilterKey == nil
        let scopedTasks = unscoped ? allTasks : allTasks.filter(isInScope)
        if tasks != scopedTasks {
            tasks = scopedTasks
            rebuildTaskIndexes(for: scopedTasks)
        }
        let scopedDrafts: [DraftRecord]
        if unscoped {
            scopedDrafts = allDrafts
        } else {
            let visibleIds = Set(scopedTasks.map(\.id))
            scopedDrafts = allDrafts.filter { visibleIds.contains($0.taskId) }
        }
        if drafts != scopedDrafts {
            drafts = scopedDrafts
            rebuildDraftIndexes(for: scopedDrafts)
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
        case .inProgress:
            keepTaskSelection(within: inProgressTasks)
        case .prs:
            keepTaskSelection(within: filteredPRTasks)
        case .issues:
            keepTaskSelection(within: filteredIssueTasks)
        case .evaluations:
            keepTaskSelection(within: filteredEvaluationTasks)
        case .local:
            keepTaskSelection(within: filteredLocalTasks)
        case .inbox:
            let items = inboxItems
            if let currentDraftId = selectedDraftId,
               items.contains(where: { $0.draft?.id == currentDraftId }) {
                return
            }
            if let currentTaskId = selectedTaskId,
               selectedDraftId == nil,
               items.contains(where: { $0.draft == nil && $0.task?.id == currentTaskId }) {
                return
            }
            if let first = items.first {
                applyInboxSelection(first)
            } else {
                selectedDraftId = nil
                selectedTaskId = nil
            }
        case .workbench:
            clearWorkbenchSelectionIfOutOfScope()
            if let taskId = selectedWorkbenchTaskId, task(for: taskId) == nil {
                selectedWorkbenchTaskId = nil
            }
        case .liveRex, .runtime, .settings:
            break
        }
    }

    private func keepTaskSelection(within list: [TaskRecord]) {
        selectedDraftId = nil
        if let current = selectedTaskId, list.contains(where: { $0.id == current }) {
            return
        }
        selectedTaskId = list.first?.id
    }

    private func handleSelectedTaskChanged() {
        if let taskId = selectedTaskId {
            reloadArtifacts(for: taskId)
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
        let priorResultURL = runDir.appendingPathComponent("result-prior.json")
        let reproResultURL = runDir.appendingPathComponent("result-repro.json")
        let reportFileURL = runDir.appendingPathComponent("index.html")
        let decoder = JSONDecoder()

        let resultData = try? Data(contentsOf: resultURL)
        var parsedResult: RunResult? = resultData.flatMap { try? decoder.decode(RunResult.self, from: $0) }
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

        let reproResult: RunResult? = (try? Data(contentsOf: reproResultURL)).flatMap {
            try? decoder.decode(RunResult.self, from: $0)
        }
        let priorData = try? Data(contentsOf: priorResultURL)
        let priorResult: RunResult? = priorData.flatMap {
            try? decoder.decode(RunResult.self, from: $0)
        }

        struct HistoryResultEntry {
            let runId: Int?
            let runKind: String?
            let mtime: TimeInterval
            let folderName: String
            let data: Data
            let result: RunResult
        }

        var historyEntries: [HistoryResultEntry] = []
        let historyDir = runDir.appendingPathComponent("history", isDirectory: true)
        if let dirEntries = try? fm.contentsOfDirectory(
            at: historyDir,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for entry in dirEntries {
                let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                guard values?.isDirectory == true else { continue }
                let folderName = entry.lastPathComponent
                if folderName == "superseded" { continue }
                let fileURL = entry.appendingPathComponent("result.json")
                guard let data = try? Data(contentsOf: fileURL),
                      let decoded = try? decoder.decode(RunResult.self, from: data) else {
                    continue
                }
                let parsedFolder = Self.parseHistoryRunFolder(folderName)
                let fileMtime = (try? fileURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970
                    ?? values?.contentModificationDate?.timeIntervalSince1970
                    ?? 0
                historyEntries.append(
                    HistoryResultEntry(
                        runId: parsedFolder.runId,
                        runKind: parsedFolder.runKind,
                        mtime: fileMtime,
                        folderName: folderName,
                        data: data,
                        result: decoded
                    )
                )
            }
            historyEntries.sort { lhs, rhs in
                if lhs.runId != rhs.runId {
                    if let l = lhs.runId, let r = rhs.runId {
                        return l > r
                    }
                    return lhs.runId != nil
                }
                if lhs.mtime != rhs.mtime {
                    return lhs.mtime > rhs.mtime
                }
                return lhs.folderName.localizedStandardCompare(rhs.folderName) == .orderedDescending
            }
        }

        struct DiskImageEntry {
            let filename: String
            let url: URL
            let mtime: TimeInterval
        }

        var diskImages: [DiskImageEntry] = []
        var urlByFilename: [String: URL] = [:]
        if let entries = try? fm.contentsOfDirectory(
            at: runDir,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in entries {
                let ext = url.pathExtension.lowercased()
                guard ext == "png" || ext == "jpg" || ext == "jpeg" else { continue }
                let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                if values?.isRegularFile == false { continue }
                let name = url.lastPathComponent
                let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                diskImages.append(DiskImageEntry(filename: name, url: url, mtime: mtime))
                urlByFilename[name] = url
            }
        }

        let reproSourceResult: RunResult? = reproResult
            ?? (parsedResult?.kind == "issue_repro" ? parsedResult : nil)
            ?? historyEntries.first(where: { $0.result.kind == "issue_repro" })?.result

        var reproDeclaredBeforeSet = Set<String>()
        if let reproSourceResult {
            for raw in reproSourceResult.screenshots ?? [] where !raw.isEmpty {
                let safeName = URL(fileURLWithPath: raw).lastPathComponent
                if urlByFilename[safeName] != nil {
                    reproDeclaredBeforeSet.insert(safeName)
                }
            }
            for check in reproSourceResult.checks ?? [] {
                guard let raw = check.screenshot, !raw.isEmpty else { continue }
                let safeName = URL(fileURLWithPath: raw).lastPathComponent
                if urlByFilename[safeName] != nil {
                    reproDeclaredBeforeSet.insert(safeName)
                }
            }
            for pair in reproSourceResult.screenshotPairs ?? [] where !pair.before.isEmpty {
                let safeName = URL(fileURLWithPath: pair.before).lastPathComponent
                if urlByFilename[safeName] != nil {
                    reproDeclaredBeforeSet.insert(safeName)
                }
            }
        }

        func matchedHistoryRunKind(data: Data?, result: RunResult) -> String? {
            if let data, let match = historyEntries.first(where: { $0.data == data }) {
                return match.runKind
            }
            return historyEntries.first(where: { $0.result == result })?.runKind
        }

        var visualCandidates: [(result: RunResult, runKind: String?)] = []
        var seenCandidateResults = Set<RunResult>()
        func appendVisualCandidate(_ result: RunResult?, data: Data?, explicitRunKind: String? = nil) {
            guard let result, !seenCandidateResults.contains(result) else { return }
            seenCandidateResults.insert(result)
            let runKind = explicitRunKind ?? matchedHistoryRunKind(data: data, result: result)
            visualCandidates.append((result: result, runKind: runKind))
        }

        appendVisualCandidate(parsedResult, data: resultData)
        appendVisualCandidate(priorResult, data: priorData)
        for entry in historyEntries {
            appendVisualCandidate(entry.result, data: entry.data, explicitRunKind: entry.runKind)
        }

        func declaredNonBeforeFilenames(from result: RunResult) -> [String] {
            if result.kind == "issue_repro" {
                return []
            }
            var localBeforeNames = Set<String>()
            for check in result.checks ?? [] where check.phase == .before {
                if let raw = check.screenshot, !raw.isEmpty {
                    localBeforeNames.insert(URL(fileURLWithPath: raw).lastPathComponent)
                }
            }
            for pair in result.screenshotPairs ?? [] where !pair.before.isEmpty {
                localBeforeNames.insert(URL(fileURLWithPath: pair.before).lastPathComponent)
            }

            var ordered: [String] = []
            var seen = Set<String>()
            func record(_ rawName: String) {
                let safeName = URL(fileURLWithPath: rawName).lastPathComponent
                guard urlByFilename[safeName] != nil else { return }
                guard !Self.isBeforeScreenshotFilename(safeName),
                      !reproDeclaredBeforeSet.contains(safeName),
                      !localBeforeNames.contains(safeName),
                      !seen.contains(safeName) else {
                    return
                }
                seen.insert(safeName)
                ordered.append(safeName)
            }

            for shot in result.screenshots ?? [] where !shot.isEmpty {
                record(shot)
            }
            for pair in result.screenshotPairs ?? [] where !pair.after.isEmpty {
                record(pair.after)
            }
            for check in result.checks ?? [] {
                guard check.phase != .before, let shot = check.screenshot, !shot.isEmpty else { continue }
                record(shot)
            }
            return ordered
        }

        let primaryVisualKinds: Set<String> = ["pr_qa", "pr_verify", "issue_fix", "issue_repro"]
        let nonPrimaryRunKinds: Set<String> = ["followup", "fix_ci", "interrogate", "threads"]

        var latestVisualResult: RunResult?
        var latestVisualAfterOrder: [String] = []
        var explicitNoVisualChange = false

        for candidate in visualCandidates {
            let res = candidate.result
            let rk = candidate.runKind?.lowercased()
            if res.kind == "pr_interrogate" || rk == "interrogate" {
                continue
            }
            let nonBefore = declaredNonBeforeFilenames(from: res)
            if !nonBefore.isEmpty {
                latestVisualResult = res
                latestVisualAfterOrder = nonBefore
                explicitNoVisualChange = false
                break
            }
            let hasReply = !(res.reply?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let isNonPrimaryRun = (rk.map { nonPrimaryRunKinds.contains($0) } ?? false)
                || res.kind == "fix_ci"
                || res.kind == "followup"
                || res.kind == "pr_fix_ci"
                || res.kind == "pr_babysit_threads"
                || hasReply
            if !isNonPrimaryRun && primaryVisualKinds.contains(res.kind) && res.visualChange == false {
                latestVisualResult = res
                latestVisualAfterOrder = []
                explicitNoVisualChange = true
                break
            }
        }

        var captionByFilename: [String: String] = [:]
        var phaseByFilename: [String: ScreenshotPhase] = [:]
        var checkByFilename: [String: RunCheckItem] = [:]

        func absorbChecks(_ result: RunResult?, defaultPhase: ScreenshotPhase?) {
            guard let checks = result?.checks else { return }
            for check in checks {
                guard let shot = check.screenshot, !shot.isEmpty else { continue }
                let safeName = URL(fileURLWithPath: shot).lastPathComponent
                if let notes = check.notes, !notes.isEmpty {
                    captionByFilename[safeName] = "\(check.name): \(notes)"
                } else {
                    captionByFilename[safeName] = check.name
                }
                if let explicitPhase = check.phase ?? defaultPhase {
                    phaseByFilename[safeName] = explicitPhase
                }
                checkByFilename[safeName] = check
            }
        }

        let currentDefaultPhase: ScreenshotPhase? = {
            if parsedResult?.kind == "issue_repro" {
                return .before
            }
            if parsedResult?.kind == "issue_fix" || parsedResult?.kind == "pr_qa" || parsedResult?.kind == "pr_verify" {
                return .after
            }
            if let task, !task.isPR && task.status == .reproduced {
                return .before
            }
            return nil
        }()

        absorbChecks(reproSourceResult, defaultPhase: .before)
        if let latestVisualResult {
            let visualDefaultPhase: ScreenshotPhase? = {
                if latestVisualResult.kind == "issue_repro" {
                    return .before
                }
                if latestVisualResult.kind == "issue_fix"
                    || latestVisualResult.kind == "pr_qa"
                    || latestVisualResult.kind == "pr_verify" {
                    return .after
                }
                return nil
            }()
            absorbChecks(latestVisualResult, defaultPhase: visualDefaultPhase)
        } else {
            absorbChecks(priorResult, defaultPhase: priorResult?.kind == "issue_repro" ? .before : nil)
            absorbChecks(parsedResult, defaultPhase: currentDefaultPhase)
        }

        func inferPhase(for filename: String) -> ScreenshotPhase? {
            if let mapped = phaseByFilename[filename] {
                return mapped
            }
            if Self.isBeforeScreenshotFilename(filename) {
                return .before
            }
            let lower = filename.lowercased()
            if lower.hasPrefix("after-") || lower.hasPrefix("after_") || lower.hasPrefix("fix-") || lower.hasPrefix("fix_") || lower.hasPrefix("followup-") || lower.hasPrefix("followup_") || lower.hasPrefix("verify-") || lower.hasPrefix("verify_") {
                return .after
            }
            if let currentDefaultPhase {
                return currentDefaultPhase
            }
            if let task {
                return task.isPR ? .after : .before
            }
            return nil
        }

        var screenshots: [TaskScreenshot] = []
        if !explicitNoVisualChange && !diskImages.isEmpty {
            var beforeOrder: [String] = []
            var beforeSet = Set<String>()
            func recordBefore(_ rawName: String) {
                let safeName = URL(fileURLWithPath: rawName).lastPathComponent
                guard urlByFilename[safeName] != nil, !beforeSet.contains(safeName) else { return }
                beforeSet.insert(safeName)
                beforeOrder.append(safeName)
            }

            if let reproSourceResult {
                for shot in reproSourceResult.screenshots ?? [] where !shot.isEmpty {
                    recordBefore(shot)
                }
                for check in reproSourceResult.checks ?? [] {
                    guard let shot = check.screenshot, !shot.isEmpty else { continue }
                    recordBefore(shot)
                }
                for pair in reproSourceResult.screenshotPairs ?? [] where !pair.before.isEmpty {
                    recordBefore(pair.before)
                }
            }
            if let latestVisualResult {
                for check in latestVisualResult.checks ?? [] where check.phase == .before {
                    guard let shot = check.screenshot, !shot.isEmpty else { continue }
                    recordBefore(shot)
                }
                for pair in latestVisualResult.screenshotPairs ?? [] where !pair.before.isEmpty {
                    recordBefore(pair.before)
                }
            }
            let diskBeforeNames = diskImages
                .map(\.filename)
                .filter { Self.isBeforeScreenshotFilename($0) }
                .sorted { lhs, rhs in
                    lhs.localizedStandardCompare(rhs) == .orderedAscending
                }
            for name in diskBeforeNames {
                recordBefore(name)
            }

            let beforeShots: [TaskScreenshot] = beforeOrder.compactMap { name in
                guard let url = urlByFilename[name] else { return nil }
                return TaskScreenshot(
                    filename: name,
                    url: url,
                    caption: captionByFilename[name],
                    phase: .before
                )
            }

            let afterShots: [TaskScreenshot]
            if !latestVisualAfterOrder.isEmpty {
                afterShots = latestVisualAfterOrder.compactMap { name -> TaskScreenshot? in
                    guard !beforeSet.contains(name), let url = urlByFilename[name] else { return nil }
                    return TaskScreenshot(
                        filename: name,
                        url: url,
                        caption: captionByFilename[name],
                        phase: phaseByFilename[name] ?? .after
                    )
                }
            } else if latestVisualResult == nil {
                let nonBeforeDiskImages = diskImages.filter {
                    !beforeSet.contains($0.filename) && !Self.isBeforeScreenshotFilename($0.filename)
                }
                if let newestMtime = nonBeforeDiskImages.map(\.mtime).max() {
                    let clusterWindow: TimeInterval = 15 * 60
                    afterShots = nonBeforeDiskImages
                        .filter { newestMtime - $0.mtime <= clusterWindow }
                        .map { entry -> TaskScreenshot in
                            TaskScreenshot(
                                filename: entry.filename,
                                url: entry.url,
                                caption: captionByFilename[entry.filename],
                                phase: inferPhase(for: entry.filename)
                            )
                        }
                        .sorted { lhs, rhs in
                            let lhsRank = lhs.phase == .after ? 0 : 1
                            let rhsRank = rhs.phase == .after ? 0 : 1
                            if lhsRank != rhsRank {
                                return lhsRank < rhsRank
                            }
                            return lhs.filename.localizedStandardCompare(rhs.filename) == .orderedAscending
                        }
                } else {
                    afterShots = []
                }
            } else {
                afterShots = []
            }

            screenshots = beforeShots + afterShots
        }

        var mergedChecks: [RunCheckItem] = (latestVisualResult ?? parsedResult)?.checks ?? []
        let existingShotNames = Set(
            mergedChecks.compactMap { check -> String? in
                guard let shot = check.screenshot, !shot.isEmpty else { return nil }
                return URL(fileURLWithPath: shot).lastPathComponent
            }
        )
        for (shotName, priorCheck) in checkByFilename where !existingShotNames.contains(shotName) {
            mergedChecks.append(priorCheck)
        }

        let includedFilenames = Set(screenshots.map(\.filename))
        let filteredMergedChecks = mergedChecks.filter { check in
            guard let shot = check.screenshot, !shot.isEmpty else { return true }
            if explicitNoVisualChange {
                return true
            }
            return includedFilenames.contains(URL(fileURLWithPath: shot).lastPathComponent)
        }

        let resolvedScreenshotPairs: [ScreenshotPairSpec]? = explicitNoVisualChange
            ? nil
            : latestVisualResult?.screenshotPairs
        let resolvedVisualSkipReason: String? = explicitNoVisualChange
            ? latestVisualResult?.visualSkipReason
            : nil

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
            screenshotChecks: filteredMergedChecks,
            screenshotPairs: resolvedScreenshotPairs,
            noVisualChange: explicitNoVisualChange,
            visualSkipReason: resolvedVisualSkipReason,
            reportURL: resolvedReportURL,
            diffSummary: diffSummary,
            decisionCard: decisionCard
        )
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
        diffLoadingSignatures.insert(sig)

        let taskId = task.id
        let headSha = task.headSha
        Task.detached(priority: .utility) { [weak self] in
            guard FileManager.default.fileExists(atPath: worktreePath) else { return }
            let summary = Self.computeWorktreeDiffSummary(
                worktreePath: worktreePath,
                headSha: headSha,
                baseBranch: baseBranch,
                isPR: isPR,
                repoGitHubSync: repoGitHubSync
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let summary {
                    self.diffSummaryByTaskId[taskId] = summary
                    if let existing = self.artifactsByTaskId[taskId] {
                        let updatedCard = Self.resolveDecisionCard(
                            task: self.task(for: taskId),
                            runResult: existing.runResult,
                            screenshots: existing.screenshots,
                            diffSummary: summary
                        )
                        self.artifactsByTaskId[taskId] = TaskArtifacts(
                            taskId: existing.taskId,
                            runDirectoryURL: existing.runDirectoryURL,
                            runResult: existing.runResult,
                            screenshots: existing.screenshots,
                            screenshotChecks: existing.screenshotChecks,
                            screenshotPairs: existing.screenshotPairs,
                            noVisualChange: existing.noVisualChange,
                            visualSkipReason: existing.visualSkipReason,
                            reportURL: existing.reportURL,
                            diffSummary: summary,
                            decisionCard: updatedCard
                        )
                    }
                }
            }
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

        let totalLinesChanged = (diffSummary?.insertions ?? 0) + (diffSummary?.deletions ?? 0)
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
            || (task.isFeatureEval && runResult?.status == "needs_review")
            || (diffSummary?.fileCount ?? 0) >= 10
            || totalLinesChanged >= 500 {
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
            let passedText = String(checks.filter(\.passed).count)
            let totalText = String(checks.count)
            scopeSummary = String(localized: "\(passedText)/\(totalText) verification checks passed")
        } else {
            scopeSummary = task.kind.displayLabel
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
            let countText = String(screenshots.count)
            if task.isWebRepo {
                verifiedHighlights.append(
                    screenshots.count == 1
                        ? String(localized: "Captured \(countText) browser verification screenshot")
                        : String(localized: "Captured \(countText) browser verification screenshots")
                )
            } else {
                verifiedHighlights.append(
                    screenshots.count == 1
                        ? String(localized: "Captured \(countText) Simulator verification screenshot")
                        : String(localized: "Captured \(countText) Simulator verification screenshots")
                )
            }
        }

        var unverifiedGaps: [String] = []
        for check in checks where !check.passed {
            if let notes = check.notes, !notes.isEmpty {
                let firstSentence = notes.split(separator: ".").first.map(String.init) ?? notes
                unverifiedGaps.append("\(check.name): \(firstSentence)")
            } else {
                unverifiedGaps.append(String(localized: "\(check.name) did not pass"))
            }
        }
        if needsDevice {
            if let deviceNote = extractMarkdownLine(matching: "Physical Device Note", from: runResult?.detailsMarkdown) {
                unverifiedGaps.append(deviceNote)
            } else {
                unverifiedGaps.append(String(localized: "Physical iOS device verification not yet run (Simulator only)"))
            }
        }
        if (task.kind == .pr || task.kind == .issueBug)
            && screenshots.isEmpty
            && task.status != .needsDecision
            && task.status != .onHold
            && task.isIOSRepo {
            unverifiedGaps.append(String(localized: "No Simulator UI screenshots captured"))
        }

        var reviewCaveats: [String] = []
        if let observation = extractMarkdownLine(matching: "Minor", from: runResult?.detailsMarkdown) {
            reviewCaveats.append(observation)
        }
        if task.status == .tookOverAndFixed {
            if let ahead = diffSummary?.aheadCommits, !ahead.isEmpty {
                let countText = String(ahead.count)
                reviewCaveats.append(
                    ahead.count == 1
                        ? String(localized: "Includes \(countText) local Agent takeover commit ready to push before merge")
                        : String(localized: "Includes \(countText) local Agent takeover commits ready to push before merge")
                )
            } else {
                let fixCount = runResult?.fixesAppliedByAgent?.count ?? task.fixes.count
                if fixCount > 0 {
                    let countText = String(fixCount)
                    reviewCaveats.append(
                        fixCount == 1
                            ? String(localized: "Agent applied \(countText) takeover fix on this branch")
                            : String(localized: "Agent applied \(countText) takeover fixes on this branch")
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
        let resultURL = runsDirectoryURL
            .appendingPathComponent(task.id, isDirectory: true)
            .appendingPathComponent("result.json")
        let resultMtime = (try? resultURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(task.updatedAt)|\(task.screenshotCount)|\(task.status.rawValue)|\(task.evalStage ?? "")|\(resultMtime)"
    }

    private func rebuildTaskIndexes(for newTasks: [TaskRecord]) {
        var linked: [String: [TaskRecord]] = [:]
        var prCounts: [K9FilterMode: Int] = [:]
        var issueCounts: [K9FilterMode: Int] = [:]
        var evalCounts: [K9FilterMode: Int] = [:]
        var localCounts: [K9FilterMode: Int] = [:]

        for task in newTasks {
            if !task.isPR, let prNumber = task.linkedPrNumber {
                linked["\(task.repoKey ?? "")#\(prNumber)", default: []].append(task)
            }
            switch task.kind {
            case .pr:
                for mode in K9FilterMode.allCases where mode.matches(task) {
                    prCounts[mode, default: 0] += 1
                }
            case .issueBug, .issueFeature, .issueQuestion:
                for mode in K9FilterMode.allCases where mode.matches(task) {
                    issueCounts[mode, default: 0] += 1
                }
            case .featureEval:
                for mode in K9FilterMode.allCases where mode.matches(task) {
                    evalCounts[mode, default: 0] += 1
                }
            case .local:
                for mode in K9FilterMode.allCases where mode.matches(task) {
                    localCounts[mode, default: 0] += 1
                }
            }
        }
        for prKey in linked.keys {
            linked[prKey]?.sort { $0.number < $1.number }
        }

        linkedIssuesByPrKey = linked
        prFilterCounts = prCounts
        issueFilterCounts = issueCounts
        evaluationFilterCounts = evalCounts
        localFilterCounts = localCounts
    }

    private func rebuildDraftIndexes(for newDrafts: [DraftRecord]) {
        var counts: [String: Int] = [:]
        for draft in newDrafts {
            counts[draft.taskId, default: 0] += 1
        }
        draftCountByTaskId = counts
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
