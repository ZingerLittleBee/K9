import AppKit
import SwiftUI

struct ContentView: View {
    @Bindable var store: K9Store
    @Binding var isEnqueueSheetPresented: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var lightboxContext: ScreenshotLightboxContext?
    @State private var pendingPublishDraft: DraftRecord?
    @State private var mergePRContext: MergePRContext?
    @State private var createPRContext: CreatePRContext?
    @State private var closeTaskContext: CloseTaskContext?
    @State private var sidebarShortcutMonitor: Any?

    private var isServerStopped: Bool {
        store.connectionState == .serverStopped
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if store.isSidebarCollapsed {
                        Rectangle()
                            .fill(K9Surface.hairlineBorder(colorScheme))
                            .frame(height: 0.5)
                    }
                    SidebarView(store: store)
                }
                .frame(width: store.isSidebarCollapsed ? 58 : 228, alignment: .leading)
                .background(
                    Color(nsColor: .windowBackgroundColor)
                        .ignoresSafeArea(.all, edges: store.isSidebarCollapsed ? .top : [])
                )

                Rectangle()
                    .fill(K9Surface.hairlineBorder(colorScheme))
                    .frame(width: 0.5)
                    .ignoresSafeArea(.all, edges: store.isSidebarCollapsed ? [] : .top)

                VStack(spacing: 0) {
                    Rectangle()
                        .fill(K9Surface.hairlineBorder(colorScheme))
                        .frame(height: 0.5)

                    VStack(spacing: 0) {
                        if isServerStopped {
                            serverStoppedBanner
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .move(edge: .top).combined(with: .opacity)
                                )
                            Divider()
                        }
                    }
                    .clipped()
                    .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: isServerStopped)

                    if store.selectedTab == .liveRex {
                        LiveRexView(store: store)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if store.selectedTab == .runtime {
                        RuntimeView(store: store)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        HSplitView {
                            TaskListView(
                                store: store,
                                onEnqueueTap: { isEnqueueSheetPresented = true }
                            )
                            .frame(minWidth: 280, idealWidth: 336, maxWidth: 460)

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
                                onRequestCloseTask: { context in
                                    closeTaskContext = context
                                }
                            )
                            .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    Color(nsColor: .windowBackgroundColor)
                        .ignoresSafeArea(.all, edges: .top)
                )
            }
            .animation(
                K9Motion.sidebarSpring(reduceMotion: reduceMotion),
                value: store.isSidebarCollapsed
            )

            toastOverlay
        }
        .background(K9WindowStyleAccessor())
        .frame(minWidth: 960, minHeight: 620)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        store.toggleSidebar()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .accessibilityLabel(
                    store.isSidebarCollapsed
                        ? String(localized: "Expand Sidebar")
                        : String(localized: "Collapse Sidebar")
                )
                .help(store.isSidebarCollapsed ? String(localized: "Expand Sidebar (⌘⌥S)") : String(localized: "Collapse Sidebar to Icon Rail (⌘⌥S)"))
            }

            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    if store.isPerformingAction {
                        ProgressView()
                            .controlSize(.small)
                        Text(store.activeActionLabel ?? String(localized: "Working..."))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    } else {
                        Circle()
                            .fill(connectionDotColor)
                            .frame(width: 7, height: 7)
                        Text(store.snapshot?.repo ?? "K9")
                            .font(.system(size: 12, weight: .semibold))
                        if store.awaitingInputCount > 0 {
                            K9StatusBadge(
                                text: String(localized: "\(String(store.awaitingInputCount)) Input Needed"),
                                tone: .amber,
                                symbolName: "exclamationmark.triangle.fill"
                            )
                        } else if store.runningCount > 0 {
                            K9StatusBadge(
                                text: String(localized: "\(String(store.runningCount)) Running"),
                                tone: .blue,
                                symbolName: "play.circle.fill"
                            )
                        }
                    }
                }
                .padding(.horizontal, 8)
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    K9HarnessPickerMenuContent(
                        sectionTitle: String(localized: "Choose API Provider"),
                        activeValue: store.snapshot?.activeProvider,
                        options: store.snapshot?.availableProviders ?? [],
                        chainLabel: store.snapshot?.providerChainLabel,
                        effort: store.snapshot?.providerEffort,
                        onSelect: { provider in
                            Task { await store.setProvider(provider) }
                        }
                    )
                } label: {
                    HStack(alignment: .center, spacing: 5) {
                        if let nsImg = K9HarnessMark.menuNSImage(for: store.snapshot?.activeProvider, pointSize: 13) {
                            Image(nsImage: nsImg)
                        } else {
                            Image(systemName: "cpu")
                        }
                        Text(K9HarnessMark.displayTitle(for: store.snapshot?.activeProvider))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .disabled(!store.connectionState.isConnected || store.isPerformingAction || (store.snapshot?.availableProviders.isEmpty ?? true))
                .help(String(localized: "API Provider: \(store.snapshot?.providerChainLabel ?? "-") (Click to choose)"))

                Menu {
                    K9HarnessPickerMenuContent(
                        sectionTitle: String(localized: "Choose Rex Engine"),
                        activeValue: store.snapshot?.activeEngine,
                        options: store.snapshot?.availableEngines ?? [],
                        chainLabel: store.snapshot?.engineChainLabel,
                        effort: store.snapshot?.engineEffort,
                        onSelect: { engine in
                            Task { await store.setEngine(engine) }
                        }
                    )
                } label: {
                    HStack(alignment: .center, spacing: 5) {
                        if let nsImg = K9HarnessMark.menuNSImage(for: store.snapshot?.activeEngine, pointSize: 13) {
                            Image(nsImage: nsImg)
                        } else {
                            Image(systemName: "bolt.horizontal.circle")
                        }
                        Text(K9HarnessMark.displayTitle(for: store.snapshot?.activeEngine))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .disabled(!store.connectionState.isConnected || store.isPerformingAction || (store.snapshot?.availableEngines.isEmpty ?? true))
                .help(String(localized: "Rex Engine: \(store.snapshot?.engineChainLabel ?? "-") (Click to choose)"))
            }

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isEnqueueSheetPresented = true
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(!store.connectionState.isConnected)
                .accessibilityLabel(String(localized: "Enqueue PR or Issue"))
                .help(String(localized: "Enqueue PR or Issue (⌘N)"))

                Button {
                    Task { await store.syncNow() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(!store.connectionState.isConnected || store.isPerformingAction)
                .accessibilityLabel(String(localized: "Sync Now"))
                .help(String(localized: "Sync Now with GitHub (⌘R)"))

                Button {
                    Task { await store.togglePausePolling() }
                } label: {
                    Image(systemName: store.snapshot?.paused == true ? "play.fill" : "pause.fill")
                }
                .disabled(!store.connectionState.isConnected || store.isPerformingAction)
                .accessibilityLabel(
                    store.snapshot?.paused == true
                        ? String(localized: "Resume Polling")
                        : String(localized: "Pause Polling")
                )
                .help(store.snapshot?.paused == true ? String(localized: "Resume Polling (⌘P)") : String(localized: "Pause Polling (⌘P)"))
            }
        }
        .sheet(isPresented: $isEnqueueSheetPresented) {
            EnqueueTaskSheet(store: store, initialTab: store.selectedTab)
        }
        .sheet(item: $lightboxContext) { context in
            ScreenshotLightboxSheet(store: store, context: context)
        }
        .sheet(item: $pendingPublishDraft) { draft in
            DraftPublishConfirmationSheet(
                draft: draft,
                relatedTask: store.task(for: draft.taskId),
                onConfirm: { editedBody in
                    Task { await store.approveDraft(draft, editedBody: editedBody) }
                }
            )
        }
        .sheet(item: $mergePRContext) { context in
            MergePRSheet(store: store, context: context)
        }
        .sheet(item: $createPRContext) { context in
            CreatePRSheet(store: store, context: context)
        }
        .sheet(item: $closeTaskContext) { context in
            CloseTaskSheet(store: store, context: context)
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
            installSidebarShortcutMonitor()
        }
        .onDisappear {
            removeSidebarShortcutMonitor()
        }
    }

    private func installSidebarShortcutMonitor() {
        guard sidebarShortcutMonitor == nil else { return }
        sidebarShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let keyChar = event.charactersIgnoringModifiers?.lowercased()
            if flags == [.command, .option], (keyChar == "s" || event.keyCode == 1) {
                guard NSApp.keyWindow?.attachedSheet == nil else {
                    return event
                }
                MainActor.assumeIsolated {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        store.toggleSidebar()
                    }
                }
                return nil
            }
            if flags == [.command], keyChar == "f" {
                guard NSApp.keyWindow?.attachedSheet == nil else {
                    return event
                }
                let tab = MainActor.assumeIsolated { store.selectedTab }
                if tab == .prs || tab == .issues || tab == .inbox {
                    MainActor.assumeIsolated {
                        store.searchFocusRequestId += 1
                    }
                    return nil
                }
            }
            return event
        }
    }

    private func removeSidebarShortcutMonitor() {
        if let sidebarShortcutMonitor {
            NSEvent.removeMonitor(sidebarShortcutMonitor)
            self.sidebarShortcutMonitor = nil
        }
    }

    private var serverStoppedBanner: some View {
        HStack(alignment: .center, spacing: 10) {
            K9LineAlignedIcon(
                symbolName: "bolt.slash.circle.fill",
                color: Color(nsColor: .systemOrange),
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
                        color: Color(nsColor: .systemRed),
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
                            .foregroundStyle(.secondary)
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
                        color: Color(nsColor: .systemGreen),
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
        .padding(.trailing, 18)
        .padding(.bottom, 58)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.errorMessage)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.noticeMessage)
    }

    private var connectionDotColor: Color {
        switch store.connectionState {
        case .connected:
            return store.snapshot?.paused == true ? Color(nsColor: .systemOrange) : Color(nsColor: .systemGreen)
        case .connecting, .disconnected:
            return Color(nsColor: .systemOrange)
        case .serverStopped:
            return Color(nsColor: .tertiaryLabelColor)
        }
    }
}
