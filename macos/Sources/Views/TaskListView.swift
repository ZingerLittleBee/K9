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
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .frame(width: 14, height: 14, alignment: .center)
                TextField("Filter by #number, title, author...", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.k9(.body))
                    .focused($isSearchFocused)
                Button {
                    store.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.k9Icon(12))
                        .foregroundStyle(K9TextColor.tertiary)
                        .frame(width: 22, height: 22, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear search"))
                .opacity(store.searchQuery.isEmpty ? 0 : 1)
                .allowsHitTesting(!store.searchQuery.isEmpty)
            }
            .padding(.leading, 8)
            .padding(.trailing, 3)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(K9Surface.inputFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )

            if store.selectedTab == .overview {
                let counts = overviewOwnerCounts(overviewItems)
                HStack(spacing: 3) {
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
                .padding(.vertical, 1)
                .frame(height: 26, alignment: .leading)
            } else if store.selectedTab.isBrowseTab {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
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
                    .padding(.vertical, 1)
                    .padding(.trailing, 8)
                }
                .mask(
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(
                            colors: [.black, .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 16)
                    }
                )
                .frame(height: 26, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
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
                emptyStateView(
                    symbolName: store.selectedTab.symbolName,
                    title: store.searchQuery.isEmpty
                        ? String(localized: "No Tasks in \(store.filterMode.title)")
                        : String(localized: "No Matching Tasks"),
                    subtitle: store.searchQuery.isEmpty
                        ? (store.scopeHasGitHubRepo
                            ? String(localized: "Try switching filter pills or dispatch a new task, PR, or issue.")
                            : String(localized: "Try switching filter pills or dispatch a new task."))
                        : String(localized: "Clear the search query or switch filters to see more items.")
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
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
                        .padding(6)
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
            if store.searchQuery.isEmpty {
                switch owner {
                case .you:
                    emptyStateView(
                        symbolName: "checkmark.circle",
                        title: String(localized: "All Caught Up"),
                        subtitle: String(localized: "Nothing needs you right now.")
                    )
                case .k9:
                    emptyStateView(
                        symbolName: "bolt",
                        title: String(localized: "K9 Is Idle"),
                        subtitle: String(localized: "Running, queued and auto-merging tasks show up here.")
                    )
                case .others:
                    emptyStateView(
                        symbolName: "hourglass",
                        title: String(localized: "Nothing Waiting on Others"),
                        subtitle: String(localized: "Tasks waiting for an author or contributor show up here.")
                    )
                }
            } else {
                emptyStateView(
                    symbolName: "magnifyingglass",
                    title: String(localized: "No Matching Tasks"),
                    subtitle: String(localized: "Clear the search query to see more items.")
                )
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
                                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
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
                    .padding(.bottom, 6)
                    .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: handledId)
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
            onSelect: {
                isSearchFocused = false
                lastClickedTaskId = item.task.id
                store.selectOverviewItem(item)
                onOpenDetail?()
            }
        )
        .equatable()
    }

    private func emptyStateView(symbolName: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: symbolName)
                .font(.k9Icon(26, weight: .light))
                .foregroundStyle(K9TextColor.tertiary)
            Text(title)
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
            Text(subtitle)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            if !store.searchQuery.isEmpty || (store.selectedTab.isBrowseTab && store.filterMode != .active) {
                Button("Reset Filters") {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        store.searchQuery = ""
                        store.filterMode = .active
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 4)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            if keyWindow.firstResponder is NSTextView {
                let inSearchField = MainActor.assumeIsolated { isSearchFocused }
                if !inSearchField {
                    return event
                }
                if event.keyCode == 53 {
                    MainActor.assumeIsolated {
                        isSearchFocused = false
                    }
                    keyWindow.makeFirstResponder(nil)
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
                if count > 0 {
                    Text(String(count))
                        .font(.k9(.micro, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isActive ? K9TextColor.secondary : K9TextColor.tertiary)
                }
            }
            .frame(minHeight: 16)
            .foregroundStyle(isActive ? Color.primary : (isHovered ? Color.primary : K9TextColor.secondary))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3.5)
            .background {
                ZStack {
                    Capsule()
                        .fill(isHovered && !isActive ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                        .animation(K9Motion.hoverEase, value: isHovered)
                    if isActive {
                        Capsule()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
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
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.k9Icon(10, weight: .bold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .frame(width: 12, height: 12, alignment: .center)
                    .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                Image(section.octiconName)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: iconSide, height: iconSide)
                    .foregroundStyle(Color.primary)
                    .accessibilityHidden(true)
                Text(section.title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Text(String(count))
                    .font(.k9(.micro, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(K9Surface.subtleFill(colorScheme)))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.cardFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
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
        .accessibilityLabel("\(section.title), \(String(count))")
        .accessibilityValue(isCollapsed ? String(localized: "Collapsed") : String(localized: "Expanded"))
        .accessibilityAddTraits(.isHeader)
    }

    private var iconSide: CGFloat {
        K9TextScale.shared.scaled(16)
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
                return String(localized: "Approved · Auto-PR armed")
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
            if task.autoMergeSkipsCI {
                return String(localized: "Waiting for GitHub to allow the merge")
            }
            if task.ciStatus == .pending || task.ciStatus == .actionRequired {
                return String(localized: "Waiting for CI to auto-merge")
            }
        }
        return nil
    }

    var body: some View {
        let isEmphasized = false
        let conflictState = task.isPR ? task.mergeConflictState() : .unknown
        let effectiveTone = task.effectiveStatusTone(hasAheadCommits: hasAheadCommits)
        let effectiveSymbol = task.effectiveStatusSymbolName(hasAheadCommits: hasAheadCommits)
        let statusLabel: String = {
            if task.status == .awaitingInput {
                return task.status.shortLabel
            }
            return task.effectiveStatusShortLabel(hasAheadCommits: hasAheadCommits)
        }()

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
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    HStack(alignment: .center, spacing: 5) {
                        Image(systemName: effectiveSymbol)
                            .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                            .foregroundStyle(isEmphasized ? Color.white : effectiveTone.symbolColor)
                            .frame(width: 14, height: 14, alignment: .center)
                        Text((task.isLocal || task.isFeatureEval) ? task.displayBadgeTag : "\(task.kind.shortLabel) #\(String(task.number))")
                            .font(.k9(.meta, weight: .medium, design: .monospaced))
                            .foregroundStyle(isEmphasized ? Color.white.opacity(0.92) : K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 6)

                    if let agentIndicator {
                        K9AgentIndicatorView(indicator: agentIndicator, inverted: isEmphasized)
                    }

                    K9StatusBadge(
                        text: statusLabel,
                        tone: effectiveTone,
                        inverted: isEmphasized
                    )
                    .frame(minWidth: task.isFeatureEval ? 58 : nil, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                }

                Text(task.title)
                    .font(.k9(.body, weight: .medium))
                    .foregroundStyle(isEmphasized ? Color.white : Color.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let subtitle = rowSubtitleText {
                    Text(subtitle)
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(isEmphasized ? Color.white.opacity(0.84) : K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(height: 15, alignment: .leading)
                } else if task.isFeatureEval {
                    Text(" ")
                        .font(.k9(.meta, weight: .medium))
                        .frame(height: 15, alignment: .leading)
                        .opacity(0)
                        .accessibilityHidden(true)
                }

                HStack(alignment: .center, spacing: 6) {
                    HStack(alignment: .center, spacing: 3) {
                        Text("@\(task.author)")
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text("· \(task.relativeUpdatedAge)")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(isEmphasized ? Color.white.opacity(0.8) : K9TextColor.secondary)
                    .layoutPriority(1)

                    Spacer(minLength: 6)

                    HStack(alignment: .center, spacing: 7) {
                        if task.hasUnreadComments {
                            UnreadCommentsPill(task: task, inverted: isEmphasized, colorScheme: colorScheme)
                        }

                        if !task.isPR, let prNumber = task.linkedPrNumber {
                            rowQuietCounter(
                                text: "#\(String(prNumber))",
                                symbol: "arrow.triangle.pull",
                                hue: task.hasCompetingPR ? .amber : nil,
                                inverted: isEmphasized
                            )
                            .help(String(localized: "Linked PR #\(String(prNumber))"))
                        }

                        if task.isPR, let firstIssue = linkedIssues.first {
                            let firstTag = firstIssue.hasGitHubItem ? "#\(String(firstIssue.number))" : firstIssue.kind.shortLabel
                            let label = linkedIssues.count > 1
                                ? "\(firstTag)+\(String(linkedIssues.count - 1))"
                                : firstTag
                            let tooltip: String = linkedIssues.count > 1
                                ? String(localized: "Linked issues: \(linkedIssues.map { $0.hasGitHubItem ? "#\(String($0.number))" : $0.displayBadgeTag }.joined(separator: ", "))")
                                : (firstIssue.hasGitHubItem
                                    ? String(localized: "Linked issue #\(String(firstIssue.number))")
                                    : firstIssue.isLocal
                                    ? "\(firstIssue.displayBadgeTag) · \(firstIssue.title)"
                                    : String(localized: "Linked evaluation: \(firstIssue.title)"))
                            let hasCompeting = linkedIssues.contains(where: \.hasCompetingPR)
                            rowQuietCounter(
                                text: label,
                                symbol: firstIssue.isIssue ? "exclamationmark.circle" : firstIssue.kind.symbolName,
                                hue: hasCompeting ? .amber : nil,
                                inverted: isEmphasized
                            )
                            .help(tooltip)
                        }

                        if !task.fixes.isEmpty {
                            rowQuietCounter(
                                text: "\(task.fixes.count)",
                                symbol: "wrench.and.screwdriver",
                                inverted: isEmphasized
                            )
                            .help(String(localized: "\(String(task.fixes.count)) agent fix(es)"))
                        }

                        if task.screenshotCount > 0 {
                            rowQuietCounter(
                                text: "\(task.screenshotCount)",
                                symbol: "photo",
                                inverted: isEmphasized
                            )
                            .help(String(localized: "\(String(task.screenshotCount)) screenshot(s)"))
                        }
                    }
                }

                if hasStatusPills {
                    K9FlowLayout(spacing: 5, lineSpacing: 4) {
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
                                text: verdict.shortLabel,
                                symbol: verdict.symbolName,
                                hue: verdict.tone.hue,
                                inverted: isEmphasized
                            )
                            .help(String(localized: "Independent verifier verdict: \(verdict.displayLabel)"))
                        }

                        if showsCIFixAttempt {
                            let round = task.ciFixAttempt
                            let maxRounds = max(1, task.ciFixMaxAttempts)
                            let isConflictFix = hasActiveConflictRun || conflictState == .conflicting
                            rowMiniPill(
                                text: "\(String(round))/\(String(maxRounds))",
                                symbol: isConflictFix ? "arrow.triangle.branch" : "wrench.and.screwdriver.fill",
                                hue: .amber,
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
                                hue: .cyan,
                                inverted: isEmphasized
                            )
                            .help(
                                String(
                                    localized: "Auto-merge armed (\(task.autoMergeMethodEnum?.title ?? "Merge"))"
                                )
                            )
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
                        }

                        if showsNeedsDevice {
                            rowMiniPill(
                                text: String(localized: "Dev"),
                                symbol: "iphone",
                                hue: .amber,
                                inverted: isEmphasized
                            )
                        }

                        if let stackLabel = task.stackPositionLabel {
                            rowMiniPill(
                                text: stackLabel,
                                symbol: "square.stack.3d.up",
                                hue: .indigo,
                                inverted: isEmphasized
                            )
                            .help(String(localized: "Stacked PR \(stackLabel) on \(task.effectiveBaseBranch)"))
                        }

                        if showsExistingFix, let fixRef = existingFixRef {
                            rowMiniPill(
                                text: String(localized: "Existing Fix"),
                                symbol: "checkmark.circle",
                                hue: .green,
                                inverted: isEmphasized
                            )
                            .help(String(localized: "Existing fix detected: \(fixRef)"))
                        }

                        if showsOnHold {
                            rowMiniPill(
                                text: task.isAIHeld ? String(localized: "AI Held") : String(localized: "Manual"),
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
                            let pillHue: K9Hue? = relatedPR.isMerged ? .purple : (relatedPR.isOpen ? .amber : nil)
                            rowMiniPill(
                                text: pillText,
                                symbol: relatedPR.stateSymbolName,
                                hue: pillHue,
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
                                hue: .cyan,
                                inverted: isEmphasized
                            )
                        }

                        if showsEvalTested {
                            rowMiniPill(
                                text: String(localized: "Tested"),
                                symbol: "checkmark.seal",
                                hue: .green,
                                inverted: isEmphasized
                            )
                        } else if showsEvalNeedsTest {
                            rowMiniPill(
                                text: String(localized: "Hands-on Test"),
                                symbol: "wrench.and.screwdriver",
                                hue: .amber,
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
                        }
                    }
                    .padding(.top, 1)
                }

                if task.isRunningInRex || (task.isFeatureEval && task.status != .archived) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(isEmphasized ? Color.white.opacity(0.24) : Color.primary.opacity(0.08))
                            Capsule()
                                .fill(
                                    isEmphasized
                                        ? Color.white
                                        : (task.status == .awaitingInput ? K9Hue.amber.symbolColor : Color.accentColor)
                                )
                                .frame(width: max(6, geo.size.width * CGFloat(task.clampedProgress) / 100.0))
                        }
                    }
                    .frame(height: 3.5)
                    .padding(.top, 1)
                    .opacity(task.isRunningInRex ? 1 : 0)
                    .accessibilityHidden(!task.isRunningInRex)
                }
            }
            .animation(nil, value: task.status)
            .animation(nil, value: task.progressPercent)
            .animation(nil, value: task.evalStage)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .fill(
                        isSelected
                            ? (isWindowKey ? K9Surface.sidebarSelectedFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                            : (isHovered ? K9Surface.sidebarHoverFill(colorScheme) : Color.clear)
                    )
                    .animation(K9Motion.hoverEase, value: isHovered)
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .strokeBorder(
                        isSelected && isWindowKey ? K9Surface.strongBorder(colorScheme) : Color.clear,
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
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

    private func rowQuietCounter(text: String, symbol: String, hue: K9Hue? = nil, inverted: Bool) -> some View {
        HStack(alignment: .center, spacing: 2.5) {
            Image(systemName: symbol)
                .font(.k9Icon(9.5, weight: .medium))
            Text(text)
                .font(.k9(.meta, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(inverted ? Color.white.opacity(0.76) : (hue?.textColor ?? K9TextColor.tertiary))
        .fixedSize(horizontal: true, vertical: false)
    }

    private func rowMiniPill(text: String, symbol: String, hue: K9Hue?, inverted: Bool) -> some View {
        TaskRowMiniPill(text: text, symbol: symbol, hue: hue, inverted: inverted, colorScheme: colorScheme)
    }

    private func conflictTooltip(for task: TaskRecord, state: MergeConflictState) -> String {
        switch state {
        case .conflicting:
            if !task.conflictFiles.isEmpty {
                return String(localized: "Merge conflict with \(task.baseRef) (\(String(task.conflictFiles.count)) files)")
            }
            return String(localized: "Merge conflict with \(task.baseRef)")
        case .resolvedLocally:
            return String(localized: "Remote conflict resolved cleanly in local worktree")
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
                return String(localized: "GitHub CI: Awaiting approval (\(String(awaiting)) workflow(s))")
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
                        : String(localized: "Fix CI in Rex"),
                    systemImage: isConflicting ? "arrow.triangle.branch" : "wrench.and.screwdriver.fill"
                )
            }
            .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)

            Divider()
        }

        if task.isPR && task.status == .tracking {
            Button {
                Task { await store.approveAndRunTask(task.id) }
            } label: {
                Label("Run K9 QA", systemImage: "play.fill")
            }
            .disabled(store.isPerformingAction || !store.connectionState.isConnected)

            Divider()
        } else if !task.isPR, let prNumber = task.linkedPrNumber {
            Button {
                store.openLinkedPR(for: task)
            } label: {
                Label(String(localized: "Open PR #\(String(prNumber))"), systemImage: "arrow.triangle.pull")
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
                    task.repoGitHubSync
                        ? String(localized: "Approve & Create PR")
                        : String(localized: "Approve & Implement"),
                    systemImage: "checkmark.circle.fill"
                )
            }
            .disabled(store.isPerformingAction || store.approvingEvaluationTaskId != nil || !store.connectionState.isConnected)

            Button {
                Task { await store.testEvaluation(task) }
            } label: {
                Label(String(localized: "Run Hands-on Test"), systemImage: "wrench.and.screwdriver")
            }
            .disabled(store.isPerformingAction || store.testingEvaluationTaskId != nil || !store.connectionState.isConnected)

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
                    systemImage: task.kind == .issueFeature ? "hammer.fill" : "wrench.and.screwdriver.fill"
                )
            }
            .disabled(store.isPerformingAction || store.implementingTaskId != nil || !store.connectionState.isConnected)

            Divider()
        }

        if task.status == .archived {
            Button {
                Task { await store.unarchiveTask(task) }
            } label: {
                Label("Restore from Archive", systemImage: "arrow.uturn.backward.circle")
            }
            .disabled(store.isPerformingAction || !store.connectionState.isConnected)
        } else {
            if task.status == .onHold {
                Button {
                    Task { await store.unholdTask(task) }
                } label: {
                    Label("Resume Processing", systemImage: "play.circle")
                }
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else {
                Button {
                    Task { await store.holdTask(task) }
                } label: {
                    Label("Put on Hold", systemImage: "pause.circle")
                }
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }

            Button {
                store.requestArchive(task)
            } label: {
                Label("Archive", systemImage: "archivebox")
            }
            .disabled(store.isPerformingAction || !store.connectionState.isConnected)
        }

        Divider()

        if task.hasUnreadComments {
            Button {
                Task { await store.markAllCommentsRead(task) }
            } label: {
                Label(String(localized: "Mark Comments as Read"), systemImage: "checkmark.bubble")
            }
            .disabled(!store.connectionState.isConnected)
        }

        if task.hasGitHubItem {
            Button {
                store.openGitHubURL(for: task)
            } label: {
                Label("Open on GitHub", systemImage: "safari")
            }
        }

        Button {
            Task { await store.rerunTask(task.id) }
        } label: {
            Label("Rerun", systemImage: "arrow.clockwise")
        }
        .disabled(store.isPerformingAction || !store.connectionState.isConnected)
    }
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
        let primary: Color = isEmphasized ? .white : .primary
        let tertiary: Color = isEmphasized ? Color.white.opacity(0.78) : K9TextColor.tertiary
        let title = item.task.kind == .pr ? Self.splitTitle(item.task.title) : (scope: nil, text: item.task.title)
        let contentOpacity: Double = handledOutcome == nil ? 1 : 0.5

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 10) {
                octicon(item.task.kind.octiconName, size: 16)
                    .foregroundStyle(isEmphasized ? Color.white : K9TextColor.secondary)
                    .frame(width: tileSize, height: tileSize)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isEmphasized ? Color.white.opacity(0.18) : K9Surface.subtleFill(colorScheme))
                    )
                    .opacity(contentOpacity)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(title.text)
                            .font(.k9(.caption, weight: .medium))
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
                            .foregroundStyle(tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .opacity(contentOpacity)
                        Spacer(minLength: 6)
                        if let handledOutcome {
                            handledTag(handledOutcome)
                        } else {
                            badges(isEmphasized: isEmphasized, tertiary: tertiary)
                        }
                    }
                    if item.task.isRunningInRex, handledOutcome == nil {
                        progressBar(isEmphasized: isEmphasized)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? (isWindowKey ? Color.accentColor : K9Surface.subtleFill(colorScheme))
                            : (isHovered ? K9Surface.sidebarHoverFill(colorScheme) : Color.clear)
                    )
                    .animation(K9Motion.hoverEase, value: isHovered)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(handledOutcome == nil)
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .accessibilityLabel(
            handledOutcome.map { "\(title.text), \($0)" } ?? accessibilityText(title: title.text, scope: title.scope)
        )
    }

    private func progressBar(isEmphasized: Bool) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(isEmphasized ? Color.white.opacity(0.24) : Color.primary.opacity(0.08))
                Capsule()
                    .fill(
                        isEmphasized
                            ? Color.white
                            : (item.task.status == .awaitingInput ? K9Hue.amber.symbolColor : Color.accentColor)
                    )
                    .frame(width: max(6, geo.size.width * CGFloat(item.task.clampedProgress) / 100.0))
            }
        }
        .frame(height: 3.5)
        .padding(.top, 3)
        .accessibilityHidden(true)
    }

    private func handledTag(_ outcome: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "checkmark")
                .font(.k9Icon(9, weight: .bold))
            Text(outcome)
                .font(.k9(.micro, weight: .semibold))
        }
        .foregroundStyle(K9Hue.green.textColor)
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(K9Hue.green.softFillColor)
        )
        .fixedSize()
    }

    @ViewBuilder
    private func badges(isEmphasized: Bool, tertiary: Color) -> some View {
        if let recommendation {
            Text(recommendation.shortLabel)
                .font(.k9(.micro, weight: .medium))
                .foregroundStyle(isEmphasized ? Color.white : K9TextColor.secondary)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isEmphasized ? Color.white.opacity(0.18) : K9Surface.subtleFill(colorScheme))
                )
                .fixedSize()
        }
        if item.task.ciStatus == .failing {
            octicon("Octicon/x", size: 14)
                .foregroundStyle(isEmphasized ? Color.white : Color(nsColor: .systemRed))
                .help(String(localized: "CI Failing"))
        }
        if item.draftCount > 0 {
            HStack(spacing: 3) {
                octicon("Octicon/comment", size: 14)
                Text(String(item.draftCount))
                    .font(.k9(.meta))
                    .monospacedDigit()
            }
            .foregroundStyle(tertiary)
            .fixedSize()
            .help(repliesText)
        }
    }

    private var repliesText: String {
        item.draftCount == 1 ? String(localized: "1 reply to send") : String(localized: "\(String(item.draftCount)) replies to send")
    }

    private func octicon(_ name: String, size: CGFloat) -> some View {
        let side = K9TextScale.shared.scaled(size)
        return Image(name)
            .renderingMode(.template)
            .resizable()
            .frame(width: side, height: side)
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
                parts.append(ci.shortLabel)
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
            parts.append(recommendation.shortLabel)
        }
        if item.task.ciStatus == .failing {
            parts.append(String(localized: "CI Failing"))
        }
        if item.draftCount > 0 {
            parts.append(repliesText)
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

private struct TaskRowMiniPill: View {
    let text: String
    let symbol: String
    let hue: K9Hue?
    let inverted: Bool
    let colorScheme: ColorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            Image(systemName: symbol)
                .font(.k9Icon(9.5, weight: .semibold))
                .frame(height: 12, alignment: .center)
            Text(text)
                .font(.k9(.micro, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(inverted ? Color.white.opacity(0.92) : (hue?.textColor ?? K9TextColor.secondary))
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(inverted ? Color.white.opacity(0.2) : (hue?.softFillColor ?? K9Surface.subtleFill(colorScheme)))
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct UnreadCommentsPill: View {
    let task: TaskRecord
    let inverted: Bool
    let colorScheme: ColorScheme

    var body: some View {
        TaskRowMiniPill(
            text: String(task.unreadCommentCount),
            symbol: "bubble.left.fill",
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
        return task.unreadCommentCount == 1
            ? String(localized: "1 new comment from @\(author)")
            : String(localized: "\(String(task.unreadCommentCount)) new comments, latest from @\(author)")
    }
}
