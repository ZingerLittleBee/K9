import SwiftUI

struct SidebarView: View {
    @Bindable var store: K9Store

    var body: some View {
        ZStack {
            VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea()

            if store.isSidebarCollapsed {
                collapsedRailContent
                    .transition(.opacity)
            } else {
                expandedSidebarContent
                    .transition(.opacity)
            }
        }
        .clipped()
    }

    private var expandedSidebarContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                K9BrandGlyph(size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text("K9")
                        .font(.system(size: 13.5, weight: .bold))
                        .tracking(-0.2)
                    Text(shortRepoName)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if store.snapshot?.paused == true {
                    K9StatusBadge(text: "Paused", tone: .amber)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 10)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        sectionHeader("Queues")
                        ForEach(K9Tab.allCases) { tab in
                            expandedTabRow(tab)
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            sectionHeader("Simulators")
                            Spacer()
                            if !store.simulators.isEmpty {
                                Text("\(store.busySimulatorCount)/\(store.simulators.count)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .padding(.trailing, 8)
                            }
                        }

                        if store.simulators.isEmpty {
                            Text("No simulators configured")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                        } else {
                            VStack(spacing: 5) {
                                ForEach(store.simulators) { sim in
                                    expandedSimulatorRow(sim)
                                }
                            }
                            .padding(.horizontal, 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        sectionHeader("Controls")
                        expandedControlCard(
                            label: "API Provider",
                            activeValue: store.snapshot?.activeProvider ?? "-",
                            effort: store.snapshot?.providerEffort,
                            chain: store.snapshot?.providerChainLabel ?? "Connecting...",
                            symbolName: "cpu",
                            action: {
                                Task { await store.cycleProvider() }
                            }
                        )
                        expandedControlCard(
                            label: "Rex Engine",
                            activeValue: store.snapshot?.activeEngine ?? "-",
                            effort: store.snapshot?.engineEffort,
                            chain: store.snapshot?.engineChainLabel ?? "Connecting...",
                            symbolName: "bolt.horizontal.circle",
                            action: {
                                Task { await store.cycleEngine() }
                            }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }

            Divider()
                .opacity(0.65)

            expandedServerFooter
                .padding(10)
        }
    }

    private var collapsedRailContent: some View {
        VStack(spacing: 0) {
            K9BrandGlyph(size: 28)
                .help("K9 (\(shortRepoName)): \(store.connectionState.label)")
                .padding(.top, 10)
                .padding(.bottom, 12)

            VStack(spacing: 6) {
                ForEach(K9Tab.allCases) { tab in
                    collapsedTabButton(tab)
                }
            }

            Divider()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .opacity(0.65)

            if !store.simulators.isEmpty {
                VStack(spacing: 7) {
                    ForEach(store.simulators) { sim in
                        collapsedSimulatorDot(sim)
                    }
                }
                .padding(.bottom, 8)
            }

            Spacer(minLength: 8)

            VStack(spacing: 6) {
                Button {
                    Task { await store.cycleProvider() }
                } label: {
                    Image(systemName: "cpu")
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(width: 34, height: 30)
                        .foregroundStyle(.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.055))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!store.connectionState.isConnected || store.isPerformingAction)
                .help(providerTooltip)

                Button {
                    Task { await store.cycleEngine() }
                } label: {
                    Image(systemName: "bolt.horizontal.circle")
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(width: 34, height: 30)
                        .foregroundStyle(.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.055))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!store.connectionState.isConnected || store.isPerformingAction)
                .help(engineTooltip)
            }

            Divider()
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .opacity(0.65)

            Button {
                Task {
                    if store.connectionState.isConnected {
                        await store.stopServer()
                    } else {
                        await store.startServer()
                    }
                }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 36, height: 32)
                    Circle()
                        .fill(serverStatusColor)
                        .frame(width: 9, height: 9)
                        .shadow(color: serverStatusColor.opacity(0.45), radius: 3)
                }
            }
            .buttonStyle(.plain)
            .disabled(store.isPerformingAction)
            .help(serverTooltip)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 8)
            .padding(.top, 4)
    }

    private func expandedTabRow(_ tab: K9Tab) -> some View {
        let isSelected = store.selectedTab == tab
        let badgeCount = count(for: tab)
        let badgeTone = badgeStyle(for: tab)

        return Button {
            store.selectTab(tab)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 18)

                Text(tab.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(badgeTone.foreground)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(badgeTone.background))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func collapsedTabButton(_ tab: K9Tab) -> some View {
        let isSelected = store.selectedTab == tab
        let badgeCount = count(for: tab)
        let badgeTone = badgeStyle(for: tab)

        return Button {
            store.selectTab(tab)
        } label: {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                    .frame(width: 38, height: 34)
                    .overlay(
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.78))
                    )

                if badgeCount > 0 {
                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(badgeTone.compactForeground)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(badgeTone.compactBackground))
                        .offset(x: 4, y: -3)
                }
            }
            .frame(width: 44, height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tab.title)\(badgeCount > 0 ? " (\(badgeCount))" : "")")
    }

    private func expandedSimulatorRow(_ sim: SimulatorLease) -> some View {
        let friendlyName = sim.name.replacingOccurrences(of: "Heeler ", with: "")
        let shortId = String(sim.udid.prefix(8))
        let dotColor: Color = sim.isBusy ? Color(nsColor: .systemBlue) : Color(nsColor: .systemGreen)

        return Button {
            if let taskId = sim.taskId, let task = store.task(for: taskId) {
                store.selectTab(task.isPR ? .prs : .issues)
                store.selectTask(taskId)
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(friendlyName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(sim.isBusy ? "\(sim.taskId ?? "Busy") · Active" : "\(shortId) · Ready")
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundStyle(sim.isBusy ? Color.accentColor : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: dotColor.opacity(0.4), radius: 2)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .help("\(sim.name) (\(sim.udid)): \(sim.isBusy ? "Busy on \(sim.taskId ?? "task")" : "Ready")")
    }

    private func collapsedSimulatorDot(_ sim: SimulatorLease) -> some View {
        let dotColor: Color = sim.isBusy ? Color(nsColor: .systemBlue) : Color(nsColor: .systemGreen)
        return Button {
            if let taskId = sim.taskId, let task = store.task(for: taskId) {
                store.selectTab(task.isPR ? .prs : .issues)
                store.selectTask(taskId)
            } else {
                store.selectTab(.runtime)
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "iphone")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.055))
            )
        }
        .buttonStyle(.plain)
        .help("\(sim.name): \(sim.isBusy ? "Busy on \(sim.taskId ?? "task")" : "Ready")")
    }

    private func expandedControlCard(
        label: String,
        activeValue: String,
        effort: String?,
        chain: String,
        symbolName: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: symbolName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(label.uppercased())
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.4)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    if let effort, !effort.isEmpty {
                        Text(effort)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                Text(activeValue)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(chain)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(!store.connectionState.isConnected || store.isPerformingAction)
        .help("Click to switch \(label.lowercased()). Fallback chain: \(chain)")
    }

    private var expandedServerFooter: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(serverStatusColor)
                .frame(width: 7.5, height: 7.5)
                .shadow(color: serverStatusColor.opacity(0.4), radius: 2.5)

            VStack(alignment: .leading, spacing: 1) {
                Text("k9 server")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(serverSubtitle)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                Task {
                    if store.connectionState.isConnected {
                        await store.stopServer()
                    } else {
                        await store.startServer()
                    }
                }
            } label: {
                Text(store.connectionState.isConnected ? "Stop" : "Start")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.isPerformingAction)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5)
        )
    }

    private var shortRepoName: String {
        guard let repo = store.snapshot?.repo, !repo.isEmpty else {
            return "k9"
        }
        return repo.split(separator: "/").last.map(String.init) ?? repo
    }

    private var serverStatusColor: Color {
        switch store.connectionState {
        case .connected:
            return Color(nsColor: .systemGreen)
        case .connecting, .disconnected:
            return Color(nsColor: .systemOrange)
        case .serverStopped:
            return Color(nsColor: .tertiaryLabelColor)
        }
    }

    private var serverSubtitle: String {
        switch store.connectionState {
        case .connected:
            if let pid = store.snapshot?.pid {
                return "pid \(pid)"
            }
            return "connected"
        case .connecting:
            return "connecting..."
        case .disconnected:
            return "reconnecting..."
        case .serverStopped:
            return "stopped"
        }
    }

    private var providerTooltip: String {
        guard let snap = store.snapshot else { return "API Provider (Click to switch)" }
        return "API Provider: \(snap.providerChainLabel) (effort: \(snap.providerEffort)). Click to switch."
    }

    private var engineTooltip: String {
        guard let snap = store.snapshot else { return "Rex Engine (Click to switch)" }
        return "Rex Engine: \(snap.engineChainLabel) (effort: \(snap.engineEffort)). Click to switch."
    }

    private var serverTooltip: String {
        if store.connectionState.isConnected {
            let pidText = store.snapshot.map { "pid \($0.pid)" } ?? "running"
            return "k9 server: Running (\(pidText)). Click to stop."
        }
        return "k9 server: \(store.connectionState.label). Click to start."
    }

    private func count(for tab: K9Tab) -> Int {
        switch tab {
        case .prs:
            return store.prActiveCount
        case .issues:
            return store.issueActiveCount
        case .inbox:
            return store.inboxCount
        case .runtime:
            return store.runningCount
        }
    }

    private struct BadgeColors {
        let foreground: Color
        let background: Color
        let compactForeground: Color
        let compactBackground: Color
    }

    private func badgeStyle(for tab: K9Tab) -> BadgeColors {
        switch tab {
        case .inbox:
            return BadgeColors(
                foreground: Color(nsColor: .systemOrange),
                background: Color(nsColor: .systemOrange).opacity(0.16),
                compactForeground: .white,
                compactBackground: Color(nsColor: .systemOrange)
            )
        case .runtime:
            if store.awaitingInputCount > 0 {
                return BadgeColors(
                    foreground: Color(nsColor: .systemOrange),
                    background: Color(nsColor: .systemOrange).opacity(0.18),
                    compactForeground: .white,
                    compactBackground: Color(nsColor: .systemOrange)
                )
            }
            return BadgeColors(
                foreground: Color.accentColor,
                background: Color.accentColor.opacity(0.16),
                compactForeground: .white,
                compactBackground: Color.accentColor
            )
        case .prs, .issues:
            return BadgeColors(
                foreground: .secondary,
                background: Color.primary.opacity(0.08),
                compactForeground: .primary,
                compactBackground: Color(nsColor: .controlBackgroundColor)
            )
        }
    }
}
