import AppKit
import SwiftUI

struct RuntimeView: View {
    @Bindable var store: K9Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var logFilter: String = ""
    @State private var isFollowingLog = true
    @State private var contentWidth: CGFloat = 960
    @FocusState private var isLogSearchFocused: Bool

    private static let logCardId = "k9-runtime-log-card"
    private static let logEndId = "k9-runtime-log-end"

    private var horizontalPadding: CGFloat {
        K9Layout.pageGutter(for: contentWidth)
    }

    private var telemetryColumnCount: Int {
        if contentWidth >= 820 {
            return 4
        }
        if contentWidth >= 460 {
            return 2
        }
        return 1
    }

    private var isWaitingForServer: Bool {
        store.connectionState != .serverStopped
            && (!store.connectionState.isConnected || store.serverPid == nil)
    }

    var body: some View {
        let stacksCards = contentWidth < 760
        let cardsContainer = stacksCards
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: K9Layout.cardGap))
            : AnyLayout(HStackLayout(alignment: .top, spacing: K9Layout.cardGap))

        return ScrollViewReader { pageProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: K9Layout.cardGap) {
                    headerRow
                    telemetryGrid
                    cardsContainer {
                        if store.hasIOSRepo {
                            simulatorsCard
                                .frame(maxWidth: .infinity, maxHeight: stacksCards ? nil : .infinity, alignment: .topLeading)
                        }
                        rexSessionsCard
                            .frame(maxWidth: .infinity, maxHeight: stacksCards ? nil : .infinity, alignment: .topLeading)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    DiskAuditCardView(store: store)
                    if let memory = store.agentMemory, memory.isWorthShowing {
                        AgentMemoryCardView(store: store, report: memory)
                    } else if store.agentMemory == nil, let loadError = store.agentMemoryLoadError {
                        K9SectionCard(title: String(localized: "Agent Memory"), symbolName: "brain") {
                            EmptyView()
                        } content: {
                            AgentMemoryLoadErrorCallout(store: store, message: loadError)
                                .padding(K9Layout.cardInset)
                        }
                    }
                    logsCard
                        .id(Self.logCardId)
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, K9Layout.pageBottomInset)
            }
            .onChange(of: store.searchFocusRequestId) {
                guard store.selectedTab == .runtime else { return }
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    pageProxy.scrollTo(Self.logCardId, anchor: .bottom)
                }
                isLogSearchFocused = true
            }
        }
        .background(K9Surface.canvasBackground(colorScheme))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - contentWidth) >= 1 {
                contentWidth = width
            }
        }
        .task(id: store.selectedTab == .runtime && store.connectionState.isConnected) {
            while store.selectedTab == .runtime, !Task.isCancelled {
                await store.loadAgentMemory()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private var headerRow: some View {
        K9AdaptiveRow(alignment: .center, horizontalSpacing: 12, verticalSpacing: 8) {
            Text("Server health, simulators in use, active Rex sessions, and the server's event log.")
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            Button {
                Task { await store.runGC() }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Archive Finished Tasks"),
                    symbolName: "archivebox",
                    isLoading: store.isPerforming(.gc)
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .k9Disabled(
                store.offlineReason,
                when: store.isPerformingAction,
                help: String(localized: "Archives every task whose PR or issue is closed on GitHub.")
            )
        }
    }

    private var telemetryGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: K9Layout.cardGap), count: telemetryColumnCount)
        let isConnected = store.connectionState.isConnected
        let isPaused = store.serverPaused == true
        return LazyVGrid(columns: columns, spacing: K9Layout.cardGap) {
            stateTile(
                title: String(localized: "K9 Server"),
                symbolName: "server.rack",
                value: store.connectionState.label,
                tone: store.connectionState.tone,
                actionTitle: isConnected ? String(localized: "Stop K9 Server") : String(localized: "Start K9 Server"),
                actionSymbolName: isConnected ? "stop.fill" : "play.fill"
            ) {
                RuntimeTileDetail(text: serverDetail)
            } action: {
                Task {
                    if store.connectionState.isConnected {
                        await store.stopServer()
                    } else {
                        await store.startServer()
                    }
                }
            }

            stateTile(
                title: String(localized: "GitHub Polling"),
                symbolName: "arrow.triangle.2.circlepath",
                value: isConnected
                    ? (isPaused ? String(localized: "Paused") : String(localized: "polling.active", defaultValue: "Active"))
                    : store.connectionState.label,
                tone: isConnected ? (isPaused ? .gray : .green) : store.connectionState.tone,
                actionTitle: isPaused ? String(localized: "Resume Polling") : String(localized: "Pause Polling"),
                actionSymbolName: isPaused ? "play.fill" : "pause.fill",
                isActionLoading: store.isPerforming(.pause) || store.isPerforming(.resume),
                disabledReason: store.offlineReason
            ) {
                RuntimePollingDetailView(store: store)
            } action: {
                Task { await store.togglePausePolling() }
            }

            harnessTile(
                title: String(localized: "API Provider"),
                symbolName: "cpu",
                activeValue: store.activeProvider,
                options: store.availableProviders,
                menuTitle: String(localized: "Choose API Provider"),
                switchTitle: String(localized: "Switch Provider"),
                isSwitching: store.isPerforming(.setProvider),
                chainLabel: store.providerChainLabel,
                effort: store.providerEffort
            ) {
                RuntimeTileDetail(text: providerDetail)
            } onSelect: { provider in
                Task { await store.setProvider(provider) }
            }

            harnessTile(
                title: String(localized: "Engine"),
                symbolName: "engine.combustion",
                activeValue: store.activeEngine,
                options: store.availableEngines,
                menuTitle: String(localized: "Choose Engine"),
                switchTitle: String(localized: "Switch Engine"),
                isSwitching: store.isPerforming(.setEngine),
                chainLabel: store.engineChainLabel,
                effort: store.engineEffort
            ) {
                RuntimeEngineDetailView(store: store)
            } onSelect: { engine in
                Task { await store.setEngine(engine) }
            }
        }
    }

    private func tileHeader(title: String, symbolName: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.compact, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .k9IconSlot(14, height: 14)
                .accessibilityHidden(true)
            Text(title)
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
        }
    }

    private func tile<Value: View, Detail: View, Control: View>(
        title: String,
        symbolName: String,
        @ViewBuilder value: () -> Value,
        @ViewBuilder detail: () -> Detail,
        @ViewBuilder control: () -> Control
    ) -> some View {
        let valueView = value()
        let detailView = detail()
        let controlView = control()
        return K9Card {
            VStack(alignment: .leading, spacing: 8) {
                tileHeader(title: title, symbolName: symbolName)
                HStack(alignment: .center, spacing: 8) {
                    valueView
                }
                .frame(minHeight: K9TextScale.shared.scaled(22))
                detailView
                Spacer(minLength: 2)
                controlView
            }
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
        }
    }

    private func stateTile<Detail: View>(
        title: String,
        symbolName: String,
        value: String,
        tone: K9StatusTone,
        actionTitle: String,
        actionSymbolName: String,
        isActionLoading: Bool = false,
        disabledReason: String? = nil,
        @ViewBuilder detail: () -> Detail,
        action: @escaping () -> Void
    ) -> some View {
        tile(title: title, symbolName: symbolName) {
            Group {
                if tone == .blue {
                    K9Spinner()
                } else {
                    Circle()
                        .fill(tone.symbolColor)
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityHidden(true)
            Text(value)
                .font(.k9(.title, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
        } detail: {
            detail()
        } control: {
            Button(action: action) {
                K9ActionButtonLabel(title: actionTitle, symbolName: actionSymbolName, isLoading: isActionLoading)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .k9Disabled(disabledReason, when: store.isPerformingAction)
        }
    }

    private func harnessTile<Detail: View>(
        title: String,
        symbolName: String,
        activeValue: String?,
        options: [String],
        menuTitle: String,
        switchTitle: String,
        isSwitching: Bool,
        chainLabel: String?,
        effort: String?,
        @ViewBuilder detail: () -> Detail,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        tile(title: title, symbolName: symbolName) {
            K9HarnessBadge(name: activeValue, size: 22, fallbackSymbol: symbolName)
            Text(K9HarnessMark.displayTitle(for: activeValue))
                .font(.k9(.title, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
        } detail: {
            detail()
        } control: {
            Menu {
                K9HarnessPickerMenuContent(
                    sectionTitle: menuTitle,
                    activeValue: activeValue,
                    options: options,
                    chainLabel: chainLabel,
                    effort: effort,
                    fallbackSymbol: symbolName,
                    onSelect: onSelect
                )
            } label: {
                K9ActionButtonLabel(title: switchTitle, isLoading: isSwitching)
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize()
            .k9Disabled(
                store.offlineReason ?? (options.isEmpty ? String(localized: "Nothing is set up to switch to.") : nil),
                when: store.isPerformingAction
            )
        }
    }

    private var simulatorsCard: some View {
        let simulators = store.simulators
        return K9SectionCard(title: String(localized: "iOS Simulator Pool"), symbolName: "iphone", expandVertically: true) {
            if !simulators.isEmpty {
                K9MetaTag(text: String(localized: "\(String(store.busySimulatorCount)) of \(String(simulators.count)) in use"))
            }
        } content: {
            if !simulators.isEmpty {
                VStack(spacing: 0) {
                    ForEach(simulators) { simulator in
                        simulatorRow(simulator)
                        if simulator.id != simulators.last?.id {
                            K9RowDivider(followsIcon: true)
                        }
                    }
                }
            } else if isWaitingForServer {
                K9LoadingRow(message: String(localized: "Loading simulators…"))
                    .padding(K9Layout.cardInset)
            } else if store.connectionState == .serverStopped {
                K9EmptyRow(String(localized: "Simulators K9 may use show up here once the K9 server is running."))
            } else {
                K9EmptyRow(String(localized: "Simulators K9 may use show up here. Add them in Settings › Simulators."))
            }
        }
    }

    private func simulatorRow(_ simulator: SimulatorLease) -> some View {
        let task = simulator.taskId.flatMap { store.task(for: $0) }
        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
            HStack(alignment: .center, spacing: K9Layout.rowIconGap) {
                Image(systemName: "iphone")
                    .font(.k9Icon(K9IconSize.standard, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .k9IconSlot(18, height: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(simulator.name)
                        .font(.k9(.body, weight: .medium))
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(1)
                    Text(simulator.udid)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } trailing: {
            HStack(alignment: .center, spacing: 8) {
                K9StatusBadge(text: simulator.displayLabel, tone: simulator.tone)
                if let task {
                    Button {
                        openTask(task)
                    } label: {
                        K9MetaTag(text: task.displayTag)
                    }
                    .buttonStyle(K9TagButtonStyle())
                    .help(String(localized: "Open Task"))
                } else if let taskId = simulator.taskId {
                    K9MetaTag(text: taskId)
                }
                Button {
                    openSimulator(simulator)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "View Simulator"), symbolName: "iphone")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                openSimulator(simulator)
            } label: {
                Label(String(localized: "View Simulator"), systemImage: "iphone")
            }
            if let task {
                Button {
                    openTask(task)
                } label: {
                    Label(String(localized: "Open Task"), systemImage: "arrow.right.circle")
                }
            }
            Divider()
            Button {
                copy(simulator.udid)
            } label: {
                Label(String(localized: "Copy UDID"), systemImage: "doc.on.doc")
            }
        }
    }

    private var rexSessionsCard: some View {
        let sessions = store.rexSessions
        return K9SectionCard(title: String(localized: "Active Rex Sessions"), symbolName: "terminal", expandVertically: true) {
            if !sessions.isEmpty {
                K9CountBadge(count: sessions.count)
            }
        } content: {
            if !sessions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(sessions) { session in
                        rexSessionRow(session)
                        if session.id != sessions.last?.id {
                            K9RowDivider(followsIcon: true)
                        }
                    }
                }
            } else if isWaitingForServer {
                K9LoadingRow(message: String(localized: "Loading Rex sessions…"))
                    .padding(K9Layout.cardInset)
            } else if store.connectionState == .serverStopped {
                K9EmptyRow(String(localized: "Rex sessions with running agents show up here once the K9 server is running."))
            } else {
                K9EmptyRow(String(localized: "Rex sessions with running agents show up here."))
            }
        }
    }

    private func rexSessionRow(_ session: RexSessionInfo) -> some View {
        let tabs = session.windowList
        let linkedTask = store.allTasks.first {
            $0.rexSessionId == session.sessionId || $0.rexSessionLabel == session.label
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: K9Layout.rowIconGap) {
                Image(systemName: "terminal")
                    .font(.k9Icon(K9IconSize.standard, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .k9IconSlot(18, height: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(session.label)
                            .font(.k9(.body, weight: .medium))
                            .foregroundStyle(K9TextColor.primary)
                            .lineLimit(1)
                        if !tabs.isEmpty {
                            K9MetaTag(text: String(localized: "\(tabs.count) tabs"))
                                .fixedSize()
                        }
                    }
                    Text(verbatim: "id \(shortSessionId(session.sessionId))")
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if tabs.isEmpty, let linkedTask {
                    Button {
                        Task { await store.openTaskInLiveRex(linkedTask) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Open in Live Rex"), symbolName: "terminal")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }

            if !tabs.isEmpty {
                K9FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(tabs) { tab in
                        let label = tab.label.isEmpty ? session.label : tab.label
                        Button {
                            openTab(tab, in: session)
                        } label: {
                            K9MetaTag(
                                text: label,
                                symbolName: "terminal",
                                hue: tab.label.hasPrefix("⚠") ? .amber : nil
                            )
                        }
                        .buttonStyle(K9TagButtonStyle())
                        .help(String(localized: "Open \(label) in Live Rex"))
                    }
                }
                .padding(.leading, K9Layout.rowIconSlot + K9Layout.rowIconGap)
            }
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu {
            if let tab = tabs.first(where: { $0.windowId == session.activeWindowId }) ?? tabs.first {
                Button {
                    openTab(tab, in: session)
                } label: {
                    Label(String(localized: "Open in Live Rex"), systemImage: "terminal")
                }
            } else if let linkedTask {
                Button {
                    Task { await store.openTaskInLiveRex(linkedTask) }
                } label: {
                    Label(String(localized: "Open in Live Rex"), systemImage: "terminal")
                }
            }
            Button {
                copy(session.sessionId)
            } label: {
                Label(String(localized: "Copy Session ID"), systemImage: "doc.on.doc")
            }
        }
    }

    private func openTab(_ tab: RexWindowInfo, in session: RexSessionInfo) {
        let tabTask = store.allTasks.first {
            $0.rexWindowId == tab.windowId
                || ($0.rexSessionId == session.sessionId && $0.rexDisplayTabLabel == tab.label)
        }
        store.terminalManager.selectRexWindow(
            sessionId: session.sessionId,
            sessionLabel: session.label,
            windowId: tab.windowId,
            blockId: tab.focusedBlockId ?? "",
            label: tab.label.isEmpty ? session.label : tab.label,
            matchedTaskId: tabTask?.id
        )
        store.selectTab(.liveRex)
    }

    private func openSimulator(_ simulator: SimulatorLease) {
        withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
            store.openSimulator(simulator.udid)
        }
    }

    private func openTask(_ task: TaskRecord) {
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            store.jumpToTaskDetail(task)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private var filteredLogs: [String] {
        let trimmed = logFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return store.liveLogs }
        return store.liveLogs.filter { $0.localizedCaseInsensitiveContains(trimmed) }
    }

    private var logsCard: some View {
        let lines = filteredLogs
        return K9SectionCard(title: String(localized: "Server Log"), symbolName: "text.alignleft") {
            K9FlowLayout(spacing: 8, lineSpacing: 6) {
                if !lines.isEmpty {
                    K9MetaTag(text: String(localized: "\(lines.count) lines"))
                }
                K9SearchField(
                    prompt: String(localized: "Search logs"),
                    text: $logFilter,
                    isFocused: $isLogSearchFocused,
                    shortcut: "⌘F"
                )
                .frame(minWidth: 140, idealWidth: K9TextScale.shared.scaled(200), maxWidth: K9TextScale.shared.scaled(200))
                Button {
                    store.openServerLog()
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Open Server Log"), symbolName: "arrow.up.forward.app")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
            }
        } content: {
            Group {
                if lines.isEmpty {
                    emptyLog
                } else {
                    logList(lines)
                }
            }
            .frame(height: 300)
        }
    }

    @ViewBuilder
    private var emptyLog: some View {
        if !store.liveLogs.isEmpty {
            K9EmptyState(
                symbolName: "magnifyingglass",
                title: String(localized: "No Matching Lines"),
                message: String(localized: "Try another word, or reset the filters.")
            ) {
                Button("Reset Filters") {
                    logFilter = ""
                }
            }
        } else if isWaitingForServer {
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "text.alignleft",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "The server's log shows up here once the K9 server is running.")
            )
        } else {
            K9EmptyState(
                symbolName: "text.alignleft",
                title: String(localized: "No Log Lines Yet"),
                message: String(localized: "The server's log shows up here.")
            )
        }
    }

    private func logList(_ lines: [String]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.k9(.meta, design: .monospaced))
                            .foregroundStyle(logLineColor(line))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.logEndId)
                }
                .padding(K9Layout.cardInset)
            }
            .onScrollGeometryChange(for: RuntimeLogScroll.self) { geometry in
                RuntimeLogScroll(
                    offset: geometry.visibleRect.minY,
                    isAtEnd: geometry.visibleRect.maxY >= geometry.contentSize.height - 24
                )
            } action: { previous, current in
                if current.isAtEnd {
                    if !isFollowingLog {
                        isFollowingLog = true
                    }
                } else if isFollowingLog, current.offset < previous.offset - 0.5 {
                    isFollowingLog = false
                }
            }
            .onAppear {
                proxy.scrollTo(Self.logEndId, anchor: .bottom)
            }
            .onChange(of: [String(lines.count), lines.last ?? ""]) {
                followLog(proxy)
            }
            .onChange(of: store.selectedTab) {
                followLog(proxy)
            }
        }
    }

    private func followLog(_ proxy: ScrollViewProxy) {
        guard isFollowingLog, store.selectedTab == .runtime else { return }
        proxy.scrollTo(Self.logEndId, anchor: .bottom)
    }

    private var serverDetail: String {
        guard store.connectionState.isConnected, let pid = store.serverPid else {
            return String(localized: "Not connected")
        }
        return String(localized: "PID \(String(pid)) · up \(K9Formatter.formatAge(store.serverStartedAt))")
    }

    private var providerDetail: String {
        guard let chain = store.providerChainLabel else {
            return "-"
        }
        guard let effort = store.providerEffort, !effort.isEmpty else {
            return chain
        }
        return "\(chain) · \(K9Effort.label(for: effort))"
    }

    private func shortSessionId(_ raw: String) -> String {
        let stripped = raw.hasPrefix("session:") ? String(raw.dropFirst("session:".count)) : raw
        return String(stripped.prefix(12))
    }

    private func logLineColor(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("failed") {
            return K9Hue.red.textColor
        }
        if lower.contains("awaiting input") || lower.contains("awaiting_input") {
            return K9Hue.amber.textColor
        }
        return K9TextColor.primary
    }
}

private struct RuntimeLogScroll: Equatable {
    let offset: CGFloat
    let isAtEnd: Bool
}

private struct RuntimeTileDetail: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.k9(.meta))
            .monospacedDigit()
            .foregroundStyle(K9TextColor.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(text)
    }
}

private struct RuntimePollingDetailView: View {
    let store: K9Store

    private var text: String {
        guard store.serverPid != nil else {
            return store.connectionState == .serverStopped
                ? String(localized: "Not connected")
                : String(localized: "Waiting for the server")
        }
        let last = store.serverLastTickAt.map { K9Formatter.formatAge($0) }
        let interval = store.effectivePollIntervalSeconds ?? store.settings?.values.pollIntervalSeconds ?? store.snapshot?.pollIntervalSeconds
        switch (interval, last) {
        case let (interval?, last?): return String(localized: "Every \(interval)s · synced \(last) ago")
        case let (interval?, nil): return String(localized: "Every \(interval)s · not synced yet")
        case let (nil, last?): return String(localized: "Synced \(last) ago")
        case (nil, nil): return String(localized: "Waiting for the server")
        }
    }

    var body: some View {
        RuntimeTileDetail(text: text)
    }
}

private struct RuntimeEngineDetailView: View {
    let store: K9Store

    private var text: String {
        guard let chain = store.engineChainLabel else {
            return "-"
        }
        if let maxConcurrency = store.settings?.values.maxConcurrency ?? store.snapshot?.maxConcurrency {
            return String(localized: "\(chain) · max \(String(maxConcurrency))")
        }
        return chain
    }

    var body: some View {
        RuntimeTileDetail(text: text)
    }
}
