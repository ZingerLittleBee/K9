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

    private var sidebarOccupiedWidth: CGFloat {
        showsInlineSidebar ? Self.sidebarWidth + 0.5 : 0
    }

    private var secondarySidebarOccupiedWidth: CGFloat {
        switch store.selectedTab {
        case .liveRex:
            if rightPaneWidth >= 700 && !store.terminalManager.isRailCollapsed {
                return 248.5
            }
            return 0
        case .overview, .prs, .issues, .evaluations, .local:
            let usesSinglePane = layoutMode == .compact || rightPaneWidth < 600
            let isSecondaryCollapsed = store.isSecondarySidebarCollapsed && store.selectedTask != nil
            guard !usesSinglePane, !isSecondaryCollapsed else { return 0 }
            let minListWidth: CGFloat = rightPaneWidth < 760 ? 228 : 260
            let minDetailWidth: CGFloat = rightPaneWidth < 760 ? 340 : 420
            let maxAllowedList = max(minListWidth, min(460, rightPaneWidth - minDetailWidth))
            return min(max(CGFloat(taskListWidth), minListWidth), maxAllowedList) + 1
        case .comments:
            guard rightPaneWidth >= 640 else { return 0 }
            let minList: CGFloat = 300
            let maxList = max(minList, min(560, rightPaneWidth - 400))
            return min(max(CGFloat(commentsListWidth), minList), maxList) + 1
        case .workbench, .runtime, .settings:
            return 0
        }
    }

    private var sideChatStageLeadingWidth: CGFloat {
        sidebarOccupiedWidth + secondarySidebarOccupiedWidth
    }

    private var rightPaneWidth: CGFloat {
        let sidebarReservation: CGFloat = showsInlineSidebar ? Self.sidebarWidth + 0.5 : 0
        let livePanelReservation: CGFloat = dockedLivePanelWidth > 0 ? dockedLivePanelWidth + 0.5 : 0
        return max(0, windowWidth - sidebarReservation - livePanelReservation)
    }

    private var showsNavigationControls: Bool {
        showsInlineSidebar || rightPaneWidth >= 560
    }

    private var topBarTitleLeading: CGFloat {
        if showsInlineSidebar {
            return 14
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
                    if showsInlineSidebar {
                        SidebarView(store: store, showsTopWordmark: true)
                            .frame(width: Self.sidebarWidth)
                            .transition(.move(edge: .leading).combined(with: .opacity))

                        Rectangle()
                            .fill(K9Surface.columnSeam(colorScheme))
                            .frame(width: 0.5)
                    }

                    rightPane
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()

                    if isLiveSimulatorDocked, let activeSimUdid = store.activeSimulatorUdid {
                        Rectangle()
                            .fill(K9Surface.columnSeam(colorScheme))
                            .frame(width: 0.5)

                        K9LiveSimulatorPanel(store: store, udid: activeSimUdid)
                            .frame(width: dockedLivePanelWidth)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    } else if isLivePreviewDocked, let previewTaskId = store.activePreviewTaskId {
                        Rectangle()
                            .fill(K9Surface.columnSeam(colorScheme))
                            .frame(width: 0.5)

                        K9LivePreviewPanel(store: store, taskId: previewTaskId)
                            .frame(width: dockedLivePanelWidth)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: showsInlineSidebar)
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.activeSimulatorUdid)
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.activePreviewTaskId)

                if !usesInlineSidebar && isSidebarDrawerPresented {
                    sidebarDrawerOverlay
                        .zIndex(20)
                }

                SidebarToggleButton(
                    isShown: usesInlineSidebar ? !store.isSidebarCollapsed : isSidebarDrawerPresented,
                    isDrawerOpen: !usesInlineSidebar && isSidebarDrawerPresented,
                    colorScheme: colorScheme,
                    leadingPadding: Self.sidebarToggleLeading
                ) {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        if usesInlineSidebar {
                            store.toggleSidebar()
                        } else {
                            isSidebarDrawerPresented.toggle()
                        }
                    }
                }
                .zIndex(30)

                if showsNavigationControls {
                    NavigationControlsView(
                        store: store,
                        leadingPadding: showsInlineSidebar ? Self.expandedNavigationLeading : Self.collapsedNavigationLeading
                    )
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
        .background(K9Surface.canvasBackground(colorScheme).ignoresSafeArea())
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
        let drawerWidth = min(Self.sidebarWidth, max(220, windowWidth - 52))
        return ZStack(alignment: .leading) {
            Color.black.opacity(colorScheme == .dark ? 0.44 : 0.22)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        isSidebarDrawerPresented = false
                    }
                }
                .transition(.opacity)

            HStack(spacing: 0) {
                SidebarView(store: store, showsTopWordmark: false) {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        isSidebarDrawerPresented = false
                    }
                }
                .frame(width: drawerWidth)

                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(width: 0.5)
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 20, x: 4, y: 0)
            .transition(.move(edge: .leading))
        }
    }

    fileprivate static let sidebarWidth: CGFloat = 248
    fileprivate static let workbenchPanelWidth: CGFloat = 300
    fileprivate static let workbenchPanelMinimumPaneWidth: CGFloat = 800
    private static let sidebarToggleLeading: CGFloat = 78
    private static let chromeButtonWidth: CGFloat = 26
    fileprivate static let navigationButtonSpacing: CGFloat = 2
    private static let navigationWidth = chromeButtonWidth * 2 + navigationButtonSpacing
    private static let expandedNavigationLeading = sidebarWidth - 10 - navigationWidth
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
        .background(K9Surface.canvasBackground(colorScheme))
    }

    @ViewBuilder
    private var livePanelOverlay: some View {
        let isFullWidthOverlay = layoutMode == .compact
        ZStack(alignment: .trailing) {
            if !isFullWidthOverlay {
                Color.black.opacity(colorScheme == .dark ? 0.40 : 0.18)
                    .onTapGesture {
                        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                            if store.activeSimulatorUdid != nil {
                                store.closeSimulator()
                            } else {
                                store.closePreview()
                            }
                        }
                    }
                    .transition(.opacity)
            }

            HStack(spacing: 0) {
                if !isFullWidthOverlay {
                    Rectangle()
                        .fill(K9Surface.columnSeam(colorScheme))
                        .frame(width: 0.5)
                }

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
            .shadow(color: isFullWidthOverlay ? .clear : .black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 20, x: -4, y: 0)
            .transition(.move(edge: .trailing))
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
                if tab.showsTaskList || tab == .settings || tab == .comments {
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
            || lightboxContext != nil
            || pendingPublishDraft != nil
            || mergePRContext != nil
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
            : String(localized: "Close \"\(title)\"?")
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
            alert.messageText = String(localized: "Close terminal while \(agentInfo.agentName) is working?")
        } else {
            alert.messageText = String(localized: "Close terminal running \(agentInfo.agentName)?")
        }
        if agentInfo.isMultiPane {
            if let detail = agentInfo.statusMessage, !detail.isEmpty {
                alert.informativeText = String(localized: "\(agentInfo.agentName) is running in this pane (\(detail)). Closing it will terminate the session.")
            } else {
                alert.informativeText = String(localized: "\(agentInfo.agentName) is running in this pane. Closing it will terminate the session.")
            }
        } else {
            if let detail = agentInfo.statusMessage, !detail.isEmpty {
                alert.informativeText = String(localized: "\(agentInfo.agentName) is running in this terminal (\(detail)). Closing it will terminate the session.")
            } else {
                alert.informativeText = String(localized: "\(agentInfo.agentName) is running in this terminal. Closing it will terminate the session.")
            }
        }

        let closeButton = alert.addButton(withTitle: String(localized: "Close"))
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

private struct SidebarToggleButton: View {
    let isShown: Bool
    let isDrawerOpen: Bool
    let colorScheme: ColorScheme
    let leadingPadding: CGFloat
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "sidebar.left")
                .font(.k9Icon(13, weight: .regular))
                .foregroundStyle(isHovered || isDrawerOpen ? Color.primary : K9TextColor.secondary)
                .frame(width: 26, height: 24, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isHovered
                                ? K9Surface.hoverFill(colorScheme)
                                : (isDrawerOpen ? K9Surface.subtleFill(colorScheme) : Color.clear)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(
            isShown
                ? String(localized: "Hide Sidebar")
                : String(localized: "Show Sidebar")
        )
        .help(isShown ? String(localized: "Hide Sidebar (⌘/)") : String(localized: "Show Sidebar (⌘/)"))
        .frame(height: K9Surface.topChromeHeight, alignment: .center)
        .padding(.leading, leadingPadding)
    }
}

private struct TopChromeIconButton: View {
    let symbol: String
    let disabled: Bool
    let label: String
    let help: String
    var isActive: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let highlighted = isHovered && !disabled
        Button(action: action) {
            Image(systemName: symbol)
                .font(.k9Icon(12, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : (highlighted ? Color.primary : K9TextColor.secondary))
                .frame(width: 26, height: 24, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isActive
                                ? Color.accentColor.opacity(0.14)
                                : (highlighted ? K9Surface.hoverFill(colorScheme) : Color.clear)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(label)
        .help(help)
    }
}

private struct NavigationControlsView: View {
    @Bindable var store: K9Store
    let leadingPadding: CGFloat

    var body: some View {
        HStack(spacing: ContentView.navigationButtonSpacing) {
            TopChromeIconButton(
                symbol: "chevron.left",
                disabled: !store.canGoBack,
                label: String(localized: "Back"),
                help: String(localized: "Back (⌘[)")
            ) {
                store.goBack()
            }
            TopChromeIconButton(
                symbol: "chevron.right",
                disabled: !store.canGoForward,
                label: String(localized: "Forward"),
                help: String(localized: "Forward (⌘])")
            ) {
                store.goForward()
            }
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
    @Environment(\.colorScheme) private var colorScheme
    @State private var openTopPopoverId: String?

    private var showsHeaderSubtitle: Bool {
        topBarContentWidth >= 680
    }

    private var usesCompactHarnessMenus: Bool {
        topBarContentWidth < 530
    }

    private var collapsesTopActionsIntoMenu: Bool {
        topBarContentWidth < 370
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
            return store.overviewItems.count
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
        } else if store.selectedTab == .comments {
            let unread = store.unreadCommentDisplayCount
            if unread > 0 {
                parts.append(String(localized: "\(String(unread)) unread"))
            }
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
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(store.selectedTab.title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if showsHeaderSubtitle {
                    Text(headerSubtitleText)
                        .font(.k9(.caption, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if store.isPerformingAction {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 14, height: 14, alignment: .center)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.leading, topBarTitleLeading)
            .allowsHitTesting(false)

            HStack(alignment: .center, spacing: usesCompactHarnessMenus ? 2 : 4) {
                TopHarnessMenuButton(
                    id: "provider",
                    activeValue: store.activeProvider,
                    sectionTitle: String(localized: "Choose API Provider"),
                    options: store.availableProviders,
                    chainLabel: store.providerChainLabel,
                    effort: store.providerEffort,
                    fallbackSymbol: "cpu",
                    tooltip: String(localized: "API Provider: \(store.providerChainLabel ?? "-") (Click to choose)"),
                    compact: usesCompactHarnessMenus,
                    isDisabled: !store.connectionState.isConnected || store.isPerformingAction || store.availableProviders.isEmpty,
                    openPopoverId: $openTopPopoverId,
                    onSelect: { provider in
                        Task { await store.setProvider(provider) }
                    }
                )

                TopHarnessMenuButton(
                    id: "engine",
                    activeValue: store.activeEngine,
                    sectionTitle: String(localized: "Choose Rex Engine"),
                    options: store.availableEngines,
                    chainLabel: store.engineChainLabel,
                    effort: store.engineEffort,
                    fallbackSymbol: "bolt.horizontal.circle",
                    tooltip: String(localized: "Rex Engine: \(store.engineChainLabel ?? "-") (Click to choose)"),
                    compact: usesCompactHarnessMenus,
                    isDisabled: !store.connectionState.isConnected || store.isPerformingAction || store.availableEngines.isEmpty,
                    openPopoverId: $openTopPopoverId,
                    onSelect: { engine in
                        Task { await store.setEngine(engine) }
                    }
                )

                if store.scopeHasIOSRepo && !store.simulators.isEmpty {
                    let preferredUdid = activeInspectorTask?.simulatorUdid ?? store.simulators.first?.udid
                    let isSimOpen = store.activeSimulatorUdid != nil
                    TopChromeIconButton(
                        symbol: "iphone",
                        disabled: false,
                        label: isSimOpen ? String(localized: "Hide Live Simulator") : String(localized: "Show Live Simulator"),
                        help: isSimOpen ? String(localized: "Hide Live Simulator") : String(localized: "Show Live Simulator inside K9"),
                        isActive: isSimOpen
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
                    TopChromeIconButton(
                        symbol: "globe",
                        disabled: false,
                        label: isPreviewOpen ? String(localized: "Hide Live Preview") : String(localized: "Show Live Preview"),
                        help: isPreviewOpen ? String(localized: "Hide Live Preview") : String(localized: "Show this task's live preview inside K9"),
                        isActive: isPreviewOpen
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

                if !collapsesTopActionsIntoMenu {
                    Rectangle()
                        .fill(K9Surface.hairlineBorder(colorScheme))
                        .frame(width: 1, height: 13)
                        .padding(.horizontal, 3)
                        .allowsHitTesting(false)
                }

                TopChromeIconButton(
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
                    if collapsesTopActionsIntoMenu {
                        Menu {
                            Button {
                                Task { await store.syncNow() }
                            } label: {
                                Label(String(localized: "Sync Now"), systemImage: "arrow.clockwise")
                            }
                            .disabled(!store.connectionState.isConnected || store.isPerformingAction)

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
                            .disabled(!store.connectionState.isConnected || store.isPerformingAction)
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.k9Icon(12, weight: .medium))
                                .foregroundStyle(K9TextColor.secondary)
                                .frame(width: 26, height: 24, alignment: .center)
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(String(localized: "More Actions"))
                    } else {
                        TopChromeIconButton(
                            symbol: "arrow.clockwise",
                            disabled: !store.connectionState.isConnected || store.isPerformingAction,
                            label: String(localized: "Sync Now"),
                            help: String(localized: "Sync Now with GitHub (⌘R)")
                        ) {
                            Task { await store.syncNow() }
                        }

                        TopChromeIconButton(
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
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, collapsesTopActionsIntoMenu ? 8 : 12)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: K9Surface.topChromeHeight)
        .clipped()
        .padding(.top, 0)
        .background(K9WindowDragArea())
    }
}

private struct TopHarnessMenuButton: View {
    let id: String
    let activeValue: String?
    let sectionTitle: String
    let options: [String]
    let chainLabel: String?
    let effort: String?
    let fallbackSymbol: String
    let tooltip: String
    let compact: Bool
    let isDisabled: Bool
    @Binding var openPopoverId: String?
    let onSelect: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var isOpen: Bool {
        openPopoverId == id
    }

    private var isPresented: Binding<Bool> {
        Binding<Bool>(
            get: { openPopoverId == id },
            set: { newValue in
                if newValue {
                    openPopoverId = id
                } else if openPopoverId == id {
                    openPopoverId = nil
                }
            }
        )
    }

    var body: some View {
        Button {
            openPopoverId = isOpen ? nil : id
        } label: {
            HStack(alignment: .center, spacing: compact ? 3 : 5) {
                K9HarnessIcon(name: activeValue, size: 13, fallbackSymbol: fallbackSymbol)
                if !compact {
                    ZStack(alignment: .leading) {
                        ForEach(options, id: \.self) { option in
                            Text(K9HarnessMark.displayTitle(for: option))
                                .font(.k9(.caption, weight: .medium))
                                .hidden()
                        }
                        Text(K9HarnessMark.displayTitle(for: activeValue))
                            .font(.k9(.caption, weight: .medium))
                            .foregroundStyle((isHovered || isOpen) ? Color.primary : K9TextColor.secondary)
                    }
                }
                Image(systemName: "chevron.down")
                    .font(.k9Icon(8.5, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, compact ? 5 : 8)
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
                    openPopoverId = nil
                    onSelect(selected)
                }
            )
            .focusEffectDisabled()
        }
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(tooltip)
    }
}

private struct ContentStatusBannersView: View {
    @Bindable var store: K9Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isServerStopped: Bool {
        store.connectionState == .serverStopped
    }

    private var showsServerStoppedBanner: Bool {
        isServerStopped && store.selectedTab != .settings
    }

    private var showsOutdatedServerBanner: Bool {
        !isServerStopped && store.outdatedServer != nil
    }

    private var memoryNotice: AgentMemoryNotice? {
        isServerStopped || store.outdatedServer != nil ? nil : store.memoryNotice
    }

    var body: some View {
        VStack(spacing: 0) {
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

            if let memoryNotice {
                AgentMemoryNoticeBanner(store: store, notice: memoryNotice)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
            }
        }
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: showsServerStoppedBanner)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: showsOutdatedServerBanner)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: memoryNotice != nil)
    }

    private var serverStoppedBanner: some View {
        K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                K9LineAlignedIcon(
                    symbolName: "bolt.slash.circle.fill",
                    color: K9Hue.amber.symbolColor,
                    iconSize: 14,
                    boxWidth: 16,
                    lineHeight: 16
                )
                Text("K9 server is stopped. Start the daemon to resume live polling, Rex monitoring, and IPC actions.")
                    .font(.k9(.caption, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } trailing: {
            Button {
                Task { await store.startServer() }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Start K9 Server"),
                    symbolName: "play.fill",
                    iconSize: 10,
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
}

private struct ContentTabHostView: View {
    @Bindable var store: K9Store
    let layoutMode: K9LayoutMode
    let rightPaneWidth: CGFloat
    @Binding var taskListWidth: Double
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void
    var onRequestPublishDraft: (DraftRecord) -> Void
    var onRequestMergePR: (MergePRContext) -> Void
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
        let isSidebarCollapsed = store.isSidebarCollapsed
        let hasTaskListPane = isTaskListActive || visitedTabs.contains(where: \.showsTaskList)
        let hasWorkbenchPane = activeTab == .workbench || visitedTabs.contains(.workbench)
        let hasCommentsPane = activeTab == .comments || visitedTabs.contains(.comments)
        let hasLiveRexPane = activeTab == .liveRex || visitedTabs.contains(.liveRex)
        let hasRuntimePane = activeTab == .runtime || visitedTabs.contains(.runtime)
        let hasSettingsPane = activeTab == .settings || visitedTabs.contains(.settings)

        ZStack {
            if hasTaskListPane {
                ContentTabPane(isActive: isTaskListActive, isSidebarCollapsed: isSidebarCollapsed) {
                    ContentTaskSplitPane(
                        store: store,
                        layoutMode: layoutMode,
                        rightPaneWidth: rightPaneWidth,
                        taskListWidth: $taskListWidth,
                        onOpenLightbox: onOpenLightbox,
                        onRequestPublishDraft: onRequestPublishDraft,
                        onRequestMergePR: onRequestMergePR,
                        onRequestCreatePR: onRequestCreatePR,
                        onRequestMergeLocal: onRequestMergeLocal,
                        onRequestCloseTask: onRequestCloseTask,
                        onRequestRejectEvaluation: onRequestRejectEvaluation,
                        onRequestForceApproveEvaluation: onRequestForceApproveEvaluation
                    )
                }
            }

            if hasCommentsPane {
                ContentTabPane(isActive: activeTab == .comments, isSidebarCollapsed: isSidebarCollapsed) {
                    CommentsPane(store: store, isActive: activeTab == .comments)
                }
            }

            if hasWorkbenchPane {
                ContentTabPane(isActive: activeTab == .workbench, isSidebarCollapsed: isSidebarCollapsed) {
                    ContentWorkbenchPane(
                        store: store,
                        onOpenLightbox: onOpenLightbox
                    )
                }
            }

            if hasLiveRexPane {
                ContentTabPane(isActive: activeTab == .liveRex, isSidebarCollapsed: isSidebarCollapsed) {
                    LiveRexView(store: store)
                }
            }

            if hasRuntimePane {
                ContentTabPane(isActive: activeTab == .runtime, isSidebarCollapsed: isSidebarCollapsed) {
                    RuntimeView(store: store)
                }
            }

            if hasSettingsPane {
                ContentTabPane(isActive: activeTab == .settings, isSidebarCollapsed: isSidebarCollapsed) {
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
    let isSidebarCollapsed: Bool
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
        .k9SettlesWhenColumnToggles(isSidebarCollapsed)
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

private extension View {
    func k9SettlesWhenColumnToggles<Value: Equatable>(_ value: Value) -> some View {
        transaction(value: value) { $0.animation = nil }
            .geometryGroup()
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
            HStack(spacing: 0) {
                WorkbenchAgentView(
                    store: store,
                    canShowTaskPanel: canShowPanel,
                    isSidePaneVisible: sidePane != .hidden
                )
                .frame(width: sidePane == .task && !coversConversation ? conversationWidth : nil)
                .frame(maxWidth: sidePane == .task && !coversConversation ? nil : .infinity, maxHeight: .infinity)
                .k9SettlesWhenColumnToggles(sidePane)
                .disabled(coversConversation)
                .accessibilityHidden(coversConversation)

                switch sidePane {
                case .task where !coversConversation:
                    K9ColumnResizeDivider(
                        seamColor: K9Surface.columnSeam(colorScheme),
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
                            storedConversationWidth = 0
                        }
                    )
                    taskPane(task)
                case .overview:
                    Rectangle()
                        .fill(K9Surface.columnSeam(colorScheme))
                        .frame(width: 0.5)

                    WorkbenchContextPanel(store: store)
                        .frame(width: ContentView.workbenchPanelWidth)
                        .frame(maxHeight: .infinity)
                        .transition(slide)
                default:
                    EmptyView()
                }
            }
            .overlay {
                if coversConversation {
                    taskPane(task)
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
    private func taskPane(_ task: TaskRecord?) -> some View {
        if let task {
            WorkbenchTaskPane(
                store: store,
                task: task,
                siblings: siblings,
                onOpenLightbox: onOpenLightbox
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(slide)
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
    var onRequestCreatePR: (CreatePRContext) -> Void
    var onRequestMergeLocal: (MergeLocalContext) -> Void
    var onRequestCloseTask: (CloseTaskContext) -> Void
    var onRequestRejectEvaluation: (RejectEvaluationContext) -> Void
    var onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var taskListDragStartWidth: CGFloat?
    @State private var compactShowsDetail = false
    @State private var lastOpenedTaskId: String?

    var body: some View {
        GeometryReader { splitGeo in
            let usesSinglePane = layoutMode == .compact || splitGeo.size.width < 600
            if usesSinglePane {
                singlePaneSplitContent
            } else {
                let minListWidth: CGFloat = splitGeo.size.width < 760 ? 228 : 260
                let minDetailWidth: CGFloat = splitGeo.size.width < 760 ? 340 : 420
                let maxAllowedList = max(minListWidth, min(460, splitGeo.size.width - minDetailWidth))
                let resolvedListWidth = min(max(CGFloat(taskListWidth), minListWidth), maxAllowedList)
                let isSecondaryCollapsed = store.isSecondarySidebarCollapsed && store.selectedTask != nil
                HStack(spacing: 0) {
                    if !isSecondaryCollapsed {
                        TaskListView(
                            store: store,
                            onRequestForceApproveEvaluation: onRequestForceApproveEvaluation
                        )
                        .frame(width: resolvedListWidth)
                        .frame(maxHeight: .infinity)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .leading).combined(with: .opacity)
                        )

                        K9ColumnResizeDivider(
                            seamColor: K9Surface.columnSeam(colorScheme),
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
                                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                    taskListWidth = 340
                                }
                            }
                        )
                    }

                    detailPaneView(onBackToList: nil)
                        .k9SettlesWhenColumnToggles(store.isSecondarySidebarCollapsed)
                }
                .clipped()
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: isSecondaryCollapsed)
                .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.isSecondarySidebarCollapsed)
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
            if store.selectedTab.showsTaskList && layoutMode == .compact && compactShowsDetail {
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    compactShowsDetail = false
                }
            }
        }
    }

    @ViewBuilder
    private var singlePaneSplitContent: some View {
        let showDetail = compactShowsDetail && store.selectedTask != nil

        ZStack {
            if showDetail {
                detailPaneView(onBackToList: {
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

    private func detailPaneView(onBackToList: (() -> Void)?) -> some View {
        InspectorView(
            store: store,
            onOpenLightbox: onOpenLightbox,
            onRequestPublishDraft: onRequestPublishDraft,
            onRequestMergePR: onRequestMergePR,
            onRequestCreatePR: onRequestCreatePR,
            onRequestMergeLocal: onRequestMergeLocal,
            onRequestCloseTask: onRequestCloseTask,
            onRequestRejectEvaluation: onRequestRejectEvaluation,
            onRequestForceApproveEvaluation: onRequestForceApproveEvaluation,
            onBackToList: onBackToList,
            backLabel: store.selectedTab.title
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ContentToastOverlayView: View {
    @Bindable var store: K9Store
    let windowWidth: CGFloat
    let windowHeight: CGFloat
    let dockedLivePanelWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let toastMaxWidth = min(380, max(220, windowWidth - 28))
        let baseTrailing: CGFloat = dockedLivePanelWidth > 0 ? dockedLivePanelWidth + 18 : 14
        let isSideChatOnRight = !store.isSideChatSuppressed && store.sideChatDockSide == .right
        let sideChatFloatingW = min(max(320, CGFloat(store.sideChatFloatingWidth)), max(320, windowWidth - dockedLivePanelWidth - 48))
        let sideChatFloatingH = min(max(340, CGFloat(store.sideChatFloatingHeight)), max(340, windowHeight - K9Surface.topChromeHeight - 48))
        let fitsBesideExpanded = (windowWidth - dockedLivePanelWidth - sideChatFloatingW - 44) >= 260
        let toastTrailing: CGFloat = {
            if isSideChatOnRight && store.isSideChatExpanded && fitsBesideExpanded {
                return dockedLivePanelWidth + sideChatFloatingW + 24
            }
            return baseTrailing
        }()
        let toastBottom: CGFloat = {
            guard isSideChatOnRight else { return 58 }
            if store.isSideChatExpanded {
                return fitsBesideExpanded ? 18 : sideChatFloatingH + 22
            }
            let islandBaseBottom: CGFloat = (store.selectedTab.showsTaskList && store.activeInspectorTask != nil) ? 64 : 12
            return max(58, islandBaseBottom + CGFloat(store.sideChatDockVerticalOffset) + 46)
        }()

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
                        .font(.k9(.caption, weight: .medium))
                        .lineLimit(2)
                    Button {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.clearError()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.k9Icon(10, weight: .bold))
                            .foregroundStyle(K9TextColor.secondary)
                            .frame(width: 20, height: 20, alignment: .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Dismiss error"))
                }
                .padding(.leading, 13)
                .padding(.trailing, 8)
                .padding(.vertical, 9)
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                        .strokeBorder(Color(nsColor: .systemRed).opacity(0.35), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.12), radius: 12, y: 4)
                .frame(maxWidth: toastMaxWidth, alignment: .trailing)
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
                        .font(.k9(.caption, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 10, y: 4)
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
