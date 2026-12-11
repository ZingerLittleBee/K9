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
    @State private var isServerActionHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: K9Surface.topChromeHeight)
                .background(K9WindowDragArea())

            workspaceHeader
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 10)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    queuesSection
                    simulatorsSection
                    controlsSection
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
            }

            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)

            serverFooter
        }
        .background(K9Surface.sidebarBackground(colorScheme))
    }

    private var workspaceHeader: some View {
        HStack(alignment: .center, spacing: 6) {
            Text("K9")
                .font(.system(size: 14.5, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(.primary)
            Text(shortRepoName)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if store.snapshot?.paused == true {
                Text("Paused")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(K9Hue.amber.textColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(K9Hue.amber.softFillColor))
            }
        }
        .frame(height: 22)
    }

    private var queuesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(K9Tab.allCases) { tab in
                tabRow(tab)
            }
        }
    }

    private var simulatorsSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(String(localized: "Simulators"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                Spacer(minLength: 4)
                if !store.simulators.isEmpty {
                    Text("\(String(store.busySimulatorCount))/\(String(store.simulators.count))")
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            if store.simulators.isEmpty {
                Text("No simulators configured")
                    .font(.system(size: 11.5))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            } else {
                ForEach(store.simulators) { sim in
                    simulatorRow(sim)
                }
            }
        }
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(String(localized: "Controls"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .padding(.horizontal, 8)
                .padding(.bottom, 2)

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
    }

    private func tabRow(_ tab: K9Tab) -> some View {
        let isSelected = store.selectedTab == tab
        let isHovered = hoveredTab == tab
        let badgeCount = count(for: tab)
        let dotColor = statusDotColor(for: tab)

        return Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                store.selectTab(tab)
            }
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.primary : K9TextColor.secondary)
                    .frame(width: 18, alignment: .center)

                Text(tab.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }

                if badgeCount > 0 {
                    Text(String(badgeCount))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? K9TextColor.secondary : K9TextColor.tertiary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                ZStack {
                    if isHovered && !isSelected {
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .fill(K9Surface.sidebarHoverFill(colorScheme))
                    }
                    if isSelected {
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .fill(K9Surface.sidebarSelectedFill(colorScheme))
                            .matchedGeometryEffect(id: "codexSidebarSelection", in: sidebarSelectionNamespace)
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
            }
        }
    }

    private func simulatorRow(_ sim: SimulatorLease) -> some View {
        let friendlyName = sim.name.replacingOccurrences(of: "Heeler ", with: "")
        let shortId = String(sim.udid.prefix(8))
        let dotColor: Color = sim.isBusy ? K9Hue.blue.symbolColor : K9Hue.green.symbolColor
        let isHovered = hoveredSimulatorId == sim.id
        let isActive = store.activeSimulatorUdid?.caseInsensitiveCompare(sim.udid) == .orderedSame

        return Button {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                store.toggleSimulator(sim.udid)
            }
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle((isActive || sim.isBusy) ? Color.accentColor : K9TextColor.secondary)
                    .frame(width: 18, alignment: .center)

                VStack(alignment: .leading, spacing: 1) {
                    Text(friendlyName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(
                        sim.isBusy
                            ? String(localized: "\(sim.taskId ?? String(localized: "Busy")) · Active")
                            : String(localized: "\(shortId) · Ready")
                    )
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(sim.isBusy ? K9Hue.blue.textColor : K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(
                        isActive
                            ? K9Surface.sidebarSelectedFill(colorScheme)
                            : (isHovered ? K9Surface.sidebarHoverFill(colorScheme) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredSimulatorId = hovering ? sim.id : (hoveredSimulatorId == sim.id ? nil : hoveredSimulatorId)
            }
        }
        .help(
            sim.isBusy
                ? String(localized: "\(sim.name) (\(sim.udid)): Busy on \(sim.taskId ?? "task") · Click to view live")
                : String(localized: "\(sim.name) (\(sim.udid)): Ready · Click to view live")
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
        let isOpen = openControlPopoverId == id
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
        let subtitle = effort.flatMap { $0.isEmpty ? nil : "\(label) · \($0)" } ?? label

        return Button {
            openControlPopoverId = isOpen ? nil : id
        } label: {
            HStack(alignment: .center, spacing: 9) {
                K9HarnessIcon(
                    name: activeValue,
                    size: 15,
                    fallbackSymbol: fallbackSymbol
                )
                .frame(width: 18, height: 18, alignment: .center)

                VStack(alignment: .leading, spacing: 1) {
                    Text(displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle((isHovered || isOpen) ? K9TextColor.secondary : K9TextColor.tertiary)
                    .frame(width: 12, height: 14, alignment: .center)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill((isHovered || isOpen) ? K9Surface.sidebarHoverFill(colorScheme) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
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
        HStack(alignment: .center, spacing: 9) {
            Circle()
                .fill(serverStatusColor)
                .frame(width: 7, height: 7)
                .frame(width: 18, alignment: .center)

            VStack(alignment: .leading, spacing: 0.5) {
                Text("k9 server")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.9))
                    .lineLimit(1)
                Text(serverSubtitle)
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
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
                ZStack {
                    Text(String(localized: "Stop"))
                        .font(.system(size: 11, weight: .medium))
                        .hidden()
                    Text(String(localized: "Start"))
                        .font(.system(size: 11, weight: .medium))
                        .hidden()
                    Text(store.connectionState.isConnected ? String(localized: "Stop") : String(localized: "Start"))
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(isServerActionHovered ? Color.primary : K9TextColor.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isServerActionHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(store.isPerformingAction)
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isServerActionHovered = hovering
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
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
            return K9Hue.green.symbolColor
        case .connecting, .disconnected:
            return K9Hue.amber.symbolColor
        case .serverStopped:
            return K9TextColor.tertiary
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
        case .workbench:
            return store.unreadWorkbenchSessionIds.count
        case .inProgress:
            return store.inProgressCount
        case .prs:
            return store.prActiveCount
        case .issues:
            return store.issueActiveCount
        case .local:
            return store.localActiveCount
        case .inbox:
            return store.inboxCount
        case .liveRex:
            return store.liveRexTabCount
        case .runtime:
            return store.runningCount
        }
    }

    private func statusDotColor(for tab: K9Tab) -> Color? {
        switch tab {
        case .workbench:
            return store.workbench.sessions.contains(where: \.busy) ? K9Hue.purple.symbolColor : nil
        case .inProgress:
            return store.awaitingInputCount > 0 ? K9Hue.amber.symbolColor : nil
        case .inbox:
            return store.inboxCount > 0 ? K9Hue.amber.symbolColor : nil
        case .liveRex:
            if store.awaitingInputCount > 0 {
                return K9Hue.amber.symbolColor
            }
            if store.runningCount > 0 {
                return K9Hue.green.symbolColor
            }
            return nil
        case .runtime:
            return store.awaitingInputCount > 0 ? K9Hue.amber.symbolColor : nil
        case .prs, .issues, .local:
            return nil
        }
    }
}
