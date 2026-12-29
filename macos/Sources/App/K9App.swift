import AppKit
import SwiftUI

final class K9AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: K9Store?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.terminalManager.shutdownForTermination(timeout: 0.5)
    }
}

@main
struct K9App: App {
    @NSApplicationDelegateAdaptor(K9AppDelegate.self) private var appDelegate
    @State private var store = K9Store()
    @State private var isEnqueueSheetPresented = false
    @State private var textScale = K9TextScale.shared
    private let appUpdater: K9AppUpdater
    private let commandLineTool: K9CommandLineTool

    init() {
        K9Scrollers.install()
        K9FocusRings.install()
        appUpdater = K9AppUpdater()
        commandLineTool = K9CommandLineTool()
    }

    private var secondarySidebarMenuTitle: String {
        let isCollapsed = store.isSecondarySidebarEffectivelyCollapsed
        if store.selectedTab == .workbench {
            return isCollapsed ? String(localized: "Show Task Panel") : String(localized: "Hide Task Panel")
        }
        return isCollapsed ? String(localized: "Show List Sidebar") : String(localized: "Hide List Sidebar")
    }

    private var canUseLiveRexCommands: Bool {
        store.selectedTab == .liveRex
            && !isEnqueueSheetPresented
            && !store.setupGuidePresented
            && store.editingDocumentProject == nil
    }

    private var activeLiveRexDescriptor: K9TerminalDescriptor? {
        guard canUseLiveRexCommands else { return nil }
        return store.terminalManager.activeDescriptor(in: store)
    }

    private var canTriggerTerminalMenuShortcut: Bool {
        NSApp.modalWindow == nil
            && NSApp.keyWindow?.attachedSheet == nil
            && NSApp.keyWindow?.sheetParent == nil
            && NSApp.mainWindow?.attachedSheet == nil
            && !(NSApp.keyWindow?.firstResponder is NSText)
            && !(NSApp.keyWindow?.firstResponder is NSTextField)
    }

    var body: some Scene {
        WindowGroup("K9") {
            ContentView(
                store: store,
                isEnqueueSheetPresented: $isEnqueueSheetPresented,
                appUpdater: appUpdater,
                commandLineTool: commandLineTool
            )
                .onAppear {
                    appDelegate.store = store
                    DispatchQueue.main.async {
                        guard K9LaunchLocation.confirmLaunch() else { return }
                        store.start()
                    }
                }
        }
        .defaultSize(width: 1320, height: 840)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                #if !DEBUG
                CheckForUpdatesView(updater: appUpdater)
                Button("Install Command Line Tool…") {
                    commandLineTool.install()
                }
                .disabled(!commandLineTool.canInstall)
                #endif
                Button("Setup Guide…") {
                    store.openSetupGuide()
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    store.selectTab(.settings)
                }
                .keyboardShortcut(",", modifiers: [.command])
            }

            CommandGroup(replacing: .newItem) {
                Button("New Task…") {
                    isEnqueueSheetPresented = true
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("New Conversation") {
                    store.startWorkbenchConversation()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .sidebar) {
                Button(
                    store.isSidebarEffectivelyVisible
                        ? String(localized: "Hide Sidebar")
                        : String(localized: "Show Sidebar")
                ) {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                        store.toggleSidebar()
                    }
                }
                .keyboardShortcut("/", modifiers: [.command])

                Button(secondarySidebarMenuTitle) {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                        store.toggleSecondarySidebar()
                    }
                }
                .keyboardShortcut("b", modifiers: [.command])
                .disabled(!store.canToggleSecondarySidebar)

                SideChatCommand(store: store)

                Button("Switch Project or Repository…") {
                    store.requestToggleScopeSwitcher()
                }
                .keyboardShortcut("k", modifiers: [.command])
                .disabled(!store.canOpenScopeSwitcher)

                Divider()

                Button("Back") {
                    store.goBack()
                }
                .keyboardShortcut("[", modifiers: [.command])
                .disabled(!store.canGoBack)

                Button("Forward") {
                    store.goForward()
                }
                .keyboardShortcut("]", modifiers: [.command])
                .disabled(!store.canGoForward)

                Divider()

                Button(K9Tab.overview.title) {
                    store.selectTab(.overview)
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button(K9Tab.workbench.title) {
                    store.selectTab(.workbench)
                }
                .keyboardShortcut("2", modifiers: [.command])

                Button(K9Tab.prs.title) {
                    store.selectTab(.prs)
                }
                .keyboardShortcut("3", modifiers: [.command])

                Button(K9Tab.issues.title) {
                    store.selectTab(.issues)
                }
                .keyboardShortcut("4", modifiers: [.command])

                Button(K9Tab.evaluations.title) {
                    store.selectTab(.evaluations)
                }
                .keyboardShortcut("5", modifiers: [.command])

                Button(K9Tab.local.title) {
                    store.selectTab(.local)
                }
                .keyboardShortcut("6", modifiers: [.command])

                Button(K9Tab.comments.title) {
                    store.selectTab(.comments)
                }
                .keyboardShortcut("7", modifiers: [.command])

                Button(K9Tab.liveRex.title) {
                    store.selectTab(.liveRex)
                }
                .keyboardShortcut("8", modifiers: [.command])

                Button(K9Tab.runtime.title) {
                    store.selectTab(.runtime)
                }
                .keyboardShortcut("9", modifiers: [.command])

                Divider()

                Button("Open in Live Rex") {
                    if store.selectedTab.showsTaskList, store.activeInspectorTask != nil {
                        store.inspectorTab = .liveRex
                    } else if store.selectedTab == .workbench,
                              let task = store.selectedWorkbenchTaskId.flatMap({ store.task(for: $0) })
                    {
                        Task { await store.openTaskInLiveRex(task) }
                    } else {
                        store.selectTab(.liveRex)
                    }
                }
                .keyboardShortcut("l", modifiers: [.command])

                Divider()

                Button("Make Text Bigger") {
                    textScale.enlarge()
                }
                .keyboardShortcut("+", modifiers: [.command])
                .disabled(!textScale.canEnlarge)

                Button("Make Text Normal Size") {
                    textScale.reset()
                }
                .keyboardShortcut("0", modifiers: [.command])
                .disabled(textScale.isDefault)

                Button("Make Text Smaller") {
                    textScale.shrink()
                }
                .keyboardShortcut("-", modifiers: [.command])
                .disabled(!textScale.canShrink)
            }

            CommandMenu("Terminal") {
                Button("New Tab") {
                    store.terminalManager.requestNewTab()
                }
                .keyboardShortcut("t", modifiers: [.command])
                .disabled(!canUseLiveRexCommands)

                Button("New Rex Session") {
                    store.terminalManager.requestNewSession()
                }
                .disabled(!canUseLiveRexCommands)

                Divider()

                Button("Split Right") {
                    guard canTriggerTerminalMenuShortcut else { return }
                    store.terminalManager.splitActivePane(direction: .horizontal)
                }
                .keyboardShortcut("d", modifiers: [.command])
                .disabled(!canUseLiveRexCommands || store.terminalManager.activeTabId == nil)

                Button("Split Down") {
                    guard canTriggerTerminalMenuShortcut else { return }
                    store.terminalManager.splitActivePane(direction: .vertical)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!canUseLiveRexCommands || store.terminalManager.activeTabId == nil)

                Divider()

                Button("Rename Tab…") {
                    guard canTriggerTerminalMenuShortcut, let active = activeLiveRexDescriptor else { return }
                    store.terminalManager.requestRenameTab(active)
                }
                .disabled(activeLiveRexDescriptor == nil)

                Button(
                    activeLiveRexDescriptor.map { store.isLiveRexTabMuted($0.id) } == true
                        ? String(localized: "Unmute Tab")
                        : String(localized: "Mute Tab")
                ) {
                    guard canTriggerTerminalMenuShortcut, let active = activeLiveRexDescriptor else { return }
                    store.toggleLiveRexTabMute(active.id)
                }
                .disabled(activeLiveRexDescriptor.map(\.isRemote) ?? true)

                Button(
                    activeLiveRexDescriptor.map { store.isLiveRexTabUnread($0.id) } == true
                        ? String(localized: "Mark as Read")
                        : String(localized: "Mark as Unread")
                ) {
                    guard canTriggerTerminalMenuShortcut, let active = activeLiveRexDescriptor else { return }
                    store.toggleLiveRexTabUnread(active.id, isActiveTab: true)
                }
                .keyboardShortcut("u", modifiers: [.option, .command])
                .disabled(activeLiveRexDescriptor.map(\.isRemote) ?? true)

                Divider()

                Button("Move Tab Up") {
                    guard canTriggerTerminalMenuShortcut, let active = activeLiveRexDescriptor else { return }
                    Task { @MainActor in
                        await store.terminalManager.moveTabUp(active, store: store)
                    }
                }
                .keyboardShortcut(.upArrow, modifiers: [.control, .shift])
                .disabled(
                    activeLiveRexDescriptor.map { !store.terminalManager.canMoveTabUp($0, store: store) } ?? true
                )

                Button("Move Tab Down") {
                    guard canTriggerTerminalMenuShortcut, let active = activeLiveRexDescriptor else { return }
                    Task { @MainActor in
                        await store.terminalManager.moveTabDown(active, store: store)
                    }
                }
                .keyboardShortcut(.downArrow, modifiers: [.control, .shift])
                .disabled(
                    activeLiveRexDescriptor.map { !store.terminalManager.canMoveTabDown($0, store: store) } ?? true
                )

                Divider()

                Button("Close Terminal") {
                    store.terminalManager.requestCloseActivePane()
                }
                .disabled(!canUseLiveRexCommands || store.terminalManager.activeTabId == nil)

                Button("Close Tab") {
                    store.terminalManager.requestCloseActiveTab()
                }
                .disabled(!canUseLiveRexCommands || store.terminalManager.activeTabId == nil)
            }

            CommandMenu("Server") {
                Button("Sync Now") {
                    Task { await store.syncNow() }
                }
                .keyboardShortcut("r", modifiers: [.command])
                .disabled(!store.connectionState.isConnected || !store.anyRepoHasGitHubSync)

                Button(store.serverPaused == true ? String(localized: "Resume Polling") : String(localized: "Pause Polling")) {
                    Task { await store.togglePausePolling() }
                }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(!store.connectionState.isConnected || !store.anyRepoHasGitHubSync)

                Button("Archive Finished Tasks") {
                    Task { await store.runGC() }
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!store.connectionState.isConnected)

                Divider()

                Button("Use Next API Provider") {
                    Task { await store.cycleProvider() }
                }
                .disabled(!store.connectionState.isConnected)

                Button("Use Next Engine") {
                    Task { await store.cycleEngine() }
                }
                .disabled(!store.connectionState.isConnected)

                Divider()

                if store.connectionState.isConnected {
                    Button("Stop K9 Server") {
                        Task { await store.stopServer() }
                    }
                } else {
                    Button("Start K9 Server") {
                        Task { await store.startServer() }
                    }
                }
            }
        }
    }
}

private struct SideChatCommand: View {
    let store: K9Store

    var body: some View {
        Button(
            store.isSideChatExpanded
                ? String(localized: "Hide Side Chat")
                : String(localized: "Show Side Chat")
        ) {
            withAnimation(K9Motion.revealSpring(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                store.toggleSideChat(focusComposer: true)
            }
        }
        .keyboardShortcut("j", modifiers: [.command])
        .disabled(store.isSideChatSuppressed)
    }
}
