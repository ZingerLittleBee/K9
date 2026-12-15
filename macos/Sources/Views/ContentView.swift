import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var store: K9Store
    @Binding var isEnqueueSheetPresented: Bool
    let appUpdater: K9AppUpdater
    let commandLineTool: K9CommandLineTool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var lightboxContext: ScreenshotLightboxContext?
    @State private var pendingPublishDraft: DraftRecord?
    @State private var mergePRContext: MergePRContext?
    @State private var createPRContext: CreatePRContext?
    @State private var mergeLocalContext: MergeLocalContext?
    @State private var closeTaskContext: CloseTaskContext?
    @State private var rejectEvalContext: RejectEvaluationContext?
    @State private var forceApproveEvalContext: ForceApproveEvaluationContext?
    @State private var shortcutMonitor: Any?
    @State private var isSidebarToggleHovered = false
    @State private var hoveredTopAction: String?
    @State private var openTopPopoverId: String?
    @AppStorage("k9.taskListWidth") private var taskListWidth: Double = 340
    @State private var taskListDragStartWidth: CGFloat?

    private var isServerStopped: Bool {
        store.connectionState == .serverStopped
    }

    private var showsServerStoppedBanner: Bool {
        isServerStopped && store.selectedTab != .settings
    }

    private var showsOutdatedServerBanner: Bool {
        !isServerStopped && store.outdatedServer != nil
    }

    private var activeInspectorTask: TaskRecord? {
        guard store.selectedTab.showsTaskList else {
            return nil
        }
        guard let selection = store.inspectorSelection else { return nil }
        switch selection {
        case .task(let task):
            return task
        case .draft(_, let relatedTask):
            return relatedTask
        }
    }

    private var currentListCount: Int? {
        switch store.selectedTab {
        case .inProgress:
            return store.inProgressTasks.count
        case .prs:
            return store.filteredPRTasks.count
        case .issues:
            return store.filteredIssueTasks.count
        case .evaluations:
            return store.filteredEvaluationTasks.count
        case .local:
            return store.filteredLocalTasks.count
        case .inbox:
            return store.inboxItems.count
        case .workbench:
            return store.visibleWorkbenchSessions.count
        case .liveRex, .runtime, .settings:
            return nil
        }
    }

    private var shortRepoName: String {
        guard !store.repoName.isEmpty else {
            return "K9"
        }
        return store.repoName.split(separator: "/").last.map(String.init) ?? store.repoName
    }

    private var headerSubtitleText: String {
        if store.isPerformingAction {
            return store.activeActionLabel ?? String(localized: "Working...")
        }
        if store.selectedTab == .settings {
            return [store.scopeTitle ?? shortRepoName, String(localized: "Changes apply immediately")].joined(separator: " · ")
        }
        var parts: [String] = [store.scopeTitle ?? shortRepoName]
        if isServerStopped {
            parts.append(String(localized: "Server Stopped"))
        } else if store.scopeHasGitHubRepo && store.serverPaused == true {
            parts.append(String(localized: "Paused"))
        } else if let count = currentListCount {
            parts.append(
                count == 1
                    ? String(localized: "1 item")
                    : String(localized: "\(String(count)) items")
            )
        } else if store.runningCount > 0 {
            parts.append(String(localized: "\(String(store.runningCount)) Running"))
        }
        if store.awaitingInputCount > 0 {
            parts.append(String(localized: "\(String(store.awaitingInputCount)) Input Needed"))
        }
        let problemCount = store.configProblemCount
        if problemCount > 0 {
            parts.append(
                problemCount == 1
                    ? String(localized: "1 configuration problem")
                    : String(localized: "\(String(problemCount)) configuration problems")
            )
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        windowContent
            .environmentObject(appUpdater)
            .environmentObject(commandLineTool)
    }

    private var windowContent: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    if !store.isSidebarCollapsed {
                        SidebarView(store: store)
                            .frame(width: Self.sidebarWidth)
                            .transition(.move(edge: .leading).combined(with: .opacity))

                        Rectangle()
                            .fill(K9Surface.columnSeam(colorScheme))
                            .frame(width: 0.5)
                    }

                    rightPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let activeSimUdid = store.activeSimulatorUdid {
                        Rectangle()
                            .fill(K9Surface.columnSeam(colorScheme))
                            .frame(width: 0.5)

                        K9LiveSimulatorPanel(store: store, udid: activeSimUdid)
                            .frame(width: 336)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    } else if let previewTaskId = store.activePreviewTaskId {
                        Rectangle()
                            .fill(K9Surface.columnSeam(colorScheme))
                            .frame(width: 0.5)

                        K9LivePreviewPanel(store: store, taskId: previewTaskId)
                            .frame(width: K9LivePreviewPanel.width)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.isSidebarCollapsed)
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.activeSimulatorUdid)
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.activePreviewTaskId)

                sidebarToggleControl

                navigationControls
            }
            .ignoresSafeArea(.all, edges: .top)

            toastOverlay
        }
        .background(K9Surface.canvasBackground(colorScheme).ignoresSafeArea())
        .background(K9FramelessWindowConfigurator(colorScheme: colorScheme))
        .focusEffectDisabled()
        .k9PreventInitialAutoFocus()
        .frame(minWidth: 960, minHeight: 620)
        .sheet(isPresented: $isEnqueueSheetPresented) {
            EnqueueTaskSheet(store: store, initialTab: store.selectedTab)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $lightboxContext) { context in
            ScreenshotLightboxSheet(store: store, context: context)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $pendingPublishDraft) { draft in
            DraftPublishConfirmationSheet(
                draft: draft,
                relatedTask: store.task(for: draft.taskId),
                repoSlug: store.repoSlug(for: store.task(for: draft.taskId)),
                onConfirm: { editedBody in
                    Task { await store.approveDraft(draft, editedBody: editedBody) }
                }
            )
            .focusEffectDisabled()
            .k9PreventInitialAutoFocus()
        }
        .sheet(item: $mergePRContext) { context in
            MergePRSheet(store: store, context: context)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $createPRContext) { context in
            CreatePRSheet(store: store, context: context)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $mergeLocalContext) { context in
            MergeLocalTaskSheet(store: store, context: context)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $closeTaskContext) { context in
            CloseTaskSheet(store: store, context: context)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $rejectEvalContext) { context in
            RejectEvaluationSheet(store: store, context: context)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $forceApproveEvalContext) { context in
            ForceApproveEvaluationSheet(store: store, context: context)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $store.editingDocumentProject) { project in
            ProjectDocumentEditor(store: store, project: project)
                .focusEffectDisabled()
        }
        .sheet(isPresented: $store.setupGuidePresented) {
            SetupGuideView(store: store)
                .focusEffectDisabled()
        }
        .task(id: store.noticeMessage) {
            guard store.noticeMessage != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    store.clearNotice()
                }
            }
        }
        .onAppear {
            installShortcutMonitor()
        }
        .onDisappear {
            removeShortcutMonitor()
        }
    }

    private var sidebarToggleControl: some View {
        Button {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                store.toggleSidebar()
            }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(isSidebarToggleHovered ? Color.primary : K9TextColor.secondary)
                .frame(width: 26, height: 24, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSidebarToggleHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isSidebarToggleHovered = hovering
            }
        }
        .accessibilityLabel(
            store.isSidebarCollapsed
                ? String(localized: "Show Sidebar")
                : String(localized: "Hide Sidebar")
        )
        .help(store.isSidebarCollapsed ? String(localized: "Show Sidebar (⌘/)") : String(localized: "Hide Sidebar (⌘/)"))
        .frame(height: K9Surface.topChromeHeight, alignment: .center)
        .padding(.leading, Self.sidebarToggleLeading)
    }

    private var navigationControls: some View {
        HStack(spacing: Self.navigationButtonSpacing) {
            topIconButton(
                id: "navBack",
                symbol: "chevron.left",
                disabled: !store.canGoBack,
                label: String(localized: "Back"),
                help: String(localized: "Back (⌘[)")
            ) {
                store.goBack()
            }
            topIconButton(
                id: "navForward",
                symbol: "chevron.right",
                disabled: !store.canGoForward,
                label: String(localized: "Forward"),
                help: String(localized: "Forward (⌘])")
            ) {
                store.goForward()
            }
        }
        .frame(height: K9Surface.topChromeHeight, alignment: .center)
        .padding(
            .leading,
            store.isSidebarCollapsed ? Self.collapsedNavigationLeading : Self.expandedNavigationLeading
        )
    }

    private static let sidebarWidth: CGFloat = 228
    private static let sidebarToggleLeading: CGFloat = 78
    private static let chromeButtonWidth: CGFloat = 26
    private static let navigationButtonSpacing: CGFloat = 2
    private static let navigationWidth = chromeButtonWidth * 2 + navigationButtonSpacing
    private static let expandedNavigationLeading = sidebarWidth - 10 - navigationWidth
    private static let collapsedNavigationLeading = sidebarToggleLeading + chromeButtonWidth + 6
    private static let collapsedTitleLeading = collapsedNavigationLeading + navigationWidth + 12

    private var rightPane: some View {
        VStack(spacing: 0) {
            topChromeBar

            if showsServerStoppedBanner {
                serverStoppedBanner
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
            }

            if showsOutdatedServerBanner, let outdated = store.outdatedServer {
                OutdatedServerBanner(store: store, outdated: outdated)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
            }

            Group {
                if store.selectedTab == .liveRex {
                    LiveRexView(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.selectedTab == .runtime {
                    RuntimeView(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.selectedTab == .settings {
                    SettingsView(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GeometryReader { splitGeo in
                        let maxAllowedList = max(260, min(460, splitGeo.size.width - 420))
                        let resolvedListWidth = min(max(CGFloat(taskListWidth), 260), maxAllowedList)
                        HStack(spacing: 0) {
                            Group {
                                if store.selectedTab == .workbench {
                                    WorkbenchSessionListView(store: store)
                                } else {
                                    TaskListView(
                                        store: store,
                                        onRequestForceApproveEvaluation: { context in
                                            forceApproveEvalContext = context
                                        }
                                    )
                                }
                            }
                            .frame(width: resolvedListWidth)
                            .frame(maxHeight: .infinity)

                            K9ColumnResizeDivider(
                                seamColor: K9Surface.columnSeam(colorScheme),
                                onDragBegan: {
                                    taskListDragStartWidth = resolvedListWidth
                                },
                                onDragChanged: { delta in
                                    let base = taskListDragStartWidth ?? resolvedListWidth
                                    let next = min(max(base + delta, 260), maxAllowedList)
                                    taskListWidth = Double(next)
                                },
                                onDragEnded: {
                                    taskListDragStartWidth = nil
                                },
                                onReset: {
                                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                        taskListWidth = 340
                                    }
                                }
                            )

                            if store.selectedTab == .workbench {
                                WorkbenchAgentView(
                                    store: store,
                                    onOpenLightbox: { context in
                                        lightboxContext = context
                                    }
                                )
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                InspectorView(
                                    store: store,
                                    onOpenLightbox: { context in
                                        lightboxContext = context
                                    },
                                    onRequestPublishDraft: { draft in
                                        pendingPublishDraft = draft
                                    },
                                    onRequestMergePR: { context in
                                        mergePRContext = context
                                    },
                                    onRequestCreatePR: { context in
                                        createPRContext = context
                                    },
                                    onRequestMergeLocal: { context in
                                        mergeLocalContext = context
                                    },
                                    onRequestCloseTask: { context in
                                        closeTaskContext = context
                                    },
                                    onRequestRejectEvaluation: { context in
                                        rejectEvalContext = context
                                    },
                                    onRequestForceApproveEvaluation: { context in
                                        forceApproveEvalContext = context
                                    }
                                )
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(K9Surface.canvasBackground(colorScheme))
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: showsServerStoppedBanner)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: showsOutdatedServerBanner)
    }

    private var topChromeBar: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(store.selectedTab.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(headerSubtitleText)
                    .font(.system(size: 11.5, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)

                Group {
                    if store.isPerformingAction {
                        ProgressView()
                            .controlSize(.mini)
                    }
                }
                .frame(width: 14, height: 14, alignment: .center)
            }
            .padding(.leading, store.isSidebarCollapsed ? Self.collapsedTitleLeading : 14)
            .allowsHitTesting(false)

            Spacer(minLength: 12)

            HStack(alignment: .center, spacing: 4) {
                if let task = activeInspectorTask {
                    Button {
                        Task { await store.openTaskInLiveRex(task) }
                    } label: {
                        HStack(alignment: .center, spacing: 5) {
                            Image(systemName: "terminal")
                                .font(.system(size: 11, weight: .medium))
                            Text("Live Rex")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(hoveredTopAction == "liveRex" ? Color.primary : K9TextColor.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(
                            Capsule()
                                .fill(hoveredTopAction == "liveRex" ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(K9Motion.hoverEase) {
                            hoveredTopAction = hovering ? "liveRex" : (hoveredTopAction == "liveRex" ? nil : hoveredTopAction)
                        }
                    }
                    .help(String(localized: "Open this task in the Live Rex terminal tab (⌘L)"))
                }

                topHarnessMenu(
                    id: "provider",
                    activeValue: store.activeProvider,
                    sectionTitle: String(localized: "Choose API Provider"),
                    options: store.availableProviders,
                    chainLabel: store.providerChainLabel,
                    effort: store.providerEffort,
                    fallbackSymbol: "cpu",
                    tooltip: String(localized: "API Provider: \(store.providerChainLabel ?? "-") (Click to choose)"),
                    onSelect: { provider in
                        Task { await store.setProvider(provider) }
                    }
                )

                topHarnessMenu(
                    id: "engine",
                    activeValue: store.activeEngine,
                    sectionTitle: String(localized: "Choose Rex Engine"),
                    options: store.availableEngines,
                    chainLabel: store.engineChainLabel,
                    effort: store.engineEffort,
                    fallbackSymbol: "bolt.horizontal.circle",
                    tooltip: String(localized: "Rex Engine: \(store.engineChainLabel ?? "-") (Click to choose)"),
                    onSelect: { engine in
                        Task { await store.setEngine(engine) }
                    }
                )

                if store.scopeHasIOSRepo && !store.simulators.isEmpty {
                    let preferredUdid = activeInspectorTask?.simulatorUdid ?? store.simulators.first?.udid
                    let isSimOpen = store.activeSimulatorUdid != nil
                    Button {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            if isSimOpen {
                                store.closeSimulator()
                            } else if let preferredUdid {
                                store.openSimulator(preferredUdid)
                            }
                        }
                    } label: {
                        Image(systemName: "iphone")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isSimOpen ? Color.accentColor : (hoveredTopAction == "simToggle" ? Color.primary : K9TextColor.secondary))
                            .frame(width: 26, height: 24, alignment: .center)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(
                                        isSimOpen
                                            ? Color.accentColor.opacity(0.14)
                                            : (hoveredTopAction == "simToggle" ? K9Surface.hoverFill(colorScheme) : Color.clear)
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(K9Motion.hoverEase) {
                            hoveredTopAction = hovering ? "simToggle" : (hoveredTopAction == "simToggle" ? nil : hoveredTopAction)
                        }
                    }
                    .accessibilityLabel(isSimOpen ? String(localized: "Hide Live Simulator") : String(localized: "Show Live Simulator"))
                    .help(isSimOpen ? String(localized: "Hide Live Simulator") : String(localized: "Show Live Simulator inside K9"))
                }

                if store.scopeHasWebRepo, let previewTask = activeInspectorTask, previewTask.isWebRepo {
                    let isPreviewOpen = store.activePreviewTaskId == previewTask.id
                    Button {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            if isPreviewOpen {
                                store.closePreview()
                            } else {
                                store.openPreview(taskId: previewTask.id)
                            }
                        }
                    } label: {
                        Image(systemName: "globe")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isPreviewOpen ? Color.accentColor : (hoveredTopAction == "previewToggle" ? Color.primary : K9TextColor.secondary))
                            .frame(width: 26, height: 24, alignment: .center)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(
                                        isPreviewOpen
                                            ? Color.accentColor.opacity(0.14)
                                            : (hoveredTopAction == "previewToggle" ? K9Surface.hoverFill(colorScheme) : Color.clear)
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        withAnimation(K9Motion.hoverEase) {
                            hoveredTopAction = hovering ? "previewToggle" : (hoveredTopAction == "previewToggle" ? nil : hoveredTopAction)
                        }
                    }
                    .accessibilityLabel(isPreviewOpen ? String(localized: "Hide Live Preview") : String(localized: "Show Live Preview"))
                    .help(isPreviewOpen ? String(localized: "Hide Live Preview") : String(localized: "Show this task's live preview inside K9"))
                }

                Rectangle()
                    .fill(K9Surface.hairlineBorder(colorScheme))
                    .frame(width: 1, height: 13)
                    .padding(.horizontal, 3)
                    .allowsHitTesting(false)

                topIconButton(
                    id: "enqueue",
                    symbol: "plus",
                    disabled: !store.connectionState.isConnected,
                    label: store.scopeHasGitHubRepo
                        ? String(localized: "New Task or Enqueue")
                        : String(localized: "New Task"),
                    help: store.scopeHasGitHubRepo
                        ? String(localized: "New Task or Enqueue (⌘N)")
                        : String(localized: "New Task (⌘N)")
                ) {
                    isEnqueueSheetPresented = true
                }

                if store.scopeHasGitHubRepo {
                    topIconButton(
                        id: "sync",
                        symbol: "arrow.clockwise",
                        disabled: !store.connectionState.isConnected || store.isPerformingAction,
                        label: String(localized: "Sync Now"),
                        help: String(localized: "Sync Now with GitHub (⌘R)")
                    ) {
                        Task { await store.syncNow() }
                    }

                    topIconButton(
                        id: "pause",
                        symbol: store.serverPaused == true ? "play.fill" : "pause.fill",
                        disabled: !store.connectionState.isConnected || store.isPerformingAction,
                        label: store.serverPaused == true
                            ? String(localized: "Resume Polling")
                            : String(localized: "Pause Polling"),
                        help: store.serverPaused == true
                            ? String(localized: "Resume Polling (⌘P)")
                            : String(localized: "Pause Polling (⌘P)")
                    ) {
                        Task { await store.togglePausePolling() }
                    }
                }
            }
            .padding(.trailing, 12)
        }
        .frame(height: K9Surface.topChromeHeight)
        .padding(.top, 0)
        .background(K9WindowDragArea())
    }

    private func topHarnessMenu(
        id: String,
        activeValue: String?,
        sectionTitle: String,
        options: [String],
        chainLabel: String?,
        effort: String?,
        fallbackSymbol: String,
        tooltip: String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        let isHovered = hoveredTopAction == id
        let isOpen = openTopPopoverId == id
        let isDisabled = !store.connectionState.isConnected || store.isPerformingAction || options.isEmpty
        let isPresented = Binding<Bool>(
            get: { openTopPopoverId == id },
            set: { newValue in
                if newValue {
                    openTopPopoverId = id
                } else if openTopPopoverId == id {
                    openTopPopoverId = nil
                }
            }
        )

        return Button {
            openTopPopoverId = isOpen ? nil : id
        } label: {
            HStack(alignment: .center, spacing: 5) {
                K9HarnessIcon(name: activeValue, size: 13, fallbackSymbol: fallbackSymbol)
                ZStack(alignment: .leading) {
                    ForEach(options, id: \.self) { option in
                        Text(K9HarnessMark.displayTitle(for: option))
                            .font(.system(size: 11.5, weight: .medium))
                            .hidden()
                    }
                    Text(K9HarnessMark.displayTitle(for: activeValue))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle((isHovered || isOpen) ? Color.primary : K9TextColor.secondary)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill((isHovered || isOpen) ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
        .popover(isPresented: isPresented, arrowEdge: .bottom) {
            K9HarnessPickerPopover(
                title: sectionTitle,
                activeValue: activeValue,
                options: options,
                chainLabel: chainLabel,
                effort: effort,
                onSelect: { selected in
                    openTopPopoverId = nil
                    onSelect(selected)
                }
            )
            .focusEffectDisabled()
        }
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredTopAction = hovering ? id : (hoveredTopAction == id ? nil : hoveredTopAction)
            }
        }
        .help(tooltip)
    }

    private func topIconButton(
        id: String,
        symbol: String,
        disabled: Bool,
        label: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredTopAction == id && !disabled

        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                .frame(width: 26, height: 24, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredTopAction = hovering ? id : (hoveredTopAction == id ? nil : hoveredTopAction)
            }
        }
        .accessibilityLabel(label)
        .help(help)
    }

    private func installShortcutMonitor() {
        guard shortcutMonitor == nil else { return }
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let keyChar = event.charactersIgnoringModifiers?.lowercased()
            if flags == [.command], keyChar == "f" {
                guard NSApp.keyWindow?.attachedSheet == nil else {
                    return event
                }
                let tab = MainActor.assumeIsolated { store.selectedTab }
                if tab.showsTaskList || tab == .settings {
                    MainActor.assumeIsolated {
                        store.searchFocusRequestId += 1
                    }
                    return nil
                }
            }
            return event
        }
    }

    private func removeShortcutMonitor() {
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
            self.shortcutMonitor = nil
        }
    }

    private var serverStoppedBanner: some View {
        HStack(alignment: .center, spacing: 10) {
            K9LineAlignedIcon(
                symbolName: "bolt.slash.circle.fill",
                color: K9Hue.amber.symbolColor,
                iconSize: 14,
                boxWidth: 16,
                lineHeight: 16
            )
            Text("K9 server is stopped. Start the daemon to resume live polling, Rex monitoring, and IPC actions.")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Button {
                Task { await store.startServer() }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Start K9 Server"),
                    symbolName: "play.fill",
                    iconSize: 10,
                    fontSize: 11.5,
                    weight: .semibold
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(store.isPerformingAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .systemOrange).opacity(0.14))
    }

    @ViewBuilder
    private var toastOverlay: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let error = store.errorMessage {
                HStack(alignment: .center, spacing: 8) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor,
                        iconSize: 13,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(error)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(2)
                    Button {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.clearError()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(K9TextColor.secondary)
                            .frame(width: 20, height: 20, alignment: .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Dismiss error"))
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .frame(maxWidth: 380, alignment: .leading)
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                        .strokeBorder(Color(nsColor: .systemRed).opacity(0.35), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.12), radius: 12, y: 4)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }

            if let notice = store.noticeMessage, store.errorMessage == nil, store.selectedTab != .liveRex {
                HStack(alignment: .center, spacing: 8) {
                    K9LineAlignedIcon(
                        symbolName: "checkmark.circle.fill",
                        color: K9Hue.green.symbolColor,
                        iconSize: K9IconSize.standard,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(notice)
                        .font(K9Type.subhead)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .frame(maxWidth: 340, alignment: .leading)
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 10, y: 4)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(
            .trailing,
            store.activeSimulatorUdid != nil ? 354 : (store.activePreviewTaskId != nil ? K9LivePreviewPanel.width + 18 : 18)
        )
        .padding(.bottom, 58)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.errorMessage)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.noticeMessage)
    }
}
