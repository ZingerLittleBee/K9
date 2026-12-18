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
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.settings)
                    }
                }
                .keyboardShortcut(",", modifiers: [.command])
            }

            CommandGroup(replacing: .newItem) {
                Button(
                    store.scopeHasGitHubRepo
                        ? String(localized: "New Task or Enqueue...")
                        : String(localized: "New Task...")
                ) {
                    isEnqueueSheetPresented = true
                }
                .keyboardShortcut("n", modifiers: [.command])

                Button("New Conversation") {
                    store.startWorkbenchConversation()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .sidebar) {
                Button("Toggle Sidebar") {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                        store.toggleSidebar()
                    }
                }
                .keyboardShortcut("/", modifiers: [.command])

                Button(
                    store.isSecondarySidebarEffectivelyCollapsed
                        ? String(localized: "Show List Sidebar")
                        : String(localized: "Hide List Sidebar")
                ) {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) {
                        store.toggleSecondarySidebar()
                    }
                }
                .keyboardShortcut("b", modifiers: [.command])
                .disabled(!store.canToggleSecondarySidebar)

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

                Button("Workbench") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.workbench)
                    }
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button("In Progress") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.inProgress)
                    }
                }
                .keyboardShortcut("2", modifiers: [.command])

                Button("Pull Requests") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.prs)
                    }
                }
                .keyboardShortcut("3", modifiers: [.command])

                Button("Issues") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.issues)
                    }
                }
                .keyboardShortcut("4", modifiers: [.command])

                Button("Feature Evaluation") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.evaluations)
                    }
                }
                .keyboardShortcut("5", modifiers: [.command])

                Button("Local Branches") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.local)
                    }
                }
                .keyboardShortcut("6", modifiers: [.command])

                Button("Needs You") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.inbox)
                    }
                }
                .keyboardShortcut("7", modifiers: [.command])

                Button("Live Rex") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.liveRex)
                    }
                }
                .keyboardShortcut("8", modifiers: [.command])

                Button("Runtime & Logs") {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        store.selectTab(.runtime)
                    }
                }
                .keyboardShortcut("9", modifiers: [.command])

                Divider()

                Button("Open Live Rex Terminal") {
                    if store.selectedTab.showsTaskList, store.activeInspectorTask != nil {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            store.inspectorTab = .liveRex
                        }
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

                Button("Run Garbage Collection") {
                    Task { await store.runGC() }
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!store.connectionState.isConnected)

                Divider()

                Button("Cycle API Provider") {
                    Task { await store.cycleProvider() }
                }
                .disabled(!store.connectionState.isConnected)

                Button("Cycle Rex Engine") {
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
