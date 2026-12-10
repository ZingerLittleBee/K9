import SwiftUI

struct SidebarView: View {
    @Bindable var store: K9Store

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var sidebarSelectionNamespace
    @State private var hoveredTab: K9Tab?
    @State private var hoveredSimulatorId: String?
    @State private var hoveredControlId: String?
    @State private var openControlPopoverId: String?
    @State private var isServerFooterHovered: Bool = false

    private let iconSlotWidth: CGFloat = 38
    private let trailingExpandedWidth: CGFloat = 170
    private let horizontalInset: CGFloat = 10

    private var collapsed: Bool {
        store.isSidebarCollapsed
    }

    private var rowWidth: CGFloat {
        collapsed ? iconSlotWidth : (iconSlotWidth + trailingExpandedWidth)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VisualEffectView(material: .sidebar, blendingMode: .behindWindow)
                .ignoresSafeArea(.all, edges: collapsed ? [] : .top)

            VStack(alignment: .leading, spacing: 0) {
                brandHeader
                    .padding(.horizontal, horizontalInset)
                    .padding(.top, 4)
                    .padding(.bottom, 10)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: collapsed ? 10 : 14) {
                        queuesSection
                        if collapsed {
                            Divider()
                                .frame(width: rowWidth)
                                .opacity(0.55)
                        }
                        simulatorsSection
                        if collapsed {
                            Divider()
                                .frame(width: rowWidth)
                                .opacity(0.55)
                        }
                        controlsSection
                    }
                    .frame(width: rowWidth, alignment: .leading)
                    .padding(.horizontal, horizontalInset)
                    .padding(.bottom, 12)
                }

                Divider()
                    .opacity(0.65)

                serverFooter
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 0) {
            ZStack {
                K9BrandGlyph(size: 26)
            }
            .frame(width: iconSlotWidth, height: 30)

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("K9")
                        .font(.system(size: 13.5, weight: .bold))
                        .tracking(-0.2)
                        .lineLimit(1)
                    Text(shortRepoName)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if store.snapshot?.paused == true {
                    K9StatusBadge(text: String(localized: "Paused"), tone: .amber)
                        .fixedSize()
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 4)
            .frame(width: trailingExpandedWidth, alignment: .leading)
            .frame(width: collapsed ? 0 : trailingExpandedWidth, alignment: .leading)
            .clipped()
            .opacity(collapsed ? 0 : 1)
            .allowsHitTesting(!collapsed)
        }
        .frame(width: rowWidth, alignment: .leading)
        .help("K9 (\(shortRepoName)): \(store.connectionState.label)")
    }

    private var queuesSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            sectionHeader(String(localized: "Queues"))

            ForEach(K9Tab.allCases) { tab in
                tabRow(tab)
            }
        }
        .frame(width: rowWidth, alignment: .leading)
    }

    private var simulatorsSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(String(localized: "Simulators").uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !store.simulators.isEmpty {
                    Text("\(String(store.busySimulatorCount))/\(String(store.simulators.count))")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .frame(width: iconSlotWidth + trailingExpandedWidth, alignment: .leading)
            .frame(width: rowWidth, height: collapsed ? 0 : 18, alignment: .bottomLeading)
            .clipped()
            .opacity(collapsed ? 0 : 1)

            if store.simulators.isEmpty {
                if !collapsed {
                    Text("No simulators configured")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .frame(width: rowWidth, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(store.simulators) { sim in
                        simulatorRow(sim)
                    }
                }
            }
        }
        .frame(width: rowWidth, alignment: .leading)
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader(String(localized: "Controls"))

            controlMenuRow(
                id: "api",
                label: String(localized: "API Provider"),
                menuTitle: String(localized: "Choose API Provider"),
                activeValue: store.snapshot?.activeProvider,
                options: store.snapshot?.availableProviders ?? [],
                effort: store.snapshot?.providerEffort,
                chain: store.snapshot?.providerChainLabel ?? String(localized: "Connecting..."),
                fallbackSymbol: "cpu",
                tooltip: providerTooltip,
                onSelect: { provider in
                    Task { await store.setProvider(provider) }
                }
            )

            controlMenuRow(
                id: "engine",
                label: String(localized: "Rex Engine"),
                menuTitle: String(localized: "Choose Rex Engine"),
                activeValue: store.snapshot?.activeEngine,
                options: store.snapshot?.availableEngines ?? [],
                effort: store.snapshot?.engineEffort,
                chain: store.snapshot?.engineChainLabel ?? String(localized: "Connecting..."),
                fallbackSymbol: "bolt.horizontal.circle",
                tooltip: engineTooltip,
                onSelect: { engine in
                    Task { await store.setEngine(engine) }
                }
            )
        }
        .frame(width: rowWidth, alignment: .leading)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(width: iconSlotWidth + trailingExpandedWidth, alignment: .leading)
            .frame(width: rowWidth, height: collapsed ? 0 : 18, alignment: .bottomLeading)
            .clipped()
            .opacity(collapsed ? 0 : 1)
    }

    private func tabRow(_ tab: K9Tab) -> some View {
        let isSelected = store.selectedTab == tab
        let isHovered = hoveredTab == tab
        let badgeCount = count(for: tab)
        let badgeTone = badgeStyle(for: tab)
        let isDarkSelected = isSelected && colorScheme == .dark
        let selectedForeground: Color = isDarkSelected ? .white : Color.accentColor

        return Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                store.selectTab(tab)
            }
        } label: {
            HStack(spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: tab.symbolName)
                        .font(.system(size: collapsed ? 15 : 13.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? selectedForeground : Color.primary.opacity(isHovered ? 0.95 : 0.72))
                        .frame(width: iconSlotWidth, height: 32)

                    if badgeCount > 0 {
                        Text(badgeCount > 99 ? "99+" : String(badgeCount))
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(badgeTone.compactForeground)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(badgeTone.compactBackground))
                            .offset(x: -1, y: 1)
                            .opacity(collapsed ? 1 : 0)
                            .scaleEffect(collapsed ? 1 : 0.65)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: iconSlotWidth, height: 32)

                HStack(spacing: 6) {
                    Text(tab.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? selectedForeground : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    if badgeCount > 0 {
                        Text(String(badgeCount))
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isDarkSelected ? Color.white.opacity(0.95) : badgeTone.foreground)
                            .frame(minWidth: 18, minHeight: 16)
                            .padding(.horizontal, 5)
                            .background(Capsule().fill(isDarkSelected ? Color.white.opacity(0.2) : badgeTone.background))
                            .fixedSize()
                    }
                }
                .padding(.leading, 2)
                .padding(.trailing, 8)
                .frame(width: trailingExpandedWidth, alignment: .leading)
                .frame(width: collapsed ? 0 : trailingExpandedWidth, alignment: .leading)
                .clipped()
                .opacity(collapsed ? 0 : 1)
                .allowsHitTesting(!collapsed)
            }
            .frame(width: rowWidth, alignment: .leading)
            .background {
                ZStack {
                    if isHovered && !isSelected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    }
                    if isSelected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.36 : 0.16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(
                                        Color.accentColor.opacity(colorScheme == .dark ? 0.58 : 0.24),
                                        lineWidth: 0.75
                                    )
                            )
                            .matchedGeometryEffect(id: "sidebarSelection", in: sidebarSelectionNamespace)
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(K9PressableStyle())
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
            }
        }
        .help("\(tab.title)\(badgeCount > 0 ? " (\(String(badgeCount)))" : "")")
    }

    private func simulatorRow(_ sim: SimulatorLease) -> some View {
        let friendlyName = sim.name.replacingOccurrences(of: "Heeler ", with: "")
        let shortId = String(sim.udid.prefix(8))
        let dotColor: Color = sim.isBusy ? Color(nsColor: .systemBlue) : Color(nsColor: .systemGreen)
        let isHovered = hoveredSimulatorId == sim.id

        return Button {
            if let taskId = sim.taskId, let task = store.task(for: taskId) {
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    store.selectTab(task.isPR ? .prs : .issues)
                    store.selectTask(taskId)
                }
            } else {
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    store.selectTab(.runtime)
                }
            }
        } label: {
            HStack(spacing: 0) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "iphone")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(sim.isBusy ? Color.accentColor : Color.secondary)
                        .frame(width: iconSlotWidth, height: 32)
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                        .overlay(
                            Circle()
                                .strokeBorder(Color(nsColor: .windowBackgroundColor).opacity(0.8), lineWidth: 1)
                        )
                        .offset(x: -7, y: -5)
                        .opacity(collapsed ? 1 : 0)
                }
                .frame(width: iconSlotWidth, height: 32)

                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(friendlyName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(sim.isBusy ? String(localized: "\(sim.taskId ?? String(localized: "Busy")) · Active") : String(localized: "\(shortId) · Ready"))
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(sim.isBusy ? Color.accentColor : .secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                        .fixedSize()
                        .shadow(color: dotColor.opacity(0.4), radius: 2)
                }
                .padding(.leading, 2)
                .padding(.trailing, 9)
                .frame(width: trailingExpandedWidth, alignment: .leading)
                .frame(width: collapsed ? 0 : trailingExpandedWidth, alignment: .leading)
                .clipped()
                .opacity(collapsed ? 0 : 1)
                .allowsHitTesting(!collapsed)
            }
            .frame(width: rowWidth, height: 36, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isHovered
                            ? Color(nsColor: .controlBackgroundColor).opacity(0.85)
                            : Color(nsColor: .controlBackgroundColor).opacity(0.55)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.35) : Color(nsColor: .separatorColor).opacity(0.55),
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(K9PressableStyle())
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredSimulatorId = hovering ? sim.id : (hoveredSimulatorId == sim.id ? nil : hoveredSimulatorId)
            }
        }
        .help(
            sim.isBusy
                ? String(localized: "\(sim.name) (\(sim.udid)): Busy on \(sim.taskId ?? "task")")
                : String(localized: "\(sim.name) (\(sim.udid)): Ready")
        )
    }

    private func controlMenuRow(
        id: String,
        label: String,
        menuTitle: String,
        activeValue: String?,
        options: [String],
        effort: String?,
        chain: String,
        fallbackSymbol: String,
        tooltip: String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        let isHovered = hoveredControlId == id
        let isPresented = Binding<Bool>(
            get: { openControlPopoverId == id },
            set: { newValue in
                if newValue {
                    openControlPopoverId = id
                } else if openControlPopoverId == id {
                    openControlPopoverId = nil
                }
            }
        )
        let displayName = K9HarnessMark.displayTitle(for: activeValue)

        return Button {
            openControlPopoverId = openControlPopoverId == id ? nil : id
        } label: {
            HStack(alignment: .center, spacing: 0) {
                K9HarnessBadge(
                    name: activeValue,
                    size: collapsed ? 26 : 28,
                    fallbackSymbol: fallbackSymbol
                )
                .frame(width: iconSlotWidth, height: collapsed ? 34 : 46)

                HStack(alignment: .center, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .center, spacing: 5) {
                            Text(label)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let effort, !effort.isEmpty {
                                Text(effort)
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                                    .fixedSize()
                            }
                        }

                        Text(displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isHovered ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.6))
                        .frame(width: 12, height: 14, alignment: .center)
                        .fixedSize()
                }
                .padding(.leading, 4)
                .padding(.trailing, 9)
                .frame(width: trailingExpandedWidth, alignment: .leading)
                .frame(width: collapsed ? 0 : trailingExpandedWidth, alignment: .leading)
                .clipped()
                .opacity(collapsed ? 0 : 1)
                .allowsHitTesting(!collapsed)
            }
            .frame(width: rowWidth, height: collapsed ? 34 : 46, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(
                        (isHovered || openControlPopoverId == id)
                            ? Color(nsColor: .controlBackgroundColor).opacity(0.92)
                            : Color(nsColor: .controlBackgroundColor).opacity(0.55)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(
                        (isHovered || openControlPopoverId == id)
                            ? Color.accentColor.opacity(0.42)
                            : Color(nsColor: .separatorColor).opacity(0.55),
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(K9PressableStyle())
        .disabled(!store.connectionState.isConnected || store.isPerformingAction || options.isEmpty)
        .popover(isPresented: isPresented, arrowEdge: .trailing) {
            K9HarnessPickerPopover(
                title: menuTitle,
                activeValue: activeValue,
                options: options,
                chainLabel: chain,
                effort: effort,
                onSelect: { selected in
                    openControlPopoverId = nil
                    onSelect(selected)
                }
            )
        }
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredControlId = hovering ? id : (hoveredControlId == id ? nil : hoveredControlId)
            }
        }
        .help(tooltip)
    }

    private var serverFooter: some View {
        HStack(spacing: 0) {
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
                    Circle()
                        .fill(serverStatusColor.opacity(0.22))
                        .frame(width: 17, height: 17)
                    Circle()
                        .fill(serverStatusColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: serverStatusColor.opacity(0.45), radius: 2.5)
                }
                .frame(width: iconSlotWidth, height: 32)
            }
            .buttonStyle(K9PressableStyle())
            .disabled(store.isPerformingAction)

            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("k9 server")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Text(serverSubtitle)
                        .font(.system(size: 10, weight: .regular, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Button {
                    Task {
                        if store.connectionState.isConnected {
                            await store.stopServer()
                        } else {
                            await store.startServer()
                        }
                    }
                } label: {
                    Text(store.connectionState.isConnected ? String(localized: "Stop") : String(localized: "Start"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(store.isPerformingAction)
            }
            .padding(.leading, 2)
            .padding(.trailing, 8)
            .frame(width: trailingExpandedWidth, alignment: .leading)
            .frame(width: collapsed ? 0 : trailingExpandedWidth, alignment: .leading)
            .clipped()
            .opacity(collapsed ? 0 : 1)
            .allowsHitTesting(!collapsed)
        }
        .frame(width: rowWidth, height: 38, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(
                    isServerFooterHovered
                        ? Color(nsColor: .controlBackgroundColor).opacity(0.85)
                        : Color(nsColor: .controlBackgroundColor).opacity(0.6)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .strokeBorder(
                    isServerFooterHovered ? Color.accentColor.opacity(0.32) : Color(nsColor: .separatorColor).opacity(0.6),
                    lineWidth: 0.5
                )
        )
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isServerFooterHovered = hovering
            }
        }
        .help(serverTooltip)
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
                return "pid \(String(pid))"
            }
            return String(localized: "connected")
        case .connecting:
            return String(localized: "connecting...")
        case .disconnected:
            return String(localized: "reconnecting...")
        case .serverStopped:
            return String(localized: "stopped")
        }
    }

    private var providerTooltip: String {
        guard let snap = store.snapshot else { return String(localized: "API Provider (Click to choose)") }
        return String(localized: "API Provider: \(snap.providerChainLabel) (effort: \(snap.providerEffort)). Click to choose.")
    }

    private var engineTooltip: String {
        guard let snap = store.snapshot else { return String(localized: "Rex Engine (Click to choose)") }
        return String(localized: "Rex Engine: \(snap.engineChainLabel) (effort: \(snap.engineEffort)). Click to choose.")
    }

    private var serverTooltip: String {
        if store.connectionState.isConnected {
            let pidText = store.snapshot.map { "pid \(String($0.pid))" } ?? String(localized: "running")
            return String(localized: "k9 server: Running (\(pidText)). Click to stop.")
        }
        return String(localized: "k9 server: \(store.connectionState.label). Click to start.")
    }

    private func count(for tab: K9Tab) -> Int {
        switch tab {
        case .prs:
            return store.prActiveCount
        case .issues:
            return store.issueActiveCount
        case .inbox:
            return store.inboxCount
        case .liveRex:
            return store.liveRexTabCount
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
        case .liveRex:
            if store.awaitingInputCount > 0 {
                return BadgeColors(
                    foreground: Color(nsColor: .systemOrange),
                    background: Color(nsColor: .systemOrange).opacity(0.18),
                    compactForeground: .white,
                    compactBackground: Color(nsColor: .systemOrange)
                )
            }
            if store.runningCount > 0 {
                return BadgeColors(
                    foreground: Color(nsColor: .systemGreen),
                    background: Color(nsColor: .systemGreen).opacity(0.16),
                    compactForeground: .white,
                    compactBackground: Color(nsColor: .systemGreen)
                )
            }
            return BadgeColors(
                foreground: .secondary,
                background: Color.primary.opacity(0.08),
                compactForeground: .primary,
                compactBackground: Color(nsColor: .controlBackgroundColor)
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
