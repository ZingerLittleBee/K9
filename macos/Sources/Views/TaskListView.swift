import AppKit
import GhosttyTerminal
import SwiftUI
import WebKit

struct TaskListView: View {
    @Bindable var store: K9Store
    var onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void = { _ in }
    var onOpenDetail: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var filterPillNamespace
    @FocusState private var isSearchFocused: Bool
    @State private var arrowKeyMonitor: Any?
    @State private var lastClickedTaskId: String?

    var body: some View {
        let overviewItems = store.selectedTab == .overview ? store.overviewItems : []
        VStack(spacing: 0) {
            listHeader(overviewItems: overviewItems)
            listBody(overviewItems: overviewItems)
        }
        .background(K9Surface.baseBackground(colorScheme))
        .onChange(of: store.searchFocusRequestId) {
            if store.selectedTab.showsTaskList && !store.isSecondarySidebarCollapsed {
                isSearchFocused = true
            }
        }
        .onChange(of: store.isSecondarySidebarCollapsed) { _, collapsed in
            if collapsed {
                isSearchFocused = false
            }
        }
        .onAppear {
            installArrowKeyMonitor()
        }
        .onDisappear {
            removeArrowKeyMonitor()
        }
    }

    private func listHeader(overviewItems: [K9OverviewItem]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            K9SearchField(
                prompt: String(localized: "Search tasks, authors, or #number"),
                text: $store.searchQuery,
                isFocused: $isSearchFocused
            )

            if store.selectedTab == .overview {
                pillStrip {
                    ForEach(K9OverviewTab.allCases, id: \.self) { tab in
                        FilterPillView(
                            title: tab.title,
                            isActive: store.overviewTab == tab,
                            count: overviewItems.count { $0.tab == tab },
                            namespace: filterPillNamespace,
                            colorScheme: colorScheme,
                            inset: FilterPillView.listInset,
                            onSelect: {
                                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                    store.selectOverviewTab(tab)
                                }
                            }
                        )
                    }
                }
            } else if store.selectedTab.isBrowseTab {
                pillStrip {
                    ForEach(K9FilterMode.allCases) { mode in
                        FilterPillView(
                            title: mode.title,
                            isActive: store.filterMode == mode,
                            count: store.filterCount(for: store.selectedTab, mode: mode),
                            namespace: filterPillNamespace,
                            colorScheme: colorScheme,
                            inset: FilterPillView.listInset,
                            onSelect: {
                                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                    store.filterMode = mode
                                }
                            }
                        )
                    }
                }
            }
        }
        .padding(.horizontal, K9Layout.listInset)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private func pillStrip<Pills: View>(@ViewBuilder pills: () -> Pills) -> some View {
        K9FlowLayout(spacing: 0, lineSpacing: 2) {
            pills()
        }
        .padding(.leading, K9Layout.listGutter - K9Layout.listInset - FilterPillView.listInset)
        .padding(.trailing, FilterPillView.listInset - K9Layout.listInset)
    }

    @ViewBuilder
    private func listBody(overviewItems: [K9OverviewItem]) -> some View {
        let selectedTaskId = store.selectedTaskId
        let scheme = colorScheme

        if store.selectedTab == .overview {
            overviewList(
                overviewItems: overviewItems,
                selectedTaskId: selectedTaskId,
                scheme: scheme
            )
        } else {
            let tasks = currentTasks
            if tasks.isEmpty {
                if store.snapshot == nil {
                    notLoadedView
                } else if hasActiveFilter {
                    noMatchingTasksView
                } else {
                    emptyBrowseTabView
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(tasks) { task in
                                TaskRowContainer(
                                    store: store,
                                    task: task,
                                    agentIndicator: store.agentIndicator(for: task.id),
                                    cloudTest: store.primaryCloudTest(forTaskId: task.id),
                                    isSelected: selectedTaskId == task.id,
                                    colorScheme: scheme,
                                    onRequestForceApproveEvaluation: onRequestForceApproveEvaluation,
                                    onSelect: {
                                        isSearchFocused = false
                                        lastClickedTaskId = task.id
                                        store.selectTask(task.id)
                                        onOpenDetail?()
                                    }
                                )
                                .equatable()
                                .id(task.id)
                            }
                        }
                        .padding(.horizontal, K9Layout.listInset)
                        .padding(.bottom, listBottomInset)
                    }
                    .k9ScrollEdgeFade(K9Surface.baseBackground(scheme))
                    .onChange(of: store.selectedTaskId) { _, newId in
                        let wasClicked = lastClickedTaskId != nil && lastClickedTaskId == newId
                        lastClickedTaskId = nil
                        guard let newId, !wasClicked else { return }
                        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                            proxy.scrollTo(newId, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func overviewList(
        overviewItems: [K9OverviewItem],
        selectedTaskId: String?,
        scheme: ColorScheme
    ) -> some View {
        let tab = store.overviewTab
        let handledRow = store.turnHandoff.flatMap { $0.showsHandledRow && $0.handled.tab == tab ? $0 : nil }
        let handledId = handledRow?.handled.id
        let items = Self.inserting(handledRow, into: overviewItems.filter { $0.tab == tab && $0.id != handledId })
        if items.isEmpty {
            if store.snapshot == nil {
                notLoadedView
            } else if hasActiveFilter {
                noMatchingTasksView
            } else {
                switch tab {
                case .inProgress:
                    K9EmptyState(
                        symbolName: "bolt",
                        title: String(localized: "Nothing in Progress"),
                        message: String(localized: "Approved tasks show up here until they are merged or closed.")
                    )
                case .pending:
                    K9EmptyState(
                        symbolName: "checkmark.circle",
                        title: String(localized: "All Caught Up"),
                        message: String(localized: "New tasks and tasks you have not approved yet show up here.")
                    )
                case .archive:
                    K9EmptyState(
                        symbolName: "archivebox",
                        title: String(localized: "No Archived Tasks"),
                        message: String(localized: "Merged, closed and archived tasks show up here.")
                    )
                }
            }
        } else {
            let groups = overviewGroups(items, tab: tab)
            let collapsed = store.collapsedOverviewStates
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                        ForEach(groups, id: \.state) { state, items in
                            Section {
                                if state.map(collapsed.contains) != true {
                                    ForEach(items, id: \.listId) { item in
                                        overviewRow(
                                            item,
                                            handledOutcome: item.id == handledId ? handledRow?.outcome.label : nil,
                                            selectedTaskId: selectedTaskId,
                                            scheme: scheme
                                        )
                                    }
                                }
                            } header: {
                                if let state {
                                    OverviewGroupHeader(
                                        title: state.title,
                                        count: items.filter { $0.id != handledId }.count,
                                        isCollapsed: collapsed.contains(state),
                                        colorScheme: scheme,
                                        onToggle: { togglesAll in
                                            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                                                if togglesAll {
                                                    store.setOverviewGroups(
                                                        groups.compactMap(\.state),
                                                        collapsed: !collapsed.contains(state)
                                                    )
                                                } else {
                                                    store.toggleOverviewGroup(state)
                                                }
                                            }
                                        }
                                    )
                                } else {
                                    Color.clear.frame(height: 4)
                                }
                            } footer: {
                                Color.clear.frame(height: 12)
                            }
                        }
                    }
                    .padding(.horizontal, K9Layout.listInset)
                    .padding(.top, 1)
                    .padding(.bottom, listBottomInset)
                    .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: handledId)
                }
                .k9ScrollEdgeFade(K9Surface.baseBackground(scheme), top: 0)
                .onChange(of: store.selectedTaskId) { _, newId in
                    let wasClicked = lastClickedTaskId != nil && lastClickedTaskId == newId
                    lastClickedTaskId = nil
                    guard let newId, !wasClicked,
                          let target = store.overviewItems.first(where: { $0.id == newId })
                    else { return }
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        proxy.scrollTo(target.listId, anchor: .center)
                    }
                }
            }
        }
    }

    private static func inserting(_ handoff: K9TurnHandoff?, into items: [K9OverviewItem]) -> [K9OverviewItem] {
        guard let handoff else { return items }
        let handled = handoff.handled
        var result = items
        if let precedingId = handoff.precedingItemId,
           let index = result.firstIndex(where: { $0.id == precedingId && $0.state == handled.state }) {
            result.insert(handled, at: index + 1)
        } else if let index = result.firstIndex(where: { $0.state == handled.state }) {
            result.insert(handled, at: index)
        } else if let index = result.firstIndex(where: { $0.groupRank > handled.groupRank }) {
            result.insert(handled, at: index)
        } else {
            result.append(handled)
        }
        return result
    }

    private func overviewGroups(
        _ items: [K9OverviewItem],
        tab: K9OverviewTab
    ) -> [(state: K9TaskState?, items: [K9OverviewItem])] {
        guard tab != .archive else { return [(nil, items)] }
        var groups: [(state: K9TaskState?, items: [K9OverviewItem])] = []
        for item in items {
            if groups.last?.state == item.state {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append((item.state, [item]))
            }
        }
        return groups
    }

    private func overviewRow(
        _ item: K9OverviewItem,
        handledOutcome: String?,
        selectedTaskId: String?,
        scheme: ColorScheme
    ) -> some View {
        OverviewRowView(
            item: item,
            handledOutcome: handledOutcome,
            agentIndicator: store.agentIndicator(for: item.task.id),
            cloudTest: store.primaryCloudTest(forTaskId: item.task.id),
            isSelected: selectedTaskId == item.task.id,
            repoTag: store.repoTag(for: item.task),
            colorScheme: scheme,
            store: store,
            onRequestForceApproveEvaluation: onRequestForceApproveEvaluation,
            onSelect: {
                isSearchFocused = false
                lastClickedTaskId = item.task.id
                store.selectOverviewItem(item)
                onOpenDetail?()
            }
        )
        .equatable()
    }

    private var listBottomInset: CGFloat {
        onOpenDetail == nil ? K9Layout.listInset : K9Layout.pageBottomInset
    }

    private var hasActiveFilter: Bool {
        !store.searchQuery.isEmpty || (store.selectedTab.isBrowseTab && store.filterMode != .active)
    }

    @ViewBuilder
    private var notLoadedView: some View {
        if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: store.selectedTab.symbolName,
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "Tasks load once the K9 server is running.")
            )
        } else {
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var noMatchingTasksView: some View {
        K9EmptyState(
            symbolName: "magnifyingglass",
            title: String(localized: "No Matching Tasks"),
            message: String(localized: "Try another word or number, or reset the filters.")
        ) {
            Button("Reset Filters") {
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    store.searchQuery = ""
                    store.filterMode = .active
                }
            }
        }
    }

    private var emptyBrowseTabView: some View {
        let title: String
        let message: String
        switch store.selectedTab {
        case let tab where store.filterCount(for: tab, mode: .onHold) + store.filterCount(for: tab, mode: .archived) > 0:
            title = String(localized: "No Active Tasks")
            message = String(localized: "Choose On Hold or Archived above to see the other tasks.")
        case .prs:
            title = String(localized: "No Pull Requests")
            message = String(localized: "Pull requests K9 tracks show up here.")
        case .issues:
            title = String(localized: "No Tracked Issues")
            message = String(localized: "Issues K9 tracks show up here.")
        case .evaluations:
            title = String(localized: "No Evaluations")
            message = String(localized: "Feature ideas K9 evaluates show up here.")
        case .local, .overview, .comments, .workbench, .liveRex, .runtime, .settings:
            title = String(localized: "No Local Branches")
            message = String(localized: "Local branches K9 works on show up here.")
        }
        return K9EmptyState(symbolName: store.selectedTab.symbolName, title: title, message: message)
    }

    private var currentTasks: [TaskRecord] {
        switch store.selectedTab {
        case .prs:
            return store.filteredPRTasks
        case .issues:
            return store.filteredIssueTasks
        case .evaluations:
            return store.filteredEvaluationTasks
        case .local:
            return store.filteredLocalTasks
        case .overview, .comments, .workbench, .liveRex, .runtime, .settings:
            return []
        }
    }

    private func installArrowKeyMonitor() {
        guard arrowKeyMonitor == nil else { return }
        arrowKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.isEmpty || flags == [.numericPad, .function] || flags == [.function] else {
                return event
            }
            guard let keyWindow = NSApp.keyWindow,
                  event.window === keyWindow,
                  keyWindow.attachedSheet == nil,
                  keyWindow.sheetParent == nil,
                  keyWindow.parent == nil
            else {
                return event
            }
            let canHandleKeys = MainActor.assumeIsolated {
                store.selectedTab.showsTaskList
                    && !(store.isSecondarySidebarCollapsed && store.selectedTask != nil)
            }
            guard canHandleKeys else {
                return event
            }
            if Self.isInteractiveSurfaceResponder(keyWindow.firstResponder) {
                return event
            }
            if let editor = keyWindow.firstResponder as? NSTextView {
                let inSearchField = MainActor.assumeIsolated { isSearchFocused }
                if !inSearchField || editor.hasMarkedText() {
                    return event
                }
                if event.keyCode == 53 {
                    if MainActor.assumeIsolated({ store.searchQuery.isEmpty }) {
                        MainActor.assumeIsolated {
                            isSearchFocused = false
                        }
                        keyWindow.makeFirstResponder(nil)
                    } else {
                        MainActor.assumeIsolated {
                            store.searchQuery = ""
                        }
                    }
                    return nil
                }
            }
            if event.keyCode == 126 {
                MainActor.assumeIsolated {
                    stepSelection(delta: -1)
                }
                return nil
            }
            if event.keyCode == 125 {
                MainActor.assumeIsolated {
                    stepSelection(delta: 1)
                }
                return nil
            }
            return event
        }
    }

    private static func isInteractiveSurfaceResponder(_ responder: NSResponder?) -> Bool {
        var current = responder as? NSView
        while let view = current {
            if view is TerminalView || view is K9SimulatorDisplayNSView || view is WKWebView {
                return true
            }
            current = view.superview
        }
        return false
    }

    private func removeArrowKeyMonitor() {
        if let arrowKeyMonitor {
            NSEvent.removeMonitor(arrowKeyMonitor)
            self.arrowKeyMonitor = nil
        }
    }

    private func stepSelection(delta: Int) {
        if store.selectedTab == .overview {
            let items = store.visibleOverviewItems(store.overviewItems)
            guard !items.isEmpty else { return }
            let currentIdx = items.firstIndex { store.selectedTaskId == $0.task.id }
            let nextIdx: Int
            if let currentIdx {
                nextIdx = max(0, min(items.count - 1, currentIdx + delta))
            } else {
                nextIdx = delta > 0 ? 0 : items.count - 1
            }
            store.selectOverviewItem(items[nextIdx])
            return
        }

        let tasks = currentTasks
        guard !tasks.isEmpty else { return }
        let currentIdx = tasks.firstIndex { $0.id == store.selectedTaskId }
        let nextIdx: Int
        if let currentIdx {
            nextIdx = max(0, min(tasks.count - 1, currentIdx + delta))
        } else {
            nextIdx = delta > 0 ? 0 : tasks.count - 1
        }
        store.selectTask(tasks[nextIdx].id)
    }
}

struct FilterPillView: View {
    static let listInset: CGFloat = 7

    let title: String
    let isActive: Bool
    let count: Int
    let namespace: Namespace.ID
    let colorScheme: ColorScheme
    var inset: CGFloat = 10
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                ZStack(alignment: .leading) {
                    Text(title)
                        .font(.k9(.caption, weight: .medium))
                        .hidden()
                    Text(title)
                        .font(.k9(.caption, weight: isActive ? .medium : .regular))
                }
                .lineLimit(1)
                if count > 0 {
                    Text(String(count))
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                }
            }
            .fixedSize()
            .foregroundStyle(isActive || isHovered ? K9TextColor.primary : K9TextColor.secondary)
            .padding(.horizontal, inset)
            .frame(minHeight: K9TextScale.shared.scaled(26))
            .background {
                ZStack {
                    if isHovered && !isActive {
                        Capsule(style: .circular)
                            .fill(K9Surface.hoverFill(colorScheme))
                    }
                    if isActive {
                        K9RaisedBackground(shape: Capsule(style: .circular))
                            .matchedGeometryEffect(id: "activeFilterPill", in: namespace)
                    }
                }
                .animation(K9Motion.hoverEase, value: isHovered)
            }
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.96))
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct OverviewGroupHeader: View {
    let title: String
    let count: Int
    let isCollapsed: Bool
    let colorScheme: ColorScheme
    let onToggle: (_ togglesAll: Bool) -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            onToggle(NSEvent.modifierFlags.contains(.option))
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                K9CountBadge(count: count)
                K9DisclosureChevron(isExpanded: !isCollapsed, isHighlighted: isHovered)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, K9Layout.listGutter - K9Layout.listInset)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(alignment: .bottom) {
            K9PinnedHeaderFade(color: K9Surface.baseBackground(colorScheme))
        }
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .help(String(localized: "Option-click to collapse or expand every group."))
        .accessibilityLabel(Text(verbatim: "\(title), \(String(count))"))
        .accessibilityValue(isCollapsed ? String(localized: "Collapsed") : String(localized: "Expanded"))
        .accessibilityAddTraits(.isHeader)
    }
}

private struct TaskRowContainer: View, Equatable {
    let store: K9Store
    let task: TaskRecord
    let agentIndicator: K9AgentIndicator?
    let cloudTest: CloudTestSlotStatus?
    let isSelected: Bool
    let colorScheme: ColorScheme
    let onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void
    let onSelect: () -> Void

    static func == (lhs: TaskRowContainer, rhs: TaskRowContainer) -> Bool {
        lhs.task == rhs.task
            && lhs.agentIndicator == rhs.agentIndicator
            && lhs.cloudTest == rhs.cloudTest
            && lhs.isSelected == rhs.isSelected
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        TaskRowView(
            task: task,
            agentIndicator: agentIndicator,
            cloudTest: cloudTest,
            isSelected: isSelected,
            pendingDraftCount: store.pendingDraftCount(for: task.id),
            linkedIssues: task.isPR ? store.linkedIssues(for: task) : [],
            hasActiveConflictRun: store.activeResolveConflictsRun(for: task.id) != nil,
            repoTag: store.repoTag(for: task),
            colorScheme: colorScheme,
            store: store,
            onRequestForceApproveEvaluation: onRequestForceApproveEvaluation,
            onSelect: onSelect
        )
        .equatable()
    }
}

private struct TaskRowView: View, Equatable {
    let task: TaskRecord
    let agentIndicator: K9AgentIndicator?
    let cloudTest: CloudTestSlotStatus?
    let isSelected: Bool
    let pendingDraftCount: Int
    let linkedIssues: [TaskRecord]
    let hasActiveConflictRun: Bool
    let repoTag: String?
    let colorScheme: ColorScheme
    let store: K9Store
    let onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void
    let onSelect: () -> Void

    @State private var isHovered = false

    static func == (lhs: TaskRowView, rhs: TaskRowView) -> Bool {
        lhs.task == rhs.task
            && lhs.agentIndicator == rhs.agentIndicator
            && lhs.cloudTest == rhs.cloudTest
            && lhs.isSelected == rhs.isSelected
            && lhs.pendingDraftCount == rhs.pendingDraftCount
            && lhs.linkedIssues == rhs.linkedIssues
            && lhs.hasActiveConflictRun == rhs.hasActiveConflictRun
            && lhs.repoTag == rhs.repoTag
            && lhs.colorScheme == rhs.colorScheme
    }

    private static var autoPRText: String {
        String(localized: "Approved · Opens a PR when done")
    }

    private var rowSubtitleText: String? {
        if task.status == .archived,
           let reason = task.resolvedArchiveReasonText {
            return reason
        }
        if task.status == .onHold,
           let reason = task.holdReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !reason.isEmpty {
            return reason
        }
        let openRequirements = task.openRequirements.map(\.text).joined(separator: " · ")
        if !openRequirements.isEmpty {
            return String(localized: "Not done yet: \(openRequirements)")
        }
        if task.isParkedForDecisionAfterRun, let reason = task.pendingDecisionAfterRun {
            return reason
        }
        if task.isRunningInRex,
           let step = task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines),
           !step.isEmpty {
            return step
        }
        if task.isFeatureEval && task.status != .archived {
            if task.evalAutoPr {
                return Self.autoPRText
            }
        }
        if task.isPR && hasActiveConflictRun {
            if let step = task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines), !step.isEmpty {
                return step
            }
            return String(localized: "Resolving merge conflicts")
        }
        if task.isWaitingOnCIFixLoopChecks {
            if let step = task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines), !step.isEmpty {
                return step
            }
            if task.mergeConflictState == .conflicting {
                return String(localized: "Prioritizing merge conflicts")
            }
            return String(localized: "Monitoring GitHub CI")
        }
        if task.isWaitingForAutoMerge {
            if task.mergeConflictState == .conflicting {
                return String(localized: "Merge conflicts block auto-merge")
            }
            if let step = task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines),
               !step.isEmpty,
               !step.hasPrefix("Finished") {
                return step
            }
            let ciWait = task.autoMergeCIWait ?? .all
            let waitsForRequiredCI = ciWait == .required && task.hasRequiredCI
            let gateStatus = task.mergeGateStatus(ciWait: ciWait)
            if ciWait == .nothing || (waitsForRequiredCI && gateStatus == .passing) {
                return String(localized: "Waiting for GitHub to allow the merge")
            }
            if task.hasNoCIChecks {
                return String(localized: "No CI so far, waiting to auto-merge")
            }
            if gateStatus == .pending || gateStatus == .actionRequired {
                return waitsForRequiredCI
                    ? String(localized: "Waiting for required CI to auto-merge")
                    : String(localized: "Waiting for CI to auto-merge")
            }
        }
        return task.step == .resolveConflicts ? nil : task.stateReason
    }

    var body: some View {
        let conflictState = task.isPR ? task.mergeConflictState : .unknown

        let showsBlockerTier: Bool = {
            guard let tier = task.blockerTierEnum, tier.isBlocked else { return false }
            let redundantConflict = tier == .mergeConflicts && (conflictState == .conflicting || conflictState == .resolvedLocally)
            let redundantCI = tier == .failingChecks && task.isPR && task.ciStatus == .failing
            let redundantMergeGate = tier == .mergeGate
                && task.isPR
                && (task.ciStatus == .pending || task.ciStatus == .actionRequired || task.isWaitingOnCIFixLoopChecks || task.isWaitingForAutoMerge)
                && task.reviewDecision?.uppercased() != "CHANGES_REQUESTED"
                && task.mergeStateStatus?.uppercased() != "DRAFT"
            return !redundantConflict && !redundantCI && !redundantMergeGate
        }()
        let marksCI = task.isPR && [.failing, .actionRequired, .pending].contains(task.ciStatus)
        let showsVerifierVerdict = task.verifierVerdictEnum.map(needsAttention) == true
        let showsCIFixAttempt = isShowingCIFixAttempt(conflictState: conflictState) && task.isCIFixLoopActive
        let showsAutoMergePill = task.isPR && task.isAutoMergeArmed && !task.isWaitingForAutoMerge
        let showsConflictPill = task.isPR && (conflictState == .conflicting || conflictState == .resolvedLocally)
        let existingFixRef = task.isIssue ? task.existingFixRef?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let showsExistingFix = !(existingFixRef?.isEmpty ?? true)
        let showsBlockingTier = showsBlockerTier && task.blockerTierEnum.map { $0.tone.hue == .amber || $0.tone.hue == .red } == true
        let showsHandsOnTest = task.isFeatureEval && task.status != .archived && !task.evalAutoPr && task.evalNeedsHandsOnTest && task.evalTestedAt == nil
        let showsEvalRecommendation = task.isFeatureEval && task.evalRecommendationEnum != nil && task.status != .archived
        let primaryRelatedPR = task.isFeatureEval ? task.primaryRelatedPR : nil
        let showsRepoTag = repoTag != nil && !task.repoConfigured
        let showsNeedsDevice = task.needsDevice && task.status != .needsDevice
        let showsDraft = pendingDraftCount > 0
        let hasMarks = cloudTest != nil
            || marksCI
            || task.stackPositionLabel != nil
            || showsVerifierVerdict
            || showsCIFixAttempt
            || showsAutoMergePill
            || showsConflictPill
            || showsBlockingTier
            || showsExistingFix
            || showsEvalRecommendation
            || showsHandsOnTest
            || primaryRelatedPR != nil
            || showsRepoTag
            || showsNeedsDevice
            || showsDraft
            || task.hasUnreadComments
            || (!task.isPR && task.linkedPrNumber != nil)
            || (task.isPR && !linkedIssues.isEmpty)

        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    Text(task.title)
                        .font(.k9(.body, weight: .medium))
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(rowTitleLineLimit)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let agentIndicator {
                        K9AgentIndicatorView(indicator: agentIndicator)
                    }
                }

                HStack(alignment: .center, spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: "\(metaText) · \(task.relativeUpdatedAge)")
                        Text(verbatim: "\(metaTextWithoutAuthor) · \(task.relativeUpdatedAge)")
                        Text(metaTextWithoutAuthor)
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)

                    Spacer(minLength: 10)

                    K9StatusBadge(
                        text: task.state.title,
                        tone: task.state.tone,
                        symbolName: task.state.symbolName
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                }
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.secondary)

                if let subtitle = rowSubtitleText {
                    Text(subtitle)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if hasMarks {
                    K9FlowLayout(spacing: 10, lineSpacing: 4) {
                        if let cloudTest {
                            K9MiniTag(
                                text: cloudTest.rowBadgeLabel,
                                symbolName: cloudTest.symbolName,
                                hue: cloudTest.tone.hue
                            )
                            .help(cloudTest.tooltipText)
                        }

                        if showsConflictPill {
                            rowMiniPill(
                                text: conflictState.shortLabel,
                                symbol: conflictState.symbolName,
                                hue: conflictState.tone.hue
                            )
                            .help(conflictTooltip(for: task, state: conflictState))
                        }

                        if let ciStatus = task.ciStatus, marksCI {
                            rowMiniPill(
                                text: ciStatus == .actionRequired ? String(localized: "CI Approval") : "CI",
                                symbol: ciStatus.symbolName,
                                hue: ciStatus.tone.hue
                            )
                            .help(ciTooltip(for: task, status: ciStatus))
                        }

                        if let stackLabel = task.stackPositionLabel {
                            rowMiniPill(text: stackLabel, symbol: "square.stack", hue: nil)
                                .help(String(localized: "Stacked PR \(stackLabel) on \(task.effectiveBaseBranch)"))
                        }

                        if let verdict = task.verifierVerdictEnum, showsVerifierVerdict {
                            rowMiniPill(
                                text: verdict.displayLabel,
                                symbol: verdict.symbolName,
                                hue: verdict.tone.hue
                            )
                            .help(String(localized: "Verification: \(verdict.displayLabel)"))
                        }

                        if showsCIFixAttempt {
                            let round = task.ciFixAttempt
                            let maxRounds = max(1, task.ciFixMaxAttempts)
                            let isConflictFix = hasActiveConflictRun || conflictState == .conflicting
                            rowMiniPill(
                                text: "\(String(round))/\(String(maxRounds))",
                                symbol: isConflictFix ? "arrow.triangle.branch" : "wrench.and.screwdriver.fill",
                                hue: nil
                            )
                            .help(
                                isConflictFix
                                    ? String(localized: "Auto-Resolving Conflicts · Round \(String(round))/\(String(maxRounds))")
                                    : String(localized: "Auto-Fixing CI · Round \(String(round))/\(String(maxRounds))")
                            )
                        }

                        if showsAutoMergePill {
                            rowMiniPill(
                                text: String(localized: "automerge.pill", defaultValue: "Auto-Merge"),
                                symbol: "clock.badge.checkmark",
                                hue: nil
                            )
                            .help(String(localized: "Auto-merge is on (\((task.autoMergeMethodEnum ?? .merge).title))"))
                        }

                        if showsBlockingTier, let tier = task.blockerTierEnum {
                            rowMiniPill(
                                text: tier.shortLabel,
                                symbol: tier.symbolName,
                                hue: tier.tone.hue
                            )
                            .help(tier.displayLabel)
                        }

                        if showsDraft {
                            rowMiniPill(
                                text: String(localized: "Draft"),
                                symbol: "doc.text",
                                hue: nil
                            )
                            .help(repliesToSendText(pendingDraftCount))
                        }

                        if showsNeedsDevice {
                            rowMiniPill(
                                text: String(localized: "Device"),
                                symbol: "iphone",
                                hue: nil
                            )
                            .help(String(localized: "Needs a test on a device."))
                        }

                        if showsExistingFix, let fixRef = existingFixRef {
                            rowMiniPill(
                                text: String(localized: "Existing Fix"),
                                symbol: "checkmark.circle",
                                hue: nil
                            )
                            .help(String(localized: "Existing fix detected: \(fixRef)"))
                        }

                        if let relatedPR = primaryRelatedPR {
                            let extraCount = max(0, task.relatedPRs.count - 1)
                            let pillText = extraCount > 0
                                ? "\(relatedPR.compactRowPillLabel) +\(String(extraCount))"
                                : relatedPR.compactRowPillLabel
                            rowMiniPill(
                                text: pillText,
                                symbol: relatedPR.stateSymbolName,
                                hue: relatedPR.stateTone.hue
                            )
                            .help(relatedPRTooltip(for: task))
                        }

                        if showsEvalRecommendation, let rec = task.evalRecommendationEnum {
                            rowMiniPill(
                                text: rec.shortLabel,
                                symbol: rec.symbolName,
                                hue: rec.tone.hue
                            )
                            .help(rec.displayLabel)
                        }

                        if showsHandsOnTest {
                            rowMiniPill(
                                text: String(localized: "Hands-on Test"),
                                symbol: "hand.tap",
                                hue: nil
                            )
                            .help(String(localized: "Hands-on test recommended"))
                        }

                        if let repoTag, !task.repoConfigured {
                            rowMiniPill(
                                text: repoTag,
                                symbol: "shippingbox",
                                hue: .amber
                            )
                            .help(String(localized: "This repository isn't configured."))
                        }

                        if task.hasUnreadComments {
                            UnreadCommentsPill(task: task)
                        }

                        if !task.isPR, let prNumber = task.linkedPrNumber {
                            rowQuietCounter(text: "#\(String(prNumber))") {
                                K9Octicon(name: TaskKind.pr.octiconName, size: 12)
                            }
                            .help(String(localized: "Linked PR #\(String(prNumber))"))
                        }

                        if task.isPR, let firstIssue = linkedIssues.first {
                            let firstTag = firstIssue.hasGitHubItem ? "#\(String(firstIssue.number))" : firstIssue.kind.shortLabel
                            let label = linkedIssues.count > 1
                                ? "\(firstTag)+\(String(linkedIssues.count - 1))"
                                : firstTag
                            let tooltip: String = linkedIssues.count > 1
                                ? String(localized: "Linked issues: \(linkedIssues.map { $0.hasGitHubItem ? "#\(String($0.number))" : $0.displayTag }.joined(separator: ", "))")
                                : (firstIssue.hasGitHubItem
                                    ? String(localized: "Linked issue #\(String(firstIssue.number))")
                                    : firstIssue.isLocal
                                    ? "\(firstIssue.displayTag) · \(firstIssue.title)"
                                    : String(localized: "Linked evaluation: \(firstIssue.title)"))
                            rowQuietCounter(text: label) {
                                K9Octicon(name: firstIssue.kind.octiconName, size: 12)
                            }
                            .help(tooltip)
                        }
                    }
                    .padding(.top, 2)
                }

                if task.isRunningInRex {
                    K9ProgressBar(
                        percent: task.clampedProgress,
                        tone: task.status == .awaitingInput ? .amber : .blue,
                        height: 2
                    )
                    .padding(.top, 3)
                }
            }
            .animation(nil, value: task.status)
            .animation(nil, value: task.progressPercent)
            .animation(nil, value: task.evalStage)
            .padding(.horizontal, K9Layout.listGutter - K9Layout.listInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                K9RowBackground(
                    isSelected: isSelected,
                    isHovered: isHovered,
                    colorScheme: colorScheme
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(([task.title, "\(metaText) · \(task.relativeUpdatedAge)"] + quietFacts(conflictState: conflictState, showsBlockerTier: showsBlockerTier)).joined(separator: "\n"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .contextMenu {
            TaskRowContextMenuContent(
                store: store,
                task: task,
                onRequestForceApproveEvaluation: onRequestForceApproveEvaluation
            )
        }
    }

    private func needsAttention(_ verdict: VerifierVerdict) -> Bool {
        verdict.tone.hue == .amber || verdict.tone.hue == .red
    }

    private func isShowingCIFixAttempt(conflictState: MergeConflictState) -> Bool {
        task.isPR
            && task.ciFixAttempt > 0
            && (task.isCIFixLoopActive || task.ciStatus == .failing || conflictState == .conflicting)
    }

    private func quietFacts(conflictState: MergeConflictState, showsBlockerTier: Bool) -> [String] {
        var facts: [String] = []
        if task.isPR, task.ciStatus == .passing {
            facts.append(ciTooltip(for: task, status: .passing))
        }
        if let verdict = task.verifierVerdictEnum, !needsAttention(verdict) {
            facts.append(String(localized: "Verification: \(verdict.displayLabel)"))
        }
        if isShowingCIFixAttempt(conflictState: conflictState), !task.isCIFixLoopActive {
            let round = String(task.ciFixAttempt)
            let maxRounds = String(max(1, task.ciFixMaxAttempts))
            facts.append(
                hasActiveConflictRun || conflictState == .conflicting
                    ? String(localized: "Conflict resolution attempts: \(round)/\(maxRounds)")
                    : String(localized: "CI auto-fix attempts: \(round)/\(maxRounds)")
            )
        }
        if showsBlockerTier, let tier = task.blockerTierEnum, tier.tone.hue != .amber, tier.tone.hue != .red {
            facts.append(tier.displayLabel)
        }
        if task.isFeatureEval, task.status != .archived {
            if task.evalAutoPr {
                facts.append(Self.autoPRText)
            }
            if task.evalTestedAt != nil {
                facts.append(String(localized: "Hands-on Tested"))
            } else if task.evalNeedsHandsOnTest {
                facts.append(String(localized: "Hands-on test recommended"))
            }
        }
        if !task.fixes.isEmpty {
            facts.append(String(localized: "\(task.fixes.count) agent fixes"))
        }
        if task.screenshotCount > 0 {
            facts.append(String(localized: "\(task.screenshotCount) screenshots"))
        }
        return facts
    }

    private var metaText: String {
        [metaTextWithoutAuthor, task.author]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private var metaTextWithoutAuthor: String {
        [numberText, task.repoConfigured ? repoTag : nil]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private var numberText: String {
        if task.isLocal || task.isPR {
            return task.displayNumber
        }
        return task.isFeatureEval ? task.displayTag : "\(task.kind.shortLabel) #\(String(task.number))"
    }

    private func rowQuietCounter<Icon: View>(text: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(alignment: .center, spacing: 4) {
            icon()
                .font(.k9Icon(K9IconSize.mini, weight: .medium))
            Text(text)
                .font(.k9(.meta))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(K9TextColor.secondary)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func rowMiniPill(text: String, symbol: String, hue: K9Hue?) -> some View {
        K9MiniTag(
            text: text,
            symbolName: symbol,
            hue: hue == .amber || hue == .red ? hue : nil
        )
    }

    private func conflictTooltip(for task: TaskRecord, state: MergeConflictState) -> String {
        switch state {
        case .conflicting:
            if !task.conflictFiles.isEmpty {
                return String(localized: "Merge conflict with \(task.baseRef) in \(task.conflictFiles.count) files")
            }
            return String(localized: "Merge conflict with \(task.baseRef)")
        case .resolvedLocally:
            return String(localized: "The conflict is resolved in the local worktree, not on GitHub yet.")
        case .clean:
            return String(localized: "No merge conflicts")
        case .unknown:
            return String(localized: "Mergeability Unknown")
        }
    }

    private func ciTooltip(for task: TaskRecord, status: CIStatus) -> String {
        let total = String(task.ciChecks.count)
        let passed = String(task.ciPassedCount)
        let failed = String(task.ciFailedCount)
        let pending = String(task.ciPendingCount)
        switch status {
        case .passing:
            return String(localized: "GitHub CI: Passed (\(passed)/\(total))")
        case .pending:
            return String(localized: "GitHub CI: Running (\(passed)/\(total) passed, \(pending) pending)")
        case .actionRequired:
            let awaiting = task.ciActionRequiredCount
            if awaiting > 0 {
                return String(localized: "GitHub CI: \(awaiting) workflows awaiting approval")
            }
            return String(localized: "GitHub CI: Awaiting workflow approval")
        case .failing:
            return String(localized: "GitHub CI: Failed (\(failed) failed, \(passed)/\(total) passed)")
        case .none:
            return String(localized: "No CI Checks")
        }
    }

    private func relatedPRTooltip(for task: TaskRecord) -> String {
        task.sortedRelatedPRs.map { pr in
            let titlePart = pr.title.isEmpty ? "" : ": \(pr.title)"
            return "#\(String(pr.number)) (\(pr.stateBadgeLabel))\(titlePart)"
        }.joined(separator: "\n")
    }
}

private struct TaskRowContextMenuContent: View {
    let store: K9Store
    let task: TaskRecord
    let onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void

    private var approveEvaluationTitle: String {
        switch (task.repoGitHubSync, task.hasBlockingRelatedPR) {
        case (true, true): String(localized: "Approve & Create PR…")
        case (true, false): String(localized: "Approve & Create PR")
        case (false, true): String(localized: "Approve & Implement…")
        case (false, false): String(localized: "Approve & Implement")
        }
    }

    var body: some View {
        let isConflicting = task.mergeConflictState == .conflicting
        if task.isPR
            && (isConflicting || task.ciStatus == .failing)
            && !task.isRunningInRex
            && task.status != .archived
            && task.status != .closeRecommended
        {
            Button {
                Task { await store.fixCI(for: task) }
            } label: {
                Label(
                    isConflicting
                        ? String(localized: "Resolve Conflicts")
                        : String(localized: "Fix CI"),
                    systemImage: isConflicting ? "arrow.triangle.branch" : "wrench.and.screwdriver.fill"
                )
            }
            .k9Disabled(store.offlineReason, when: store.isPerformingAction || store.fixingCITaskId != nil)

            Divider()
        }

        if task.isPR && task.status == .tracking {
            Button {
                Task { await store.approveAndRunTask(task.id) }
            } label: {
                Label("Run Task", systemImage: "play.fill")
            }
            .k9Disabled(store.offlineReason, when: store.isPerformingAction)

            Divider()
        } else if !task.isPR, let prNumber = task.linkedPrNumber {
            Button {
                store.openLinkedPR(for: task)
            } label: {
                Label(String(localized: "Open PR #\(String(prNumber))"), systemImage: "arrow.right.circle")
            }

            Divider()
        } else if task.isFeatureEval
            && task.status != .archived
            && !task.isRunningInRex
        {
            Button {
                if task.hasBlockingRelatedPR {
                    onRequestForceApproveEvaluation(
                        ForceApproveEvaluationContext(task: task, guidance: nil)
                    )
                } else {
                    Task { await store.approveEvaluation(task, force: false) }
                }
            } label: {
                Label(
                    approveEvaluationTitle,
                    systemImage: "checkmark.circle.fill"
                )
            }
            .k9Disabled(store.offlineReason, when: store.isPerformingAction || store.approvingEvaluationTaskId != nil)

            Button {
                Task { await store.testEvaluation(task) }
            } label: {
                Label(String(localized: "Run Hands-on Test"), systemImage: "hand.tap")
            }
            .k9Disabled(store.offlineReason, when: store.isPerformingAction || store.testingEvaluationTaskId != nil)

            Divider()
        } else if !task.isPR
            && task.status != .archived
            && !task.isRunningInRex
            && (task.kind == .issueBug || task.kind == .issueFeature)
        {
            Button {
                Task { await store.implementIssue(task) }
            } label: {
                Label(
                    task.kind == .issueFeature
                        ? String(localized: "Implement & Prepare PR")
                        : String(localized: "Fix & Prepare PR"),
                    systemImage: "hammer.fill"
                )
            }
            .k9Disabled(store.offlineReason, when: store.isPerformingAction || store.implementingTaskId != nil)

            Divider()
        }

        if task.status == .archived {
            Button {
                Task { await store.unarchiveTask(task) }
            } label: {
                Label("Restore", systemImage: "arrow.uturn.backward.circle")
            }
            .k9Disabled(store.offlineReason, when: store.isPerformingAction)
        } else {
            if task.status == .onHold {
                Button {
                    Task { await store.unholdTask(task) }
                } label: {
                    Label("Resume Task", systemImage: "play.circle")
                }
                .k9Disabled(store.offlineReason, when: store.isPerformingAction)
            } else {
                Button {
                    Task { await store.holdTask(task) }
                } label: {
                    Label("Put on Hold", systemImage: "pause.circle")
                }
                .k9Disabled(store.offlineReason, when: store.isPerformingAction)
            }

            Button {
                store.requestArchive(task)
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
            .k9Disabled(store.offlineReason, when: store.isPerformingAction)
        }

        Divider()

        if task.hasUnreadComments {
            Button {
                Task { await store.markAllCommentsRead(task) }
            } label: {
                Label(String(localized: "Mark Comments as Read"), systemImage: "checkmark.bubble")
            }
            .k9Disabled(store.offlineReason)
        }

        if task.hasGitHubItem {
            Button {
                store.openGitHubURL(for: task)
            } label: {
                Label("Open on GitHub", systemImage: "arrow.up.right.square")
            }
        }

        Button {
            Task { await store.rerunTask(task.id) }
        } label: {
            Label("Rerun", systemImage: "arrow.clockwise")
        }
        .k9Disabled(store.offlineReason, when: store.isPerformingAction)
    }
}

@MainActor
private var rowTitleLineLimit: Int {
    K9TextScale.shared.percent > 120 ? 2 : 1
}

private func repliesToSendText(_ count: Int) -> String {
    String(localized: "\(count) replies to send")
}

private extension K9OverviewItem {
    var listId: String {
        tab == .archive ? "\(tab.rawValue)/\(id)" : "\(tab.rawValue)/\(state.rawValue)/\(id)"
    }
}

private struct OverviewRowView: View, Equatable {
    let item: K9OverviewItem
    let handledOutcome: String?
    let agentIndicator: K9AgentIndicator?
    let cloudTest: CloudTestSlotStatus?
    let isSelected: Bool
    let repoTag: String?
    let colorScheme: ColorScheme
    let store: K9Store
    let onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void
    let onSelect: () -> Void

    @State private var isHovered = false

    static func == (lhs: OverviewRowView, rhs: OverviewRowView) -> Bool {
        lhs.item == rhs.item
            && lhs.handledOutcome == rhs.handledOutcome
            && lhs.agentIndicator == rhs.agentIndicator
            && lhs.cloudTest == rhs.cloudTest
            && lhs.isSelected == rhs.isSelected
            && lhs.repoTag == rhs.repoTag
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        let primary: Color = K9TextColor.primary
        let secondary: Color = K9TextColor.secondary
        let title = item.task.kind == .pr ? Self.splitTitle(item.task.title) : (scope: nil, text: item.task.title)
        let contentOpacity: Double = handledOutcome == nil ? 1 : K9Layout.disabledOpacity

        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                K9AvatarView(login: item.task.author, size: 24)
                    .opacity(contentOpacity)
                    .padding(.top, 1)
                    .help(item.task.author)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(title.text)
                            .font(.k9(.body, weight: .medium))
                            .foregroundStyle(primary)
                            .lineLimit(rowTitleLineLimit)
                            .truncationMode(.tail)
                            .opacity(contentOpacity)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let agentIndicator, handledOutcome == nil {
                            K9AgentIndicatorView(indicator: agentIndicator)
                        }
                    }
                    HStack(alignment: .center, spacing: 10) {
                        Text(metaText(scope: title.scope))
                            .font(.k9(.meta))
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .opacity(contentOpacity)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let handledOutcome {
                            handledTag(handledOutcome)
                        } else {
                            badges
                        }
                    }
                    if item.task.isRunningInRex, handledOutcome == nil {
                        K9ProgressBar(
                            percent: item.task.clampedProgress,
                            tone: item.task.status == .awaitingInput ? .amber : .blue,
                            height: 2
                        )
                        .padding(.top, 6)
                        .padding(.bottom, 1)
                    }
                }
            }
            .padding(.horizontal, K9Layout.listGutter - K9Layout.listInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                K9RowBackground(
                    isSelected: isSelected,
                    isHovered: isHovered,
                    colorScheme: colorScheme
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            TaskRowContextMenuContent(
                store: store,
                task: item.task,
                onRequestForceApproveEvaluation: onRequestForceApproveEvaluation
            )
        }
        .allowsHitTesting(handledOutcome == nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .accessibilityLabel(
            handledOutcome.map { "\(title.text), \($0)" } ?? accessibilityText(title: title.text, scope: title.scope)
        )
    }

    private func handledTag(_ outcome: String) -> some View {
        K9MiniTag(
            text: outcome,
            symbolName: "checkmark",
            hue: .green
        )
    }

    @ViewBuilder
    private var badges: some View {
        if let cloudTest {
            K9MiniTag(
                text: cloudTest.rowBadgeLabel,
                symbolName: cloudTest.symbolName,
                hue: cloudTest.tone.hue
            )
            .help(cloudTest.tooltipText)
        }
        if let recommendation {
            K9MiniTag(
                text: recommendation.shortLabel,
                symbolName: recommendation.symbolName,
                hue: recommendation.tone.hue
            )
            .help(recommendation.displayLabel)
        }
        if item.task.ciStatus == .failing {
            K9MiniTag(
                text: "CI",
                symbolName: CIStatus.failing.symbolName,
                hue: CIStatus.failing.tone.hue
            )
            .help(CIStatus.failing.displayLabel)
        }
        if item.draftCount > 0 {
            K9MiniTag(
                text: String(item.draftCount),
                symbolName: "doc.text",
                hue: nil
            )
            .help(repliesToSendText(item.draftCount))
        }
    }

    private var recommendation: FeatureEvalRecommendation? {
        item.task.isFeatureEval ? item.task.evalRecommendationEnum : nil
    }

    private func metaText(scope: String?) -> String {
        var parts: [String] = []
        let task = item.task
        switch task.kind {
        case .local:
            parts.append(task.kind.shortLabel)
        case .issueBug, .issueFeature, .issueQuestion:
            parts.append("Issue \(task.displayNumber)")
        case .featureEval:
            parts.append(task.number > 0 ? "\(task.kind.shortLabel) \(task.displayNumber)" : task.kind.shortLabel)
        case .pr:
            parts.append(task.displayNumber)
        }
        if let repoTag {
            parts.append(repoTag)
        }
        let reason = task.stateReason
        switch task.state {
        case .running where task.step == .work:
            if task.progressPercent > 0 {
                parts.append("\(String(task.progressPercent))%")
            }
            if let step = TaskRecord.firstLine(task.progressStep) {
                parts.append(step)
            }
        case .queued:
            if let notice = task.pausedProjectNotice {
                parts.append(notice)
            }
        case .running, .merging:
            if let reason {
                parts.append(reason)
            }
            if let ci = task.ciStatus, ci != .none {
                parts.append(ci.displayLabel)
            }
        default:
            if let reason = reason ?? (item.tab == .archive ? task.state.title : nil) {
                parts.append(reason)
            } else if let scope {
                parts.insert(scope, at: parts.count - 1)
            }
            if !task.isLocal, !task.author.isEmpty {
                parts.append(task.author)
            }
        }
        return parts.joined(separator: " · ")
    }

    private func accessibilityText(title: String, scope: String?) -> String {
        var parts = [title, metaText(scope: scope)]
        if [.running, .queued, .merging].contains(item.task.state), !item.task.author.isEmpty {
            parts.append(item.task.author)
        }
        if let agentIndicator {
            parts.append(K9AgentIndicatorView.label(agentIndicator))
        }
        if let cloudTest {
            parts.append(cloudTest.rowBadgeLabel)
        }
        if let recommendation {
            parts.append(recommendation.displayLabel)
        }
        if item.task.ciStatus == .failing {
            parts.append(CIStatus.failing.displayLabel)
        }
        if item.draftCount > 0 {
            parts.append(repliesToSendText(item.draftCount))
        }
        return parts.joined(separator: ", ")
    }

    private static let conventionalTitleRegex = try? NSRegularExpression(
        pattern: #"^([a-z]+)(?:\(([^)]+)\))?!?:\s*(.+)$"#
    )

    static func splitTitle(_ title: String) -> (scope: String?, text: String) {
        guard title.contains(":"), let regex = conventionalTitleRegex else {
            return (nil, title)
        }
        let fullRange = NSRange(title.startIndex..<title.endIndex, in: title)
        guard let match = regex.firstMatch(in: title, range: fullRange),
              let textRange = Range(match.range(at: 3), in: title)
        else {
            return (nil, title)
        }
        let scopeRange = Range(match.range(at: 2), in: title) ?? Range(match.range(at: 1), in: title)
        let scope = scopeRange.map { String(title[$0]) }
        return (scope, String(title[textRange]))
    }
}

private struct UnreadCommentsPill: View {
    let task: TaskRecord

    var body: some View {
        K9MiniTag(
            text: String(task.unreadCommentCount),
            symbolName: "bubble.left.and.bubble.right",
            hue: .blue
        )
        .help(summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
    }

    private var summary: String {
        let author = task.latestCommentAuthor ?? ""
        return String(localized: "\(task.unreadCommentCount) new comments, latest from @\(author)")
    }
}
