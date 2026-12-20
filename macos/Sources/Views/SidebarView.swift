import SwiftUI

struct SidebarView: View {
    @Bindable var store: K9Store
    var onSelectNavigation: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var sidebarSelectionNamespace
    @State private var hoveredTab: K9Tab?
    @State private var hoveredSimulatorId: String?
    @State private var hoveredPreviewId: String?
    @State private var isServerActionHovered = false
    @State private var isFinishSetupHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            K9WindowDragArea()
                .frame(height: K9Surface.topChromeHeight)

            workspaceHeader
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, showsRepoFilter ? 4 : 10)

            if showsRepoFilter {
                repoFilterMenu
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            ScrollView(.vertical, showsIndicators: false) {
                let previews = visiblePreviews
                VStack(alignment: .leading, spacing: 18) {
                    queuesSection
                    if store.scopeHasIOSRepo {
                        simulatorsSection
                    }
                    if !previews.isEmpty {
                        previewsSection(previews)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
            }

            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 2) {
                if store.showsFinishSetup {
                    finishSetupRow
                        .transition(.opacity)
                }
                tabRow(.settings)
                    .help(String(localized: "Settings (⌘,)"))
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 8)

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
                .font(.k9(.headline, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(.primary)
            if store.showsProjectSwitcher {
                projectSwitcher
            } else {
                scopeTitleText
            }
            Spacer(minLength: 4)
            if store.scopeHasGitHubRepo && store.serverPaused == true {
                Text("Paused")
                    .font(.k9(.micro, weight: .medium))
                    .foregroundStyle(K9Hue.amber.textColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(K9Hue.amber.softFillColor))
            }
        }
        .frame(height: 22)
    }

    private var scopeTitleText: some View {
        Text(store.scopeTitle ?? shortRepoName)
            .font(.k9(.caption, weight: .regular))
            .foregroundStyle(K9TextColor.tertiary)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private var showsRepoFilter: Bool {
        store.scopeRepos.count > 1
    }

    private var projectSwitcher: some View {
        K9PopoverMenu {
            HStack(alignment: .center, spacing: 3) {
                scopeTitleText
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(8, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        } content: { dismiss in
            K9PopoverMenuRow(
                title: String(localized: "All Projects"),
                subtitle: repositoryCountText(store.allRepos.count),
                symbolName: "square.stack",
                isSelected: store.projectScopeId == nil
            ) {
                store.setProjectScope(nil)
                dismiss()
            }

            ForEach(store.projects) { project in
                K9PopoverMenuRow(
                    title: project.name,
                    subtitle: repositoryCountText(project.repos.count),
                    symbolName: "folder",
                    isSelected: store.projectScopeId == project.id
                ) {
                    store.setProjectScope(project.id)
                    dismiss()
                }
            }

            K9PopoverMenuDivider()

            K9PopoverMenuRow(
                title: String(localized: "Manage Projects…"),
                symbolName: "gearshape"
            ) {
                store.selectTab(.settings)
                dismiss()
                onSelectNavigation?()
            }
        }
    }

    private func repositoryCountText(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 repository")
            : String(localized: "\(String(count)) repositories")
    }

    private var repoFilterMenu: some View {
        K9PopoverMenu(width: 260) {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: "shippingbox")
                    .font(.k9Icon(9.5, weight: .medium))
                Text(store.repoFilterKey ?? String(localized: "All Repositories"))
                    .font(.k9(.caption, weight: .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(8, weight: .semibold))
            }
            .foregroundStyle(K9TextColor.tertiary)
        } content: { dismiss in
            K9PopoverMenuRow(
                title: String(localized: "All Repositories"),
                isSelected: store.repoFilterKey == nil
            ) {
                store.setRepoFilter(nil)
                dismiss()
            }

            if store.showsProjectSwitcher && store.scopeProject == nil {
                ForEach(store.projects.filter { !$0.repos.isEmpty }) { project in
                    K9PopoverMenuSectionHeader(title: project.name)
                    ForEach(project.repos) { repo in
                        repoFilterItem(repo, dismiss: dismiss)
                    }
                }
            } else {
                K9PopoverMenuDivider()
                ForEach(store.scopeRepos) { repo in
                    repoFilterItem(repo, dismiss: dismiss)
                }
            }
        }
    }

    private func repoFilterItem(_ repo: RepoSummary, dismiss: @escaping () -> Void) -> some View {
        K9PopoverMenuRow(
            title: repo.key,
            isSelected: store.repoFilterKey == repo.key
        ) {
            store.setRepoFilter(repo.key)
            dismiss()
        }
    }

    private var queuesSection: some View {
        let visible = K9Tab.allCases.filter { $0 != .settings && store.isTabVisible($0) }
        let browse = visible.filter(\.isBrowseTab)
        let tools = visible.filter(\.isToolTab)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(visible.filter { !$0.isBrowseTab && !$0.isToolTab }) { tab in
                tabRow(tab)
            }
            if !browse.isEmpty {
                navSectionHeader(String(localized: "Browse"))
                ForEach(browse) { tab in
                    tabRow(tab)
                }
            }
            if !tools.isEmpty {
                navSectionHeader(String(localized: "Tools"))
                ForEach(tools) { tab in
                    tabRow(tab)
                }
            }
        }
    }

    private func navSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.k9(.micro, weight: .semibold))
            .foregroundStyle(K9TextColor.tertiary)
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private var simulatorsSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(String(localized: "Simulators"))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                Spacer(minLength: 4)
                if !store.simulators.isEmpty {
                    let limit = store.simulatorLimit ?? store.simulators.count
                    Text("\(String(store.busySimulatorCount))/\(String(limit))")
                        .font(.k9(.meta, weight: .regular, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .help(String(localized: "\(String(store.busySimulatorCount)) in use (limit \(String(limit))) · \(String(store.bootedSimulatorCount)) booted · \(String(store.simulators.count)) in pool"))
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            if store.simulators.isEmpty {
                Text("No simulators configured")
                    .font(.k9(.caption))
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

    private var finishSetupRow: some View {
        Button {
            store.openSetupGuide(at: store.firstIncompleteSetupStep)
            onSelectNavigation?()
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "checklist")
                    .font(.k9Icon(13.5, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(width: 18, alignment: .center)

                Text("Finish Setup")
                    .font(.k9(.body, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Circle()
                    .fill(K9Hue.amber.symbolColor)
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                if isFinishSetupHovered {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(K9Surface.sidebarHoverFill(colorScheme))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isFinishSetupHovered = hovering
            }
        }
    }

    private func tabRow(_ tab: K9Tab) -> some View {
        let isSelected = store.selectedTab == tab
        let isHovered = hoveredTab == tab
        let badgeCount = count(for: tab)
        let dotColor = statusDotColor(for: tab)
        let commentsHint = hasNewComments(in: tab) ? String(localized: "New comments") : nil

        return Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                store.selectTab(tab)
            }
            onSelectNavigation?()
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: tab.symbolName)
                    .font(.k9Icon(13.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.primary : K9TextColor.secondary)
                    .frame(width: 18, alignment: .center)

                Text(tab.title)
                    .font(.k9(.body, weight: .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Circle()
                    .fill(dotColor ?? Color.clear)
                    .frame(width: 6, height: 6)
                    .opacity(dotColor == nil ? 0 : 1)

                if tab == .overview {
                    Text(String(badgeCount))
                        .font(.k9(.meta, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(K9Hue.amber.textColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(K9Hue.amber.softFillColor))
                        .opacity(badgeCount > 0 ? 1 : 0)
                        .accessibilityLabel(String(localized: "\(String(badgeCount)) waiting on you"))
                } else {
                    Text(badgeCount > 0 ? String(badgeCount) : "0")
                        .font(.k9(.meta, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? K9TextColor.secondary : K9TextColor.tertiary)
                        .frame(minWidth: 16, alignment: .trailing)
                        .opacity(badgeCount > 0 ? 1 : 0)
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
        .help(commentsHint ?? "")
        .accessibilityHint(commentsHint ?? "")
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
            }
        }
    }

    private var visiblePreviews: [WebPreview] {
        guard store.scopeHasWebRepo else { return [] }
        return store.scopedPreviews
    }

    private func previewsSection(_ previews: [WebPreview]) -> some View {
        let activeCount = previews.filter(\.isActive).count
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(String(localized: "Previews"))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                Spacer(minLength: 4)
                Text("\(String(activeCount))/\(String(previews.count))")
                    .font(.k9(.meta, weight: .regular, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            ForEach(previews) { preview in
                previewRow(preview)
            }
        }
    }

    private func previewRow(_ preview: WebPreview) -> some View {
        let isHovered = hoveredPreviewId == preview.id
        let isActive = store.activePreviewTaskId == preview.taskId
        let title = store.task(for: preview.taskId)?.title ?? preview.taskId
        let dotColor: Color = switch preview.status {
        case "running": K9Hue.green.symbolColor
        case "starting": K9Hue.amber.symbolColor
        case "failed": K9Hue.red.symbolColor
        default: K9TextColor.tertiary
        }
        let statusText: String = switch preview.status {
        case "running": String(localized: "Running")
        case "starting": String(localized: "Starting")
        case "failed": String(localized: "Errored")
        default: String(localized: "Stopped")
        }

        return Button {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                if isActive {
                    store.closePreview()
                } else {
                    store.openPreview(taskId: preview.taskId)
                }
            }
            onSelectNavigation?()
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "globe")
                    .font(.k9Icon(13, weight: .medium))
                    .foregroundStyle((isActive || preview.isRunning) ? Color.accentColor : K9TextColor.secondary)
                    .frame(width: 18, alignment: .center)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.k9(.body, weight: .medium))
                        .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(verbatim: ":\(String(preview.port)) · \(statusText) · \(preview.taskId)")
                        .font(.k9(.meta, weight: .regular, design: .monospaced))
                        .foregroundStyle(preview.isRunning ? K9Hue.blue.textColor : K9TextColor.tertiary)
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
                hoveredPreviewId = hovering ? preview.id : (hoveredPreviewId == preview.id ? nil : hoveredPreviewId)
            }
        }
        .help(String(localized: "\(preview.url) · Click to view live"))
    }

    private func simulatorRow(_ sim: SimulatorLease) -> some View {
        let shortId = String(sim.udid.prefix(8))
        let dotColor = sim.statusDotColor
        let isHovered = hoveredSimulatorId == sim.id
        let isActive = store.activeSimulatorUdid?.caseInsensitiveCompare(sim.udid) == .orderedSame

        return Button {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                store.toggleSimulator(sim.udid)
            }
            onSelectNavigation?()
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "iphone")
                    .font(.k9Icon(13, weight: .medium))
                    .foregroundStyle((isActive || sim.isBusy) ? Color.accentColor : K9TextColor.secondary)
                    .frame(width: 18, alignment: .center)

                VStack(alignment: .leading, spacing: 1) {
                    Text(sim.name)
                        .font(.k9(.body, weight: .medium))
                        .foregroundStyle(isActive ? Color.primary : Color.primary.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(simulatorStatusLine(sim, shortId: shortId))
                    .font(.k9(.meta, weight: .regular, design: .monospaced))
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
        .help(simulatorHelp(sim))
    }

    private func simulatorStatusLine(_ sim: SimulatorLease, shortId: String) -> String {
        if sim.isBusy {
            return String(localized: "\(sim.taskId ?? String(localized: "Busy")) · Active")
        }
        switch sim.booted {
        case true: return String(localized: "\(shortId) · Booted")
        case false: return String(localized: "\(shortId) · Off")
        case nil: return String(localized: "\(shortId) · Idle")
        }
    }

    private func simulatorHelp(_ sim: SimulatorLease) -> String {
        if sim.isBusy {
            return String(localized: "\(sim.name) (\(sim.udid)): Busy on \(sim.taskId ?? "task") · Click to view live")
        }
        switch sim.booted {
        case true: return String(localized: "\(sim.name) (\(sim.udid)): Booted, no task is using it. K9 shuts it down after 10 minutes without a task · Click to view live")
        case false: return String(localized: "\(sim.name) (\(sim.udid)): Shut down · Click to view live")
        case nil: return String(localized: "\(sim.name) (\(sim.udid)): No task is using it · Click to view live")
        }
    }

    private var serverFooter: some View {
        HStack(alignment: .center, spacing: 9) {
            Circle()
                .fill(serverStatusColor)
                .frame(width: 7, height: 7)
                .frame(width: 18, alignment: .center)

            VStack(alignment: .leading, spacing: 0.5) {
                Text("k9 server")
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.9))
                    .lineLimit(1)
                Text(serverSubtitle)
                    .font(.k9(.micro, weight: .regular, design: .monospaced))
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
                        .font(.k9(.meta, weight: .medium))
                        .hidden()
                    Text(String(localized: "Start"))
                        .font(.k9(.meta, weight: .medium))
                        .hidden()
                    Text(store.connectionState.isConnected ? String(localized: "Stop") : String(localized: "Start"))
                        .font(.k9(.meta, weight: .medium))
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
        guard !store.repoName.isEmpty else {
            return "k9"
        }
        return store.repoName.split(separator: "/").last.map(String.init) ?? store.repoName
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
            if let pid = store.serverPid {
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

    private var serverTooltip: String {
        if store.connectionState.isConnected {
            let pidText = store.serverPid.map { "pid \(String($0))" } ?? String(localized: "running")
            return String(localized: "k9 server: Running (\(pidText)). Click to stop.")
        }
        return String(localized: "k9 server: \(store.connectionState.label). Click to start.")
    }

    private func count(for tab: K9Tab) -> Int {
        switch tab {
        case .workbench:
            return store.workbench.sessions.filter { session in
                store.unreadWorkbenchSessionIds.contains(session.id) && store.isWorkbenchSessionInScope(session)
            }.count
        case .overview:
            return store.waitingOnYouCount
        case .liveRex:
            return store.liveRexTabCount
        case .runtime:
            return store.runningCount
        case .prs, .issues, .evaluations, .local, .settings:
            return 0
        }
    }

    private func statusDotColor(for tab: K9Tab) -> Color? {
        switch tab {
        case .workbench:
            return store.workbench.sessions.contains(where: { $0.busy && store.isWorkbenchSessionInScope($0) })
                ? K9Hue.purple.symbolColor : nil
        case .overview:
            return nil
        case .liveRex:
            if store.allAwaitingInputCount > 0 {
                return K9Hue.amber.symbolColor
            }
            if store.runningCount > 0 {
                return K9Hue.green.symbolColor
            }
            return nil
        case .runtime:
            return store.allAwaitingInputCount > 0 ? K9Hue.amber.symbolColor : nil
        case .settings:
            return store.configProblemCount > 0 ? K9Hue.amber.symbolColor : nil
        case .prs, .issues:
            return hasNewComments(in: tab) ? K9Hue.blue.symbolColor : nil
        case .evaluations, .local:
            return nil
        }
    }

    private func hasNewComments(in tab: K9Tab) -> Bool {
        switch tab {
        case .prs:
            return store.hasUnreadPRComments
        case .issues:
            return store.hasUnreadIssueComments
        case .overview, .workbench, .evaluations, .local, .liveRex, .runtime, .settings:
            return false
        }
    }
}

extension SimulatorLease {
    var statusDotColor: Color {
        if isBusy {
            return K9Hue.blue.symbolColor
        }
        return booted == false ? K9TextColor.tertiary.opacity(0.5) : K9Hue.green.symbolColor
    }
}
