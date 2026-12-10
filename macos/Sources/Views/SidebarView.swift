import SwiftUI

struct SidebarView: View {
    @Bindable var store: K9Store

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredSimulatorId: String?
    @State private var hoveredControlId: String?
    @State private var openControlPopoverId: String?

    private var tabSelection: Binding<K9Tab?> {
        Binding(
            get: { store.selectedTab },
            set: { newValue in
                guard let newValue else { return }
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    store.selectTab(newValue)
                }
            }
        )
    }

    var body: some View {
        List(selection: tabSelection) {
            Section(String(localized: "Queues")) {
                ForEach(K9Tab.allCases) { tab in
                    tabRow(tab)
                        .tag(tab)
                }
            }

            Section {
                if store.simulators.isEmpty {
                    Text("No simulators configured")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(store.simulators) { sim in
                        simulatorRow(sim)
                    }
                }
            } header: {
                HStack(spacing: 4) {
                    Text(String(localized: "Simulators"))
                    Spacer(minLength: 4)
                    if !store.simulators.isEmpty {
                        Text("\(String(store.busySimulatorCount))/\(String(store.simulators.count))")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Section(String(localized: "Controls")) {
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
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                    .opacity(0.45)
                serverFooter
            }
        }
    }

    private func tabRow(_ tab: K9Tab) -> some View {
        let badgeCount = count(for: tab)
        let accentDotColor = statusDotColor(for: tab)

        return HStack(spacing: 6) {
            Label(tab.title, systemImage: tab.symbolName)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let accentDotColor {
                Circle()
                    .fill(accentDotColor)
                    .frame(width: 6, height: 6)
            }
        }
        .badge(badgeCount)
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
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(sim.isBusy ? Color.accentColor : Color.secondary)
                    .frame(width: 18, alignment: .center)

                VStack(alignment: .leading, spacing: 1) {
                    Text(friendlyName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(
                        sim.isBusy
                            ? String(localized: "\(sim.taskId ?? String(localized: "Busy")) · Active")
                            : String(localized: "\(shortId) · Ready")
                    )
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(sim.isBusy ? Color.accentColor : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
                    .fixedSize()
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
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
            HStack(alignment: .center, spacing: 8) {
                K9HarnessIcon(
                    name: activeValue,
                    size: 16,
                    fallbackSymbol: fallbackSymbol
                )
                .frame(width: 18, height: 18, alignment: .center)

                VStack(alignment: .leading, spacing: 1) {
                    Text(displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle((isHovered || isOpen) ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.55))
                    .frame(width: 12, height: 14, alignment: .center)
                    .fixedSize()
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill((isHovered || isOpen) ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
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
        HStack(alignment: .center, spacing: 8) {
            Circle()
                .fill(serverStatusColor)
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 0.5) {
                Text("k9 server")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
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
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .disabled(store.isPerformingAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .help(serverTooltip)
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

    private func statusDotColor(for tab: K9Tab) -> Color? {
        switch tab {
        case .inbox:
            return store.inboxCount > 0 ? Color(nsColor: .systemOrange) : nil
        case .liveRex:
            if store.awaitingInputCount > 0 {
                return Color(nsColor: .systemOrange)
            }
            if store.runningCount > 0 {
                return Color(nsColor: .systemGreen)
            }
            return nil
        case .runtime:
            return store.awaitingInputCount > 0 ? Color(nsColor: .systemOrange) : nil
        case .prs, .issues:
            return nil
        }
    }
}
