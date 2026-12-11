import SwiftUI

struct RuntimeView: View {
    @Bindable var store: K9Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var logFilter: String = ""
    @State private var hoveredSimId: String?
    @State private var hoveredSessionId: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerRow
                telemetryGrid
                worktreeDirectoryCard
                AutonomyPolicyCardView(store: store)
                HStack(alignment: .top, spacing: 14) {
                    simulatorsCard
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    rexSessionsCard
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .fixedSize(horizontal: false, vertical: true)
                DiskAuditCardView(store: store)
                ReflectLessonsCardView(store: store)
                logsConsoleCard
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .background(K9Surface.canvasBackground(colorScheme))
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            Text("Live daemon telemetry, leased simulators, active Rex sessions, and server event stream.")
                .font(K9Type.subhead)
                .foregroundStyle(K9TextColor.secondary)
            Spacer()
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

    private var telemetryGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12),
                GridItem(.flexible(), spacing: 12)
            ],
            spacing: 12
        ) {
            telemetryCard(
                title: String(localized: "K9 Server"),
                symbol: "server.rack",
                value: store.connectionState.label,
                tone: serverTone,
                detail: store.snapshot.map { String(localized: "PID \(String($0.pid)) · up \(K9Formatter.formatAge($0.startedAt))") } ?? String(localized: "Not connected"),
                actionTitle: store.connectionState.isConnected ? String(localized: "Stop Server") : String(localized: "Start Server"),
                requiresConnection: store.connectionState.isConnected
            ) {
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
                value: store.snapshot?.paused == true
                    ? String(localized: "Paused")
                    : String(localized: "polling.active", defaultValue: "Active"),
                tone: store.snapshot?.paused == true ? .amber : .green,
                detail: pollingDetail,
                actionTitle: store.snapshot?.paused == true ? String(localized: "Resume") : String(localized: "Pause"),
                requiresConnection: true
            ) {
                Task { await store.togglePausePolling() }
            }

            harnessTelemetryCard(
                title: String(localized: "API Dispatcher"),
                symbol: "cpu",
                activeValue: store.snapshot?.activeProvider,
                options: store.snapshot?.availableProviders ?? [],
                menuTitle: String(localized: "Choose API Provider"),
                chainLabel: store.snapshot?.providerChainLabel,
                effort: store.snapshot?.providerEffort,
                tone: .blue,
                detail: store.snapshot.map { "\($0.providerChainLabel) · \($0.providerEffort)" } ?? "-",
                onSelect: { provider in
                    Task { await store.setProvider(provider) }
                }
            )

            harnessTelemetryCard(
                title: String(localized: "Rex Executor"),
                symbol: "bolt.horizontal.circle",
                activeValue: store.snapshot?.activeEngine,
                options: store.snapshot?.availableEngines ?? [],
                menuTitle: String(localized: "Choose Rex Engine"),
                chainLabel: store.snapshot?.engineChainLabel,
                effort: store.snapshot?.engineEffort,
                tone: .purple,
                detail: store.snapshot.map { String(localized: "\($0.engineChainLabel) · max \(String($0.maxConcurrency))") } ?? "-",
                onSelect: { engine in
                    Task { await store.setEngine(engine) }
                }
            )
        }
    }

    private func telemetryCard(
        title: String,
        symbol: String,
        value: String,
        tone: K9StatusTone,
        detail: String,
        actionTitle: String,
        requiresConnection: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(width: 14, height: 14, alignment: .center)
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Circle()
                    .fill(tone.symbolColor)
                    .frame(width: 7, height: 7)
            }

            Text(value)
                .font(K9Type.heroTitle)
                .lineLimit(1)

            Text(detail)
                .font(K9Type.microMono)
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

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

    private func harnessTelemetryCard(
        title: String,
        symbol: String,
        activeValue: String?,
        options: [String],
        menuTitle: String,
        chainLabel: String?,
        effort: String?,
        tone: K9StatusTone,
        detail: String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(width: 14, height: 14, alignment: .center)
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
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
                    .font(K9Type.heroTitle)
                    .lineLimit(1)
            }

            Text(detail)
                .font(K9Type.microMono)
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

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

    private var worktreeDirectoryCard: some View {
        let rawPath = store.snapshot?.worktreeRoot ?? "~/.heeler/worktrees/Heeler"
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let displayPath = rawPath.hasPrefix(home + "/")
            ? "~" + String(rawPath.dropFirst(home.count))
            : rawPath
        return HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24, height: 24, alignment: .center)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("Worktree Directory")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(displayPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Text("Default directory for new PR and Issue Git worktrees. Changes apply to newly created worktrees.")
                        .font(.system(size: 11))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Button {
                    store.revealWorktreeRootInFinder()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Reveal"),
                        symbolName: "folder",
                        iconSize: 11,
                        fontSize: 11.5,
                        weight: .medium
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    store.chooseWorktreeRoot()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Change Directory..."),
                        symbolName: "folder.badge.plus",
                        iconSize: 11,
                        fontSize: 11.5,
                        weight: .semibold
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.connectionState.isConnected || store.isPerformingAction)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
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
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
        } content: {
            if store.simulators.isEmpty {
                Text("No simulators registered in config.toml.")
                    .font(.system(size: 12))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.simulators.enumerated()), id: \.element.id) { idx, sim in
                        let isHovered = hoveredSimId == sim.id
                        HStack(alignment: .center, spacing: 10) {
                            Image(systemName: "iphone")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(sim.isBusy ? Color.accentColor : K9Hue.green.symbolColor)
                                .frame(width: 18, height: 18, alignment: .center)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sim.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(sim.udid)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Button {
                                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                    store.openSimulator(sim.udid)
                                }
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "View"),
                                    symbolName: "iphone",
                                    iconSize: 10.5,
                                    fontSize: 11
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
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
        } content: {
            if store.rexSessions.isEmpty {
                Text("No active Rex sessions detected.")
                    .font(.system(size: 12))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.rexSessions.enumerated()), id: \.element.id) { idx, session in
                        let tabs = session.windowList
                        let linkedTask = store.tasks.first {
                            $0.rexSessionId == session.sessionId || $0.rexSessionLabel == session.label
                        }
                        let isHovered = hoveredSessionId == session.id
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: "terminal.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 18, height: 18, alignment: .center)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(alignment: .center, spacing: 6) {
                                        Text(session.label)
                                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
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
                                        .font(.system(size: 10.5, design: .monospaced))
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
                                            fontSize: 11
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
                                            let tabTask = store.tasks.first {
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
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 14, height: 14, alignment: .center)
                    Text("Server Logs")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text(String(localized: "\(String(filteredLogs.count)) lines"))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.6))
                Spacer()
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .frame(width: 12, height: 12, alignment: .center)
                    TextField("Filter logs...", text: $logFilter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white)
                        .frame(width: 170)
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
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.5))
                    .frame(maxWidth: .infinity, minHeight: 300, maxHeight: 300)
                    .background(Color(red: 0.095, green: 0.105, blue: 0.125))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(filteredLogs.enumerated()), id: \.offset) { idx, line in
                                Text(line)
                                    .font(.system(size: 11.5, design: .monospaced))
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

    private var pollingDetail: String {
        guard let snap = store.snapshot else { return String(localized: "Waiting for snapshot") }
        let last = snap.lastTickAt.map { K9Formatter.formatAge($0) } ?? String(localized: "never")
        return String(localized: "every \(String(snap.pollIntervalSeconds))s · last \(last)")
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
