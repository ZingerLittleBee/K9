import AppKit
import Foundation
import Observation

@Observable
@MainActor
public final class K9Store {
    public var snapshot: ServerSnapshot?
    public var connectionState: K9ConnectionState = .connecting
    public var selectedTab: K9Tab = .prs {
        didSet {
            if oldValue != selectedTab {
                ensureValidSelection()
            }
        }
    }
    public var filterMode: K9FilterMode = .active {
        didSet {
            if oldValue != filterMode {
                ensureValidSelection()
            }
        }
    }
    public var searchQuery: String = "" {
        didSet {
            if oldValue != searchQuery {
                ensureValidSelection()
            }
        }
    }
    public var selectedTaskId: String? {
        didSet {
            if oldValue != selectedTaskId {
                handleSelectedTaskChanged()
            }
        }
    }
    public var selectedDraftId: Int? {
        didSet {
            if oldValue != selectedDraftId {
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
    public var liveRexMode: Bool = false {
        didSet {
            if oldValue != liveRexMode {
                restartLiveRexPolling()
            }
        }
    }
    public var liveRexOutput: String = ""
    public var liveRexLoading: Bool = false
    public var noticeMessage: String?
    public var errorMessage: String?
    public var isSidebarCollapsed: Bool = false
    public var isPerformingAction: Bool = false
    public var activeActionLabel: String?
    public var liveLogs: [String] = []
    public var artifactsByTaskId: [String: TaskArtifacts] = [:]

    public let client: K9SocketClient

    private var hasStarted = false
    private var liveRexPollingTask: Task<Void, Never>?
    private var lastLoadedSignatureByTaskId: [String: String] = [:]

    public init(client: K9SocketClient = K9SocketClient()) {
        self.client = client
    }

    public var tasks: [TaskRecord] {
        snapshot?.tasks ?? []
    }

    public var drafts: [DraftRecord] {
        snapshot?.drafts ?? []
    }

    public var simulators: [SimulatorLease] {
        snapshot?.simulators ?? []
    }

    public var rexSessions: [RexSessionInfo] {
        snapshot?.rexSessions ?? []
    }

    public var filteredPRTasks: [TaskRecord] {
        tasks.filter { task in
            task.kind == .pr
                && filterMode.matches(task)
                && matchesSearch(taskHaystack(task))
        }
    }

    public var filteredIssueTasks: [TaskRecord] {
        tasks.filter { task in
            task.kind != .pr
                && filterMode.matches(task)
                && matchesSearch(taskHaystack(task))
        }
    }

    public var inboxItems: [K9InboxItem] {
        var result: [K9InboxItem] = []
        let lookup = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        for task in tasks where task.status == .needsDecision {
            let haystack = "\(task.id) #\(task.number) \(task.title) \(task.author) \(task.summary ?? "")"
            if matchesSearch(haystack) {
                result.append(.decision(task))
            }
        }
        for draft in drafts {
            let relatedTask = lookup[draft.taskId]
            let haystack = "\(draft.taskId) #\(draft.targetNumber) \(draft.body) \(relatedTask?.title ?? "")"
            if matchesSearch(haystack) {
                result.append(.draft(draft, relatedTask))
            }
        }
        return result
    }

    public var prActiveCount: Int {
        tasks.filter { $0.kind == .pr && $0.status != .archived }.count
    }

    public var issueActiveCount: Int {
        tasks.filter { $0.kind != .pr && $0.status != .archived }.count
    }

    public var decisionCount: Int {
        tasks.filter { $0.status == .needsDecision }.count
    }

    public var pendingDraftCount: Int {
        drafts.count
    }

    public var inboxCount: Int {
        decisionCount + pendingDraftCount
    }

    public var runningCount: Int {
        tasks.filter { $0.status == .running || $0.status == .awaitingInput }.count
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
        tasks.first { $0.id == id }
    }

    public func drafts(for taskId: String) -> [DraftRecord] {
        drafts.filter { $0.taskId == taskId }
    }

    public func simulator(for udid: String?) -> SimulatorLease? {
        guard let udid, !udid.isEmpty else { return nil }
        return simulators.first { $0.udid == udid }
    }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        connectionState = .connecting

        Task { [weak self] in
            guard let self else { return }
            if !(await self.client.isServerAlive()) {
                self.noticeMessage = "Starting K9 server..."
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

    public func stop() {
        liveRexPollingTask?.cancel()
        liveRexPollingTask = nil
        client.stopSubscription()
        hasStarted = false
    }

    public func selectTab(_ tab: K9Tab) {
        selectedTab = tab
    }

    public func selectTask(_ taskId: String?) {
        selectedDraftId = nil
        selectedTaskId = taskId
    }

    public func selectDraft(_ draftId: Int?) {
        selectedDraftId = draftId
    }

    public func selectInboxItem(_ item: K9InboxItem) {
        switch item {
        case .decision(let task):
            selectTask(task.id)
        case .draft(let draft, _):
            selectDraft(draft.id)
        }
    }

    public func toggleSidebar() {
        isSidebarCollapsed.toggle()
    }

    public func setLiveRexMode(_ enabled: Bool) {
        liveRexMode = enabled
    }

    public func toggleLiveRexMode() {
        liveRexMode.toggle()
    }

    public func clearError() {
        errorMessage = nil
    }

    public func clearNotice() {
        noticeMessage = nil
    }

    public func artifacts(for taskId: String) -> TaskArtifacts {
        if let cached = artifactsByTaskId[taskId] {
            return cached
        }
        let loaded = loadArtifactsFromDisk(taskId: taskId)
        artifactsByTaskId[taskId] = loaded
        return loaded
    }

    public func reloadArtifacts(for taskId: String) {
        let loaded = loadArtifactsFromDisk(taskId: taskId)
        artifactsByTaskId[taskId] = loaded
        if let task = task(for: taskId) {
            lastLoadedSignatureByTaskId[taskId] = artifactSignature(for: task)
        }
    }

    @discardableResult
    public func enqueuePR(number: Int, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["number": .int(number)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        let ok = await performIPCAction(
            label: "Enqueuing PR #\(number)...",
            action: .enqueuePr,
            payload: payload,
            successNotice: "Enqueued PR #\(number)"
        )
        if ok {
            selectedTab = .prs
            selectTask("pr-\(number)")
        }
        return ok
    }

    @discardableResult
    public func enqueueIssue(number: Int, engine: String? = nil) async -> Bool {
        var payload: [String: JSONValue] = ["number": .int(number)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        let ok = await performIPCAction(
            label: "Enqueuing Issue #\(number)...",
            action: .enqueueIssue,
            payload: payload,
            successNotice: "Enqueued Issue #\(number)"
        )
        if ok {
            selectedTab = .issues
            selectTask("issue-\(number)")
        }
        return ok
    }

    public func approveAndRunTask(_ taskId: String, engine: String? = nil) async {
        var payload: [String: JSONValue] = ["task_id": .string(taskId)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        await performIPCAction(
            label: "Dispatching \(taskId) to Rex...",
            action: .dispatchTask,
            payload: payload,
            successNotice: "Dispatched \(taskId) to Rex"
        )
    }

    public func rerunTask(_ taskId: String, engine: String? = nil) async {
        var payload: [String: JSONValue] = ["task_id": .string(taskId)]
        if let engine, !engine.isEmpty {
            payload["engine"] = .string(engine)
        }
        await performIPCAction(
            label: "Rerunning \(taskId)...",
            action: .rerunTask,
            payload: payload,
            successNotice: "Rerunning \(taskId)"
        )
    }

    public func killTask(_ taskId: String) async {
        await performIPCAction(
            label: "Stopping Rex for \(taskId)...",
            action: .killTask,
            payload: ["task_id": .string(taskId)],
            successNotice: "Stopped Rex session for \(taskId)"
        )
    }

    public func skipTask(_ taskId: String) async {
        await performIPCAction(
            label: "Skipping \(taskId)...",
            action: .skipTask,
            payload: ["task_id": .string(taskId)],
            successNotice: "Skipped \(taskId)"
        )
    }

    public func approveDraft(_ draftId: Int) async {
        await performIPCAction(
            label: "Publishing draft #\(draftId)...",
            action: .approveDraft,
            payload: ["id": .int(draftId)],
            successNotice: "Approved and published draft #\(draftId)"
        )
    }

    public func dismissDraft(_ draftId: Int) async {
        await performIPCAction(
            label: "Dismissing draft #\(draftId)...",
            action: .dismissDraft,
            payload: ["id": .int(draftId)],
            successNotice: "Dismissed draft #\(draftId)"
        )
    }

    public func cycleProvider() async {
        await performIPCAction(
            label: "Switching API provider...",
            action: .cycleProvider,
            payload: nil,
            successNotice: "Switched active API provider"
        )
    }

    public func cycleEngine() async {
        await performIPCAction(
            label: "Switching Rex engine...",
            action: .cycleEngine,
            payload: nil,
            successNotice: "Switched active Rex engine"
        )
    }

    public func pausePolling() async {
        await performIPCAction(
            label: "Pausing polling...",
            action: .pause,
            payload: nil,
            successNotice: "Polling paused"
        )
    }

    public func resumePolling() async {
        await performIPCAction(
            label: "Resuming polling...",
            action: .resume,
            payload: nil,
            successNotice: "Polling resumed"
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
            label: "Syncing with GitHub...",
            action: .tick,
            payload: nil,
            successNotice: "Triggered sync"
        )
    }

    public func runGC() async {
        await performIPCAction(
            label: "Running garbage collection...",
            action: .gc,
            payload: nil,
            successNotice: "GC completed"
        )
    }

    public func startServer() async {
        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = "Starting K9 server..."
        connectionState = .connecting
        defer {
            isPerformingAction = false
            activeActionLabel = nil
        }

        do {
            try await client.startServer()
            noticeMessage = "K9 server started"
            client.reconnectNow()
        } catch {
            connectionState = .serverStopped
            errorMessage = error.localizedDescription
        }
    }

    public func stopServer() async {
        errorMessage = nil
        isPerformingAction = true
        activeActionLabel = "Stopping K9 server..."
        defer {
            isPerformingAction = false
            activeActionLabel = nil
        }

        do {
            try await client.stopServer()
            connectionState = .serverStopped
            noticeMessage = "K9 server stopped"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func fetchLiveRexCapture(for taskId: String? = nil) async {
        guard let targetTaskId = taskId ?? selectedTask?.id else {
            liveRexOutput = ""
            liveRexLoading = false
            return
        }
        guard connectionState.isConnected else {
            liveRexLoading = false
            return
        }

        liveRexLoading = true
        defer { liveRexLoading = false }

        do {
            let response = try await client.send(
                action: .captureRex,
                payload: ["task_id": .string(targetTaskId)],
                timeoutSeconds: 10.0
            )
            guard selectedTask?.id == targetTaskId else { return }
            if response.ok == true {
                let raw = response.data?["output"]?.stringValue ?? ""
                liveRexOutput = K9Formatter.stripAnsi(raw)
            } else if let err = response.error {
                liveRexOutput = "Failed to capture Rex output: \(err)"
            }
        } catch {
            if selectedTask?.id == targetTaskId {
                liveRexOutput = ""
            }
        }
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
            errorMessage = "HTML report not found for \(task.id)"
        }
    }

    public func openGitHubURL(for task: TaskRecord) {
        openURL(task.url)
    }

    public func openURL(_ urlString: String) {
        guard let url = URL(string: urlString) else {
            errorMessage = "Invalid URL: \(urlString)"
            return
        }
        NSWorkspace.shared.open(url)
    }

    public func revealWorktreeInFinder(for task: TaskRecord) {
        guard let worktreePath = task.worktreePath, !worktreePath.isEmpty else {
            errorMessage = "No worktree path recorded for \(task.id)"
            return
        }
        guard FileManager.default.fileExists(atPath: worktreePath) else {
            errorMessage = "Worktree path does not exist: \(worktreePath)"
            return
        }
        let url = URL(fileURLWithPath: worktreePath, isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func revealRunDirectoryInFinder(for taskId: String) {
        let dir = client.runsDirectoryURL.appendingPathComponent(taskId, isDirectory: true)
        guard FileManager.default.fileExists(atPath: dir.path) else {
            errorMessage = "Run directory does not exist for \(taskId)"
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    public func openServerLog() {
        guard FileManager.default.fileExists(atPath: client.logFileURL.path) else {
            errorMessage = "Server log file not found"
            return
        }
        NSWorkspace.shared.open(client.logFileURL)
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
                errorMessage = response.error ?? "Action \(action.rawValue) failed"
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
            noticeMessage = "Connected to K9 server"
            if liveRexMode {
                restartLiveRexPolling()
            }
        case .snapshot(let incoming):
            connectionState = .connected
            applySnapshot(incoming)
        case .log(let message):
            noticeMessage = message
            liveLogs.append(message)
            if liveLogs.count > 200 {
                liveLogs.removeFirst(liveLogs.count - 200)
            }
        case .serverShutdown(let reason):
            connectionState = .serverStopped
            noticeMessage = reason
            liveRexPollingTask?.cancel()
            liveRexPollingTask = nil
            liveRexLoading = false
        case .serverStopped:
            connectionState = .serverStopped
            liveRexPollingTask?.cancel()
            liveRexPollingTask = nil
            liveRexLoading = false
        case .disconnected(let reason):
            if connectionState != .serverStopped {
                connectionState = .disconnected
                noticeMessage = reason
            }
            liveRexPollingTask?.cancel()
            liveRexPollingTask = nil
            liveRexLoading = false
        }
    }

    private func applySnapshot(_ incoming: ServerSnapshot) {
        snapshot = incoming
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
        ensureValidSelection()
        if let task = selectedTask {
            let sig = artifactSignature(for: task)
            if lastLoadedSignatureByTaskId[task.id] != sig || artifactsByTaskId[task.id] == nil {
                reloadArtifacts(for: task.id)
            }
        }
    }

    private func ensureValidSelection() {
        switch selectedTab {
        case .prs:
            selectedDraftId = nil
            let list = filteredPRTasks
            if let current = selectedTaskId, list.contains(where: { $0.id == current }) {
                return
            }
            selectedTaskId = list.first?.id
        case .issues:
            selectedDraftId = nil
            let list = filteredIssueTasks
            if let current = selectedTaskId, list.contains(where: { $0.id == current }) {
                return
            }
            selectedTaskId = list.first?.id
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
                selectInboxItem(first)
            } else {
                selectedDraftId = nil
                selectedTaskId = nil
            }
        case .runtime:
            break
        }
    }

    private func handleSelectedTaskChanged() {
        if let taskId = selectedTaskId {
            reloadArtifacts(for: taskId)
        }
        if liveRexMode {
            liveRexOutput = ""
            restartLiveRexPolling()
        }
    }

    private func restartLiveRexPolling() {
        liveRexPollingTask?.cancel()
        liveRexPollingTask = nil

        guard liveRexMode, let taskId = selectedTask?.id else {
            liveRexLoading = false
            return
        }

        liveRexPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard self.liveRexMode, self.selectedTask?.id == taskId else { return }
                await self.fetchLiveRexCapture(for: taskId)
                do {
                    try await Task.sleep(for: .seconds(3))
                } catch {
                    return
                }
            }
        }
    }

    private func loadArtifactsFromDisk(taskId: String) -> TaskArtifacts {
        let fm = FileManager.default
        let runDir = client.runsDirectoryURL.appendingPathComponent(taskId, isDirectory: true)
        let resultURL = runDir.appendingPathComponent("result.json")
        let reportFileURL = runDir.appendingPathComponent("index.html")

        var parsedResult: RunResult?
        if let data = try? Data(contentsOf: resultURL) {
            parsedResult = try? JSONDecoder().decode(RunResult.self, from: data)
        }

        var captionByFilename: [String: String] = [:]
        if let checks = parsedResult?.checks {
            for check in checks {
                if let shot = check.screenshot, !shot.isEmpty {
                    if let notes = check.notes, !notes.isEmpty {
                        captionByFilename[shot] = "\(check.name): \(notes)"
                    } else {
                        captionByFilename[shot] = check.name
                    }
                }
            }
        }

        var screenshots: [TaskScreenshot] = []
        if let entries = try? fm.contentsOfDirectory(
            at: runDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            let imageURLs = entries
                .filter { url in
                    let ext = url.pathExtension.lowercased()
                    return ext == "png" || ext == "jpg" || ext == "jpeg"
                }
                .sorted { lhs, rhs in
                    lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
                }

            screenshots = imageURLs.map { url in
                let name = url.lastPathComponent
                return TaskScreenshot(
                    filename: name,
                    url: url,
                    caption: captionByFilename[name]
                )
            }
        }

        let resolvedReportURL: URL? = fm.fileExists(atPath: reportFileURL.path) ? reportFileURL : nil
        return TaskArtifacts(
            taskId: taskId,
            runDirectoryURL: runDir,
            runResult: parsedResult,
            screenshots: screenshots,
            reportURL: resolvedReportURL
        )
    }

    private func artifactSignature(for task: TaskRecord) -> String {
        "\(task.updatedAt)|\(task.screenshotCount)|\(task.status.rawValue)"
    }

    private func taskHaystack(_ task: TaskRecord) -> String {
        "\(task.id) #\(task.number) \(task.title) \(task.author) \(task.status.rawValue) \(task.summary ?? "")"
    }

    private func matchesSearch(_ haystack: String) -> Bool {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            return true
        }
        return haystack.localizedCaseInsensitiveContains(query)
    }
}
