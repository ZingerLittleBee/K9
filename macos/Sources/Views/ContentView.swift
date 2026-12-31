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
    @State private var mergeStackContext: MergeStackContext?
    @State private var createPRContext: CreatePRContext?
    @State private var mergeLocalContext: MergeLocalContext?
    @State private var closeTaskContext: CloseTaskContext?
    @State private var rejectEvalContext: RejectEvaluationContext?
    @State private var forceApproveEvalContext: ForceApproveEvaluationContext?
    @State private var shortcutMonitor: Any?
    @State private var isHandlingCloseTerminal = false
    @State private var isQuitConfirmationPresented = false
    @AppStorage("k9.taskListWidth") private var taskListWidth: Double = 340
    @AppStorage("k9.comments.listWidth") private var commentsListWidth: Double = 400
    @State private var windowWidth: CGFloat = 1320
    @State private var windowHeight: CGFloat = 860
    @State private var isSidebarDrawerPresented = false

    private var layoutMode: K9LayoutMode {
        K9LayoutMode.forWidth(windowWidth)
    }

    private var isLiveSimulatorDocked: Bool {
        store.activeSimulatorUdid != nil && windowWidth >= 900
    }

    private var isLivePreviewDocked: Bool {
        store.activeSimulatorUdid == nil && store.activePreviewTaskId != nil && windowWidth >= 960
    }

    private var dockedLivePanelWidth: CGFloat {
        if isLiveSimulatorDocked {
            return min(336, max(280, floor(windowWidth * 0.34)))
        }
        if isLivePreviewDocked {
            return min(K9LivePreviewPanel.width, max(360, floor(windowWidth * 0.46)))
        }
        return 0
    }

    private var hidesDockedSideChat: Bool {
        hasOverlayLivePanel && !store.isSideChatExpanded
    }

    private var hasOverlayLivePanel: Bool {
        (store.activeSimulatorUdid != nil && !isLiveSimulatorDocked)
            || (store.activeSimulatorUdid == nil && store.activePreviewTaskId != nil && !isLivePreviewDocked)
    }

    private var shouldAutoHideSidebarForDockedPanel: Bool {
        (isLivePreviewDocked && windowWidth < 1260)
            || (isLiveSimulatorDocked && windowWidth < 1120)
    }

    private var usesInlineSidebar: Bool {
        layoutMode == .regular && !shouldAutoHideSidebarForDockedPanel
    }

    private var showsInlineSidebar: Bool {
        usesInlineSidebar && !store.isSidebarCollapsed
    }

    private var isSidebarVisible: Bool {
        usesInlineSidebar ? !store.isSidebarCollapsed : isSidebarDrawerPresented
    }

    private var sidebarOccupiedWidth: CGFloat {
        showsInlineSidebar ? K9Layout.sidebarWidth : 0
    }

    private var secondarySidebarOccupiedWidth: CGFloat {
        switch store.selectedTab {
        case .liveRex:
            if rightPaneWidth >= 700 && !store.terminalManager.isRailCollapsed {
                return K9Layout.sidebarWidth
            }
            return 0
        case .overview, .prs, .issues, .evaluations, .local:
            let usesSinglePane = layoutMode == .compact || rightPaneWidth < 600
            let isSecondaryCollapsed = store.isSecondarySidebarCollapsed && store.selectedTask != nil
            guard !usesSinglePane, !isSecondaryCollapsed else { return 0 }
            let minListWidth: CGFloat = rightPaneWidth < 760 ? 228 : 260
            let minDetailWidth: CGFloat = rightPaneWidth < 760 ? 340 : 420
            let maxAllowedList = max(minListWidth, min(460, rightPaneWidth - minDetailWidth))
            return min(max(CGFloat(taskListWidth), minListWidth), maxAllowedList)
        case .comments:
            guard rightPaneWidth >= 640 else { return 0 }
            let minList: CGFloat = 300
            let maxList = max(minList, min(560, rightPaneWidth - 400))
            return min(max(CGFloat(commentsListWidth), minList), maxList)
        case .workbench, .runtime, .settings:
            return 0
        }
    }

    private var sideChatStageLeadingWidth: CGFloat {
        sidebarOccupiedWidth + (secondarySidebarOccupiedWidth > 0 ? secondarySidebarOccupiedWidth : leadingPanelMargin)
    }

    private var statusStripLeadingInset: CGFloat {
        [.workbench, .runtime].contains(store.selectedTab) ? leadingPanelMargin : K9Layout.listInset
    }

    private var leadingPanelMargin: CGFloat {
        showsInlineSidebar ? 0 : K9Layout.panelMargin
    }

    private var rightPaneWidth: CGFloat {
        max(0, windowWidth - sidebarOccupiedWidth - dockedLivePanelWidth)
    }

    private var showsNavigationControls: Bool {
        showsInlineSidebar || rightPaneWidth >= 560
    }

    private var topBarTitleLeading: CGFloat {
        if showsInlineSidebar {
            return K9Layout.listGutter
        }
        return showsNavigationControls ? Self.collapsedTitleLeading : Self.compactTitleLeading
    }

    private var topBarContentWidth: CGFloat {
        max(0, rightPaneWidth - topBarTitleLeading)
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
                    K9LeadingCollapsibleSplit(
                        reveal: showsInlineSidebar ? 1 : 0,
                        leadingWidth: K9Layout.sidebarWidth,
                        collapsedLeadingInset: 0,
                        reduceMotion: reduceMotion
                    ) {
                        Group {
                            if usesInlineSidebar {
                                SidebarView(store: store)
                            } else {
                                Color.clear
                            }
                        }
                        .opacity(showsInlineSidebar ? 1 : 0)
                        .allowsHitTesting(showsInlineSidebar)
                        .disabled(!showsInlineSidebar)
                        .accessibilityHidden(!showsInlineSidebar)

                        rightPane
                            .clipped()
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: showsInlineSidebar)

                    if isLiveSimulatorDocked, let activeSimUdid = store.activeSimulatorUdid {
                        K9LiveSimulatorPanel(store: store, udid: activeSimUdid)
                            .k9RaisedPanel(topInset: K9Layout.panelMargin)
                            .frame(width: dockedLivePanelWidth)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    } else if isLivePreviewDocked, let previewTaskId = store.activePreviewTaskId {
                        K9LivePreviewPanel(store: store, taskId: previewTaskId)
                            .k9RaisedPanel(topInset: K9Layout.panelMargin)
                            .frame(width: dockedLivePanelWidth)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.activeSimulatorUdid)
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.activePreviewTaskId)

                if !usesInlineSidebar && isSidebarDrawerPresented {
                    sidebarDrawerOverlay
                        .zIndex(20)
                }

                K9IconButton(
                    symbolName: "sidebar.left",
                    label: isSidebarVisible
                        ? String(localized: "Hide Sidebar")
                        : String(localized: "Show Sidebar"),
                    shortcut: "⌘/",
                    isOn: !usesInlineSidebar && isSidebarDrawerPresented
                ) {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        if usesInlineSidebar {
                            store.toggleSidebar()
                        } else {
                            isSidebarDrawerPresented.toggle()
                        }
                    }
                }
                .frame(height: K9Surface.topChromeHeight)
                .padding(.leading, Self.sidebarToggleLeading)
                .zIndex(30)

                if showsNavigationControls {
                    NavigationControlsView(
                        store: store,
                        leadingPadding: showsInlineSidebar ? Self.expandedNavigationLeading : Self.collapsedNavigationLeading
                    )
                    .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: showsInlineSidebar)
                    .zIndex(30)
                }
            }
            .ignoresSafeArea(.all, edges: .top)

            if !store.isSideChatSuppressed {
                SideChatView(
                    store: store,
                    windowWidth: windowWidth,
                    windowHeight: windowHeight,
                    sidebarOccupiedWidth: sideChatStageLeadingWidth,
                    dockedLivePanelWidth: dockedLivePanelWidth,
                    hasPresentedSheet: hasSwiftUIPresentedSheet
                )
                .opacity(hidesDockedSideChat ? 0 : 1)
                .allowsHitTesting(!hidesDockedSideChat)
                .accessibilityHidden(hidesDockedSideChat)
                .zIndex(35)
            }

            ContentToastOverlayView(
                store: store,
                windowWidth: windowWidth,
                windowHeight: windowHeight,
                dockedLivePanelWidth: dockedLivePanelWidth
            )
            .zIndex(40)
        }
        .environment(\.k9LayoutMode, layoutMode)
        .environment(\.k9LeadingPanelMargin, leadingPanelMargin)
        .background(K9Surface.baseBackground(colorScheme).ignoresSafeArea())
        .background(K9FramelessWindowConfigurator(colorScheme: colorScheme))
        .focusEffectDisabled()
        .k9PreventInitialAutoFocus()
        .frame(minWidth: 420, minHeight: 520)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(newWidth - windowWidth) >= 1 {
                windowWidth = newWidth
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            if abs(newHeight - windowHeight) >= 1 {
                windowHeight = newHeight
            }
        }
        .onChange(of: isSidebarVisible, initial: true) { _, isVisible in
            store.isSidebarEffectivelyVisible = isVisible
        }
        .onChange(of: usesInlineSidebar) { _, inline in
            if inline && isSidebarDrawerPresented {
                isSidebarDrawerPresented = false
            }
        }
        .onChange(of: store.isSidebarCollapsed) { _, _ in
            guard !usesInlineSidebar else { return }
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                isSidebarDrawerPresented.toggle()
            }
        }
        .onChange(of: store.scopeSwitcherToggleRequestId) { _, _ in
            guard store.canOpenScopeSwitcher else { return }
            if usesInlineSidebar {
                if store.isSidebarCollapsed {
                    store.pendingScopeSwitcherOpen = true
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        store.isSidebarCollapsed = false
                    }
                }
            } else if !isSidebarDrawerPresented {
                store.pendingScopeSwitcherOpen = true
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    isSidebarDrawerPresented = true
                }
            }
        }
        .sheet(isPresented: $isEnqueueSheetPresented) {
            EnqueueTaskSheet(store: store, initialTab: store.selectedTab)
                .focusEffectDisabled()
                .k9PreventInitialAutoFocus()
        }
        .sheet(item: $lightboxContext) { context in
            ScreenshotLightboxSheet(
                store: store,
                context: context,
                availableSize: CGSize(width: windowWidth, height: windowHeight)
            )
            .focusEffectDisabled()
            .k9PreventInitialAutoFocus()
        }
        .sheet(item: $pendingPublishDraft) { draft in
            DraftPublishConfirmationSheet(
                store: store,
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
        .sheet(item: $mergeStackContext) { context in
            MergeStackSheet(store: store, context: context)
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
        .sheet(item: $store.previewedFile) { target in
            K9FileViewerSheet(
                initialTarget: target,
                onDismiss: {
                    store.previewedFile = nil
                },
                onOpenTask: { taskId in
                    store.previewedFile = nil
                    if store.selectedTab == .workbench {
                        store.openWorkbenchTask(taskId)
                    } else if let task = store.task(for: taskId) {
                        store.jumpToTaskDetail(task)
                    }
                },
                onOpenView: { viewRaw in
                    store.previewedFile = nil
                    if let view = WorkbenchTaskView(rawValue: viewRaw),
                       let taskId = store.selectedWorkbenchTaskId
                    {
                        store.openWorkbenchTask(taskId, view: view)
                    }
                },
                onNotice: { message in
                    store.noticeMessage = message
                }
            )
            .focusEffectDisabled()
        }
        .sheet(isPresented: $store.setupGuidePresented) {
            SetupGuideView(store: store)
                .focusEffectDisabled()
        }
        .confirmationDialog(
            String(localized: "Quit K9?"),
            isPresented: $isQuitConfirmationPresented
        ) {
            Button(String(localized: "Quit")) {
                NSApp.terminate(nil)
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "Closing the window quits K9."))
        }
        .confirmationDialog(
            String(localized: "Archive \(store.pendingArchiveConfirmation?.displayNumber ?? "")?"),
            isPresented: Binding(
                get: { store.pendingArchiveConfirmation != nil },
                set: { isPresented in
                    if !isPresented {
                        store.pendingArchiveConfirmation = nil
                    }
                }
            ),
            presenting: store.pendingArchiveConfirmation
        ) { task in
            Button(String(localized: "Archive"), role: .destructive) {
                Task { await store.archiveTask(task) }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { task in
            Text(store.archiveConfirmationMessage(for: task))
        }
        .onAppear {
            installShortcutMonitor()
        }
        .onDisappear {
            removeShortcutMonitor()
        }
        .onChange(of: store.terminalManager.closeActivePaneRequestNonce) { _, _ in
            guard canHandleLiveRexCloseShortcut else { return }
            requestCloseActiveTerminal()
        }
        .onChange(of: store.terminalManager.closeTabRequestNonce) { _, _ in
            let explicitDescriptor = store.terminalManager.consumePendingCloseTabDescriptor()
            if let explicitDescriptor {
                guard !isHandlingCloseTerminal else { return }
                requestCloseTab(explicitDescriptor)
            } else {
                guard canHandleLiveRexCloseShortcut,
                      let activeDescriptor = store.terminalManager.activeDescriptor(in: store)
                else { return }
                requestCloseTab(activeDescriptor)
            }
        }
        .onChange(of: store.terminalManager.newTabRequestNonce) { _, _ in
            guard canHandleLiveRexCreationShortcut else { return }
            Task { @MainActor in
                await store.terminalManager.createNewTabInCurrentSession(store: store)
            }
        }
        .onChange(of: store.terminalManager.newSessionRequestNonce) { _, _ in
            guard canHandleLiveRexCreationShortcut else { return }
            Task { @MainActor in
                await store.terminalManager.createNewRexSession(store: store)
            }
        }
    }

    private var sidebarDrawerOverlay: some View {
        let drawerWidth = min(K9Layout.sidebarWidth, max(220, windowWidth - 52))
        return ZStack(alignment: .leading) {
            scrimButton(label: String(localized: "Hide Sidebar")) {
                isSidebarDrawerPresented = false
            }
            .ignoresSafeArea()
            .transition(.opacity)

            HStack(spacing: 0) {
                SidebarView(store: store) {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        isSidebarDrawerPresented = false
                    }
                }
                .frame(width: drawerWidth)
                .frame(maxHeight: .infinity)
            }
            .background {
                K9Surface.baseBackground(colorScheme)
                    .ignoresSafeArea()
                    .k9Elevation(.drawer)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .leading))
        }
    }

    private func scrimButton(label: String, onDismiss: @escaping () -> Void) -> some View {
        Button {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                onDismiss()
            }
        } label: {
            K9Surface.scrim(colorScheme)
                .contentShape(Rectangle())
        }
        .buttonStyle(K9PressableStyle(pressedScale: 1, pressedOpacity: 1))
        .accessibilityLabel(label)
    }

    fileprivate static let workbenchPanelWidth: CGFloat = 300
    fileprivate static let workbenchPanelMinimumPaneWidth: CGFloat = 800
    private static let sidebarToggleLeading: CGFloat = 78
    private static let chromeButtonWidth: CGFloat = 26
    fileprivate static let navigationButtonSpacing: CGFloat = 2
    private static let navigationWidth = chromeButtonWidth * 2 + navigationButtonSpacing
    private static let expandedNavigationLeading = K9Layout.sidebarWidth - 10 - navigationWidth
    private static let collapsedNavigationLeading = sidebarToggleLeading + chromeButtonWidth + 6
    private static let collapsedTitleLeading = collapsedNavigationLeading + navigationWidth + 12
    private static let compactTitleLeading = sidebarToggleLeading + chromeButtonWidth + 10

    private var rightPane: some View {
        VStack(spacing: 0) {
            TopChromeBarView(
                store: store,
                topBarTitleLeading: topBarTitleLeading,
                topBarContentWidth: topBarContentWidth,
                isEnqueueSheetPresented: $isEnqueueSheetPresented
            )

            ContentStatusBannersView(store: store)
                .environment(\.k9LeadingPanelMargin, statusStripLeadingInset)

            ZStack {
                ContentTabHostView(
                    store: store,
                    layoutMode: layoutMode,
                    rightPaneWidth: rightPaneWidth,
                    taskListWidth: $taskListWidth,
                    onOpenLightbox: { context in
                        lightboxContext = context
                    },
                    onRequestPublishDraft: { draft in
                        pendingPublishDraft = draft
                    },
                    onRequestMergePR: { context in
                        mergePRContext = context
                    },
                    onRequestMergeStack: { context in
                        mergeStackContext = context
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
                    },
                    onTabSelected: {
                        if isSidebarDrawerPresented {
                            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                isSidebarDrawerPresented = false
                            }
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if hasOverlayLivePanel {
                    livePanelOverlay
                        .zIndex(15)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: hasOverlayLivePanel)
        }
        .background(K9Surface.baseBackground(colorScheme))
    }

    @ViewBuilder
    private var livePanelOverlay: some View {
        let isFullWidthOverlay = layoutMode == .compact
        ZStack(alignment: .trailing) {
            if !isFullWidthOverlay {
                scrimButton(
                    label: store.activeSimulatorUdid != nil
                        ? String(localized: "Hide Live Simulator")
                        : String(localized: "Hide Live Preview")
                ) {
                    if store.activeSimulatorUdid != nil {
                        store.closeSimulator()
                    } else {
                        store.closePreview()
                    }
                }
                .transition(.opacity)
            }

            Group {
                if let activeSimUdid = store.activeSimulatorUdid {
                    K9LiveSimulatorPanel(store: store, udid: activeSimUdid)
                        .frame(width: isFullWidthOverlay ? nil : min(340, max(280, windowWidth - 44)))
                        .frame(maxWidth: isFullWidthOverlay ? .infinity : nil, maxHeight: .infinity)
                } else if let previewTaskId = store.activePreviewTaskId {
                    K9LivePreviewPanel(store: store, taskId: previewTaskId)
                        .frame(width: isFullWidthOverlay ? nil : min(K9LivePreviewPanel.width, max(340, windowWidth - 44)))
                        .frame(maxWidth: isFullWidthOverlay ? .infinity : nil, maxHeight: .infinity)
                }
            }
            .k9RaisedPanel(isLeading: isFullWidthOverlay)
            .environment(\.k9LeadingPanelMargin, K9Layout.panelMargin)
            .background {
                if isFullWidthOverlay {
                    K9Surface.baseBackground(colorScheme)
                        .ignoresSafeArea()
                }
            }
            .transition(reduceMotion ? .opacity : .move(edge: .trailing))
        }
    }

    private func installShortcutMonitor() {
        guard shortcutMonitor == nil else { return }
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let keyChar = event.charactersIgnoringModifiers?.lowercased()
            let shortcutModifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if !event.isARepeat,
               shortcutModifiers == [.command],
               keyChar == "j"
            {
                let hasModalOrSheet = NSApp.modalWindow != nil
                    || NSApp.keyWindow?.attachedSheet != nil
                    || NSApp.keyWindow?.sheetParent != nil
                    || NSApp.mainWindow?.attachedSheet != nil
                if !hasModalOrSheet {
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard !store.isSideChatSuppressed, !hasSwiftUIPresentedSheet else {
                            return false
                        }
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.toggleSideChat(focusComposer: true)
                        }
                        return true
                    }
                    if handled {
                        return nil
                    }
                }
            }
            if !event.isARepeat,
               shortcutModifiers == [.command],
               keyChar == "."
            {
                let hasModalOrSheet = NSApp.modalWindow != nil
                    || NSApp.keyWindow?.attachedSheet != nil
                    || NSApp.keyWindow?.sheetParent != nil
                    || NSApp.mainWindow?.attachedSheet != nil
                if !hasModalOrSheet {
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard store.isSideChatVisible,
                              !hasSwiftUIPresentedSheet,
                              let session = store.sideChatSession,
                              session.busy
                        else {
                            return false
                        }
                        Task { await store.stopWorkbench(sessionId: session.id) }
                        return true
                    }
                    if handled {
                        return nil
                    }
                }
            }
            if flags.isEmpty, event.keyCode == 53, NSApp.keyWindow?.attachedSheet == nil {
                let handledEsc = MainActor.assumeIsolated { () -> Bool in
                    if isSidebarDrawerPresented {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            isSidebarDrawerPresented = false
                        }
                        return true
                    }
                    if store.isSideChatVisible, !store.isSideChatComposerFocused, !hasSwiftUIPresentedSheet {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.dockSideChat()
                        }
                        return true
                    }
                    return false
                }
                if handledEsc {
                    return nil
                }
            }
            if !event.isARepeat,
               shortcutModifiers == [.command],
               keyChar == "t" || keyChar == "n"
            {
                let hasModalOrSheet = NSApp.modalWindow != nil
                    || NSApp.keyWindow?.attachedSheet != nil
                    || NSApp.keyWindow?.sheetParent != nil
                    || NSApp.mainWindow?.attachedSheet != nil
                let isEditingTextField: Bool = {
                    guard let responder = NSApp.keyWindow?.firstResponder else { return false }
                    return responder is NSText || responder is NSTextField
                }()
                let hasMarkedText: Bool = {
                    guard let textClient = NSApp.keyWindow?.firstResponder as? any NSTextInputClient else {
                        return false
                    }
                    return textClient.hasMarkedText()
                }()
                if !hasModalOrSheet, !isEditingTextField, !hasMarkedText {
                    let isNewTab = keyChar == "t"
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard store.selectedTab == .liveRex,
                              !hasSwiftUIPresentedSheet
                        else {
                            return false
                        }
                        if isNewTab {
                            Task { @MainActor in
                                await store.terminalManager.createNewTabInCurrentSession(store: store)
                            }
                        } else {
                            Task { @MainActor in
                                await store.terminalManager.createNewRexSession(store: store)
                            }
                        }
                        return true
                    }
                    if handled {
                        return nil
                    }
                }
            }
            let isCloseKey = keyChar == "w" || event.characters?.lowercased() == "w"
            if isCloseKey,
               shortcutModifiers == [.command] || shortcutModifiers == [.option, .command]
            {
                let closesWholeTab = shortcutModifiers.contains(.option)
                let hasModalOrSheet = NSApp.modalWindow != nil
                    || NSApp.keyWindow?.attachedSheet != nil
                    || NSApp.keyWindow?.sheetParent != nil
                    || NSApp.mainWindow?.attachedSheet != nil
                let isEditingTextField: Bool = {
                    guard let responder = NSApp.keyWindow?.firstResponder else { return false }
                    return responder is NSText || responder is NSTextField
                }()
                let hasMarkedText: Bool = {
                    guard let textClient = NSApp.keyWindow?.firstResponder as? any NSTextInputClient else {
                        return false
                    }
                    return textClient.hasMarkedText()
                }()
                if !hasModalOrSheet {
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard let window = event.window,
                              window === K9FramelessWindowConfigurator.window
                        else {
                            return false
                        }
                        if event.isARepeat || hasSwiftUIPresentedSheet {
                            return true
                        }
                        if store.selectedTab == .liveRex, !isEditingTextField {
                            if closesWholeTab {
                                if !hasMarkedText, let activeDescriptor = store.terminalManager.activeDescriptor(in: store) {
                                    if !isHandlingCloseTerminal {
                                        requestCloseTab(activeDescriptor)
                                    }
                                    return true
                                }
                            } else if store.terminalManager.activeTabId != nil, !store.isSideChatFocused {
                                if !isHandlingCloseTerminal {
                                    requestCloseActiveTerminal()
                                }
                                return true
                            }
                        }
                        isQuitConfirmationPresented = true
                        return true
                    }
                    if handled {
                        return nil
                    }
                }
            }
            if !event.isARepeat,
               keyChar == "u",
               shortcutModifiers == [.option, .command]
            {
                let hasModalOrSheet = NSApp.modalWindow != nil
                    || NSApp.keyWindow?.attachedSheet != nil
                    || NSApp.keyWindow?.sheetParent != nil
                    || NSApp.mainWindow?.attachedSheet != nil
                let isEditingTextField: Bool = {
                    guard let responder = NSApp.keyWindow?.firstResponder else { return false }
                    return responder is NSText || responder is NSTextField
                }()
                let hasMarkedText: Bool = {
                    guard let textClient = NSApp.keyWindow?.firstResponder as? any NSTextInputClient else {
                        return false
                    }
                    return textClient.hasMarkedText()
                }()
                if !hasModalOrSheet, !isEditingTextField, !hasMarkedText {
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard store.selectedTab == .liveRex,
                              !hasSwiftUIPresentedSheet,
                              let activeId = store.terminalManager.activeTabId
                        else {
                            return false
                        }
                        store.toggleLiveRexTabUnread(activeId, isActiveTab: true)
                        return true
                    }
                    if handled {
                        return nil
                    }
                }
            }
            if !event.isARepeat,
               shortcutModifiers == [.control, .shift],
               event.keyCode == 126 || event.keyCode == 125
            {
                let hasModalOrSheet = NSApp.modalWindow != nil
                    || NSApp.keyWindow?.attachedSheet != nil
                    || NSApp.keyWindow?.sheetParent != nil
                    || NSApp.mainWindow?.attachedSheet != nil
                let isEditingTextField: Bool = {
                    guard let responder = NSApp.keyWindow?.firstResponder else { return false }
                    return responder is NSText || responder is NSTextField
                }()
                let hasMarkedText: Bool = {
                    guard let textClient = NSApp.keyWindow?.firstResponder as? any NSTextInputClient else {
                        return false
                    }
                    return textClient.hasMarkedText()
                }()
                if !hasModalOrSheet, !isEditingTextField, !hasMarkedText {
                    let movesUp = event.keyCode == 126
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard store.selectedTab == .liveRex,
                              !hasSwiftUIPresentedSheet,
                              let activeDescriptor = store.terminalManager.activeDescriptor(in: store)
                        else {
                            return false
                        }
                        if movesUp {
                            if store.terminalManager.canMoveTabUp(activeDescriptor, store: store) {
                                Task { @MainActor in
                                    await store.terminalManager.moveTabUp(activeDescriptor, store: store)
                                }
                            }
                        } else {
                            if store.terminalManager.canMoveTabDown(activeDescriptor, store: store) {
                                Task { @MainActor in
                                    await store.terminalManager.moveTabDown(activeDescriptor, store: store)
                                }
                            }
                        }
                        return true
                    }
                    if handled {
                        return nil
                    }
                }
            }
            if !event.isARepeat,
               keyChar == "d",
               shortcutModifiers == [.command] || shortcutModifiers == [.command, .shift]
            {
                let hasActiveSheet = NSApp.keyWindow?.attachedSheet != nil
                    || NSApp.keyWindow?.sheetParent != nil
                    || NSApp.mainWindow?.attachedSheet != nil
                let isEditingTextField: Bool = {
                    guard let responder = NSApp.keyWindow?.firstResponder else { return false }
                    return responder is NSText || responder is NSTextField
                }()
                if !hasActiveSheet, !isEditingTextField {
                    let direction: K9SplitDirection = shortcutModifiers.contains(.shift) ? .vertical : .horizontal
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard store.selectedTab == .liveRex,
                              store.terminalManager.activeTabId != nil
                        else {
                            return false
                        }
                        store.terminalManager.splitActivePane(direction: direction)
                        return true
                    }
                    if handled {
                        return nil
                    }
                }
            }
            if flags == [.command], keyChar == "f" {
                guard NSApp.keyWindow?.attachedSheet == nil else {
                    return event
                }
                let isSideChatFocused = MainActor.assumeIsolated { store.isSideChatFocused }
                if isSideChatFocused {
                    return event
                }
                let tab = MainActor.assumeIsolated { store.selectedTab }
                if tab.showsTaskList || tab == .settings || tab == .comments || tab == .runtime {
                    MainActor.assumeIsolated {
                        if tab.showsTaskList && store.isSecondarySidebarCollapsed {
                            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                store.isSecondarySidebarCollapsed = false
                            }
                            DispatchQueue.main.async {
                                store.searchFocusRequestId += 1
                            }
                        } else {
                            store.searchFocusRequestId += 1
                        }
                    }
                    return nil
                }
            }
            return event
        }
    }

    private var hasSwiftUIPresentedSheet: Bool {
        isEnqueueSheetPresented
            || store.setupGuidePresented
            || store.editingDocumentProject != nil
            || store.previewedFile != nil
            || lightboxContext != nil
            || pendingPublishDraft != nil
            || mergePRContext != nil
            || mergeStackContext != nil
            || createPRContext != nil
            || mergeLocalContext != nil
            || closeTaskContext != nil
            || rejectEvalContext != nil
            || forceApproveEvalContext != nil
            || isQuitConfirmationPresented
            || store.pendingArchiveConfirmation != nil
    }

    private var hasMarkedTextInFirstResponder: Bool {
        guard let textClient = NSApp.keyWindow?.firstResponder as? any NSTextInputClient else {
            return false
        }
        return textClient.hasMarkedText()
    }

    private var canHandleLiveRexCreationShortcut: Bool {
        guard store.selectedTab == .liveRex,
              !hasSwiftUIPresentedSheet,
              NSApp.modalWindow == nil,
              NSApp.keyWindow?.attachedSheet == nil,
              NSApp.keyWindow?.sheetParent == nil,
              NSApp.mainWindow?.attachedSheet == nil,
              !hasMarkedTextInFirstResponder
        else {
            return false
        }
        if let responder = NSApp.keyWindow?.firstResponder,
           responder is NSText || responder is NSTextField
        {
            return false
        }
        return true
    }

    private var canHandleLiveRexCloseShortcut: Bool {
        guard store.selectedTab == .liveRex,
              store.terminalManager.activeTabId != nil,
              !hasSwiftUIPresentedSheet,
              !isHandlingCloseTerminal,
              !store.isSideChatFocused,
              NSApp.modalWindow == nil,
              NSApp.keyWindow?.attachedSheet == nil,
              NSApp.keyWindow?.sheetParent == nil,
              NSApp.mainWindow?.attachedSheet == nil
        else {
            return false
        }
        if let responder = NSApp.keyWindow?.firstResponder,
           responder is NSText || responder is NSTextField
        {
            return false
        }
        return true
    }

    private func requestCloseTab(_ descriptor: K9TerminalDescriptor) {
        guard !isHandlingCloseTerminal else { return }
        if let reason = store.terminalManager.closeConfirmationReason(for: descriptor, store: store) {
            isHandlingCloseTerminal = true
            presentCloseTabAlert(for: descriptor, reason: reason)
            return
        }
        isHandlingCloseTerminal = true
        Task { @MainActor in
            await store.terminalManager.closeTab(descriptor, store: store)
            isHandlingCloseTerminal = false
        }
    }

    private func presentCloseTabAlert(for descriptor: K9TerminalDescriptor, reason: String) {
        let title = store.terminalManager.currentEditableTitle(for: descriptor, store: store)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title.isEmpty
            ? String(localized: "Close this tab?")
            : String(localized: "Close “\(title)”?")
        alert.informativeText = reason

        let closeButton = alert.addButton(withTitle: String(localized: "Close Tab"))
        closeButton.keyEquivalent = "\r"
        let cancelButton = alert.addButton(withTitle: String(localized: "Cancel"))
        cancelButton.keyEquivalent = "\u{1b}"

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn {
                Task { @MainActor in
                    await store.terminalManager.closeTab(descriptor, store: store)
                    isHandlingCloseTerminal = false
                }
            } else {
                isHandlingCloseTerminal = false
                store.terminalManager.activeSession?.focusTerminal()
            }
        }

        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    private func requestCloseActiveTerminal() {
        guard !isHandlingCloseTerminal else { return }
        isHandlingCloseTerminal = true
        Task { @MainActor in
            let agentInfo = await store.terminalManager.runningAgentInfoForActivePane(store: store)
            guard store.selectedTab == .liveRex,
                  store.terminalManager.activeTabId != nil
            else {
                isHandlingCloseTerminal = false
                return
            }
            guard let agentInfo else {
                await store.terminalManager.closeActivePane(store: store)
                isHandlingCloseTerminal = false
                return
            }
            presentCloseTerminalAlert(for: agentInfo)
        }
    }

    private func presentCloseTerminalAlert(for agentInfo: K9RunningTerminalAgentInfo) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        if agentInfo.isActivelyWorking {
            alert.messageText = String(localized: "Close the terminal while \(agentInfo.agentName) is working?")
        } else {
            alert.messageText = String(localized: "Close the terminal that runs \(agentInfo.agentName)?")
        }
        if agentInfo.isMultiPane {
            if let detail = agentInfo.statusMessage, !detail.isEmpty {
                alert.informativeText = String(localized: "\(agentInfo.agentName) is running in this pane (\(detail)). Closing the pane stops it.")
            } else {
                alert.informativeText = String(localized: "\(agentInfo.agentName) is running in this pane. Closing the pane stops it.")
            }
        } else {
            if let detail = agentInfo.statusMessage, !detail.isEmpty {
                alert.informativeText = String(localized: "\(agentInfo.agentName) is running in this terminal (\(detail)). Closing the terminal stops it.")
            } else {
                alert.informativeText = String(localized: "\(agentInfo.agentName) is running in this terminal. Closing the terminal stops it.")
            }
        }

        let closeButton = alert.addButton(withTitle: String(localized: "Close Terminal"))
        closeButton.keyEquivalent = "\r"
        let cancelButton = alert.addButton(withTitle: String(localized: "Cancel"))
        cancelButton.keyEquivalent = "\u{1b}"

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn {
                Task { @MainActor in
                    await store.terminalManager.closeActivePane(store: store)
                    isHandlingCloseTerminal = false
                }
            } else {
                isHandlingCloseTerminal = false
                store.terminalManager.activeSession?.focusTerminal()
            }
        }

        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            handleResponse(alert.runModal())
        }
    }

    private func removeShortcutMonitor() {
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
            self.shortcutMonitor = nil
        }
    }
}

private struct NavigationControlsView: View {
    @Bindable var store: K9Store
    let leadingPadding: CGFloat

    var body: some View {
        HStack(spacing: ContentView.navigationButtonSpacing) {
            K9IconButton(
                symbolName: "chevron.left",
                label: String(localized: "Back"),
                shortcut: "⌘[",
                disabledReason: String(localized: "There is no earlier page.")
            ) {
                store.goBack()
            }
            .disabled(!store.canGoBack)
            K9IconButton(
                symbolName: "chevron.right",
                label: String(localized: "Forward"),
                shortcut: "⌘]",
                disabledReason: String(localized: "There is no later page.")
            ) {
                store.goForward()
            }
            .disabled(!store.canGoForward)
        }
        .frame(height: K9Surface.topChromeHeight, alignment: .center)
        .padding(.leading, leadingPadding)
    }
}

private struct TopChromeBarView: View {
    @Bindable var store: K9Store
    let topBarTitleLeading: CGFloat
    let topBarContentWidth: CGFloat
    @Binding var isEnqueueSheetPresented: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsHeaderSubtitle: Bool {
        topBarContentWidth >= K9TextScale.shared.scaled(740)
    }

    private var usesCompactHarnessMenus: Bool {
        topBarContentWidth < K9TextScale.shared.scaled(600)
    }

    private var isSyncing: Bool {
        store.isPerforming(.tick)
    }

    private var isTogglingPolling: Bool {
        store.isPerforming(.pause) || store.isPerforming(.resume)
    }

    private var collapsesTopActionsIntoMenu: Bool {
        topBarContentWidth < K9TextScale.shared.scaled(370)
    }

    private var isServerStopped: Bool {
        store.connectionState == .serverStopped
    }

    private var activeInspectorTask: TaskRecord? {
        store.activeInspectorTask
    }

    private var currentListCount: Int? {
        switch store.selectedTab {
        case .overview:
            return store.overviewItems.count { $0.tab == store.overviewTab }
        case .prs:
            return store.filteredPRTasks.count
        case .issues:
            return store.filteredIssueTasks.count
        case .evaluations:
            return store.filteredEvaluationTasks.count
        case .local:
            return store.filteredLocalTasks.count
        case .workbench:
            return store.visibleWorkbenchSessions.count
        case .comments, .liveRex, .runtime, .settings:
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
            return store.activeActionLabel ?? String(localized: "Working…")
        }
        if store.selectedTab == .settings {
            return [store.scopeTitle ?? shortRepoName, String(localized: "Changes apply immediately")].joined(separator: " · ")
        }
        var parts: [String] = [store.scopeTitle ?? shortRepoName]
        if isServerStopped {
            parts.append(String(localized: "Server Stopped"))
        } else if store.scopeHasGitHubRepo && store.serverPaused == true {
            parts.append(String(localized: "Paused"))
        } else if store.selectedTab == .comments {
            let unread = store.unreadCommentDisplayCount
            if unread > 0 {
                parts.append(String(localized: "\(String(unread)) unread"))
            }
        } else if let count = currentListCount {
            if count > 0 || store.snapshot != nil {
                parts.append(String(localized: "\(count) items"))
            }
        } else if store.runningCount > 0 {
            parts.append(String(localized: "\(String(store.runningCount)) running"))
        }
        if store.awaitingInputCount > 0 {
            parts.append(String(localized: "\(String(store.awaitingInputCount)) waiting for your answer"))
        }
        if store.configProblemCount > 0 {
            parts.append(String(localized: "\(store.configProblemCount) configuration problems"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(store.selectedTab.title)
                    .font(.k9(.headline, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)

                if showsHeaderSubtitle {
                    Text(headerSubtitleText)
                        .font(.k9(.caption, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if store.isPerformingAction {
                    K9Spinner()
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.leading, topBarTitleLeading)
            .allowsHitTesting(false)

            HStack(alignment: .center, spacing: usesCompactHarnessMenus ? 2 : 4) {
                TopHarnessMenuButton(
                    activeValue: store.activeProvider,
                    sectionTitle: String(localized: "Choose API Provider"),
                    options: store.availableProviders,
                    chainLabel: store.providerChainLabel,
                    effort: store.providerEffort,
                    role: String(localized: "Provider"),
                    roleSymbolName: "cpu",
                    label: String(localized: "API Provider: \(store.providerChainLabel ?? String(localized: "Not Configured"))"),
                    offlineReason: store.offlineReason,
                    compact: usesCompactHarnessMenus,
                    isDisabled: store.isPerformingAction || store.availableProviders.isEmpty,
                    onSelect: { provider in
                        Task { await store.setProvider(provider) }
                    }
                )

                TopHarnessMenuButton(
                    activeValue: store.activeEngine,
                    sectionTitle: String(localized: "Choose Engine"),
                    options: store.availableEngines,
                    chainLabel: store.engineChainLabel,
                    effort: store.engineEffort,
                    role: String(localized: "Engine"),
                    roleSymbolName: "engine.combustion",
                    label: String(localized: "Engine: \(store.engineChainLabel ?? String(localized: "Not Configured"))"),
                    offlineReason: store.offlineReason,
                    compact: usesCompactHarnessMenus,
                    isDisabled: store.isPerformingAction || store.availableEngines.isEmpty,
                    onSelect: { engine in
                        Task { await store.setEngine(engine) }
                    }
                )

                if store.scopeHasIOSRepo && !store.simulators.isEmpty {
                    let preferredUdid = activeInspectorTask?.simulatorUdid ?? store.simulators.first?.udid
                    let isSimOpen = store.activeSimulatorUdid != nil
                    K9IconButton(
                        symbolName: "iphone",
                        label: isSimOpen ? String(localized: "Hide Live Simulator") : String(localized: "Show Live Simulator"),
                        isOn: isSimOpen
                    ) {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            if isSimOpen {
                                store.closeSimulator()
                            } else if let preferredUdid {
                                store.openSimulator(preferredUdid)
                            }
                        }
                    }
                }

                if store.scopeHasWebRepo, let previewTask = activeInspectorTask, previewTask.isWebRepo {
                    let isPreviewOpen = store.activePreviewTaskId == previewTask.id
                    K9IconButton(
                        symbolName: "globe",
                        label: isPreviewOpen ? String(localized: "Hide Live Preview") : String(localized: "Show Live Preview"),
                        isOn: isPreviewOpen
                    ) {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            if isPreviewOpen {
                                store.closePreview()
                            } else {
                                store.openPreview(taskId: previewTask.id)
                            }
                        }
                    }
                }

                K9IconButton(
                    symbolName: "plus",
                    label: String(localized: "New Task"),
                    shortcut: "⌘N",
                    disabledReason: store.offlineReason
                ) {
                    isEnqueueSheetPresented = true
                }
                .disabled(!store.connectionState.isConnected)
                .padding(.leading, collapsesTopActionsIntoMenu ? 0 : 12)

                if store.scopeHasGitHubRepo {
                    if collapsesTopActionsIntoMenu {
                        K9IconMenu(label: String(localized: "More Actions")) {
                            Button {
                                Task { await store.syncNow() }
                            } label: {
                                Label(String(localized: "Sync Now"), systemImage: "arrow.clockwise")
                            }
                            .k9Disabled(store.offlineReason, when: store.isPerformingAction)

                            Button {
                                Task { await store.togglePausePolling() }
                            } label: {
                                Label(
                                    store.serverPaused == true
                                        ? String(localized: "Resume Polling")
                                        : String(localized: "Pause Polling"),
                                    systemImage: store.serverPaused == true ? "play.fill" : "pause.fill"
                                )
                            }
                            .k9Disabled(store.offlineReason, when: store.isPerformingAction)
                        }
                    } else {
                        K9IconButton(
                            symbolName: "arrow.clockwise",
                            label: String(localized: "Sync Now"),
                            shortcut: "⌘R",
                            isLoading: isSyncing,
                            disabledReason: store.offlineReason
                        ) {
                            Task { await store.syncNow() }
                        }
                        .disabled(!store.connectionState.isConnected || (store.isPerformingAction && !isSyncing))

                        K9IconButton(
                            symbolName: store.serverPaused == true ? "play.fill" : "pause.fill",
                            label: store.serverPaused == true
                                ? String(localized: "Resume Polling")
                                : String(localized: "Pause Polling"),
                            shortcut: "⌘P",
                            isLoading: isTogglingPolling,
                            disabledReason: store.offlineReason
                        ) {
                            Task { await store.togglePausePolling() }
                        }
                        .disabled(!store.connectionState.isConnected || (store.isPerformingAction && !isTogglingPolling))
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, collapsesTopActionsIntoMenu ? 8 : 12)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: K9Surface.topChromeHeight)
        .clipped()
        .background(K9WindowDragArea())
    }
}

private struct TopHarnessMenuButton: View {
    let activeValue: String?
    let sectionTitle: String
    let options: [String]
    let chainLabel: String?
    let effort: String?
    let role: String
    let roleSymbolName: String
    let label: String
    let offlineReason: String?
    let compact: Bool
    let isDisabled: Bool
    let onSelect: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        let canPress = offlineReason == nil && !isDisabled
        let isHighlighted = isHovered && canPress
        let tone = canPress ? (isHighlighted ? K9TextColor.primary : K9TextColor.secondary) : K9TextColor.disabled
        Menu {
            K9HarnessPickerMenuContent(
                sectionTitle: sectionTitle,
                activeValue: activeValue,
                options: options,
                chainLabel: chainLabel,
                effort: effort,
                fallbackSymbol: roleSymbolName,
                onSelect: onSelect
            )
        } label: {
            HStack(alignment: .center, spacing: 5) {
                if compact {
                    K9HarnessIcon(name: activeValue, size: 14, fallbackSymbol: roleSymbolName, color: tone)
                } else {
                    Text(role)
                        .foregroundStyle(canPress ? K9TextColor.tertiary : K9TextColor.disabled)
                        .lineLimit(1)
                    Text(K9HarnessMark.displayTitle(for: activeValue))
                        .foregroundStyle(tone)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.k9Icon(K9IconSize.mini, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .font(.k9(.caption))
            .padding(.horizontal, compact ? 5 : 8)
            .frame(minHeight: K9TextScale.shared.scaled(26))
            .background(shape.fill(isHighlighted ? K9Surface.hoverFill(colorScheme) : Color.clear))
            .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(K9BareButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .k9Disabled(offlineReason, when: isDisabled, help: label)
        .accessibilityLabel(label)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
    }
}

private struct ContentStatusBannersView: View {
    @Bindable var store: K9Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isServerStopped: Bool {
        store.connectionState == .serverStopped
    }

    private var showsOutdatedServerBanner: Bool {
        !isServerStopped && store.outdatedServer != nil
    }

    private var memoryNotice: AgentMemoryNotice? {
        isServerStopped || store.outdatedServer != nil ? nil : store.memoryNotice
    }

    var body: some View {
        VStack(spacing: 0) {
            if isServerStopped {
                ServerStoppedBanner(store: store)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
            }

            if showsOutdatedServerBanner, let outdated = store.outdatedServer {
                OutdatedServerBanner(store: store, outdated: outdated)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
            }

            if let memoryNotice {
                AgentMemoryNoticeBanner(store: store, notice: memoryNotice)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
            }
        }
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: isServerStopped)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: showsOutdatedServerBanner)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: memoryNotice != nil)
    }
}

private struct ContentTabHostView: View {
    @Bindable var store: K9Store
    let layoutMode: K9LayoutMode
    let rightPaneWidth: CGFloat
    @Binding var taskListWidth: Double
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void
    var onRequestPublishDraft: (DraftRecord) -> Void
    var onRequestMergePR: (MergePRContext) -> Void
    var onRequestMergeStack: (MergeStackContext) -> Void
    var onRequestCreatePR: (CreatePRContext) -> Void
    var onRequestMergeLocal: (MergeLocalContext) -> Void
    var onRequestCloseTask: (CloseTaskContext) -> Void
    var onRequestRejectEvaluation: (RejectEvaluationContext) -> Void
    var onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void
    var onTabSelected: () -> Void

    @State private var visitedTabs: Set<K9Tab>

    init(
        store: K9Store,
        layoutMode: K9LayoutMode,
        rightPaneWidth: CGFloat,
        taskListWidth: Binding<Double>,
        onOpenLightbox: @escaping (ScreenshotLightboxContext) -> Void,
        onRequestPublishDraft: @escaping (DraftRecord) -> Void,
        onRequestMergePR: @escaping (MergePRContext) -> Void,
        onRequestMergeStack: @escaping (MergeStackContext) -> Void,
        onRequestCreatePR: @escaping (CreatePRContext) -> Void,
        onRequestMergeLocal: @escaping (MergeLocalContext) -> Void,
        onRequestCloseTask: @escaping (CloseTaskContext) -> Void,
        onRequestRejectEvaluation: @escaping (RejectEvaluationContext) -> Void,
        onRequestForceApproveEvaluation: @escaping (ForceApproveEvaluationContext) -> Void,
        onTabSelected: @escaping () -> Void
    ) {
        self.store = store
        self.layoutMode = layoutMode
        self.rightPaneWidth = rightPaneWidth
        _taskListWidth = taskListWidth
        self.onOpenLightbox = onOpenLightbox
        self.onRequestPublishDraft = onRequestPublishDraft
        self.onRequestMergePR = onRequestMergePR
        self.onRequestMergeStack = onRequestMergeStack
        self.onRequestCreatePR = onRequestCreatePR
        self.onRequestMergeLocal = onRequestMergeLocal
        self.onRequestCloseTask = onRequestCloseTask
        self.onRequestRejectEvaluation = onRequestRejectEvaluation
        self.onRequestForceApproveEvaluation = onRequestForceApproveEvaluation
        self.onTabSelected = onTabSelected
        _visitedTabs = State(initialValue: [store.selectedTab])
    }

    var body: some View {
        let activeTab = store.selectedTab
        let isTaskListActive = activeTab.showsTaskList
        let hasTaskListPane = isTaskListActive || visitedTabs.contains(where: \.showsTaskList)
        let hasWorkbenchPane = activeTab == .workbench || visitedTabs.contains(.workbench)
        let hasCommentsPane = activeTab == .comments || visitedTabs.contains(.comments)
        let hasLiveRexPane = activeTab == .liveRex || visitedTabs.contains(.liveRex)
        let hasRuntimePane = activeTab == .runtime || visitedTabs.contains(.runtime)
        let hasSettingsPane = activeTab == .settings || visitedTabs.contains(.settings)

        ZStack {
            if hasTaskListPane {
                ContentTabPane(isActive: isTaskListActive) {
                    ContentTaskSplitPane(
                        store: store,
                        layoutMode: layoutMode,
                        rightPaneWidth: rightPaneWidth,
                        taskListWidth: $taskListWidth,
                        onOpenLightbox: onOpenLightbox,
                        onRequestPublishDraft: onRequestPublishDraft,
                        onRequestMergePR: onRequestMergePR,
                        onRequestMergeStack: onRequestMergeStack,
                        onRequestCreatePR: onRequestCreatePR,
                        onRequestMergeLocal: onRequestMergeLocal,
                        onRequestCloseTask: onRequestCloseTask,
                        onRequestRejectEvaluation: onRequestRejectEvaluation,
                        onRequestForceApproveEvaluation: onRequestForceApproveEvaluation
                    )
                }
            }

            if hasCommentsPane {
                ContentTabPane(isActive: activeTab == .comments) {
                    CommentsPane(store: store, isActive: activeTab == .comments)
                }
            }

            if hasWorkbenchPane {
                ContentTabPane(isActive: activeTab == .workbench) {
                    ContentWorkbenchPane(
                        store: store,
                        onOpenLightbox: onOpenLightbox
                    )
                }
            }

            if hasLiveRexPane {
                ContentTabPane(isActive: activeTab == .liveRex) {
                    LiveRexView(store: store)
                }
            }

            if hasRuntimePane {
                ContentTabPane(isActive: activeTab == .runtime) {
                    RuntimeView(store: store)
                        .k9RaisedPanel(isLeading: true)
                }
            }

            if hasSettingsPane {
                ContentTabPane(isActive: activeTab == .settings) {
                    SettingsView(store: store, initialWidth: rightPaneWidth)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: store.selectedTab) { oldTab, newTab in
            visitedTabs.insert(newTab)
            if oldTab != newTab {
                if !(oldTab.showsTaskList && newTab.showsTaskList),
                   !(store.isSideChatComposerFocused && newTab != .workbench),
                   let window = NSApp.keyWindow,
                   window.firstResponder is NSView {
                    window.makeFirstResponder(nil)
                }
                if oldTab == .liveRex && newTab != .liveRex {
                    store.terminalManager.setLiveRexTabVisible(false)
                } else if newTab == .liveRex && oldTab != .liveRex {
                    store.terminalManager.setLiveRexTabVisible(true)
                    store.terminalManager.syncWithStore(store)
                }
                onTabSelected()
            }
        }
    }
}

private struct ContentTabPane<Content: View>: View {
    let isActive: Bool
    @ViewBuilder var content: Content

    @State private var paneSize = K9TabPaneSize()

    var body: some View {
        K9InactivePaneLayout(frozenSize: paneSize.frozenSize(isActive: isActive)) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transaction(value: isActive) { $0.animation = nil }
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            paneSize.live = size
        }
        .transaction { transaction in
            if !isActive {
                transaction.animation = nil
            }
        }
        .opacity(isActive ? 1 : 0)
        .allowsHitTesting(isActive)
        .disabled(!isActive)
        .accessibilityHidden(!isActive)
        .zIndex(isActive ? 1 : 0)
    }
}

@MainActor
private final class K9TabPaneSize {
    var live: CGSize?
    private var frozen: CGSize?

    func frozenSize(isActive: Bool) -> CGSize? {
        if isActive {
            frozen = nil
        } else if frozen == nil {
            frozen = live
        }
        return frozen
    }
}

private struct K9InactivePaneLayout: Layout {
    var frozenSize: CGSize?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = frozenSize ?? bounds.size
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(size))
        }
    }
}

private struct K9LeadingCollapsibleSplit: Layout {
    var reveal: CGFloat
    var leadingWidth: CGFloat
    var collapsedLeadingInset: CGFloat
    var reduceMotion: Bool

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get {
            AnimatablePair(reveal, AnimatablePair(leadingWidth, collapsedLeadingInset))
        }
        set {
            reveal = newValue.first
            leadingWidth = newValue.second.first
            collapsedLeadingInset = newValue.second.second
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 2 else {
            for subview in subviews {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
            }
            return
        }
        let clampedReveal = min(max(reveal, 0), 1)
        let visibleLeading = clampedReveal * leadingWidth
        let leadingX = reduceMotion ? bounds.minX : bounds.minX + visibleLeading - leadingWidth
        subviews[0].place(
            at: CGPoint(x: leadingX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: leadingWidth, height: bounds.height)
        )
        let detailLeading = visibleLeading + (1 - clampedReveal) * collapsedLeadingInset
        let detailWidth = max(0, bounds.width - detailLeading)
        subviews[1].place(
            at: CGPoint(x: bounds.minX + detailLeading, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: detailWidth, height: bounds.height)
        )
    }
}

private struct K9TrailingCollapsibleSplit: Layout {
    var reveal: CGFloat
    var trailingWidth: CGFloat
    var reduceMotion: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get {
            AnimatablePair(reveal, trailingWidth)
        }
        set {
            reveal = newValue.first
            trailingWidth = newValue.second
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 2 else {
            for subview in subviews {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
            }
            return
        }
        let clampedReveal = min(max(reveal, 0), 1)
        let visibleTrailing = clampedReveal * trailingWidth
        let primaryWidth = max(0, bounds.width - visibleTrailing)
        subviews[0].place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: primaryWidth, height: bounds.height)
        )
        let trailingX = reduceMotion ? bounds.maxX - trailingWidth : bounds.minX + primaryWidth
        subviews[1].place(
            at: CGPoint(x: trailingX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: trailingWidth, height: bounds.height)
        )
    }
}

private struct ContentWorkbenchPane: View {
    private enum SidePane: Hashable {
        case hidden
        case overview
        case task
    }

    @Bindable var store: K9Store
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("k9.workbenchConversationWidth") private var storedConversationWidth = 0.0
    @State private var dragStartWidth: CGFloat?

    private var openTask: TaskRecord? {
        store.selectedWorkbenchTaskId.flatMap { store.task(for: $0) }
    }

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.width
            let task = openTask
            let canShowPanel = total >= ContentView.workbenchPanelMinimumPaneWidth
            let sidePane: SidePane = task != nil ? .task : canShowPanel && !store.isWorkbenchPanelCollapsed ? .overview : .hidden
            let coversConversation = task != nil && !canShowPanel
            let conversationWidth = resolvedConversationWidth(total: total)
            let showsInlineSidePane = sidePane != .hidden && !coversConversation
            let targetTrailingWidth: CGFloat = sidePane == .task
                ? max(0, total - conversationWidth)
                : ContentView.workbenchPanelWidth
            K9TrailingCollapsibleSplit(
                reveal: showsInlineSidePane ? 1 : 0,
                trailingWidth: targetTrailingWidth,
                reduceMotion: reduceMotion
            ) {
                WorkbenchAgentView(
                    store: store,
                    canShowTaskPanel: canShowPanel,
                    isSidePaneVisible: sidePane != .hidden
                )
                .k9RaisedPanel(isLeading: true)
                .disabled(coversConversation)
                .accessibilityHidden(coversConversation)

                ZStack {
                    if canShowPanel {
                        WorkbenchContextPanel(store: store)
                            .opacity(sidePane == .overview ? 1 : 0)
                            .allowsHitTesting(sidePane == .overview)
                            .disabled(sidePane != .overview)
                            .accessibilityHidden(sidePane != .overview)
                    }
                    if sidePane == .task && !coversConversation {
                        taskPane(task, coversConversation: false)
                    }
                }
                .overlay(alignment: .leading) {
                    if sidePane == .task && !coversConversation {
                        K9ColumnResizeDivider(
                            onDragBegan: {
                                dragStartWidth = conversationWidth
                            },
                            onDragChanged: { delta in
                                storedConversationWidth = Double((dragStartWidth ?? conversationWidth) + delta)
                            },
                            onDragEnded: {
                                storedConversationWidth = Double(conversationWidth)
                                dragStartWidth = nil
                            },
                            onReset: {
                                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                    storedConversationWidth = 0
                                }
                            }
                        )
                    }
                }
                .opacity(showsInlineSidePane ? 1 : 0)
                .allowsHitTesting(showsInlineSidePane)
                .disabled(!showsInlineSidePane)
                .accessibilityHidden(!showsInlineSidePane)
            }
            .overlay {
                if coversConversation {
                    taskPane(task, coversConversation: true)
                }
            }
            .clipped()
            .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: sidePane)
        }
    }

    private var slide: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity)
    }

    @ViewBuilder
    private func taskPane(_ task: TaskRecord?, coversConversation: Bool) -> some View {
        if let task {
            WorkbenchTaskPane(
                store: store,
                task: task,
                siblings: siblings,
                onOpenLightbox: onOpenLightbox
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .k9RaisedPanel(isLeading: coversConversation)
            .background(K9Surface.baseBackground(colorScheme))
            .transition(coversConversation ? slide : .opacity)
        }
    }

    private var siblings: [TaskRecord] {
        guard let session = store.selectedWorkbenchSession else { return [] }
        return store.workbenchInvolvedTasks(messages: store.selectedWorkbenchMessages ?? [], session: session).map(\.task)
    }

    private func resolvedConversationWidth(total: CGFloat) -> CGFloat {
        let preferred = storedConversationWidth > 0 ? CGFloat(storedConversationWidth) : min(470, total * 0.42)
        return min(max(preferred, 380), max(380, total - 420))
    }
}

private struct ContentTaskSplitPane: View {
    @Bindable var store: K9Store
    let layoutMode: K9LayoutMode
    let rightPaneWidth: CGFloat
    @Binding var taskListWidth: Double
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void
    var onRequestPublishDraft: (DraftRecord) -> Void
    var onRequestMergePR: (MergePRContext) -> Void
    var onRequestMergeStack: (MergeStackContext) -> Void
    var onRequestCreatePR: (CreatePRContext) -> Void
    var onRequestMergeLocal: (MergeLocalContext) -> Void
    var onRequestCloseTask: (CloseTaskContext) -> Void
    var onRequestRejectEvaluation: (RejectEvaluationContext) -> Void
    var onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.k9LeadingPanelMargin) private var leadingPanelMargin
    @State private var taskListDragStartWidth: CGFloat?
    @State private var compactShowsDetail = false
    @State private var lastOpenedTaskId: String?

    var body: some View {
        GeometryReader { splitGeo in
            let usesSinglePane = layoutMode == .compact || splitGeo.size.width < 600
            if usesSinglePane {
                singlePaneSplitContent(width: splitGeo.size.width)
            } else {
                let minListWidth: CGFloat = splitGeo.size.width < 760 ? 228 : 260
                let minDetailWidth: CGFloat = splitGeo.size.width < 760 ? 340 : 420
                let maxAllowedList = max(minListWidth, min(460, splitGeo.size.width - minDetailWidth))
                let resolvedListWidth = min(max(CGFloat(taskListWidth), minListWidth), maxAllowedList)
                let isSecondaryCollapsed = store.isSecondarySidebarCollapsed && store.selectedTask != nil
                let resolvedDetailWidth = max(
                    0,
                    splitGeo.size.width
                        - (isSecondaryCollapsed ? leadingPanelMargin : resolvedListWidth)
                        - K9Layout.panelMargin
                )
                K9LeadingCollapsibleSplit(
                    reveal: isSecondaryCollapsed ? 0 : 1,
                    leadingWidth: resolvedListWidth,
                    collapsedLeadingInset: leadingPanelMargin,
                    reduceMotion: reduceMotion
                ) {
                    TaskListView(
                        store: store,
                        onRequestForceApproveEvaluation: onRequestForceApproveEvaluation
                    )
                    .opacity(isSecondaryCollapsed ? 0 : 1)
                    .allowsHitTesting(!isSecondaryCollapsed)
                    .disabled(isSecondaryCollapsed)
                    .accessibilityHidden(isSecondaryCollapsed)

                    detailPaneView(
                        isLeading: false,
                        inspectorWidth: resolvedDetailWidth,
                        onBackToList: nil
                    )
                    .overlay(alignment: .leading) {
                        K9ColumnResizeDivider(
                            onDragBegan: {
                                taskListDragStartWidth = resolvedListWidth
                            },
                            onDragChanged: { delta in
                                let base = taskListDragStartWidth ?? resolvedListWidth
                                let next = min(max(base + delta, minListWidth), maxAllowedList)
                                taskListWidth = Double(next)
                            },
                            onDragEnded: {
                                taskListDragStartWidth = nil
                            },
                            onReset: {
                                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                    taskListWidth = 340
                                }
                            }
                        )
                        .opacity(isSecondaryCollapsed ? 0 : 1)
                        .allowsHitTesting(!isSecondaryCollapsed)
                    }
                }
                .clipped()
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: isSecondaryCollapsed)
            }
        }
        .onChange(of: store.selectedTab) { _, _ in
            if store.userOpenedTaskId == lastOpenedTaskId {
                compactShowsDetail = false
            }
        }
        .onChange(of: store.userOpenedTaskId) { _, newId in
            lastOpenedTaskId = newId
            if newId != nil, store.selectedTab.showsTaskList {
                compactShowsDetail = true
            }
        }
        .onChange(of: store.isSecondarySidebarCollapsed) { _, _ in
            guard layoutMode == .compact || rightPaneWidth < 600 else { return }
            if store.selectedTab.showsTaskList, store.selectedTask != nil {
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    compactShowsDetail.toggle()
                }
            }
        }
        .onChange(of: store.searchFocusRequestId) { _, _ in
            guard layoutMode == .compact || rightPaneWidth < 600 else { return }
            if store.selectedTab.showsTaskList && compactShowsDetail {
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    compactShowsDetail = false
                }
                DispatchQueue.main.async {
                    store.searchFocusRequestId += 1
                }
            }
        }
    }

    @ViewBuilder
    private func singlePaneSplitContent(width: CGFloat) -> some View {
        let showDetail = compactShowsDetail && store.selectedTask != nil
        let detailWidth = max(0, width - leadingPanelMargin - K9Layout.panelMargin)

        ZStack {
            if showDetail {
                detailPaneView(isLeading: true, inspectorWidth: detailWidth, onBackToList: {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        compactShowsDetail = false
                    }
                })
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            } else {
                TaskListView(
                    store: store,
                    onRequestForceApproveEvaluation: onRequestForceApproveEvaluation,
                    onOpenDetail: {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            compactShowsDetail = true
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
            }
        }
        .clipped()
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: showDetail)
    }

    private func detailPaneView(
        isLeading: Bool,
        inspectorWidth: CGFloat,
        onBackToList: (() -> Void)?
    ) -> some View {
        InspectorView(
            store: store,
            onOpenLightbox: onOpenLightbox,
            onRequestPublishDraft: onRequestPublishDraft,
            onRequestMergePR: onRequestMergePR,
            onRequestMergeStack: onRequestMergeStack,
            onRequestCreatePR: onRequestCreatePR,
            onRequestMergeLocal: onRequestMergeLocal,
            onRequestCloseTask: onRequestCloseTask,
            onRequestRejectEvaluation: onRequestRejectEvaluation,
            onRequestForceApproveEvaluation: onRequestForceApproveEvaluation,
            onBackToList: onBackToList,
            backLabel: store.selectedTab.title,
            inspectorWidth: inspectorWidth
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .k9RaisedPanel(isLeading: isLeading)
    }
}

private struct ContentToastOverlayView: View {
    @Bindable var store: K9Store
    let windowWidth: CGFloat
    let windowHeight: CGFloat
    let dockedLivePanelWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let toastMaxWidth = min(380, max(220, windowWidth - 28))
        let baseTrailing: CGFloat = dockedLivePanelWidth + K9Layout.floatingInset
        let isSideChatOnRight = !store.isSideChatSuppressed && store.sideChatDockSide == .right
        let sideChatFloatingW = min(max(320, CGFloat(store.sideChatFloatingWidth)), max(320, windowWidth - dockedLivePanelWidth - 48))
        let sideChatFloatingH = min(max(340, CGFloat(store.sideChatFloatingHeight)), max(340, windowHeight - K9Surface.topChromeHeight - 48))
        let fitsBesideExpanded = (windowWidth - dockedLivePanelWidth - sideChatFloatingW - 44) >= 260
        let toastTrailing: CGFloat = {
            if isSideChatOnRight && store.isSideChatExpanded && fitsBesideExpanded {
                return dockedLivePanelWidth + sideChatFloatingW + K9Layout.floatingInset + 12
            }
            return baseTrailing
        }()
        let toastBottom: CGFloat = {
            guard isSideChatOnRight else { return 64 }
            if store.isSideChatExpanded {
                return fitsBesideExpanded ? K9Layout.floatingInset : sideChatFloatingH + K9Layout.floatingInset + 8
            }
            return 64 + CGFloat(store.sideChatDockVerticalOffset)
        }()

        VStack(alignment: .trailing, spacing: 8) {
            if let error = store.errorMessage {
                K9Toast(tone: .failed, message: error) {
                    K9RowHoverButton(symbolName: "xmark", help: String(localized: "Dismiss Error")) {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.clearError()
                        }
                    }
                }
                .frame(maxWidth: toastMaxWidth, alignment: .trailing)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }

            if let notice = store.noticeMessage, store.errorMessage == nil, store.selectedTab != .liveRex {
                K9Toast(tone: .done, message: notice)
                    .frame(maxWidth: min(340, toastMaxWidth), alignment: .trailing)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.trailing, toastTrailing)
        .padding(.bottom, toastBottom)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.errorMessage)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.noticeMessage)
        .task(id: store.noticeMessage) {
            guard store.noticeMessage != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    store.clearNotice()
                }
            }
        }
    }
}
