import AppKit
import GhosttyTerminal
import SwiftUI
import WebKit

struct TaskListView: View {
    @Bindable var store: K9Store
    var onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void = { _ in }
    var onOpenDetail: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var filterPillNamespace
    @FocusState private var isSearchFocused: Bool
    @State private var arrowKeyMonitor: Any?
    @State private var lastClickedTaskId: String?

    private var isWindowKey: Bool {
        controlActiveState == .key || controlActiveState == .active
    }

    var body: some View {
        let overviewItems = store.selectedTab == .overview ? store.overviewItems : []
        VStack(spacing: 0) {
            listHeader(overviewItems: overviewItems)
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            listBody(overviewItems: overviewItems)
        }
        .background(K9Surface.listBackground(colorScheme))
        .onChange(of: store.searchFocusRequestId) {
            if store.selectedTab.showsTaskList {
                isSearchFocused = true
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
                let counts = overviewOwnerCounts(overviewItems)
                pillStrip {
                    ForEach(K9TurnOwner.allCases, id: \.self) { owner in
                        FilterPillView(
                            title: owner.title,
                            isActive: store.overviewOwner == owner,
                            count: counts[owner, default: 0],
                            namespace: filterPillNamespace,
                            colorScheme: colorScheme,
                            onSelect: {
                                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                    store.selectOverviewOwner(owner)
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
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func pillStrip<Pills: View>(@ViewBuilder pills: () -> Pills) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                pills()
            }
            .padding(.vertical, 1)
            .padding(.trailing, 14)
        }
        .mask(K9TrailingFadeMask(isActive: true, fadeWidth: 16, clearWidth: 0))
        .frame(height: K9TextScale.shared.scaled(26), alignment: .leading)
    }

    @ViewBuilder
    private func listBody(overviewItems: [K9OverviewItem]) -> some View {
        let selectedTaskId = store.selectedTaskId
        let windowKey = isWindowKey
        let scheme = colorScheme

        if store.selectedTab == .overview {
            overviewList(
                overviewItems: overviewItems,
                selectedTaskId: selectedTaskId,
                windowKey: windowKey,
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
                                    isSelected: selectedTaskId == task.id,
                                    isWindowKey: windowKey,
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
                        .padding([.horizontal, .top], 6)
                        .padding(.bottom, listBottomInset)
                    }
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
        windowKey: Bool,
        scheme: ColorScheme
    ) -> some View {
        let owner = store.overviewOwner
        let handledRow = store.turnHandoff.flatMap { $0.showsHandledRow && $0.handled.group.owner == owner ? $0 : nil }
        let handledId = handledRow?.handled.id
        let items = Self.inserting(handledRow, into: overviewItems.filter { $0.group.owner == owner })
        if items.isEmpty {
            if store.snapshot == nil {
                notLoadedView
            } else if hasActiveFilter {
                noMatchingTasksView
            } else {
                switch owner {
                case .you:
                    K9EmptyState(
                        symbolName: "checkmark.circle",
                        title: String(localized: "All Caught Up"),
                        message: String(localized: "Tasks that need a decision or an answer from you show up here.")
                    )
                case .k9:
                    K9EmptyState(
                        symbolName: "bolt",
                        title: String(localized: "K9 Is Idle"),
                        message: String(localized: "Running, queued and auto-merging tasks show up here.")
                    )
                case .others:
                    K9EmptyState(
                        symbolName: "hourglass",
                        title: String(localized: "Nothing Waiting on Others"),
                        message: String(localized: "Tasks waiting for an author or contributor show up here.")
                    )
                }
            }
        } else {
            let sections = overviewSections(items)
            let collapsed = store.collapsedOverviewSections
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                        ForEach(sections, id: \.section) { section, items in
                            Section {
                                if !collapsed.contains(section) {
                                    ForEach(items, id: \.listId) { item in
                                        overviewRow(
                                            item,
                                            handledOutcome: item.id == handledId ? handledRow?.outcome.label : nil,
                                            selectedTaskId: selectedTaskId,
                                            windowKey: windowKey,
                                            scheme: scheme
                                        )
                                    }
                                }
                            } header: {
                                if owner == .you {
                                    OverviewSectionHeader(
                                        section: section,
                                        count: items.filter { $0.id != handledId }.count,
                                        isCollapsed: collapsed.contains(section),
                                        colorScheme: scheme,
                                        onToggle: { togglesAll in
                                            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                                                if togglesAll {
                                                    store.setOverviewSections(
                                                        sections.map(\.section),
                                                        collapsed: !collapsed.contains(section)
                                                    )
                                                } else {
                                                    store.toggleOverviewSection(section)
                                                }
                                            }
                                        }
                                    )
                                } else {
                                    Color.clear.frame(height: 4)
                                }
                            } footer: {
                                Color.clear.frame(height: 6)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, listBottomInset)
                    .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: handledId)
                }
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

    private func overviewOwnerCounts(_ items: [K9OverviewItem]) -> [K9TurnOwner: Int] {
        var counts: [K9TurnOwner: Int] = [:]
        for item in items {
            counts[item.group.owner, default: 0] += 1
        }
        return counts
    }

    private static func inserting(_ handoff: K9TurnHandoff?, into items: [K9OverviewItem]) -> [K9OverviewItem] {
        guard let handoff, !items.contains(where: { $0.id == handoff.handled.id }) else { return items }
        let handled = handoff.handled
        var result = items
        if let precedingId = handoff.precedingItemId,
           let index = result.firstIndex(where: { $0.id == precedingId && $0.section == handled.section }) {
            result.insert(handled, at: index + 1)
        } else if let index = result.firstIndex(where: { $0.section == handled.section }) {
            result.insert(handled, at: index)
        } else if let index = result.firstIndex(where: { $0.section.rawValue > handled.section.rawValue }) {
            result.insert(handled, at: index)
        } else {
            result.append(handled)
        }
        return result
    }

    private func overviewSections(_ items: [K9OverviewItem]) -> [(section: K9TurnSection, items: [K9OverviewItem])] {
        var result: [(section: K9TurnSection, items: [K9OverviewItem])] = []
        var indexBySection: [K9TurnSection: Int] = [:]
        for item in items {
            if let index = indexBySection[item.section] {
                result[index].items.append(item)
            } else {
                indexBySection[item.section] = result.count
                result.append((item.section, [item]))
            }
        }
        return result
    }

    private func overviewRow(
        _ item: K9OverviewItem,
        handledOutcome: String?,
        selectedTaskId: String?,
        windowKey: Bool,
        scheme: ColorScheme
    ) -> some View {
        OverviewRowView(
            item: item,
            handledOutcome: handledOutcome,
            agentIndicator: store.agentIndicator(for: item.task.id),
            isSelected: selectedTaskId == item.task.id,
            isWindowKey: windowKey,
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
        onOpenDetail == nil ? 6 : K9Layout.pageBottomInset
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
            let tab = MainActor.assumeIsolated { store.selectedTab }
            guard tab.showsTaskList else {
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
    let title: String
    let isActive: Bool
    let count: Int
    let namespace: Namespace.ID
    let colorScheme: ColorScheme
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 3) {
                ZStack {
                    Text(title)
                        .font(.k9(.meta, weight: .semibold))
                        .hidden()
                    Text(title)
                        .font(.k9(.meta, weight: isActive ? .semibold : .medium))
                }
                .lineLimit(1)
                .fixedSize()
                if count > 0 {
                    Text(String(count))
                        .font(.k9(.micro, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isActive ? K9TextColor.secondary : K9TextColor.tertiary)
                }
            }
            .frame(minHeight: 16)
            .foregroundStyle(isActive ? K9TextColor.primary : (isHovered ? K9TextColor.primary : K9TextColor.secondary))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3.5)
            .background {
                ZStack {
                    Capsule()
                        .fill(isHovered && !isActive ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                        .animation(K9Motion.hoverEase, value: isHovered)
                    if isActive {
                        Capsule()
                            .fill(K9Surface.activeFill(colorScheme))
                            .overlay(
                                Capsule()
                                    .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                            )
                            .matchedGeometryEffect(id: "activeFilterPill", in: namespace)
                    }
                }
            }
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

private struct OverviewSectionHeader: View {
    let section: K9TurnSection
    let count: Int
    let isCollapsed: Bool
    let colorScheme: ColorScheme
    let onToggle: (_ togglesAll: Bool) -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            onToggle(NSEvent.modifierFlags.contains(.option))
        } label: {
            HStack(spacing: 6) {
                K9DisclosureChevron(isExpanded: !isCollapsed, isHighlighted: isHovered)
                K9Octicon(name: section.octiconName, size: 16)
                    .foregroundStyle(K9TextColor.primary)
                Text(section.title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                K9CountBadge(count: count)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.cardFill(colorScheme))
                    .animation(K9Motion.hoverEase, value: isHovered)
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
        .background(K9Surface.listBackground(colorScheme))
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .help(String(localized: "Option-click to collapse or expand every group."))
        .accessibilityLabel(Text(verbatim: "\(section.title), \(String(count))"))
        .accessibilityValue(isCollapsed ? String(localized: "Collapsed") : String(localized: "Expanded"))
        .accessibilityAddTraits(.isHeader)
    }
}

private struct TaskRowContainer: View, Equatable {
    let store: K9Store
    let task: TaskRecord
    let agentIndicator: K9AgentIndicator?
    let isSelected: Bool
    let isWindowKey: Bool
    let colorScheme: ColorScheme
    let onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void
    let onSelect: () -> Void

    static func == (lhs: TaskRowContainer, rhs: TaskRowContainer) -> Bool {
        lhs.task == rhs.task
            && lhs.agentIndicator == rhs.agentIndicator
            && lhs.isSelected == rhs.isSelected
            && lhs.isWindowKey == rhs.isWindowKey
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        TaskRowView(
            task: task,
            agentIndicator: agentIndicator,
            isSelected: isSelected,
            isWindowKey: isWindowKey,
            pendingDraftCount: store.pendingDraftCount(for: task.id),
            linkedIssues: task.isPR ? store.linkedIssues(for: task) : [],
            hasAheadCommits: store.artifactsByTaskId[task.id]?.diffSummary?.hasAheadCommits == true,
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
    let isSelected: Bool
    let isWindowKey: Bool
    let pendingDraftCount: Int
    let linkedIssues: [TaskRecord]
    let hasAheadCommits: Bool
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
            && lhs.isSelected == rhs.isSelected
            && lhs.isWindowKey == rhs.isWindowKey
            && lhs.pendingDraftCount == rhs.pendingDraftCount
            && lhs.linkedIssues == rhs.linkedIssues
            && lhs.hasAheadCommits == rhs.hasAheadCommits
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
            if task.evalNeedsHandsOnTest && task.evalTestedAt == nil {
                return String(localized: "Hands-on test recommended")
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
            if task.mergeConflictState() == .conflicting {
                return String(localized: "Prioritizing merge conflicts")
            }
            return String(localized: "Monitoring GitHub CI")
        }
        if task.isWaitingForAutoMerge {
            if task.mergeConflictState() == .conflicting {
                return String(localized: "Merge conflicts block auto-merge")
            }
            if let step = task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines),
               !step.isEmpty,
               !step.hasPrefix("Finished (") {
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
        return nil
    }

    var body: some View {
        let isEmphasized = isSelected && isWindowKey
        let conflictState = task.isPR ? task.mergeConflictState() : .unknown
        let effectiveTone = task.effectiveStatusTone(hasAheadCommits: hasAheadCommits)
        let effectiveSymbol = task.effectiveStatusSymbolName(hasAheadCommits: hasAheadCommits)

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
        let showsCIStatus = task.isPR && task.ciStatus != nil && task.ciStatus != .none
        let showsVerifierVerdict = task.verifierVerdictEnum != nil
        let showsCIFixAttempt = task.isPR
            && task.ciFixAttempt > 0
            && (task.isCIFixLoopActive || task.ciStatus == .failing || conflictState == .conflicting)
        let showsAutoMergePill = task.isPR && task.isAutoMergeArmed && !task.isWaitingForAutoMerge
        let showsConflictPill = task.isPR && (conflictState == .conflicting || conflictState == .resolvedLocally)
        let existingFixRef = task.isIssue ? task.existingFixRef?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let showsExistingFix = !(existingFixRef?.isEmpty ?? true)
        let showsStack = task.stackPositionLabel != nil
        let showsOnHold = task.status == .onHold
        let showsEvalRecommendation = task.isFeatureEval && task.evalRecommendationEnum != nil && task.status != .archived
        let showsEvalAutoPr = task.isFeatureEval && task.evalAutoPr && task.status != .archived
        let showsEvalTested = task.isFeatureEval && task.evalTestedAt != nil && task.status != .archived
        let showsEvalNeedsTest = task.isFeatureEval && task.evalNeedsHandsOnTest && task.evalTestedAt == nil && task.status != .archived
        let primaryRelatedPR = task.isFeatureEval ? task.primaryRelatedPR : nil
        let showsRelatedPR = primaryRelatedPR != nil
        let showsRepoTag = repoTag != nil
        let showsNeedsDevice = task.needsDevice
        let showsDraft = pendingDraftCount > 0
        let hasStatusPills = showsCIStatus
            || showsVerifierVerdict
            || showsCIFixAttempt
            || showsAutoMergePill
            || showsConflictPill
            || showsBlockerTier
            || showsExistingFix
            || showsStack
            || showsOnHold
            || showsEvalRecommendation
            || showsEvalAutoPr
            || showsEvalTested
            || showsEvalNeedsTest
            || showsRelatedPR
            || showsRepoTag
            || showsNeedsDevice
            || showsDraft

        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: effectiveSymbol)
                            .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                            .foregroundStyle(isEmphasized ? Color.white : effectiveTone.symbolColor)
                            .k9IconSlot(14, height: 14)
                        Text(numberText)
                            .font(.k9(.meta, weight: .medium, design: task.isLocal ? .monospaced : .default))
                            .foregroundStyle(isEmphasized ? K9TextColor.onSelection : K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 6)

                    if let agentIndicator {
                        K9AgentIndicatorView(indicator: agentIndicator, inverted: isEmphasized)
                    }

                    K9StatusBadge(
                        text: task.effectiveStatusDisplayLabel(hasAheadCommits: hasAheadCommits),
                        tone: effectiveTone,
                        inverted: isEmphasized
                    )
                    .frame(minWidth: task.isFeatureEval ? 58 : nil, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                }

                Text(task.title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(isEmphasized ? Color.white : K9TextColor.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let subtitle = rowSubtitleText {
                    Text(subtitle)
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(isEmphasized ? K9TextColor.onSelection : K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(height: subtitleHeight, alignment: .leading)
                } else if task.isFeatureEval {
                    Text(verbatim: " ")
                        .font(.k9(.meta, weight: .medium))
                        .frame(height: subtitleHeight, alignment: .leading)
                        .opacity(0)
                        .accessibilityHidden(true)
                }

                HStack(alignment: .center, spacing: 6) {
                    HStack(alignment: .center, spacing: 4) {
                        Text(verbatim: "@\(task.author)")
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(verbatim: "· \(task.relativeUpdatedAge)")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(isEmphasized ? K9TextColor.onSelection : K9TextColor.secondary)
                    .layoutPriority(1)

                    Spacer(minLength: 6)

                    HStack(alignment: .center, spacing: 8) {
                        if task.hasUnreadComments {
                            UnreadCommentsPill(task: task, inverted: isEmphasized, colorScheme: colorScheme)
                        }

                        if !task.isPR, let prNumber = task.linkedPrNumber {
                            rowQuietCounter(text: "#\(String(prNumber))", inverted: isEmphasized) {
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
                            rowQuietCounter(text: label, inverted: isEmphasized) {
                                K9Octicon(name: firstIssue.kind.octiconName, size: 12)
                            }
                            .help(tooltip)
                        }

                        if !task.fixes.isEmpty {
                            rowQuietCounter(text: String(task.fixes.count), inverted: isEmphasized) {
                                Image(systemName: "hammer.fill")
                            }
                            .help(String(localized: "\(task.fixes.count) agent fixes"))
                        }

                        if task.screenshotCount > 0 {
                            rowQuietCounter(text: String(task.screenshotCount), inverted: isEmphasized) {
                                Image(systemName: "photo")
                            }
                            .help(String(localized: "\(task.screenshotCount) screenshots"))
                        }
                    }
                }

                if hasStatusPills {
                    K9FlowLayout(spacing: 4, lineSpacing: 4) {
                        if showsConflictPill {
                            rowMiniPill(
                                text: conflictState.shortLabel,
                                symbol: conflictState.symbolName,
                                hue: conflictState.tone.hue,
                                inverted: isEmphasized
                            )
                            .help(conflictTooltip(for: task, state: conflictState))
                        }

                        if let ciStatus = task.ciStatus, showsCIStatus {
                            rowMiniPill(
                                text: ciStatus == .actionRequired ? String(localized: "CI Approval") : "CI",
                                symbol: ciStatus.symbolName,
                                hue: ciStatus.tone.hue,
                                inverted: isEmphasized
                            )
                            .help(ciTooltip(for: task, status: ciStatus))
                        }

                        if let verdict = task.verifierVerdictEnum {
                            rowMiniPill(
                                text: verdict.displayLabel,
                                symbol: verdict.symbolName,
                                hue: verdict.tone.hue,
                                inverted: isEmphasized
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
                                hue: task.isCIFixLoopActive ? .blue : nil,
                                inverted: isEmphasized
                            )
                            .help(
                                task.isCIFixLoopActive
                                    ? (isConflictFix
                                        ? String(localized: "Auto-Resolving Conflicts · Round \(String(round))/\(String(maxRounds))")
                                        : String(localized: "Auto-Fixing CI · Round \(String(round))/\(String(maxRounds))"))
                                    : (isConflictFix
                                        ? String(localized: "Conflict resolution attempts: \(String(round))/\(String(maxRounds))")
                                        : String(localized: "CI auto-fix attempts: \(String(round))/\(String(maxRounds))"))
                            )
                        }

                        if showsAutoMergePill {
                            rowMiniPill(
                                text: String(localized: "automerge.pill", defaultValue: "Auto-Merge"),
                                symbol: "clock.badge.checkmark",
                                hue: nil,
                                inverted: isEmphasized
                            )
                            .help(String(localized: "Auto-merge is on (\((task.autoMergeMethodEnum ?? .merge).title))"))
                        }

                        if showsBlockerTier, let tier = task.blockerTierEnum {
                            rowMiniPill(
                                text: tier.shortLabel,
                                symbol: tier.symbolName,
                                hue: tier.tone.hue,
                                inverted: isEmphasized
                            )
                            .help(tier.displayLabel)
                        }

                        if showsDraft {
                            rowMiniPill(
                                text: String(localized: "Draft"),
                                symbol: "doc.text",
                                hue: nil,
                                inverted: isEmphasized
                            )
                            .help(repliesToSendText(pendingDraftCount))
                        }

                        if showsNeedsDevice {
                            rowMiniPill(
                                text: String(localized: "Device"),
                                symbol: "iphone",
                                hue: task.status == .needsDevice ? .amber : nil,
                                inverted: isEmphasized
                            )
                            .help(String(localized: "Needs a test on a device."))
                        }

                        if let stackLabel = task.stackPositionLabel {
                            rowMiniPill(
                                text: stackLabel,
                                symbol: "square.stack",
                                hue: nil,
                                inverted: isEmphasized
                            )
                            .help(String(localized: "Stacked PR \(stackLabel) on \(task.effectiveBaseBranch)"))
                        }

                        if showsExistingFix, let fixRef = existingFixRef {
                            rowMiniPill(
                                text: String(localized: "Existing Fix"),
                                symbol: "checkmark.circle",
                                hue: nil,
                                inverted: isEmphasized
                            )
                            .help(String(localized: "Existing fix detected: \(fixRef)"))
                        }

                        if showsOnHold {
                            rowMiniPill(
                                text: task.isAIHeld ? String(localized: "On Hold by K9") : String(localized: "On Hold by You"),
                                symbol: task.isAIHeld ? "sparkles" : "pause.circle",
                                hue: nil,
                                inverted: isEmphasized
                            )
                        }

                        if let relatedPR = primaryRelatedPR {
                            let extraCount = max(0, task.relatedPRs.count - 1)
                            let pillText = extraCount > 0
                                ? "\(relatedPR.compactRowPillLabel) +\(String(extraCount))"
                                : relatedPR.compactRowPillLabel
                            rowMiniPill(
                                text: pillText,
                                symbol: relatedPR.stateSymbolName,
                                hue: relatedPR.stateTone.hue,
                                inverted: isEmphasized
                            )
                            .help(relatedPRTooltip(for: task))
                        }

                        if showsEvalRecommendation, let rec = task.evalRecommendationEnum {
                            rowMiniPill(
                                text: rec.shortLabel,
                                symbol: rec.symbolName,
                                hue: rec.tone.hue,
                                inverted: isEmphasized
                            )
                            .help(rec.displayLabel)
                        }

                        if showsEvalAutoPr {
                            rowMiniPill(
                                text: String(localized: "Auto-PR"),
                                symbol: "arrow.up.doc.fill",
                                hue: nil,
                                inverted: isEmphasized
                            )
                            .help(Self.autoPRText)
                        }

                        if showsEvalTested {
                            rowMiniPill(
                                text: String(localized: "Tested"),
                                symbol: "hand.tap",
                                hue: .green,
                                inverted: isEmphasized
                            )
                        } else if showsEvalNeedsTest {
                            rowMiniPill(
                                text: String(localized: "Hands-on Test"),
                                symbol: "hand.tap",
                                hue: nil,
                                inverted: isEmphasized
                            )
                        }

                        if let repoTag {
                            rowMiniPill(
                                text: repoTag,
                                symbol: "shippingbox",
                                hue: task.repoConfigured ? nil : .amber,
                                inverted: isEmphasized
                            )
                            .help(task.repoConfigured ? repoTag : String(localized: "This repository isn't configured."))
                        }
                    }
                    .padding(.top, 2)
                }

                if task.isRunningInRex || (task.isFeatureEval && task.status != .archived) {
                    K9ProgressBar(
                        percent: task.clampedProgress,
                        tone: task.status == .awaitingInput ? .amber : .blue,
                        inverted: isEmphasized
                    )
                    .padding(.top, 2)
                    .opacity(task.isRunningInRex ? 1 : 0)
                }
            }
            .animation(nil, value: task.status)
            .animation(nil, value: task.progressPercent)
            .animation(nil, value: task.evalStage)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                K9RowBackground(
                    kind: .content(isWindowKey: isWindowKey),
                    isSelected: isSelected,
                    isHovered: isHovered,
                    colorScheme: colorScheme
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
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

    private var numberText: String {
        if task.isLocal {
            return task.displayNumber
        }
        return task.isFeatureEval ? task.displayTag : "\(task.kind.shortLabel) #\(String(task.number))"
    }

    private var subtitleHeight: CGFloat {
        K9TextScale.shared.scaled(16)
    }

    private func rowQuietCounter<Icon: View>(text: String, inverted: Bool, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(alignment: .center, spacing: 4) {
            icon()
                .font(.k9Icon(K9IconSize.mini, weight: .medium))
            Text(text)
                .font(.k9(.meta, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(inverted ? K9TextColor.onSelection : K9TextColor.secondary)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func rowMiniPill(text: String, symbol: String, hue: K9Hue?, inverted: Bool) -> some View {
        K9MiniTag(text: text, symbolName: symbol, hue: hue, inverted: inverted, colorScheme: colorScheme)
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
        let isConflicting = task.mergeConflictState() == .conflicting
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

private func repliesToSendText(_ count: Int) -> String {
    String(localized: "\(count) replies to send")
}

private extension K9OverviewItem {
    var listId: String {
        "\(section.rawValue)/\(id)"
    }
}

private struct OverviewRowView: View, Equatable {
    let item: K9OverviewItem
    let handledOutcome: String?
    let agentIndicator: K9AgentIndicator?
    let isSelected: Bool
    let isWindowKey: Bool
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
            && lhs.isSelected == rhs.isSelected
            && lhs.isWindowKey == rhs.isWindowKey
            && lhs.repoTag == rhs.repoTag
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        let isEmphasized = isSelected && isWindowKey
        let primary: Color = isEmphasized ? .white : K9TextColor.primary
        let secondary: Color = isEmphasized ? K9TextColor.onSelection : K9TextColor.secondary
        let title = item.task.kind == .pr ? Self.splitTitle(item.task.title) : (scope: nil, text: item.task.title)
        let contentOpacity: Double = handledOutcome == nil ? 1 : K9Layout.disabledOpacity

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 10) {
                K9Octicon(name: item.task.kind.octiconName, size: 16)
                    .foregroundStyle(isEmphasized ? Color.white : K9TextColor.secondary)
                    .frame(width: tileSize, height: tileSize)
                    .background(
                        RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
                            .fill(isEmphasized ? Color.white.opacity(0.18) : K9Surface.subtleFill(colorScheme))
                    )
                    .opacity(contentOpacity)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(title.text)
                            .font(.k9(.body, weight: .medium))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .opacity(contentOpacity)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let agentIndicator, handledOutcome == nil {
                            K9AgentIndicatorView(indicator: agentIndicator, inverted: isEmphasized)
                        }
                    }
                    HStack(alignment: .center, spacing: 6) {
                        Text(metaText(scope: title.scope))
                            .font(.k9(.meta))
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .opacity(contentOpacity)
                        Spacer(minLength: 6)
                        if let handledOutcome {
                            handledTag(handledOutcome)
                        } else {
                            badges(isEmphasized: isEmphasized)
                        }
                    }
                    if item.task.isRunningInRex, handledOutcome == nil {
                        K9ProgressBar(
                            percent: item.task.clampedProgress,
                            tone: item.task.status == .awaitingInput ? .amber : .blue,
                            inverted: isEmphasized
                        )
                        .padding(.top, 2)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                K9RowBackground(
                    kind: .content(isWindowKey: isWindowKey),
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
            hue: .green,
            inverted: isSelected && isWindowKey,
            colorScheme: colorScheme
        )
    }

    @ViewBuilder
    private func badges(isEmphasized: Bool) -> some View {
        if let recommendation {
            K9MiniTag(
                text: recommendation.shortLabel,
                symbolName: recommendation.symbolName,
                hue: recommendation.tone.hue,
                inverted: isEmphasized,
                colorScheme: colorScheme
            )
            .help(recommendation.displayLabel)
        }
        if item.task.ciStatus == .failing {
            K9MiniTag(
                text: "CI",
                symbolName: CIStatus.failing.symbolName,
                hue: CIStatus.failing.tone.hue,
                inverted: isEmphasized,
                colorScheme: colorScheme
            )
            .help(CIStatus.failing.displayLabel)
        }
        if item.draftCount > 0 {
            K9MiniTag(
                text: String(item.draftCount),
                symbolName: "doc.text",
                hue: nil,
                inverted: isEmphasized,
                colorScheme: colorScheme
            )
            .help(repliesToSendText(item.draftCount))
        }
    }

    private var tileSize: CGFloat {
        K9TextScale.shared.scaled(28)
    }

    private var recommendation: FeatureEvalRecommendation? {
        item.task.isFeatureEval ? item.task.evalRecommendationEnum : nil
    }

    private func metaText(scope: String?) -> String {
        var parts: [String] = []
        if let repoTag {
            parts.append(repoTag)
        }
        let task = item.task
        if task.isLocal {
            parts.append(String(localized: "Local Branch"))
        } else {
            parts.append(task.displayNumber)
        }
        switch item.group {
        case .working:
            if task.progressPercent > 0 {
                parts.append("\(String(task.progressPercent))%")
            }
            parts.append(Self.firstLine(task.progressStep) ?? item.group.title)
        case .queued:
            parts.append(task.pausedProjectNotice ?? item.group.title)
        case .autoMerge, .ciFix:
            parts.append(item.group.title)
            if let ci = task.ciStatus, ci != .none {
                parts.append(ci.displayLabel)
            }
        case .failed:
            parts.append(Self.firstLine(task.lastError) ?? item.group.title)
        case .answer, .resolveConflicts, .device, .waitingForInfo, .tracking:
            parts.append(item.group.title)
            if !task.isLocal, !task.author.isEmpty {
                parts.append(task.author)
            }
        default:
            if let scope {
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
        if let agentIndicator {
            parts.append(K9AgentIndicatorView.label(agentIndicator))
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

    private static func firstLine(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return line.isEmpty ? nil : line
    }
}

private struct UnreadCommentsPill: View {
    let task: TaskRecord
    let inverted: Bool
    let colorScheme: ColorScheme

    var body: some View {
        K9MiniTag(
            text: String(task.unreadCommentCount),
            symbolName: "bubble.left.and.bubble.right",
            hue: .blue,
            inverted: inverted,
            colorScheme: colorScheme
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
