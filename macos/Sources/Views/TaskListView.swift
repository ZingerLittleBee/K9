import AppKit
import SwiftUI

struct TaskListView: View {
    @Bindable var store: K9Store

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var filterPillNamespace
    @FocusState private var isSearchFocused: Bool
    @State private var hoveredRowId: String?
    @State private var hoveredFilterMode: K9FilterMode?
    @State private var arrowKeyMonitor: Any?

    private var isWindowKey: Bool {
        controlActiveState == .key || controlActiveState == .active
    }

    var body: some View {
        VStack(spacing: 0) {
            listHeader
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            listBody
        }
        .background(K9Surface.listBackground(colorScheme))
        .onChange(of: store.searchFocusRequestId) {
            isSearchFocused = true
        }
        .onAppear {
            installArrowKeyMonitor()
        }
        .onDisappear {
            removeArrowKeyMonitor()
        }
    }

    private var listHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .frame(width: 14, height: 14, alignment: .center)
                TextField("Filter by #number, title, author...", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(K9Type.body)
                    .focused($isSearchFocused)
                Button {
                    store.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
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
                    .strokeBorder(
                        isSearchFocused ? Color.accentColor.opacity(0.65) : K9Surface.hairlineBorder(colorScheme),
                        lineWidth: isSearchFocused ? 1 : 0.5
                    )
            )

            Group {
                if store.selectedTab == .prs || store.selectedTab == .issues || store.selectedTab == .local {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(K9FilterMode.allCases) { mode in
                                filterPill(mode)
                            }
                        }
                        .padding(.vertical, 1)
                        .padding(.trailing, 14)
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
                } else if store.selectedTab == .workbench {
                    inProgressSummary
                } else if store.selectedTab == .inbox {
                    HStack(spacing: 6) {
                        K9MetaTag(
                            text: store.decisionCount == 1
                                ? String(localized: "1 Decision")
                                : String(localized: "\(String(store.decisionCount)) Decisions"),
                            symbolName: "diamond.fill",
                            hue: store.decisionCount > 0 ? .purple : nil
                        )
                        K9MetaTag(
                            text: store.pendingDraftCount == 1
                                ? String(localized: "1 Draft")
                                : String(localized: "\(String(store.pendingDraftCount)) Drafts"),
                            symbolName: "doc.text",
                            hue: store.pendingDraftCount > 0 ? .amber : nil
                        )
                    }
                }
            }
            .frame(height: 26, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var inProgressSummary: some View {
        let active = store.tasks.filter { K9FilterMode.running.matches($0) }
        let waiting = active.filter { $0.status == .awaitingInput }.count
        let queued = active.filter { $0.status == .queued }.count
        let running = active.count - waiting - queued

        return HStack(spacing: 6) {
            if waiting > 0 {
                K9MetaTag(
                    text: String(localized: "\(String(waiting)) Awaiting Input"),
                    symbolName: TaskStatus.awaitingInput.symbolName,
                    hue: TaskStatus.awaitingInput.tone.hue
                )
            }
            K9MetaTag(
                text: String(localized: "\(String(running)) Running"),
                symbolName: TaskStatus.running.symbolName,
                hue: running > 0 ? TaskStatus.running.tone.hue : nil
            )
            K9MetaTag(
                text: String(localized: "\(String(queued)) Queued"),
                symbolName: TaskStatus.queued.symbolName
            )
        }
    }

    private func filterPill(_ mode: K9FilterMode) -> some View {
        let isActive = store.filterMode == mode
        let isHovered = hoveredFilterMode == mode
        let count = filterCount(mode)

        return Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                store.filterMode = mode
            }
        } label: {
            HStack(alignment: .center, spacing: 3.5) {
                ZStack {
                    Text(mode.title)
                        .font(K9Type.captionSemibold)
                        .hidden()
                    Text(mode.title)
                        .font(isActive ? K9Type.captionSemibold : K9Type.caption)
                }
                if count > 0 {
                    Text(String(count))
                        .font(K9Type.micro)
                        .monospacedDigit()
                        .foregroundStyle(isActive ? K9TextColor.secondary : K9TextColor.tertiary)
                }
            }
            .frame(minHeight: 16)
            .foregroundStyle(isActive ? Color.primary : (isHovered ? Color.primary : K9TextColor.secondary))
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background {
                ZStack {
                    Capsule()
                        .fill(isHovered && !isActive ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                    if isActive {
                        Capsule()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                            .overlay(
                                Capsule()
                                    .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                            )
                            .matchedGeometryEffect(id: "activeFilterPill", in: filterPillNamespace)
                    }
                }
            }
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.96))
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredFilterMode = hovering ? mode : (hoveredFilterMode == mode ? nil : hoveredFilterMode)
            }
        }
    }

    @ViewBuilder
    private var listBody: some View {
        if store.selectedTab == .inbox {
            let items = store.inboxItems
            if items.isEmpty {
                emptyStateView(
                    symbolName: "tray",
                    title: String(localized: "Inbox Clear"),
                    subtitle: String(localized: "No maintainer decisions or pending GitHub drafts right now.")
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(items) { item in
                                inboxRow(item)
                                    .id(item.id)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: store.selectedTaskId) { _, newId in
                        if let newId {
                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                proxy.scrollTo("decision:\(newId)", anchor: .center)
                            }
                        }
                    }
                    .onChange(of: store.selectedDraftId) { _, newId in
                        if let newId {
                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                proxy.scrollTo("draft:\(newId)", anchor: .center)
                            }
                        }
                    }
                }
            }
        } else if store.selectedTab == .workbench {
            workbenchListBody
        } else {
            let tasks = currentTasks
            if tasks.isEmpty {
                emptyStateView(
                    symbolName: store.selectedTab.symbolName,
                    title: store.searchQuery.isEmpty
                        ? String(localized: "No Tasks in \(store.filterMode.title)")
                        : String(localized: "No Matching Tasks"),
                    subtitle: store.searchQuery.isEmpty
                        ? String(localized: "Try switching filter pills or enqueue a new PR or Issue.")
                        : String(localized: "Clear the search query or switch filters to see more items.")
                )
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(tasks) { task in
                                taskRow(task)
                                    .id(task.id)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: store.selectedTaskId) { _, newId in
                        if let newId {
                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                proxy.scrollTo(newId, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
    }

    private static let agentRowId = "workbench-agent"

    private var workbenchListBody: some View {
        let tasks = store.inProgressTasks
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    agentRow
                        .id(Self.agentRowId)
                    listSectionHeader(String(localized: "In Progress"))
                        .padding(.top, 6)
                    if tasks.isEmpty {
                        Text(
                            store.searchQuery.isEmpty
                                ? String(localized: "Nothing in Progress")
                                : String(localized: "No Matching Tasks")
                        )
                        .font(K9Type.caption)
                        .foregroundStyle(K9TextColor.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    } else {
                        ForEach(tasks) { task in
                            taskRow(task)
                                .id(task.id)
                        }
                    }
                }
                .padding(6)
            }
            .onChange(of: store.selectedTaskId) { _, newId in
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(newId ?? Self.agentRowId, anchor: .center)
                }
            }
        }
    }

    private var agentRowPreview: String {
        let workbench = store.workbench
        if workbench.busy {
            return String(localized: "Working...")
        }
        if let last = workbench.messages.last(where: { $0.role == "assistant" }) {
            let line = last.text
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            let plain = line
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "#-* "))
            if !plain.isEmpty {
                return plain
            }
        }
        return String(localized: "Check on K9 and hand out work")
    }

    private var agentRow: some View {
        let isSelected = store.isWorkbenchAgentSelected
        let isHovered = hoveredRowId == Self.agentRowId

        return Button {
            isSearchFocused = false
            store.selectTask(nil)
        } label: {
            HStack(alignment: .center, spacing: 9) {
                WorkbenchAgentGlyph(size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(String(localized: "K9 Agent"))
                            .font(K9Type.bodyMedium)
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 4)
                        if store.workbench.busy {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                    Text(agentRowPreview)
                        .font(K9Type.caption)
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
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
            withAnimation(K9Motion.hoverEase) {
                hoveredRowId = hovering ? Self.agentRowId : (hoveredRowId == Self.agentRowId ? nil : hoveredRowId)
            }
        }
    }

    private func listSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(K9TextColor.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }

    private func taskRow(_ task: TaskRecord) -> some View {
        let isSelected = store.selectedTaskId == task.id && store.selectedDraftId == nil
        let isEmphasized = false
        let isHovered = hoveredRowId == task.id
        let pendingDrafts = store.drafts(for: task.id)
        let statusLabel: String = {
            if task.status == .awaitingInput {
                return task.status.shortLabel
            }
            if task.status == .running && task.clampedProgress > 0 {
                return "\(String(task.clampedProgress))%"
            }
            return task.status.shortLabel
        }()

        return Button {
            isSearchFocused = false
            store.selectTask(task.id)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    HStack(alignment: .center, spacing: 5) {
                        Image(systemName: task.status.symbolName)
                            .font(.system(size: K9IconSize.compact, weight: .semibold))
                            .foregroundStyle(isEmphasized ? Color.white : task.status.tone.symbolColor)
                            .frame(width: 14, height: 14, alignment: .center)
                        Text(task.isLocal ? task.displayBadgeTag : "\(task.kind.shortLabel) #\(String(task.number))")
                            .font(K9Type.code)
                            .foregroundStyle(isEmphasized ? Color.white.opacity(0.92) : K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 6)

                    K9StatusBadge(
                        text: statusLabel,
                        tone: task.status.tone,
                        inverted: isEmphasized
                    )
                }

                Text(task.title)
                    .font(K9Type.bodyMedium)
                    .foregroundStyle(isEmphasized ? Color.white : Color.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if task.status == .onHold, let reason = task.holdReason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                    Text(reason)
                        .font(K9Type.caption)
                        .foregroundStyle(isEmphasized ? Color.white.opacity(0.84) : K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if task.isRunningInRex, let step = task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines), !step.isEmpty {
                    Text(step)
                        .font(K9Type.caption)
                        .foregroundStyle(isEmphasized ? Color.white.opacity(0.84) : K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                HStack(spacing: 6) {
                    Text("@\(task.author) · \(task.relativeUpdatedAge)")
                        .font(K9Type.caption)
                        .foregroundStyle(isEmphasized ? Color.white.opacity(0.8) : K9TextColor.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if task.status == .onHold {
                        rowMiniPill(
                            text: task.isAIHeld ? String(localized: "AI Held") : String(localized: "Manual"),
                            symbol: task.isAIHeld ? "sparkles" : "pause.circle",
                            hue: nil,
                            inverted: isEmphasized
                        )
                    }

                    if !task.isPR, let prNumber = task.linkedPrNumber {
                        rowMiniPill(
                            text: "PR #\(String(prNumber))",
                            symbol: "arrow.triangle.pull",
                            hue: .blue,
                            inverted: isEmphasized
                        )
                    }

                    if task.isIssue, let fixRef = task.existingFixRef?.trimmingCharacters(in: .whitespacesAndNewlines), !fixRef.isEmpty {
                        rowMiniPill(
                            text: String(localized: "Existing Fix"),
                            symbol: "checkmark.circle",
                            hue: .green,
                            inverted: isEmphasized
                        )
                        .help(String(localized: "Existing fix detected: \(fixRef)"))
                    }

                    if let stackLabel = task.stackPositionLabel {
                        rowMiniPill(
                            text: stackLabel,
                            symbol: "square.stack.3d.up",
                            hue: .indigo,
                            inverted: isEmphasized
                        )
                        .help(String(localized: "Stacked PR \(stackLabel) on \(task.baseBranch ?? "main")"))
                    }

                    if let tier = task.blockerTierEnum, tier.isBlocked {
                        let conflictState = task.isPR ? task.mergeConflictState() : .unknown
                        let redundantConflict = tier == .mergeConflicts && (conflictState == .conflicting || conflictState == .resolvedLocally)
                        let redundantCI = tier == .failingChecks && task.isPR && task.ciStatus == .failing
                        if !redundantConflict && !redundantCI {
                            rowMiniPill(
                                text: tier.shortLabel,
                                symbol: tier.symbolName,
                                hue: tier.tone.hue,
                                inverted: isEmphasized
                            )
                            .help(tier.displayLabel)
                        }
                    }

                    if let verdict = task.verifierVerdictEnum {
                        rowMiniPill(
                            text: verdict.displayLabel,
                            symbol: verdict.symbolName,
                            hue: verdict.tone.hue,
                            inverted: isEmphasized
                        )
                        .help(String(localized: "Independent verifier verdict: \(verdict.displayLabel)"))
                    }

                    if task.isPR && task.isCIFixLoopActive {
                        rowMiniPill(
                            text: "CI \(max(1, task.ciFixAttempt))/\(max(1, task.ciFixMaxAttempts))",
                            symbol: "wrench.and.screwdriver.fill",
                            hue: .amber,
                            inverted: isEmphasized
                        )
                        .help(
                            String(
                                localized: "Auto-Fixing CI · Round \(String(max(1, task.ciFixAttempt)))/\(String(max(1, task.ciFixMaxAttempts)))"
                            )
                        )
                    }

                    if task.isPR && task.isAutoMergeArmed {
                        rowMiniPill(
                            text: String(localized: "automerge.pill", defaultValue: "Auto"),
                            symbol: "clock.badge.checkmark",
                            hue: .blue,
                            inverted: isEmphasized
                        )
                        .help(
                            String(
                                localized: "Auto-merge armed (\(task.autoMergeMethodEnum?.title ?? "Merge"))"
                            )
                        )
                    }

                    if task.isPR {
                        let conflictState = task.mergeConflictState()
                        if conflictState == .conflicting || conflictState == .resolvedLocally {
                            rowMiniPill(
                                text: conflictState.shortLabel,
                                symbol: conflictState.symbolName,
                                hue: conflictState.tone.hue,
                                inverted: isEmphasized
                            )
                            .help(conflictTooltip(for: task, state: conflictState))
                        }
                    }

                    if task.isPR, let ciStatus = task.ciStatus, ciStatus != .none {
                        rowMiniPill(
                            text: "CI",
                            symbol: ciStatus.symbolName,
                            hue: ciStatus.tone.hue,
                            inverted: isEmphasized
                        )
                        .help(ciTooltip(for: task, status: ciStatus))
                    }

                    if !task.fixes.isEmpty {
                        rowMiniPill(
                            text: "+\(task.fixes.count)",
                            symbol: "wrench.and.screwdriver",
                            hue: nil,
                            inverted: isEmphasized
                        )
                    }

                    if task.screenshotCount > 0 {
                        rowMiniPill(
                            text: "\(task.screenshotCount)",
                            symbol: "photo",
                            hue: nil,
                            inverted: isEmphasized
                        )
                    }

                    if task.needsDevice {
                        rowMiniPill(
                            text: String(localized: "Dev"),
                            symbol: "iphone",
                            hue: .amber,
                            inverted: isEmphasized
                        )
                    }

                    if !pendingDrafts.isEmpty {
                        rowMiniPill(
                            text: String(localized: "Draft"),
                            symbol: "doc.text",
                            hue: nil,
                            inverted: isEmphasized
                        )
                    }
                }

                if task.isRunningInRex {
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
                }
            }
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
            withAnimation(K9Motion.hoverEase) {
                hoveredRowId = hovering ? task.id : (hoveredRowId == task.id ? nil : hoveredRowId)
            }
        }
        .contextMenu {
            if task.isPR
                && task.ciStatus == .failing
                && !task.isRunningInRex
                && task.status != .archived
                && task.status != .closeRecommended
            {
                Button {
                    Task { await store.fixCI(for: task) }
                } label: {
                    Label(
                        task.mergeConflictState() == .conflicting
                            ? String(localized: "Fix Conflicts & CI")
                            : String(localized: "Fix CI in Rex"),
                        systemImage: "wrench.and.screwdriver.fill"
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
            } else if !task.isPR
                && task.status != .archived
                && task.status != .prCreated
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
                    Task { await store.archiveTask(task) }
                } label: {
                    Label("Archive", systemImage: "archivebox")
                }
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }

            Divider()

            Button {
                store.openGitHubURL(for: task)
            } label: {
                Label("Open on GitHub", systemImage: "safari")
            }

            Button {
                Task { await store.rerunTask(task.id) }
            } label: {
                Label("Rerun", systemImage: "arrow.clockwise")
            }
            .disabled(store.isPerformingAction || !store.connectionState.isConnected)
        }
    }

    private func inboxRow(_ item: K9InboxItem) -> some View {
        let isSelected: Bool = {
            switch item {
            case .decision(let task):
                return store.selectedDraftId == nil && store.selectedTaskId == task.id
            case .draft(let draft, _):
                return store.selectedDraftId == draft.id
            }
        }()
        let isEmphasized = false
        let isHovered = hoveredRowId == item.id

        return Button {
            isSearchFocused = false
            store.selectInboxItem(item)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                switch item {
                case .decision(let task):
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "diamond.fill")
                            .font(.system(size: K9IconSize.compact, weight: .semibold))
                            .foregroundStyle(isEmphasized ? Color.white : K9Hue.purple.symbolColor)
                            .frame(width: 14, height: 14, alignment: .center)
                        Text("\(task.kind.shortLabel) #\(String(task.number))")
                            .font(K9Type.code)
                            .foregroundStyle(isEmphasized ? Color.white.opacity(0.9) : K9TextColor.secondary)
                        Spacer()
                        K9StatusBadge(text: String(localized: "Decision"), tone: .purple, inverted: isEmphasized)
                    }
                    Text(task.title)
                        .font(K9Type.bodyMedium)
                        .foregroundStyle(isEmphasized ? Color.white : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("@\(task.author) · \(task.relativeUpdatedAge)")
                        .font(K9Type.caption)
                        .foregroundStyle(isEmphasized ? Color.white.opacity(0.8) : K9TextColor.secondary)

                case .draft(let draft, let relatedTask):
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: K9IconSize.compact, weight: .semibold))
                            .foregroundStyle(isEmphasized ? Color.white : K9Hue.amber.symbolColor)
                            .frame(width: 14, height: 14, alignment: .center)
                        Text(String(localized: "Draft #\(String(draft.id)) · \(draft.targetLabel)"))
                            .font(K9Type.code)
                            .foregroundStyle(isEmphasized ? Color.white.opacity(0.9) : K9TextColor.secondary)
                        Spacer()
                        K9StatusBadge(text: localizedDraftKind(draft.kind), tone: .amber, inverted: isEmphasized)
                    }
                    Text(relatedTask?.title ?? draft.body)
                        .font(K9Type.bodyMedium)
                        .foregroundStyle(isEmphasized ? Color.white : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(draft.body.replacingOccurrences(of: "\n", with: " "))
                        .font(K9Type.caption)
                        .foregroundStyle(isEmphasized ? Color.white.opacity(0.8) : K9TextColor.secondary)
                        .lineLimit(1)
                }
            }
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
            withAnimation(K9Motion.hoverEase) {
                hoveredRowId = hovering ? item.id : (hoveredRowId == item.id ? nil : hoveredRowId)
            }
        }
    }

    private func rowMiniPill(text: String, symbol: String, hue: K9Hue?, inverted: Bool) -> some View {
        HStack(alignment: .center, spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .frame(height: 12, alignment: .center)
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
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
    }

    private func emptyStateView(symbolName: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: symbolName)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(K9TextColor.tertiary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(K9TextColor.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            if !store.searchQuery.isEmpty || store.filterMode != .active {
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
        case .workbench:
            return store.inProgressTasks
        case .prs:
            return store.filteredPRTasks
        case .issues:
            return store.filteredIssueTasks
        case .local:
            return store.filteredLocalTasks
        case .inbox, .liveRex, .runtime:
            return []
        }
    }

    private func filterCount(_ mode: K9FilterMode) -> Int {
        let base: [TaskRecord]
        switch store.selectedTab {
        case .prs:
            base = store.tasks.filter { $0.kind == .pr }
        case .issues:
            base = store.tasks.filter { $0.isIssue }
        case .local:
            base = store.tasks.filter { $0.isLocal }
        case .workbench, .inbox, .liveRex, .runtime:
            base = []
        }
        return base.filter { mode.matches($0) }.count
    }

    private func localizedDraftKind(_ kind: DraftKind) -> String {
        switch kind {
        case .comment: return String(localized: "comment")
        case .close: return String(localized: "close")
        case .merge: return String(localized: "merge")
        }
    }

    private func conflictTooltip(for task: TaskRecord, state: MergeConflictState) -> String {
        switch state {
        case .conflicting:
            if !task.conflictFiles.isEmpty {
                return String(localized: "Merge conflict with origin/main (\(String(task.conflictFiles.count)) files)")
            }
            return String(localized: "Merge conflict with origin/main")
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
        case .failing:
            return String(localized: "GitHub CI: Failed (\(failed) failed, \(passed)/\(total) passed)")
        case .none:
            return String(localized: "No CI Checks")
        }
    }

    private func installArrowKeyMonitor() {
        guard arrowKeyMonitor == nil else { return }
        arrowKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.isEmpty || flags == [.numericPad, .function] || flags == [.function] else {
                return event
            }
            guard NSApp.keyWindow?.attachedSheet == nil else {
                return event
            }
            if NSApp.keyWindow?.firstResponder is NSTextView {
                if event.keyCode == 53 {
                    MainActor.assumeIsolated {
                        isSearchFocused = false
                    }
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    return nil
                }
                let inSearchField = MainActor.assumeIsolated { isSearchFocused }
                if !inSearchField {
                    return event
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

    private func removeArrowKeyMonitor() {
        if let arrowKeyMonitor {
            NSEvent.removeMonitor(arrowKeyMonitor)
            self.arrowKeyMonitor = nil
        }
    }

    private func stepSelection(delta: Int) {
        if store.selectedTab == .inbox {
            let items = store.inboxItems
            guard !items.isEmpty else { return }
            let currentIdx = items.firstIndex { item in
                switch item {
                case .decision(let t): return store.selectedTaskId == t.id && store.selectedDraftId == nil
                case .draft(let d, _): return store.selectedDraftId == d.id
                }
            }
            let nextIdx: Int
            if let currentIdx {
                nextIdx = max(0, min(items.count - 1, currentIdx + delta))
            } else {
                nextIdx = delta > 0 ? 0 : items.count - 1
            }
            store.selectInboxItem(items[nextIdx])
            return
        }

        let tasks = currentTasks
        guard !tasks.isEmpty else { return }
        let currentIdx = tasks.firstIndex { $0.id == store.selectedTaskId }
        if store.selectedTab == .workbench {
            if currentIdx == nil {
                if delta > 0 {
                    store.selectTask(tasks[0].id)
                }
                return
            }
            if currentIdx == 0 && delta < 0 {
                store.selectTask(nil)
                return
            }
        }
        let nextIdx: Int
        if let currentIdx {
            nextIdx = max(0, min(tasks.count - 1, currentIdx + delta))
        } else {
            nextIdx = delta > 0 ? 0 : tasks.count - 1
        }
        store.selectTask(tasks[nextIdx].id)
    }
}
