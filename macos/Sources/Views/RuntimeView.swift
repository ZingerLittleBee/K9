import SwiftUI

struct RuntimeView: View {
    @Bindable var store: K9Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var logFilter: String = ""
    @State private var hoveredSimId: String?
    @State private var hoveredSessionId: String?
    @State private var contentWidth: CGFloat = 960

    private var horizontalPadding: CGFloat {
        contentWidth < 520 ? 12 : 20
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

    var body: some View {
        let stacksCards = contentWidth < 760
        let cardsContainer = stacksCards
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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
                    AgentMemoryCardView(report: memory, showsRepository: store.hasMultipleRepos)
                }
                logsConsoleCard
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 20)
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
            Text("Live daemon telemetry, leased simulators, active Rex sessions, and server event stream.")
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } trailing: {
            K9FlowLayout(spacing: 8, lineSpacing: 6) {
                Button {
                    Task { await store.runGC() }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Run GC"), symbolName: "trash")
                }
                .buttonStyle(.bordered)
                .disabled(!store.connectionState.isConnected || store.isPerformingAction)

                Button {
                    store.openServerLog()
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Open server.log"), symbolName: "doc.text")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var telemetryGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: telemetryColumnCount)
        return LazyVGrid(
            columns: columns,
            spacing: 12
        ) {
            telemetryCard(
                title: String(localized: "K9 Server"),
                symbol: "server.rack",
                value: store.connectionState.label,
                tone: serverTone,
                actionTitle: store.connectionState.isConnected ? String(localized: "Stop Server") : String(localized: "Start Server"),
                requiresConnection: store.connectionState.isConnected
            ) {
                Text(serverDetail)
                    .font(.k9(.micro, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } action: {
                Task {
                    if store.connectionState.isConnected {
                        await store.stopServer()
                    } else {
                        await store.startServer()
                    }
                }
            }

            telemetryCard(
                title: String(localized: "GitHub Polling"),
                symbol: "arrow.triangle.2.circlepath",
                value: store.serverPaused == true
                    ? String(localized: "Paused")
                    : String(localized: "polling.active", defaultValue: "Active"),
                tone: store.serverPaused == true ? .amber : .green,
                actionTitle: store.serverPaused == true ? String(localized: "Resume") : String(localized: "Pause"),
                requiresConnection: true
            ) {
                RuntimePollingDetailView(store: store)
            } action: {
                Task { await store.togglePausePolling() }
            }

            harnessTelemetryCard(
                title: String(localized: "API Dispatcher"),
                symbol: "cpu",
                activeValue: store.activeProvider,
                options: store.availableProviders,
                menuTitle: String(localized: "Choose API Provider"),
                chainLabel: store.providerChainLabel,
                effort: store.providerEffort,
                tone: .blue
            ) {
                Text(providerDetail)
                    .font(.k9(.micro, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } onSelect: { provider in
                Task { await store.setProvider(provider) }
            }

            harnessTelemetryCard(
                title: String(localized: "Rex Executor"),
                symbol: "bolt.horizontal.circle",
                activeValue: store.activeEngine,
                options: store.availableEngines,
                menuTitle: String(localized: "Choose Rex Engine"),
                chainLabel: store.engineChainLabel,
                effort: store.engineEffort,
                tone: .purple
            ) {
                RuntimeEngineDetailView(store: store)
            } onSelect: { engine in
                Task { await store.setEngine(engine) }
            }
        }
    }

    private func telemetryCard<Detail: View>(
        title: String,
        symbol: String,
        value: String,
        tone: K9StatusTone,
        actionTitle: String,
        requiresConnection: Bool,
        @ViewBuilder detail: () -> Detail,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: symbol)
                        .font(.k9Icon(11.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(width: 14, height: 14, alignment: .center)
                    Text(title)
                        .font(.k9(.meta, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Circle()
                    .fill(tone.symbolColor)
                    .frame(width: 7, height: 7)
            }

            Text(value)
                .font(.k9(.title, weight: .semibold))
                .lineLimit(1)

            detail()

            Spacer(minLength: 2)

            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.isPerformingAction || (requiresConnection && !store.connectionState.isConnected))
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func harnessTelemetryCard<Detail: View>(
        title: String,
        symbol: String,
        activeValue: String?,
        options: [String],
        menuTitle: String,
        chainLabel: String?,
        effort: String?,
        tone: K9StatusTone,
        @ViewBuilder detail: () -> Detail,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: symbol)
                        .font(.k9Icon(11.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(width: 14, height: 14, alignment: .center)
                    Text(title)
                        .font(.k9(.meta, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Circle()
                    .fill(tone.symbolColor)
                    .frame(width: 7, height: 7)
            }

            HStack(alignment: .center, spacing: 8) {
                K9HarnessBadge(name: activeValue, size: 22, fallbackSymbol: symbol)
                Text(K9HarnessMark.displayTitle(for: activeValue))
                    .font(.k9(.title, weight: .semibold))
                    .lineLimit(1)
            }

            detail()

            Spacer(minLength: 2)

            Menu {
                K9HarnessPickerMenuContent(
                    sectionTitle: menuTitle,
                    activeValue: activeValue,
                    options: options,
                    chainLabel: chainLabel,
                    effort: effort,
                    onSelect: onSelect
                )
            } label: {
                Text(String(localized: "Switch..."))
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(store.isPerformingAction || !store.connectionState.isConnected || options.isEmpty)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private var simulatorsCard: some View {
        K9SectionCard(title: String(localized: "iOS Simulator Pool"), symbolName: "iphone", expandVertically: true) {
            Text(String(localized: "\(String(store.busySimulatorCount)) / \(String(store.simulators.count)) leased"))
                .font(.k9(.meta, weight: .medium, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
        } content: {
            if store.simulators.isEmpty {
                Text("No simulators registered in config.toml.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.simulators.enumerated()), id: \.element.id) { idx, sim in
                        let isHovered = hoveredSimId == sim.id
                        K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: "iphone")
                                    .font(.k9Icon(14, weight: .medium))
                                    .foregroundStyle(sim.isBusy ? Color.accentColor : K9Hue.green.symbolColor)
                                    .frame(width: 18, height: 18, alignment: .center)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(sim.name)
                                        .font(.k9(.body, weight: .semibold))
                                        .lineLimit(1)
                                    Text(sim.udid)
                                        .font(.k9(.meta, design: .monospaced))
                                        .foregroundStyle(K9TextColor.tertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                        } trailing: {
                            HStack(spacing: 8) {
                                Button {
                                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                        store.openSimulator(sim.udid)
                                    }
                                } label: {
                                    K9ActionButtonLabel(
                                        title: String(localized: "View"),
                                        symbolName: "iphone",
                                        iconSize: 10.5,
                                        textStyle: .meta
                                    )
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .help(String(localized: "Open live simulator inside K9"))

                                if let taskId = sim.taskId {
                                    Button {
                                        if let task = store.task(for: taskId) {
                                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                                store.jumpToTaskDetail(task)
                                            }
                                        }
                                    } label: {
                                        K9StatusBadge(text: taskId, tone: .blue)
                                    }
                                    .buttonStyle(K9PressableStyle())
                                } else {
                                    K9StatusBadge(text: String(localized: "Ready"), tone: .green)
                                }
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background(isHovered ? Color.primary.opacity(0.04) : Color.clear)
                        .onHover { hovering in
                            withAnimation(K9Motion.hoverEase) {
                                hoveredSimId = hovering ? sim.id : (hoveredSimId == sim.id ? nil : hoveredSimId)
                            }
                        }

                        if idx < store.simulators.count - 1 {
                            Divider()
                                .padding(.leading, 36)
                        }
                    }
                }
            }
        }
    }

    private var rexSessionsCard: some View {
        K9SectionCard(title: String(localized: "Active Rex Sessions"), symbolName: "terminal", expandVertically: true) {
            Text(String(localized: "\(String(store.rexSessions.count)) active"))
                .font(.k9(.meta, weight: .medium, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
        } content: {
            if store.rexSessions.isEmpty {
                Text("No active Rex sessions detected.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.rexSessions.enumerated()), id: \.element.id) { idx, session in
                        let tabs = session.windowList
                        let linkedTask = store.allTasks.first {
                            $0.rexSessionId == session.sessionId || $0.rexSessionLabel == session.label
                        }
                        let isHovered = hoveredSessionId == session.id
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: "terminal.fill")
                                    .font(.k9Icon(13))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 18, height: 18, alignment: .center)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(alignment: .center, spacing: 6) {
                                        Text(session.label)
                                            .font(.k9(.body, weight: .semibold, design: .monospaced))
                                        if !tabs.isEmpty {
                                            K9StatusBadge(
                                                text: tabs.count == 1
                                                    ? String(localized: "1 tab")
                                                    : String(localized: "\(String(tabs.count)) tabs"),
                                                tone: .blue
                                            )
                                        }
                                    }
                                    Text("id \(shortSessionId(session.sessionId))")
                                        .font(.k9(.meta, design: .monospaced))
                                        .foregroundStyle(K9TextColor.tertiary)
                                }
                                Spacer()
                                if tabs.isEmpty, let linkedTask {
                                    Button {
                                        Task { await store.openTaskInLiveRex(linkedTask) }
                                    } label: {
                                        K9ActionButtonLabel(
                                            title: String(localized: "Inspect"),
                                            symbolName: "arrow.right.circle",
                                            iconSize: 11,
                                            textStyle: .meta
                                        )
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }

                            if !tabs.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(alignment: .center, spacing: 6) {
                                        ForEach(tabs) { tab in
                                            let tabTask = store.allTasks.first {
                                                $0.rexWindowId == tab.windowId
                                                    || ($0.rexSessionId == session.sessionId && $0.rexDisplayTabLabel == tab.label)
                                            }
                                            let isWarningTab = tab.label.hasPrefix("⚠")
                                            let chipHue: K9Hue = isWarningTab ? .amber : .blue
                                            Button {
                                                store.terminalManager.selectRexWindow(
                                                    sessionId: session.sessionId,
                                                    sessionLabel: session.label,
                                                    windowId: tab.windowId,
                                                    blockId: tab.focusedBlockId ?? "",
                                                    label: tab.label.isEmpty ? session.label : tab.label,
                                                    matchedTaskId: tabTask?.id
                                                )
                                                store.selectTab(.liveRex)
                                            } label: {
                                                K9MetaTag(
                                                    text: tab.label,
                                                    symbolName: "macwindow",
                                                    monospaced: true,
                                                    hue: chipHue
                                                )
                                            }
                                            .buttonStyle(K9PressableStyle())
                                            .help(String(localized: "Inspect \(tab.label)"))
                                        }
                                    }
                                }
                                .padding(.leading, 28)
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background(isHovered ? Color.primary.opacity(0.04) : Color.clear)
                        .onHover { hovering in
                            withAnimation(K9Motion.hoverEase) {
                                hoveredSessionId = hovering ? session.id : (hoveredSessionId == session.id ? nil : hoveredSessionId)
                            }
                        }

                        if idx < store.rexSessions.count - 1 {
                            Divider()
                                .padding(.leading, 36)
                        }
                    }
                }
            }
        }
    }

    private var logsConsoleCard: some View {
        let filteredLogs: [String] = {
            let trimmed = logFilter.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return store.liveLogs }
            return store.liveLogs.filter { $0.localizedCaseInsensitiveContains(trimmed) }
        }()

        return VStack(alignment: .leading, spacing: 0) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "text.alignleft")
                            .font(.k9Icon(11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 14, height: 14, alignment: .center)
                        Text("Server Logs")
                            .font(.k9(.caption, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Text(String(localized: "\(String(filteredLogs.count)) lines"))
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                }
            } trailing: {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.k9Icon(10.5))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .frame(width: 12, height: 12, alignment: .center)
                    TextField("Filter logs...", text: $logFilter)
                        .textFieldStyle(.plain)
                        .font(.k9(.caption))
                        .foregroundStyle(.white)
                        .frame(minWidth: 110, idealWidth: 160, maxWidth: 180)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.09)))
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(Color(red: 0.145, green: 0.155, blue: 0.18))

            Divider()
                .overlay(Color.white.opacity(0.1))

            if filteredLogs.isEmpty {
                Text("No server logs available yet.")
                    .font(.k9(.caption, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .frame(maxWidth: .infinity, minHeight: 300, maxHeight: 300)
                    .background(Color(red: 0.095, green: 0.105, blue: 0.125))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(filteredLogs.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.k9(.caption, design: .monospaced))
                                    .foregroundStyle(logLineColor(line))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(idx)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("logs-bottom")
                        }
                        .padding(12)
                    }
                    .onAppear {
                        proxy.scrollTo("logs-bottom", anchor: .bottom)
                    }
                    .onChange(of: filteredLogs.count) {
                        proxy.scrollTo("logs-bottom", anchor: .bottom)
                    }
                }
                .frame(height: 300)
                .background(Color(red: 0.095, green: 0.105, blue: 0.125))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        )
    }

    private var serverTone: K9StatusTone {
        switch store.connectionState {
        case .connected: return .green
        case .connecting, .disconnected: return .amber
        case .serverStopped: return .gray
        }
    }

    private var serverDetail: String {
        guard let pid = store.serverPid else {
            return String(localized: "Not connected")
        }
        return String(localized: "PID \(String(pid)) · up \(K9Formatter.formatAge(store.serverStartedAt))")
    }

    private var providerDetail: String {
        guard let chain = store.providerChainLabel, let effort = store.providerEffort else {
            return "-"
        }
        return "\(chain) · \(effort)"
    }

    private func shortSessionId(_ raw: String) -> String {
        let stripped = raw.hasPrefix("session:") ? String(raw.dropFirst("session:".count)) : raw
        return String(stripped.prefix(12))
    }

    private func logLineColor(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("failed") {
            return Color(red: 0.98, green: 0.52, blue: 0.48)
        }
        if lower.contains("warn") || lower.contains("awaiting_input") || lower.contains("stalled") {
            return Color(red: 0.99, green: 0.78, blue: 0.36)
        }
        if lower.contains("ready") || lower.contains("completed") || lower.contains("started") {
            return Color(red: 0.45, green: 0.88, blue: 0.56)
        }
        return Color(red: 0.84, green: 0.86, blue: 0.9)
    }
}

private struct RuntimePollingDetailView: View {
    let store: K9Store

    private var text: String {
        guard store.serverPid != nil else {
            return String(localized: "Waiting for snapshot")
        }
        let last = store.serverLastTickAt.map { K9Formatter.formatAge($0) } ?? String(localized: "never")
        if let interval = store.effectivePollIntervalSeconds ?? store.settings?.values.pollIntervalSeconds ?? store.snapshot?.pollIntervalSeconds {
            return String(localized: "every \(String(interval))s · last \(last)")
        }
        return String(localized: "last \(last)")
    }

    var body: some View {
        Text(text)
            .font(.k9(.micro, weight: .medium, design: .monospaced))
            .foregroundStyle(K9TextColor.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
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
        Text(text)
            .font(.k9(.micro, weight: .medium, design: .monospaced))
            .foregroundStyle(K9TextColor.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}
