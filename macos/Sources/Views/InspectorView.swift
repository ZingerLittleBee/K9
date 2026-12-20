import SwiftUI

struct InspectorView: View {
    @Bindable var store: K9Store
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void
    var onRequestPublishDraft: (DraftRecord) -> Void
    var onRequestMergePR: (MergePRContext) -> Void
    var onRequestCreatePR: (CreatePRContext) -> Void
    var onRequestMergeLocal: (MergeLocalContext) -> Void = { _ in }
    var onRequestCloseTask: (CloseTaskContext) -> Void
    var onRequestRejectEvaluation: (RejectEvaluationContext) -> Void
    var onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void
    var onBackToList: (() -> Void)? = nil
    var backLabel: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.k9LayoutMode) private var layoutMode
    @State private var inspectorWidth: CGFloat = 700
    @State private var highlightsExpandedByTaskId: [String: Bool] = [:]
    @State private var changedFilesExpandedByTaskId: [String: Bool] = [:]
    @State private var ciChecksExpandedByTaskId: [String: Bool] = [:]
    @State private var checksExpandedByTaskId: [String: Bool] = [:]
    @State private var fixesExpandedByTaskId: [String: Bool] = [:]
    @State private var detailsExpandedByTaskId: [String: Bool] = [:]
    @State private var staleDecisionCardExpandedByTaskId: [String: Bool] = [:]
    @K9StoredExpansion("k9.inspector.decisionCardExpanded") private var isDecisionCardExpanded = true
    @State private var issueGuidanceByTaskId: [String: String] = [:]
    @State private var hoveredTab: InspectorTab?
    @Namespace private var tabNamespace

    var body: some View {
        Group {
            if let selection = store.inspectorSelection {
                switch selection {
                case .task(let task):
                    taskInspector(task: task, focusedDraft: nil)
                case .draft(let draft, let relatedTask):
                    if let relatedTask {
                        taskInspector(task: relatedTask, focusedDraft: draft)
                    } else {
                        standaloneDraftInspector(draft: draft)
                    }
                }
            } else {
                emptyInspector
            }
        }
        .background(K9Surface.canvasBackground(colorScheme))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - inspectorWidth) >= 1 {
                inspectorWidth = width
            }
        }
    }

    private var horizontalContentPadding: CGFloat {
        inspectorWidth < 520 ? 12 : 20
    }

    private func taskInspector(task: TaskRecord, focusedDraft: DraftRecord?) -> some View {
        let artifacts = store.artifacts(for: task.id)
        let hasWorktree = worktreeExists(for: task)
        let conflictState = task.isPR ? task.mergeConflictState(diffSummary: artifacts.diffSummary) : .unknown
        let showsAgentTab = allowsAgentChat(task)
        let showsLiveRexTab = task.canOpenInRex || task.status != .archived
        let showsTabBar = showsAgentTab || showsLiveRexTab || store.isSecondarySidebarCollapsed || onBackToList != nil
        let turn = store.turnGroup(for: task)
        let tab: InspectorTab = {
            switch store.inspectorTab {
            case .overview:
                return .overview
            case .agent:
                return showsAgentTab ? .agent : .overview
            case .liveRex:
                return showsLiveRexTab ? .liveRex : .overview
            }
        }()

        return VStack(spacing: 0) {
            if showsTabBar {
                inspectorTabBar(
                    task: task,
                    selection: tab,
                    showsAgentTab: showsAgentTab,
                    showsLiveRexTab: showsLiveRexTab
                )
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
            }
            switch tab {
            case .overview:
                overviewContent(
                    task: task,
                    turn: turn,
                    focusedDraft: focusedDraft,
                    artifacts: artifacts,
                    conflictState: conflictState,
                    hasWorktree: hasWorktree
                )
                .id(task.id)
            case .agent:
                FollowupConversationPane(
                    store: store,
                    task: task,
                    onOpenScreenshotFilename: { filename in
                        openScreenshot(filename, task: task, artifacts: artifacts)
                    }
                )
                .id(task.id)
            case .liveRex:
                InspectorLiveRexPane(
                    store: store,
                    task: task
                )
                .id(task.id)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
                bottomActionBar(
                    task: task,
                    artifacts: artifacts,
                    hasWorktree: hasWorktree,
                    conflictState: conflictState,
                    includesPrimary: !(tab == .overview && turn != nil)
                )
            }
        }
        .task(id: FollowupConversationPane.conversationRefreshKey(store: store, task: task)) {
            await store.fetchTaskConversation(for: task.id)
        }
    }

    private func inspectorTabBar(
        task: TaskRecord,
        selection: InspectorTab,
        showsAgentTab: Bool,
        showsLiveRexTab: Bool
    ) -> some View {
        let messages = store.followupMessages(for: task)
        let isReplying = !store.openRuns(for: task.id).isEmpty && messages.contains { $0.status == .running }
        let followupCount = messages.filter { $0.runId == nil || $0.runKind == "followup" }.count
        let rexStatusDotColor: Color? = {
            if task.status == .awaitingInput {
                return K9Hue.amber.symbolColor
            }
            if task.status == .running {
                return K9Hue.green.symbolColor
            }
            return nil
        }()
        return HStack(spacing: 8) {
            if let onBackToList {
                K9CompactBackButton(title: backLabel ?? String(localized: "Back"), action: onBackToList)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    inspectorTabPill(.overview, isActive: selection == .overview) {
                        EmptyView()
                    }
                    if showsAgentTab {
                        inspectorTabPill(.agent, isActive: selection == .agent) {
                            if isReplying || followupCount > 0 {
                                ZStack {
                                    if isReplying {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .scaleEffect(0.75)
                                            .accessibilityLabel(String(localized: "Replying..."))
                                    } else {
                                        Text(String(followupCount))
                                            .font(.k9(.micro, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(selection == .agent ? K9TextColor.secondary : K9TextColor.tertiary)
                                    }
                                }
                                .frame(minWidth: 14, minHeight: 14, maxHeight: 14, alignment: .center)
                            }
                        }
                    }
                    if showsLiveRexTab {
                        inspectorTabPill(.liveRex, isActive: selection == .liveRex) {
                            if let rexStatusDotColor {
                                Circle()
                                    .fill(rexStatusDotColor)
                                    .frame(width: 6, height: 6)
                            }
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            if onBackToList == nil {
                K9FocusExpandButton(
                    isCollapsed: store.isSecondarySidebarCollapsed,
                    expandHelp: String(localized: "Expand Details (⌘B)"),
                    restoreHelp: String(localized: "Show List (⌘B)"),
                    expandAccessibilityLabel: String(localized: "Expand Details"),
                    restoreAccessibilityLabel: String(localized: "Show List")
                ) {
                    store.toggleSecondarySidebar()
                }
            }
        }
        .padding(.horizontal, horizontalContentPadding)
        .frame(height: 42)
        .animation(nil, value: isReplying)
        .animation(nil, value: followupCount)
        .animation(nil, value: task.status)
    }

    private func inspectorTabPill<Accessory: View>(
        _ tab: InspectorTab,
        isActive: Bool,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        let isHovered = hoveredTab == tab
        return Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                store.inspectorTab = tab
            }
        } label: {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: tab.symbolName)
                    .font(.k9Icon(10.5, weight: .medium))
                ZStack {
                    Text(tab.title)
                        .font(.k9(.meta, weight: .semibold))
                        .hidden()
                    Text(tab.title)
                        .font(.k9(.meta, weight: isActive ? .semibold : .medium))
                }
                accessory()
            }
            .frame(minHeight: 18)
            .foregroundStyle(isActive || isHovered ? Color.primary : K9TextColor.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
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
                            .matchedGeometryEffect(id: "activeInspectorTab", in: tabNamespace)
                    }
                }
            }
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.96))
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
            }
        }
    }

    private func allowsAgentChat(_ task: TaskRecord) -> Bool {
        task.isFeatureEval || task.status != .archived || !store.followupMessages(for: task).isEmpty
    }

    private func openScreenshot(_ filename: String, task: TaskRecord, artifacts: TaskArtifacts) {
        let simulatorName = store.simulator(for: task.simulatorUdid ?? artifacts.runResult?.simulatorUdid)?.name
        if let context = ScreenshotLightboxContext(
            reference: filename,
            task: task,
            artifacts: artifacts,
            simulatorName: simulatorName
        ) {
            onOpenLightbox(context)
        }
    }

    private func overviewContent(
        task: TaskRecord,
        turn: K9TurnGroup?,
        focusedDraft: DraftRecord?,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState,
        hasWorktree: Bool
    ) -> some View {
        let runResult = artifacts.runResult
        let simulator = store.simulator(for: task.simulatorUdid)
        let fixes = mergedFixes(task: task, runResult: runResult)
        let checks = runResult?.checks ?? []
        let taskDrafts = mergedDrafts(taskId: task.id, focusedDraft: focusedDraft)
        let effectiveSummary = nonEmpty(task.summary) ?? nonEmpty(runResult?.summary)
        let needsDevice = task.needsDevice || (runResult?.needsPhysicalDevice == true)
        let hasEvalResultHistory = task.isFeatureEval && (
            task.evalRecommendation != nil
                || task.evalTestedAt != nil
                || task.evalStageEnum == .reviewed
                || task.evalStageEnum == .testing
                || task.evalStageEnum == .implementing
        )
        let isUnprocessed = runResult == nil
            && !hasEvalResultHistory
            && (task.isIssue || task.isFeatureEval || (task.status == .needsDecision && !task.isParkedForDecisionAfterRun))
        let issueBrief = task.issueBrief
        let showDecisionCard = (task.isFinishedForDecisionCard || task.isFeatureEval) && artifacts.decisionCard != nil && !isUnprocessed
        let cardShowsDecisionReason = turn.map { [.decideAfterRun, .approveRun, .issueDirection].contains($0) } == true
            && nonEmpty(task.decisionReason) != nil

        return ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                heroSection(
                    task: task,
                    simulator: simulator,
                    conflictState: conflictState,
                    hasAheadCommits: artifacts.diffSummary?.hasAheadCommits == true,
                    headline: nonEmpty(issueBrief?.headline),
                    summary: (showDecisionCard || task.status == .tracking || task.status == .archived
                        || (task.isFeatureEval && (issueBrief != nil || task.decisionBriefing != nil))
                        || (task.status == .needsDecision && !task.isParkedForDecisionAfterRun)
                        || (isUnprocessed && issueBrief != nil))
                        ? nil
                        : effectiveSummary
                )

                if let turn {
                    nextStepCard(
                        task: task,
                        group: turn,
                        artifacts: artifacts,
                        conflictState: conflictState,
                        replies: store.drafts(for: task.id)
                    )
                }

                    if !task.repoConfigured {
                        inertRepoBanner(task: task)
                    }

                    if task.status == .archived && !task.isHandedToPR {
                        archivedBanner(task: task)
                    }

                    if task.status == .onHold {
                        onHoldBanner(task: task)
                    }

                    if (task.isIssue || task.isFeatureEval), let fixRef = nonEmpty(task.existingFixRef) {
                        ExistingFixBannerView(fixRef: fixRef, baseBranch: task.effectiveBaseBranch)
                    }

                    if task.isPR && conflictState == .conflicting && task.status != .closeRecommended && task.status != .securityBlocked {
                        mergeConflictBanner(task: task)
                    }

                    if task.isPR && task.isAutoMergeArmed {
                        autoMergeArmedBanner(task: task, artifacts: artifacts, conflictState: conflictState)
                    }

                    if task.isPR && task.isCIFixLoopActive {
                        ciFixLoopBanner(task: task, conflictState: conflictState)
                    }

                    if task.status == .awaitingInput {
                        awaitingInputCallout(task: task)
                    }

                    if task.status == .failed || task.status == .stalled {
                        interruptionErrorBanner(task: task)
                    }

                    if IssueOverviewCardView.hasContent(for: task) {
                        IssueOverviewCardView(
                            task: task,
                            defaultExpanded: isUnprocessed,
                            reduceMotion: reduceMotion
                        )
                    }

                    if (task.isFeatureEval || task.isIssue) && !task.relatedPRs.isEmpty {
                        relatedPRsCard(task: task)
                    }

                    if task.latestCommentAt != nil {
                        TaskCommentsCardView(store: store, task: task)
                    }

                    if task.isFeatureEval && task.status != .archived && !isReadyForPR(task: task, artifacts: artifacts) {
                        featureEvaluationCard(task: task, artifacts: artifacts)
                    }

                    if task.status == .needsDecision {
                        decisionCallout(
                            task: task,
                            openQuestions: issueBrief?.openQuestions ?? [],
                            reason: cardShowsDecisionReason ? nil : task.decisionReason
                        )
                    }

                    if let pendingDecision = task.pendingDecisionAfterRun,
                       !task.isParkedForDecisionAfterRun,
                       [.queued, .triaging, .running, .awaitingInput, .needsDecision, .failed, .stalled].contains(task.status) {
                        decisionAfterRunNote(task: task, reason: pendingDecision)
                    }

                    if task.isPR && task.status == .tracking {
                        trackingPRCallout(task: task)
                    }

                    if needsDevice && task.isIOSRepo {
                        physicalDeviceBanner(task: task, hasWorktree: hasWorktree)
                    }

                    if let prNumber = task.linkedPrNumber, task.isHandedToPR || task.hasCompetingPR {
                        linkedPRBanner(task: task, prNumber: prNumber)
                    }

                    if task.isPR {
                        ForEach(store.linkedIssues(for: task)) { issue in
                            linkedIssueBanner(issue: issue)
                        }
                    }

                    if isReadyForPR(task: task, artifacts: artifacts)
                        || (!task.repoGitHubSync && canMergeLocally(task: task, artifacts: artifacts))
                        || (task.isLocal && canMergeLocally(task: task, artifacts: artifacts))
                    {
                        readyForPRBanner(task: task, artifacts: artifacts)
                    }

                    if let briefing = task.decisionBriefing,
                       !(isUnprocessed && briefing.attention.isEmpty && !briefing.hasAnalysis) {
                        DecisionBriefingCardView(
                            briefing: briefing,
                            defaultExpanded: true,
                            reduceMotion: reduceMotion
                        )
                    }

                    if let card = artifacts.decisionCard, showDecisionCard {
                        decisionCardView(
                            task: task,
                            card: card,
                            diffSummary: artifacts.diffSummary,
                            conflictState: conflictState
                        )
                    }

                    if task.isPR && task.isStacked && task.status != .archived {
                        StackedPRCardView(store: store, task: task)
                    }

                    if task.isIssue && (task.status == .reproduced || task.status == .needsReview) {
                        issueResolutionCard(task: task)
                    }

                    if task.isPR {
                        ciChecksCard(task: task, conflictState: conflictState)
                    }

                    if task.isPR && task.status != .archived {
                        ReviewThreadsCardView(store: store, task: task)
                    }

                    if task.showsQualityGates {
                        QualityGatesCardView(store: store, task: task)
                    }

                    ForEach(taskDrafts) { draft in
                        draftCard(draft: draft, task: task, highlighted: focusedDraft?.id == draft.id)
                    }

                    let screenshotSimulatorName = simulator?.name ?? store.simulator(for: runResult?.simulatorUdid)?.name

                    if task.capturesScreenshots && artifacts.noVisualChange {
                        NonVisualVerificationCardView(reason: artifacts.visualSkipReason)
                    }

                    if task.capturesScreenshots && !artifacts.screenshots.isEmpty {
                        ScreenshotGallerySection(
                            store: store,
                            task: task,
                            artifacts: artifacts,
                            checks: artifacts.screenshotChecks.isEmpty ? checks : artifacts.screenshotChecks,
                            simulatorName: screenshotSimulatorName,
                            allowsChat: allowsAgentChat(task),
                            onOpenLightbox: onOpenLightbox
                        )
                    }

                    if !checks.isEmpty {
                        checksChecklistCard(
                            task: task,
                            checks: checks,
                            screenshotChecks: artifacts.screenshotChecks,
                            screenshots: artifacts.screenshots,
                            simulatorName: screenshotSimulatorName,
                            pairs: artifacts.screenshotPairs
                        )
                    }

                    if !fixes.isEmpty {
                        fixesAppliedCard(taskId: task.id, fixes: fixes)
                    }

                    if let markdown = nonEmpty(runResult?.detailsMarkdown) {
                        detailsMarkdownCard(taskId: task.id, markdown: markdown)
                    }

                    if let usage = store.taskApiUsageByTaskId[task.id], !usage.entries.isEmpty {
                        TaskApiUsageCardView(usage: usage, reduceMotion: reduceMotion)
                    }

                    DecisionTrailCardView(store: store, taskId: task.id, reduceMotion: reduceMotion)
                }
                .padding(.horizontal, horizontalContentPadding)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .task(id: "\(task.id)|\(task.updatedAt)|\(task.issueBriefJson ?? "")") {
                    await store.fetchTaskApiUsage(for: task.id)
                }
        }
    }

    private func standaloneDraftInspector(draft: DraftRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    if let onBackToList {
                        K9CompactBackButton(title: backLabel ?? String(localized: "Back"), action: onBackToList)
                    }
                    K9FlowLayout(spacing: 6, lineSpacing: 4) {
                        HStack(spacing: 6) {
                            Text(store.task(for: draft.taskId).flatMap { store.repo(for: $0) }?.shortName ?? shortRepoName)
                                .font(.k9(.caption, weight: .semibold))
                                .foregroundStyle(K9TextColor.secondary)
                            Text("/")
                                .foregroundStyle(K9TextColor.tertiary)
                            Text(String(localized: "Draft #\(String(draft.id))"))
                                .font(.k9(.caption, weight: .semibold))
                        }
                        K9MetaTag(text: store.targetLabel(for: draft), monospaced: true)
                    }
                    Spacer(minLength: 4)
                    if onBackToList == nil {
                        K9FocusExpandButton(
                            isCollapsed: store.isSecondarySidebarCollapsed,
                            expandHelp: String(localized: "Expand Details (⌘B)"),
                            restoreHelp: String(localized: "Show List (⌘B)"),
                            expandAccessibilityLabel: String(localized: "Expand Details"),
                            restoreAccessibilityLabel: String(localized: "Show List")
                        ) {
                            store.toggleSecondarySidebar()
                        }
                    }
                }
                draftCard(draft: draft, task: nil, highlighted: true)
            }
            .padding(.horizontal, horizontalContentPadding)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
    }

    private func githubSyncLabel(_ task: TaskRecord) -> some View {
        let refreshing = store.refreshingTaskIds.contains(task.id)
        return Button {
            Task { await store.refreshTaskFromGitHub(task.id, force: true) }
        } label: {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                HStack(spacing: 4) {
                    if refreshing {
                        ProgressView()
                            .controlSize(.mini)
                        Text(String(localized: "Refreshing from GitHub…"))
                    } else if let synced = task.githubSyncedAtDate {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text(String(localized: "GitHub synced \(K9Formatter.formatAge(synced, relativeTo: context.date)) ago"))
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text(String(localized: "Not synced with GitHub yet"))
                    }
                }
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .disabled(refreshing)
        .help(String(localized: "Refresh this task from GitHub"))
    }

    private func heroSection(
        task: TaskRecord,
        simulator: SimulatorLease?,
        conflictState: MergeConflictState,
        hasAheadCommits: Bool,
        headline: String?,
        summary: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 5) {
                K9FlowLayout(spacing: 6, lineSpacing: 5) {
                    Text(task.displayBadgeTag)
                        .font(.k9(.caption, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let slug = store.repoSlug(for: task) {
                        K9MetaTag(text: slug, symbolName: "shippingbox", monospaced: true)
                    }
                    if let branch = nonEmpty(task.branchName) {
                        K9MetaTag(text: branch, symbolName: "arrow.branch", monospaced: true)
                    }
                    if let engine = nonEmpty(task.engine) {
                        K9HarnessMetaTag(name: engine)
                    }
                    if task.isIOSRepo, let sim = simulator {
                        Button {
                            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                store.toggleSimulator(sim.udid)
                            }
                        } label: {
                            K9MetaTag(
                                text: sim.name,
                                symbolName: K9ScreenshotFrame.symbolName(forSimulatorName: sim.name)
                            )
                        }
                        .buttonStyle(K9PressableStyle())
                        .help(String(localized: "Open \(sim.name) live inside K9"))
                    } else if task.isIOSRepo, let udid = nonEmpty(task.simulatorUdid) {
                        Button {
                            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                store.toggleSimulator(udid)
                            }
                        } label: {
                            K9MetaTag(text: String(udid.prefix(8)), symbolName: "iphone", monospaced: true)
                        }
                        .buttonStyle(K9PressableStyle())
                        .help(String(localized: "Open live simulator inside K9"))
                    }
                    if task.isWebRepo {
                        let preview = store.preview(forTaskId: task.id)
                        Button {
                            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                                if store.activePreviewTaskId == task.id {
                                    store.closePreview()
                                } else {
                                    store.openPreview(taskId: task.id)
                                }
                            }
                        } label: {
                            K9MetaTag(
                                text: preview.map { previewTagText($0) } ?? String(localized: "Preview"),
                                symbolName: "globe",
                                monospaced: preview != nil
                            )
                        }
                        .buttonStyle(K9PressableStyle())
                        .help(String(localized: "Open this task's live preview inside K9"))
                    }
                }
            } trailing: {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(localized: "Updated \(task.relativeUpdatedAge)"))
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                    if task.hasGitHubItem && task.status != .archived {
                        githubSyncLabel(task)
                    }
                }
            }

            Text(task.title)
                .font(.k9(inspectorWidth < 520 ? .title : .largeTitle, weight: .bold))
                .tracking(-0.3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if let headline {
                Text(K9MarkdownBlock.inline(headline))
                    .font(.k9(.headline, weight: .medium))
                    .lineSpacing(3)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                K9FlowLayout(spacing: 6, lineSpacing: 5) {
                    K9StatusBadge(
                        text: task.effectiveStatusDisplayLabel(hasAheadCommits: hasAheadCommits),
                        tone: task.effectiveStatusTone(hasAheadCommits: hasAheadCommits),
                        symbolName: task.effectiveStatusSymbolName(hasAheadCommits: hasAheadCommits)
                    )
                    if task.isPR && task.isAutoMergeArmed && !task.isWaitingForAutoMerge {
                        K9StatusBadge(
                            text: String(localized: "Auto-Merge"),
                            tone: .cyan,
                            symbolName: "clock.badge.checkmark"
                        )
                    }
                    if task.isFeatureEval, task.status != .archived, let rec = task.evalRecommendationEnum {
                        K9StatusBadge(
                            text: rec.displayLabel,
                            tone: rec.tone,
                            symbolName: rec.symbolName
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    if task.isFeatureEval && task.evalAutoPr && task.status != .archived {
                        K9StatusBadge(
                            text: String(localized: "Auto-PR"),
                            tone: .cyan,
                            symbolName: "arrow.up.doc.fill"
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    if task.isPR && (conflictState == .conflicting || conflictState == .resolvedLocally) {
                        K9StatusBadge(
                            text: conflictState.displayLabel,
                            tone: conflictState.tone,
                            symbolName: conflictState.symbolName
                        )
                    }
                    if let tier = task.blockerTierEnum, tier.isBlocked {
                        let redundantConflict = tier == .mergeConflicts && (conflictState == .conflicting || conflictState == .resolvedLocally)
                        let redundantMergeGate = tier == .mergeGate
                            && task.isPR
                            && (task.isWaitingOnCIFixLoopChecks || task.isWaitingForAutoMerge)
                            && task.reviewDecision?.uppercased() != "CHANGES_REQUESTED"
                            && task.mergeStateStatus?.uppercased() != "DRAFT"
                        if !redundantConflict && !redundantMergeGate {
                            K9StatusBadge(
                                text: tier.shortLabel,
                                tone: tier.tone,
                                symbolName: tier.symbolName
                            )
                        }
                    }
                    if let verdict = task.verifierVerdictEnum {
                        K9StatusBadge(
                            text: verdict.displayLabel,
                            tone: verdict.tone,
                            symbolName: verdict.symbolName
                        )
                    }
                    K9MetaTag(text: "@\(task.author)", symbolName: "person")
                    if let sha = task.shortSha {
                        K9MetaTag(text: sha, symbolName: "number", monospaced: true)
                    }
                    if task.isPR, let additions = task.additions, let deletions = task.deletions {
                        K9DiffStat(additions: additions, deletions: deletions, changedFiles: task.changedFiles)
                    }
                    if task.rexSessionId != nil {
                        K9MetaTag(
                            text: "k9 / \(task.rexDisplayTabLabel)",
                            symbolName: "terminal",
                            monospaced: true
                        )
                    }
                    if let worktree = nonEmpty(task.worktreePath) {
                        Button {
                            store.revealWorktreeInFinder(for: task)
                        } label: {
                            K9MetaTag(
                                text: URL(fileURLWithPath: worktree).lastPathComponent,
                                symbolName: "folder",
                                monospaced: true
                            )
                        }
                        .buttonStyle(K9PressableStyle())
                        .help(String(localized: "Reveal worktree in Finder: \(worktree)"))
                    }
                }
            } trailing: {
                if task.status != .archived {
                    InspectorAutonomyMenu(store: store, task: task)
                }
            }
            .frame(minHeight: 24)
            .animation(nil, value: task.status)
            .animation(nil, value: task.evalStage)

            if let summary {
                Text(summary)
                    .font(.k9(.body))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5)
                    )
            }
        }
    }

    private func archivedBanner(task: TaskRecord) -> some View {
        let isRejected = task.isRejected
        let isMergedLocally = task.isMergedLocally
        let reasonText = task.resolvedArchiveReasonText
            ?? (isRejected
                ? String(localized: "No rejection reason recorded.")
                : (isMergedLocally
                    ? String(localized: "Merged locally")
                    : String(localized: "Archived out of active queues. Local worktree and Rex tab have been cleaned up.")))

        return K9AdaptiveRow(alignment: .top, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .top, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: isRejected ? "xmark.circle.fill" : (isMergedLocally ? "checkmark.circle.fill" : "archivebox.fill"),
                    color: isRejected ? K9Hue.red.symbolColor : (isMergedLocally ? K9Hue.green.symbolColor : K9TextColor.secondary),
                    size: 32
                )

                VStack(alignment: .leading, spacing: 4) {
                    K9FlowLayout(spacing: 6, lineSpacing: 4) {
                        Text(
                            isRejected
                                ? String(localized: "Rejected & Archived")
                                : (isMergedLocally ? String(localized: "Merged locally") : String(localized: "Archived"))
                        )
                        .font(.k9(.body, weight: .bold))
                        if isRejected {
                            K9StatusBadge(
                                text: String(localized: "Rejection Reason"),
                                tone: .red,
                                style: .subtleDot
                            )
                        }
                    }
                    Text(reasonText)
                        .font(.k9(.body))
                        .foregroundStyle(isRejected ? Color.primary : K9TextColor.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            Button {
                Task { await store.unarchiveTask(task) }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Restore"),
                    symbolName: "arrow.uturn.backward.circle",
                    iconSize: 11.5,
                    weight: .semibold
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(store.isPerformingAction || !store.connectionState.isConnected)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isRejected ? Color(nsColor: .systemRed).opacity(0.09) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isRejected ? Color(nsColor: .systemRed).opacity(0.30) : Color(nsColor: .separatorColor).opacity(0.65),
                    lineWidth: 0.75
                )
        )
    }

    private func onHoldBanner(task: TaskRecord) -> some View {
        let isAI = task.isAIHeld
        let hue: K9Hue = isAI ? .purple : .indigo
        let titleText = isAI
            ? String(localized: "AI Placed on Hold")
            : String(localized: "Manually On Hold")
        let reasonText = nonEmpty(task.holdReason)
            ?? (isAI
                ? String(localized: "Automatically parked by AI triage.")
                : String(localized: "Parked out of active queues while waiting for updates."))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: isAI ? "sparkles" : "pause.circle.fill",
                    color: hue.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(titleText)
                        .font(.k9(.body, weight: .bold))
                    Text(reasonText)
                        .font(.k9(.body))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Will automatically wake when a new GitHub comment, commit, or Ready-for-Review update arrives.")
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)
            }

            K9FlowLayout(spacing: 8, lineSpacing: 6) {
                Button {
                    Task { await store.approveAndRunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Run in Rex"),
                        symbolName: "play.fill",
                        iconSize: 10.5,
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(hue.solidFillColor)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button {
                    Task { await store.unholdTask(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Resume Processing"),
                        symbolName: "play.circle",
                        iconSize: 11.5,
                        weight: .medium
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }
            .padding(.leading, inspectorWidth < 520 ? 0 : 43)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hue.baseColor.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(hue.borderColor, lineWidth: 0.75)
        )
    }

    private func autoMergeArmedBanner(
        task: TaskRecord,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState
    ) -> some View {
        let methodTitle = task.autoMergeMethodEnum?.title ?? "Merge"
        let hasLocalCommits = artifacts.diffSummary?.hasAheadCommits == true
        let isConflicting = conflictState == .conflicting
        let detail: String = switch (isConflicting, task.autoMergeSkipsCI) {
        case (true, true):
            String(localized: "Paused for merge conflicts with \(task.baseRef). K9 will resolve conflicts first, then merge without waiting for CI.")
        case (true, false):
            String(localized: "Paused for merge conflicts with \(task.baseRef). K9 will resolve conflicts first before waiting for CI to auto-merge.")
        case (false, true):
            String(localized: "K9 will merge and clean up as soon as GitHub allows it, without waiting for CI to finish.")
        case (false, false):
            String(localized: "Monitoring GitHub CI every 20s. K9 will merge and clean up automatically once all checks pass.")
        }

        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: isConflicting ? "exclamationmark.triangle.fill" : "clock.badge.checkmark",
                    color: isConflicting ? K9Hue.amber.symbolColor : K9Hue.cyan.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "Auto-Merge Armed (\(methodTitle))"))
                        .font(.k9(.body, weight: .bold))
                    Text(detail)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            K9FlowLayout(spacing: 6, lineSpacing: 6) {
                Button {
                    Task { await store.cancelAutoMerge(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Cancel Auto-Merge"),
                        symbolName: "xmark.circle",
                        iconSize: 11
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                if isConflicting {
                    if !task.isRunningInRex && !task.isCIFixLoopActive {
                        Button {
                            Task { await store.fixCI(for: task) }
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Resolve Conflicts"),
                                symbolName: "arrow.triangle.branch",
                                iconSize: 11.5,
                                weight: .semibold,
                                isLoading: store.fixingCITaskId == task.id
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(K9Hue.amber.solidFillColor)
                        .controlSize(.regular)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)
                    }
                } else {
                    Button {
                        onRequestMergePR(
                            MergePRContext(
                                task: task,
                                decisionCard: artifacts.decisionCard,
                                diffSummary: artifacts.diffSummary,
                                pushFixes: hasLocalCommits,
                                defaultWaitForCI: false
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Now"),
                            symbolName: "arrow.triangle.merge",
                            iconSize: 11,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(K9Hue.green.solidFillColor)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: isConflicting ? .systemOrange : .systemCyan).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: isConflicting ? .systemOrange : .systemCyan).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func ciFixLoopBanner(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        let round = max(1, task.ciFixAttempt)
        let maxRounds = max(1, task.ciFixMaxAttempts)
        let isWaitingCI = task.isWaitingOnCIFixLoopChecks
        let shortSha = task.ciFixShortSha ?? task.shortSha ?? ""
        let failedCount = task.ciFailedCount
        let pendingCount = task.ciPendingCount
        let activeConflictRun = store.activeResolveConflictsRun(for: task.id)
        let hasConflict = conflictState == .conflicting
        let isConflictMode = activeConflictRun != nil || hasConflict
        let canRetryNow = isWaitingCI && (failedCount > 0 || hasConflict || (task.ciStatus == .none && pendingCount == 0)) && round < maxRounds

        let titleText = isConflictMode
            ? String(localized: "Auto-Resolving Conflicts · Round \(String(round))/\(String(maxRounds))")
            : String(localized: "Auto-Fixing CI · Round \(String(round))/\(String(maxRounds))")

        let badgeText: String = {
            if isWaitingCI {
                return hasConflict
                    ? String(localized: "Prioritizing Conflicts")
                    : String(localized: "Monitoring GitHub CI")
            }
            return isConflictMode
                ? String(localized: "Resolving in Rex")
                : String(localized: "Fixing in Rex")
        }()

        let subtitle: String = {
            if isWaitingCI {
                if hasConflict {
                    return String(
                        localized: "Pushed \(shortSha), but merge conflicts with \(task.baseRef) remain. K9 is prioritizing conflict resolution instead of waiting for pending CI checks."
                    )
                }
                if failedCount > 0 && pendingCount > 0 {
                    return String(
                        localized: "Pushed \(shortSha). \(String(failedCount)) check(s) failed while \(String(pendingCount)) still running; K9 will auto-retry once all checks finish."
                    )
                }
                return String(
                    localized: "Pushed \(shortSha). Monitoring GitHub CI every 20s; if any check fails, K9 will automatically pull fresh logs and retry until green."
                )
            }
            if isConflictMode {
                return String(
                    localized: "Agent is resolving merge conflicts with \(task.baseRef) in Rex. Once clean, K9 will auto-push and trigger fresh GitHub CI."
                )
            }
            return String(
                localized: "Agent is fixing failing checks in Rex. Once done, K9 will auto-push and monitor GitHub CI until all checks pass."
            )
        }()

        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: isWaitingCI
                        ? "arrow.triangle.2.circlepath.circle.fill"
                        : (isConflictMode ? "arrow.triangle.branch" : "wrench.and.screwdriver.fill"),
                    color: K9Hue.amber.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    K9FlowLayout(spacing: 6, lineSpacing: 4) {
                        Text(titleText)
                            .font(.k9(.body, weight: .bold))
                        K9StatusBadge(
                            text: badgeText,
                            tone: .amber
                        )
                    }
                    Text(subtitle)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            K9FlowLayout(spacing: 6, lineSpacing: 6) {
                if canRetryNow {
                    Button {
                        Task { await store.fixCI(for: task, attempt: round + 1) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Next Round Now"),
                            symbolName: "forward.fill",
                            iconSize: 10.5,
                            weight: .semibold,
                            isLoading: store.fixingCITaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(K9Hue.amber.solidFillColor)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)
                }

                Button {
                    Task { await store.cancelFixCILoop(for: task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Stop Auto-Fix"),
                        symbolName: "xmark.circle",
                        iconSize: 11
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func mergeConflictBanner(task: TaskRecord) -> some View {
        let files = task.conflictFiles
        let hasActiveCI = task.ciStatus == .pending || task.ciStatus == .failing || task.ciStatus == .actionRequired
        let isBusy = task.isRunningInRex || task.isCIFixLoopActive

        return VStack(alignment: .leading, spacing: 10) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
                HStack(alignment: .center, spacing: 11) {
                    K9SheetHeaderIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor,
                        size: 32
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        K9FlowLayout(spacing: 6, lineSpacing: 4) {
                            Text(String(localized: "Merge Conflict with \(task.baseRef)"))
                                .font(.k9(.body, weight: .bold))
                            if !files.isEmpty {
                                K9StatusBadge(
                                    text: files.count == 1
                                        ? String(localized: "1 conflicting file")
                                        : String(localized: "\(String(files.count)) conflicting files"),
                                    tone: .red
                                )
                            }
                        }
                        Text(
                            task.awaitsHeadApproval
                                ? String(localized: "Once you approve this commit, K9 can resolve the conflicts with \(task.baseRef) in Rex.")
                                : hasActiveCI
                                ? String(localized: "Resolve conflicts with \(task.baseRef) first in Rex. K9 will push the clean merge and re-run GitHub CI automatically.")
                                : String(localized: "Direct merge is blocked until conflicts with the latest \(task.baseRef) are resolved.")
                        )
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } trailing: {
                if !isBusy && !task.awaitsHeadApproval {
                    Button {
                        Task { await store.fixCI(for: task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Resolve Conflicts"),
                            symbolName: "arrow.triangle.branch",
                            iconSize: 11.5,
                            weight: .semibold,
                            isLoading: store.fixingCITaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(K9Hue.amber.solidFillColor)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)
                }
            }

            if !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: 6) {
                        ForEach(files, id: \.self) { filePath in
                            K9MetaTag(
                                text: URL(fileURLWithPath: filePath).lastPathComponent,
                                symbolName: "exclamationmark.circle",
                                monospaced: true,
                                hue: .red
                            )
                            .help(filePath)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemRed).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemRed).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func decisionCardView(
        task: TaskRecord,
        card: DecisionCard,
        diffSummary: WorktreeDiffSummary?,
        conflictState: MergeConflictState
    ) -> some View {
        let changedFiles = mergedChangedFiles(card: card, diffSummary: diffSummary)
        let effectiveVerdict: (text: String, tone: K9StatusTone, symbol: String) = {
            if task.isParkedForDecisionAfterRun {
                return (DecisionVerdict.needsReview.displayLabel, DecisionVerdict.needsReview.tone, DecisionVerdict.needsReview.symbolName)
            }
            if card.verdict == .close || task.status == .closeRecommended || task.status == .securityBlocked {
                return (card.verdict.displayLabel, card.verdict.tone, card.verdict.symbolName)
            }
            if task.isPR && conflictState == .conflicting {
                return (
                    String(localized: "Resolve Conflicts First"),
                    .red,
                    "exclamationmark.triangle.fill"
                )
            }
            if task.isPR && task.ciStatus == .failing && card.verdict.recommendsMerge {
                return (
                    String(localized: "CI Failing · Check Before Merge"),
                    .red,
                    "xmark.shield.fill"
                )
            }
            if card.verdict.recommendsMerge, let concern = task.qualityGateConcern {
                return (concern.verdictLabel, concern.tone, concern.symbolName)
            }
            return (card.verdict.displayLabel, card.verdict.tone, card.verdict.symbolName)
        }()
        let problemText = nonEmpty(card.problemSolved)
        let solutionText = nonEmpty(card.solutionSummary)
        let hasVerificationDetails = !card.verifiedHighlights.isEmpty
            || !card.unverifiedGaps.isEmpty
            || !card.reviewCaveats.isEmpty
        let showHighlights = highlightsExpandedByTaskId[task.id] ?? false
        let showChangedFiles = changedFilesExpandedByTaskId[task.id] ?? false
        let isRefreshing = store.refreshingSummaryTaskId == task.id
        let staleHead = task.decisionBriefing?.staleHead
        let isExpanded = staleHead == nil
            ? isDecisionCardExpanded
            : (staleDecisionCardExpandedByTaskId[task.id] ?? false)

        return VStack(alignment: .leading, spacing: 0) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        if staleHead == nil {
                            isDecisionCardExpanded.toggle()
                        } else {
                            staleDecisionCardExpandedByTaskId[task.id] = !isExpanded
                        }
                    }
                } label: {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.k9Icon(10, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 12, height: 15, alignment: .center)
                        K9FlowLayout(spacing: 6, lineSpacing: 4) {
                            if let staleHead {
                                staleCommitBadge(staleHead)
                            }
                            K9StatusBadge(
                                text: effectiveVerdict.text,
                                tone: staleHead == nil ? effectiveVerdict.tone : .gray,
                                symbolName: effectiveVerdict.symbol
                            )
                            K9StatusBadge(
                                text: card.riskLevel.displayLabel,
                                tone: card.riskLevel.tone,
                                style: .subtleDot
                            )
                            .help(card.riskReason)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
            } trailing: {
                K9FlowLayout(spacing: 8, lineSpacing: 6) {
                    if let statLabel = diffSummary?.statLabel {
                        K9MetaTag(text: statLabel, symbolName: "doc.badge.plus", monospaced: true)
                    } else if !card.scopeSummary.isEmpty {
                        K9MetaTag(text: card.scopeSummary, symbolName: "doc.text")
                    }
                    Button {
                        Task { await store.refreshDecisionSummary(for: task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Refresh"),
                            symbolName: "arrow.clockwise",
                            iconSize: 10.5,
                            textStyle: .meta,
                            weight: .medium,
                            isLoading: isRefreshing
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(!store.connectionState.isConnected || store.refreshingSummaryTaskId != nil)
                    .help(String(localized: "Refresh decision summary"))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background((staleHead == nil ? effectiveVerdict.tone : .gray).baseColor.opacity(0.08))

            if isExpanded {
                Divider()

                VStack(alignment: .leading, spacing: 12) {
                    if problemText != nil || solutionText != nil {
                        if let problemText {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .center, spacing: 6) {
                                    Image(systemName: task.isPR ? "exclamationmark.bubble.fill" : (task.isFeatureEval ? "lightbulb.fill" : "ladybug.fill"))
                                        .font(.k9Icon(11.5, weight: .semibold))
                                        .foregroundStyle(K9Hue.amber.symbolColor)
                                        .frame(width: 14, height: 14, alignment: .center)
                                    Text(task.isPR ? String(localized: "Problem Fixed") : (task.isFeatureEval ? String(localized: "Requirement") : String(localized: "Reported Problem")))
                                        .font(.k9(.meta, weight: .bold))
                                        .foregroundStyle(K9TextColor.secondary)
                                }
                                Text(problemText)
                                    .font(.k9(.body))
                                    .lineSpacing(4)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if problemText != nil && solutionText != nil {
                            Divider()
                                .opacity(0.6)
                        }

                        if let solutionText {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .center, spacing: 6) {
                                    Image(systemName: task.isPR ? "checkmark.circle.fill" : "magnifyingglass.circle.fill")
                                        .font(.k9Icon(11.5, weight: .semibold))
                                        .foregroundStyle(task.isPR ? K9Hue.green.symbolColor : K9Hue.blue.symbolColor)
                                        .frame(width: 14, height: 14, alignment: .center)
                                    Text(task.isPR ? String(localized: "Solution & Effect") : String(localized: "Findings & Outcome"))
                                        .font(.k9(.meta, weight: .bold))
                                        .foregroundStyle(K9TextColor.secondary)
                                }
                                Text(solutionText)
                                    .font(.k9(.body))
                                    .lineSpacing(4)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } else if !card.problemAndImpact.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "What Changed & Impact").uppercased())
                                .font(.k9(.micro, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(K9TextColor.tertiary)
                            Text(card.problemAndImpact)
                                .font(.k9(.body))
                                .lineSpacing(4)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if let scope = nonEmpty(card.scopeSummary), scope != diffSummary?.statLabel {
                                Text(scope)
                                    .font(.k9(.caption))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.top, 1)
                            }
                        }
                    }

                    if hasVerificationDetails || !changedFiles.isEmpty {
                        Divider()
                            .opacity(0.6)
                    }

                    if hasVerificationDetails {
                        VStack(alignment: .leading, spacing: 10) {
                            Button {
                                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                                    highlightsExpandedByTaskId[task.id] = !showHighlights
                                }
                            } label: {
                                K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                                    HStack(alignment: .center, spacing: 6) {
                                        Image(systemName: "chevron.right")
                                            .font(.k9Icon(10, weight: .bold))
                                            .rotationEffect(.degrees(showHighlights ? 90 : 0))
                                            .foregroundStyle(K9TextColor.secondary)
                                            .frame(width: 12, height: 14, alignment: .center)
                                        Image(systemName: "checklist")
                                            .font(.k9Icon(11, weight: .medium))
                                            .foregroundStyle(K9TextColor.secondary)
                                            .frame(width: 14, height: 14, alignment: .center)
                                        Text(String(localized: "Verification Highlights & Blind Spots"))
                                            .font(.k9(.caption, weight: .semibold))
                                            .foregroundStyle(K9TextColor.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                } trailing: {
                                    K9FlowLayout(spacing: 5, lineSpacing: 4) {
                                        if !card.verifiedHighlights.isEmpty {
                                            K9StatusBadge(
                                                text: String(localized: "\(String(card.verifiedHighlights.count)) verified"),
                                                tone: .green,
                                                style: .subtleDot
                                            )
                                        }
                                        if !card.unverifiedGaps.isEmpty {
                                            K9StatusBadge(
                                                text: card.unverifiedGaps.count == 1
                                                    ? String(localized: "1 blind spot")
                                                    : String(localized: "\(String(card.unverifiedGaps.count)) blind spots"),
                                                tone: .amber,
                                                style: .subtleDot
                                            )
                                        }
                                        if !card.reviewCaveats.isEmpty {
                                            K9StatusBadge(
                                                text: card.reviewCaveats.count == 1
                                                    ? String(localized: "1 caveat")
                                                    : String(localized: "\(String(card.reviewCaveats.count)) caveats"),
                                                tone: .purple,
                                                style: .subtleDot
                                            )
                                        }
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if showHighlights {
                                let stacksHighlights = inspectorWidth < 560
                                let highlightsContainer = stacksHighlights
                                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                    : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                                VStack(alignment: .leading, spacing: 10) {
                                    highlightsContainer {
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack(alignment: .center, spacing: 5) {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.k9Icon(11.5, weight: .semibold))
                                                    .foregroundStyle(K9Hue.green.symbolColor)
                                                    .frame(width: 14, height: 14, alignment: .center)
                                                Text(String(localized: "Verified").uppercased())
                                                    .font(.k9(.meta, weight: .bold))
                                                    .tracking(0.5)
                                                    .foregroundStyle(K9Hue.green.textColor)
                                            }
                                            if card.verifiedHighlights.isEmpty {
                                                Text("No automated verification highlights recorded.")
                                                    .font(.k9(.caption))
                                                    .foregroundStyle(K9TextColor.tertiary)
                                            } else {
                                                VStack(alignment: .leading, spacing: 5) {
                                                    ForEach(Array(card.verifiedHighlights.enumerated()), id: \.offset) { _, item in
                                                        HStack(alignment: .top, spacing: 6) {
                                                            Circle()
                                                                .fill(K9Hue.green.symbolColor)
                                                                .frame(width: 5, height: 5)
                                                                .frame(width: 10, height: 16, alignment: .center)
                                                            Text(item)
                                                                .font(.k9(.caption))
                                                                .foregroundStyle(.primary)
                                                                .lineSpacing(2)
                                                                .textSelection(.enabled)
                                                                .fixedSize(horizontal: false, vertical: true)
                                                        }
                                                    }
                                                }
                                            }
                                            if !stacksHighlights {
                                                Spacer(minLength: 0)
                                            }
                                        }
                                        .padding(10)
                                        .frame(maxWidth: .infinity, maxHeight: stacksHighlights ? nil : .infinity, alignment: .topLeading)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(Color(nsColor: .systemGreen).opacity(0.07))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(Color(nsColor: .systemGreen).opacity(0.22), lineWidth: 0.5)
                                        )

                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack(alignment: .center, spacing: 5) {
                                                Image(systemName: card.unverifiedGaps.isEmpty ? "checkmark.shield" : "eye.slash.fill")
                                                    .font(.k9Icon(11.5, weight: .semibold))
                                                    .foregroundStyle(card.unverifiedGaps.isEmpty ? K9TextColor.secondary : K9Hue.amber.symbolColor)
                                                    .frame(width: 14, height: 14, alignment: .center)
                                                Text(String(localized: "Unverified / Blind Spots").uppercased())
                                                    .font(.k9(.meta, weight: .bold))
                                                    .tracking(0.5)
                                                    .foregroundStyle(card.unverifiedGaps.isEmpty ? K9TextColor.secondary : K9Hue.amber.textColor)
                                            }
                                            if card.unverifiedGaps.isEmpty {
                                                Text("No unverified blind spots reported.")
                                                    .font(.k9(.caption))
                                                    .foregroundStyle(K9TextColor.secondary)
                                            } else {
                                                VStack(alignment: .leading, spacing: 5) {
                                                    ForEach(Array(card.unverifiedGaps.enumerated()), id: \.offset) { _, gap in
                                                        HStack(alignment: .top, spacing: 6) {
                                                            Circle()
                                                                .fill(K9Hue.amber.symbolColor)
                                                                .frame(width: 5, height: 5)
                                                                .frame(width: 10, height: 16, alignment: .center)
                                                            Text(gap)
                                                                .font(.k9(.caption))
                                                                .foregroundStyle(.primary)
                                                                .lineSpacing(2)
                                                                .textSelection(.enabled)
                                                                .fixedSize(horizontal: false, vertical: true)
                                                        }
                                                    }
                                                }
                                            }
                                            if !stacksHighlights {
                                                Spacer(minLength: 0)
                                            }
                                        }
                                        .padding(10)
                                        .frame(maxWidth: .infinity, maxHeight: stacksHighlights ? nil : .infinity, alignment: .topLeading)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(
                                                    card.unverifiedGaps.isEmpty
                                                        ? Color.primary.opacity(0.03)
                                                        : Color(nsColor: .systemOrange).opacity(0.08)
                                                )
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(
                                                    card.unverifiedGaps.isEmpty
                                                        ? Color(nsColor: .separatorColor).opacity(0.45)
                                                        : Color(nsColor: .systemOrange).opacity(0.26),
                                                    lineWidth: 0.5
                                                )
                                        )
                                    }
                                    .fixedSize(horizontal: false, vertical: true)

                                    if !card.reviewCaveats.isEmpty {
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(alignment: .center, spacing: 5) {
                                                Image(systemName: "info.circle.fill")
                                                    .font(.k9Icon(11.5, weight: .semibold))
                                                    .foregroundStyle(K9Hue.purple.symbolColor)
                                                    .frame(width: 14, height: 14, alignment: .center)
                                                Text(String(localized: "Review Caveats").uppercased())
                                                    .font(.k9(.meta, weight: .bold))
                                                    .tracking(0.5)
                                                    .foregroundStyle(K9TextColor.secondary)
                                            }
                                            ForEach(Array(card.reviewCaveats.enumerated()), id: \.offset) { _, caveat in
                                                Text(caveat)
                                                    .font(.k9(.caption))
                                                    .foregroundStyle(K9TextColor.secondary)
                                                    .textSelection(.enabled)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(Color(nsColor: .systemPurple).opacity(0.07))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(Color(nsColor: .systemPurple).opacity(0.22), lineWidth: 0.5)
                                        )
                                    }
                                }
                                .transition(.opacity)
                            }
                        }
                    }

                    if !changedFiles.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                                    changedFilesExpandedByTaskId[task.id] = !showChangedFiles
                                }
                            } label: {
                                HStack(alignment: .center, spacing: 6) {
                                    Image(systemName: "chevron.right")
                                        .font(.k9Icon(10, weight: .bold))
                                        .rotationEffect(.degrees(showChangedFiles ? 90 : 0))
                                        .foregroundStyle(K9TextColor.secondary)
                                        .frame(width: 12, height: 14, alignment: .center)
                                    Image(systemName: "doc.on.doc")
                                        .font(.k9Icon(11, weight: .medium))
                                        .foregroundStyle(K9TextColor.secondary)
                                        .frame(width: 14, height: 14, alignment: .center)
                                    Text(String(localized: "Changed Files (\(String(changedFiles.count)))"))
                                        .font(.k9(.caption, weight: .semibold))
                                        .foregroundStyle(K9TextColor.secondary)
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if showChangedFiles {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(changedFiles, id: \.self) { filePath in
                                            K9MetaTag(
                                                text: URL(fileURLWithPath: filePath).lastPathComponent,
                                                symbolName: "doc.text",
                                                monospaced: true
                                            )
                                            .help(filePath)
                                        }
                                    }
                                }
                                .transition(.opacity)
                            }
                        }
                    }
                }
                .padding(14)
            }
        }
        .background(K9Surface.cardFill(colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func ciChecksCard(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        let status = task.ciStatus ?? .none
        let sortedChecks = task.ciChecks.sorted { lhs, rhs in
            let rank: (CICheckItem) -> Int = { item in
                if item.isFailing { return 0 }
                if item.isActionRequired { return 1 }
                if item.isPending { return 2 }
                return 3
            }
            return rank(lhs) < rank(rhs)
        }
        let isExpanded = ciChecksExpandedByTaskId[task.id] ?? (status == .failing || status == .actionRequired)
        let summaryBadgeText: String = {
            switch status {
            case .passing:
                return String(localized: "CI Passed · \(String(task.ciPassedCount))/\(String(sortedChecks.count))")
            case .pending:
                return String(localized: "CI Running · \(String(task.ciPassedCount))/\(String(sortedChecks.count))")
            case .actionRequired:
                return String(localized: "Awaiting Approval")
            case .failing:
                return String(localized: "CI Failed · \(String(task.ciFailedCount)) failed")
            case .none:
                return String(localized: "No CI Checks")
            }
        }()
        let showApprovalBanner = status == .actionRequired
            && task.status != .archived
            && task.status != .closeRecommended

        return K9CollapsibleSectionCard(
            title: String(localized: "GitHub CI Checks"),
            symbolName: "checkmark.shield",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                ciChecksExpandedByTaskId[task.id] = !isExpanded
            }
        ) {
            K9StatusBadge(
                text: summaryBadgeText,
                tone: status.tone,
                symbolName: status.symbolName
            )
        } content: {
            if sortedChecks.isEmpty && !showApprovalBanner {
                Text("No GitHub Actions or status checks reported for this PR.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
            } else {
                VStack(spacing: 0) {
                    if showApprovalBanner {
                        K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
                            HStack(alignment: .top, spacing: 10) {
                                K9LineAlignedIcon(
                                    symbolName: conflictState == .conflicting ? "exclamationmark.triangle.fill" : "hand.raised.fill",
                                    color: K9Hue.amber.symbolColor,
                                    iconSize: 12.5,
                                    boxWidth: 16,
                                    lineHeight: 16
                                )
                                Text(
                                    conflictState == .conflicting
                                        ? String(localized: "Resolve merge conflicts with \(task.baseRef) first before approving GitHub Actions workflows.")
                                        : String(localized: "Fork PR workflow requires maintainer approval on GitHub before CI can run.")
                                )
                                    .font(.k9(.caption))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } trailing: {
                            if conflictState != .conflicting {
                                Button {
                                    Task { await store.approvePRWorkflows(task) }
                                } label: {
                                    K9ActionButtonLabel(
                                        title: String(localized: "Approve & Run CI"),
                                        symbolName: "checkmark.shield.fill",
                                        iconSize: 11,
                                        weight: .semibold,
                                        isLoading: store.approvingCIWorkflowsTaskId == task.id
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(K9Hue.amber.solidFillColor)
                                .controlSize(.regular)
                                .fixedSize(horizontal: true, vertical: false)
                                .disabled(store.isPerformingAction || store.approvingCIWorkflowsTaskId != nil || !store.connectionState.isConnected)
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(Color(nsColor: .systemOrange).opacity(0.08))

                        if !sortedChecks.isEmpty {
                            Divider()
                        }
                    }

                    if status == .failing
                        && conflictState != .conflicting
                        && !task.isRunningInRex
                        && !task.isCIFixLoopActive
                        && task.status != .archived
                        && task.status != .closeRecommended
                    {
                        K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
                            HStack(alignment: .top, spacing: 10) {
                                K9LineAlignedIcon(
                                    symbolName: "wrench.and.screwdriver.fill",
                                    color: K9Hue.red.symbolColor,
                                    iconSize: 12.5,
                                    boxWidth: 16,
                                    lineHeight: 16
                                )
                                Text("Auto-loop: fetch failing logs → fix in Rex → auto-push → monitor CI until green.")
                                    .font(.k9(.caption))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } trailing: {
                            Button {
                                Task { await store.fixCI(for: task) }
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "Fix CI in Rex"),
                                    symbolName: "wrench.and.screwdriver.fill",
                                    iconSize: 11,
                                    weight: .semibold,
                                    isLoading: store.fixingCITaskId == task.id
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(K9Hue.amber.solidFillColor)
                            .controlSize(.regular)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .background(Color(nsColor: .systemRed).opacity(0.06))

                        Divider()
                    }

                    ForEach(Array(sortedChecks.enumerated()), id: \.element.id) { idx, check in
                        ciCheckRow(check: check)
                        if idx < sortedChecks.count - 1 {
                            Divider()
                                .padding(.leading, 36)
                        }
                    }
                }
            }
        }
    }

    private func ciCheckRow(check: CICheckItem) -> some View {
        let content = HStack(spacing: 10) {
            Image(systemName: check.symbolName)
                .font(.k9Icon(13.5, weight: .semibold))
                .foregroundStyle(check.tone.symbolColor)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(check.name)
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let workflow = nonEmpty(check.workflow), workflow != check.name {
                    Text(workflow)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 8)

            K9StatusBadge(text: check.stateLabel, tone: check.tone)

            if check.url != nil {
                Image(systemName: "arrow.up.right.square")
                    .font(.k9Icon(11.5, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(check.isActionRequired ? Color(nsColor: .systemOrange).opacity(0.05) : Color.clear)
        .contentShape(Rectangle())

        return Group {
            if let url = nonEmpty(check.url) {
                Button {
                    store.openURL(url)
                } label: {
                    content
                }
                .buttonStyle(.plain)
                .help(String(localized: "Open CI job on GitHub"))
            } else {
                content
            }
        }
    }

    private func interruptionErrorBanner(task: TaskRecord) -> some View {
        let errorText = nonEmpty(task.lastError) ?? nonEmpty(task.summary) ?? String(localized: "Agent session exited unexpectedly.")
        let titleText: String = task.retryCount > 0
            ? String(localized: "Interrupted After \(String(task.retryCount))/\(String(task.maxRetries)) Auto-Retries")
            : (task.status == .failed ? String(localized: "Execution Failed") : String(localized: "Execution Stalled"))
        return HStack(alignment: .top, spacing: 11) {
            K9LineAlignedIcon(
                symbolName: "exclamationmark.octagon.fill",
                color: K9Hue.red.symbolColor,
                iconSize: 15,
                boxWidth: 18,
                lineHeight: 18
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(titleText)
                    .font(.k9(.body, weight: .bold))
                Text(errorText)
                    .font(.k9(.caption, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                K9FlowLayout(spacing: 8, lineSpacing: 6) {
                    Button {
                        Task { await store.rerunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Rerun"),
                            symbolName: "arrow.clockwise",
                            iconSize: 11,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(K9Hue.red.solidFillColor)
                    .controlSize(.small)
                    .disabled(!store.connectionState.isConnected || store.isPerformingAction)

                    if task.rexSessionId != nil {
                        Button {
                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                store.inspectorTab = .liveRex
                            }
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Inspect Live Output"),
                                symbolName: "terminal",
                                iconSize: 11,
                                weight: .medium
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemRed).opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemRed).opacity(0.28), lineWidth: 0.75)
        )
    }

    private func awaitingInputCallout(task: TaskRecord) -> some View {
        HStack(alignment: .top, spacing: 11) {
            K9LineAlignedIcon(
                symbolName: "exclamationmark.triangle.fill",
                color: K9Hue.amber.symbolColor,
                iconSize: 15,
                boxWidth: 18,
                lineHeight: 18
            )

            VStack(alignment: .leading, spacing: 5) {
                Text("Action Needed in Rex")
                    .font(.k9(.body, weight: .bold))
                Text(
                    nonEmpty(task.liveActivity)
                        ?? String(localized: "The active Rex session is paused waiting for interactive confirmation or folder trust.")
                )
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .textSelection(.enabled)

                K9FlowLayout(spacing: 8, lineSpacing: 6) {
                    if let label = nonEmpty(task.rexSessionLabel) {
                        K9MetaTag(text: "rex session: \(label)", symbolName: "terminal", monospaced: true)
                    }
                    Button {
                        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                            store.inspectorTab = .liveRex
                        }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Inspect Live Output"),
                            symbolName: "terminal",
                            iconSize: 11,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        store.openInRex(for: task)
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Open in Rex"),
                            symbolName: "arrow.up.right.square",
                            iconSize: 11,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(K9Hue.amber.solidFillColor)
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 4)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(0.13))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.35), lineWidth: 0.75)
        )
    }

    private func previewTagText(_ preview: WebPreview) -> String {
        let status: String = switch preview.status {
        case "running": String(localized: "Running")
        case "starting": String(localized: "Starting")
        case "failed": String(localized: "Errored")
        default: String(localized: "Stopped")
        }
        return ":\(String(preview.port)) · \(status)"
    }

    private func decisionCallout(task: TaskRecord, openQuestions: [String], reason: String?) -> some View {
        let engineLabel = K9HarnessMark.displayTitle(for: store.snapshot?.activeEngine)
        let isActionableIssue = !task.isPR && (task.kind == .issueFeature || task.kind == .issueBug)

        return HStack(alignment: .top, spacing: 11) {
            K9LineAlignedIcon(
                symbolName: "diamond.fill",
                color: K9Hue.purple.symbolColor,
                iconSize: K9IconSize.standard,
                boxWidth: 18,
                lineHeight: 18
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(task.isParkedForDecisionAfterRun ? String(localized: "Decide After the Run") : String(localized: "Maintainer Decision Needed"))
                    .font(.k9(.body, weight: .semibold))
                if let reason {
                    Text(K9MarkdownBlock.inline(reason))
                        .font(.k9(.body))
                        .lineSpacing(3)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 3)
                        .padding(.bottom, openQuestions.isEmpty ? 4 : 0)
                }
                if !openQuestions.isEmpty {
                    if reason != nil {
                        HStack(alignment: .center, spacing: 5) {
                            Image(systemName: "questionmark.circle")
                                .font(.k9Icon(10.5, weight: .semibold))
                                .frame(width: 14, height: 14, alignment: .center)
                            Text("Open Questions")
                                .font(.k9(.meta, weight: .semibold))
                        }
                        .foregroundStyle(K9TextColor.secondary)
                        .padding(.top, 6)
                    }
                    IssueBulletList(items: openQuestions, bulletColor: K9Hue.purple.symbolColor)
                        .padding(.top, 3)
                        .padding(.bottom, 4)
                }
                if isActionableIssue {
                    Text(
                        task.kind == .issueFeature
                            ? String(localized: "Dispatch \(engineLabel) in Rex directly to implement this feature and prepare a PR, evaluate it first, or put on hold.")
                            : String(localized: "Dispatch \(engineLabel) in Rex directly to fix this bug and prepare a PR, reproduce it first, or put on hold.")
                    )
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else if task.isParkedForDecisionAfterRun {
                    Text(
                        task.capturesScreenshots
                            ? String(localized: "K9 ran this PR. Review its screenshots and report, then approve to continue (verification and pushing K9's fixes follow your autonomy settings), hold it, or close it.")
                            : String(localized: "K9 ran this PR. Review its report, then approve to continue (verification and pushing K9's fixes follow your autonomy settings), hold it, or close it.")
                    )
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(
                        task.isIOSRepo
                            ? String(localized: "Approve to create an isolated worktree, lease an available simulator, and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives.")
                            : String(localized: "Approve to create an isolated worktree and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives.")
                    )
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                AskK9AgentButton(store: store, task: task)
                    .padding(.top, 6)
            }
            Spacer(minLength: 4)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(Color(nsColor: .systemPurple).opacity(colorScheme == .dark ? 0.11 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(Color(nsColor: .systemPurple).opacity(0.26), lineWidth: 0.5)
        )
    }

    private func nextStepCard(
        task: TaskRecord,
        group: K9TurnGroup,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState,
        replies: [DraftRecord]
    ) -> some View {
        let isYours = group.owner == .you
        let headline: String = {
            switch group {
            case .decideAfterRun, .approveRun, .issueDirection:
                return nonEmpty(task.decisionReason) ?? group.headline
            default:
                return group.headline
            }
        }()
        let nextTask = isYours ? store.nextWaitingItem(after: task.id)?.task : nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isYours ? K9Hue.amber.symbolColor : K9TextColor.tertiary)
                        .frame(width: 6, height: 6)
                    Text(group.owner.title)
                }
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(isYours ? K9Hue.amber.textColor : K9TextColor.secondary)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isYours ? K9Hue.amber.softFillColor : K9Surface.subtleFill(colorScheme))
                )
                Text(group.title)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
            }
            Text(K9MarkdownBlock.inline(headline))
                .font(.k9(.title, weight: .semibold))
                .foregroundStyle(Color.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !replies.isEmpty, group == .merge || group == .replies {
                pendingRepliesBlock(replies: replies, sendsWithMerge: group == .merge)
            }
            Rectangle()
                .fill(K9Surface.hairlineBorder(colorScheme))
                .frame(height: 0.5)
                .padding(.top, 2)
            HStack(alignment: .center, spacing: 10) {
                K9FlowLayout(spacing: 6, lineSpacing: 6) {
                    bottomPrimaryActions(
                        task: task,
                        artifacts: artifacts,
                        conflictState: conflictState
                    )
                }
                Spacer(minLength: 8)
                if let nextTask {
                    HStack(spacing: 5) {
                        Text("Then opens \(nextTask.displayNumber)")
                        Image(systemName: "arrow.right")
                            .font(.k9Icon(10, weight: .semibold))
                    }
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(String(localized: "After you act on this task, K9 opens the next one waiting on you."))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Next step"))
    }

    private func pendingRepliesBlock(replies: [DraftRecord], sendsWithMerge: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(replies.enumerated()), id: \.element.id) { index, draft in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(
                            sendsWithMerge
                                ? String(localized: "Comment that goes out with the merge")
                                : String(localized: "Reply to \(draft.targetLabel)")
                        )
                        .font(.k9(.caption, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !sendsWithMerge {
                            Button(String(localized: "Publish…")) {
                                onRequestPublishDraft(draft)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                        }
                        Button(String(localized: "Don't Send")) {
                            Task { await store.dismissDraft(draft.id) }
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .foregroundStyle(K9TextColor.secondary)
                        .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                    }
                    Text(draft.body)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                if index < replies.count - 1 {
                    Rectangle()
                        .fill(K9Surface.hairlineBorder(colorScheme))
                        .frame(height: 0.5)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func decisionAfterRunNote(task: TaskRecord, reason: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            K9LineAlignedIcon(
                symbolName: "diamond",
                color: K9Hue.purple.symbolColor,
                iconSize: K9IconSize.standard,
                boxWidth: 18,
                lineHeight: 18
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("Your Decision Follows the Run")
                    .font(.k9(.body, weight: .semibold))
                Text(K9MarkdownBlock.inline(reason))
                    .font(.k9(.body))
                    .lineSpacing(3)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(
                    task.capturesScreenshots
                        ? String(localized: "K9 runs this PR first. When the run finishes, it waits for you to review the report and screenshots before it continues.")
                        : String(localized: "K9 runs this PR first. When the run finishes, it waits for you to review the report before it continues.")
                )
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(Color(nsColor: .systemPurple).opacity(0.26), lineWidth: 0.5)
        )
    }

    private func relatedPRsCard(task: TaskRecord) -> some View {
        let blockingPRs = task.blockingRelatedPRs
        let hasBlocking = !blockingPRs.isEmpty
        let relatedPRs = task.sortedRelatedPRs
        let canShowDuplicateArchive = task.isFeatureEval
            && hasBlocking
            && task.status != .archived
            && task.evalStageEnum != .implementing

        return VStack(alignment: .leading, spacing: 10) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: hasBlocking ? "exclamationmark.triangle.fill" : "arrow.triangle.pull")
                        .font(.k9Icon(12.5, weight: .semibold))
                        .foregroundStyle(hasBlocking ? K9Hue.amber.symbolColor : K9TextColor.secondary)
                        .frame(width: 16, height: 16, alignment: .center)

                    Text(
                        hasBlocking
                            ? String(localized: "Existing PR Found · Check Before Implementing")
                            : String(localized: "Related Closed PRs")
                    )
                    .font(.k9(.body, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
            } trailing: {
                if task.isFeatureEval && hasBlocking {
                    Button {
                        onRequestRejectEvaluation(
                            RejectEvaluationContext(
                                task: task,
                                defaultReason: duplicateArchiveReason(for: task)
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Archive as Duplicate…"),
                            symbolName: "archivebox",
                            iconSize: 10.5,
                            textStyle: .meta,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(!canShowDuplicateArchive || store.isPerformingAction || !store.connectionState.isConnected)
                    .opacity(canShowDuplicateArchive ? 1 : 0)
                    .allowsHitTesting(canShowDuplicateArchive)
                    .accessibilityHidden(!canShowDuplicateArchive)
                }
            }
            .frame(minHeight: 24, alignment: .center)

            Text(
                hasBlocking
                    ? String(localized: "An open or merged PR already references this issue. Review it before implementing to avoid duplicate work.")
                    : String(localized: "Previously closed PRs referenced this issue.")
            )
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(relatedPRs) { pr in
                    RelatedPRRowView(
                        pr: pr,
                        isLocalPR: store.hasLocalPRTask(number: pr.number, repoKey: task.repoKey),
                        colorScheme: colorScheme,
                        onOpen: {
                            store.openRelatedPR(pr, for: task)
                        }
                    )
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    hasBlocking
                        ? Color(nsColor: .systemOrange).opacity(colorScheme == .dark ? 0.12 : 0.08)
                        : K9Surface.cardFill(colorScheme)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    hasBlocking
                        ? Color(nsColor: .systemOrange).opacity(0.32)
                        : K9Surface.hairlineBorder(colorScheme),
                    lineWidth: hasBlocking ? 0.75 : 0.5
                )
        )
        .animation(nil, value: task.status)
        .animation(nil, value: task.evalStage)
    }

    private func duplicateArchiveReason(for task: TaskRecord) -> String {
        let blocking = task.sortedRelatedPRs.filter(\.isBlocking)
        if blocking.count == 1, let first = blocking.first {
            return String(localized: "Already covered by PR #\(String(first.number))")
        }
        let refs = blocking.map { "#\(String($0.number))" }.joined(separator: ", ")
        return String(localized: "Already covered by PRs \(refs)")
    }

    private func featureEvaluationCard(task: TaskRecord, artifacts: TaskArtifacts) -> some View {
        let stage = task.evalStageEnum
        let isRunning = task.isRunningInRex || task.status == .queued || task.status == .triaging
        let isImplementing = stage == .implementing
        let isApproving = store.approvingEvaluationTaskId == task.id
        let isTesting = store.testingEvaluationTaskId == task.id
        let isBusy = isRunning || isImplementing || isApproving || isTesting || store.isPerformingAction || !store.connectionState.isConnected
        let canReject = !isApproving && !isTesting && !store.isPerformingAction && store.connectionState.isConnected
        let guidanceBinding = Binding<String>(
            get: { issueGuidanceByTaskId[task.id] ?? "" },
            set: { issueGuidanceByTaskId[task.id] = $0 }
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                K9SheetHeaderIcon(
                    symbolName: stage?.symbolName ?? "lightbulb.max.fill",
                    color: (stage?.tone ?? .purple).symbolColor,
                    size: 30
                )

                VStack(alignment: .leading, spacing: 3) {
                    K9FlowLayout(spacing: 6, lineSpacing: 4) {
                        Text(String(localized: "Feature Evaluation"))
                            .font(.k9(.body, weight: .bold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: true, vertical: false)
                        if let rec = task.evalRecommendationEnum {
                            K9StatusBadge(
                                text: rec.displayLabel,
                                tone: rec.tone,
                                symbolName: rec.symbolName
                            )
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        if task.evalTestedAt != nil {
                            K9StatusBadge(
                                text: String(localized: "Hands-on Tested"),
                                tone: .green,
                                symbolName: "checkmark.seal.fill"
                            )
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(minHeight: 20, alignment: .leading)

                    Text(evaluationStageSubtitle(task: task, isRunning: isRunning))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isRunning || isImplementing {
                evaluationProgressBlock(task: task, stage: stage, isRunning: isRunning)
            } else {
                handsOnTestBlock(task: task, isBusy: isBusy, isTesting: isTesting)
            }

            VStack(alignment: .leading, spacing: 8) {
                let approveLabel = task.repoGitHubSync
                    ? String(localized: "Approve & Create PR")
                    : String(localized: "Approve & Implement")
                TextField(
                    task.repoGitHubSync
                        ? String(localized: "Optional implementation guidance for Approve & Create PR...")
                        : String(localized: "Optional implementation guidance for Approve & Implement..."),
                    text: guidanceBinding
                )
                .textFieldStyle(.plain)
                .font(.k9(.caption))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
                )
                .opacity(isBusy ? 0.6 : 1.0)
                .disabled(isBusy)
                .onSubmit {
                    triggerApproveEvaluation(task: task)
                }

                K9FlowLayout(spacing: 8, lineSpacing: 6) {
                    Button {
                        triggerApproveEvaluation(task: task)
                    } label: {
                        ZStack {
                            K9ActionButtonLabel(
                                title: approveLabel,
                                symbolName: "checkmark.circle.fill",
                                iconSize: 11,
                                weight: .semibold
                            )
                            .hidden()
                            K9ActionButtonLabel(
                                title: String(localized: "Implementing..."),
                                symbolName: "hammer.fill",
                                iconSize: 11,
                                weight: .semibold
                            )
                            .hidden()
                            K9ActionButtonLabel(
                                title: isImplementing ? String(localized: "Implementing...") : approveLabel,
                                symbolName: isImplementing ? "hammer.fill" : "checkmark.circle.fill",
                                iconSize: 11,
                                weight: .semibold,
                                isLoading: isApproving || (isImplementing && isRunning)
                            )
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(K9Hue.green.solidFillColor.opacity(isBusy ? 0.45 : 1.0))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(K9PressableStyle())
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(isBusy)

                    Button(role: .destructive) {
                        onRequestRejectEvaluation(RejectEvaluationContext(task: task))
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Reject…"),
                            symbolName: "xmark.circle",
                            iconSize: 11,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.bordered)
                    .tint(K9Hue.red.solidFillColor)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(!canReject)

                    Button {
                        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                            store.inspectorTab = .agent
                        }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Discuss with Agent"),
                            symbolName: "ellipsis.bubble",
                            iconSize: 11,
                            weight: .medium
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemPurple).opacity(colorScheme == .dark ? 0.11 : 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemPurple).opacity(0.26), lineWidth: 0.75)
        )
        .animation(nil, value: task.status)
        .animation(nil, value: task.evalStage)
        .animation(nil, value: task.progressPercent)
    }

    private func evaluationProgressBlock(task: TaskRecord, stage: FeatureEvalStage?, isRunning: Bool) -> some View {
        let titleText: String = {
            switch stage {
            case .implementing:
                return task.repoGitHubSync
                    ? String(localized: "Implementing & Auto-PR In Progress")
                    : String(localized: "Implementing Locally")
            case .testing:
                return String(localized: "Manual Hands-on Testing In Progress")
            default:
                return String(localized: "Lightweight Read-Only Evaluation In Progress")
            }
        }()
        let stepText = nonEmpty(task.progressStep)
            ?? nonEmpty(task.liveActivity)
            ?? (task.status == .queued ? String(localized: "Waiting for an available worker slot...") : String(localized: "Working..."))

        return HStack(alignment: .center, spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.8)
                .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Text(titleText)
                        .font(.k9(.caption, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(String(task.clampedProgress))%")
                        .font(.k9(.meta, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .opacity(task.clampedProgress > 0 ? 1 : 0)
                }

                Text(stepText)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(8, geo.size.width * CGFloat(max(8, task.clampedProgress)) / 100.0))
                    }
                }
                .frame(height: 3.5)
                .opacity(isRunning ? 1 : 0.35)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .systemBlue).opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .systemBlue).opacity(0.24), lineWidth: 0.5)
        )
    }

    private func evaluationStageSubtitle(task: TaskRecord, isRunning: Bool) -> String {
        if task.evalStageEnum == .implementing {
            if let step = nonEmpty(task.progressStep), isRunning {
                return task.repoGitHubSync
                    ? String(localized: "Approved for implementation & auto-PR: \(step)")
                    : String(localized: "Approved for local implementation: \(step)")
            }
            return task.repoGitHubSync
                ? String(localized: "Approved for implementation. K9 will commit locally and create a GitHub PR automatically once complete.")
                : String(localized: "Approved for implementation. K9 will implement, verify, and commit locally so you can review and merge.")
        }
        if isRunning {
            if task.evalStageEnum == .testing {
                return String(localized: "Running manual hands-on test in an isolated worktree. No PR will be created until you approve.")
            }
            return String(localized: "Running lightweight read-only initial evaluation (no builds, tests, or simulator).")
        }
        return task.repoGitHubSync
            ? String(localized: "Review findings or chat with the Agent to refine scope. Approving dispatches implementation and creates a PR automatically; rejecting archives with your reason.")
            : String(localized: "Review findings or chat with the Agent to refine scope. Approving dispatches local implementation ready to merge; rejecting archives with your reason.")
    }

    private func handsOnTestBlock(task: TaskRecord, isBusy: Bool, isTesting: Bool) -> some View {
        let recommended = task.evalNeedsHandsOnTest && task.evalTestedAt == nil
        let testedAge = task.evalTestedAt.map { K9Formatter.formatAge($0) }
        let planText = nonEmpty(task.evalHandsOnTestPlan)

        return K9AdaptiveRow(alignment: .top, horizontalSpacing: 10, verticalSpacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                K9LineAlignedIcon(
                    symbolName: recommended ? "wrench.and.screwdriver.fill" : (testedAge != nil ? "checkmark.seal.fill" : "wrench.and.screwdriver"),
                    color: recommended ? K9Hue.amber.symbolColor : (testedAge != nil ? K9Hue.green.symbolColor : K9TextColor.secondary),
                    iconSize: 13,
                    boxWidth: 16,
                    lineHeight: 17
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        recommended
                            ? String(localized: "Hands-on Testing Recommended")
                            : (testedAge != nil
                                ? String(localized: "Hands-on Test Completed")
                                : String(localized: "Lightweight Read-Only Evaluation"))
                    )
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(.primary)

                    if let planText, recommended {
                        Text(planText)
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let testedAge {
                        Text(String(localized: "Last verified \(testedAge) ago. You can re-run hands-on testing if requirements changed."))
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(
                            task.isIOSRepo
                                ? String(localized: "Initial evaluation skips builds and Simulator. Trigger hands-on testing manually if you need deep verification.")
                                : String(localized: "Initial evaluation skips builds and runtime tests. Trigger hands-on testing manually if you need deep verification.")
                        )
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } trailing: {
            Button {
                Task { await store.testEvaluation(task) }
            } label: {
                ZStack {
                    K9ActionButtonLabel(
                        title: String(localized: "Re-run Hands-on Test"),
                        symbolName: "wrench.and.screwdriver",
                        iconSize: 10.5,
                        weight: .semibold
                    )
                    .hidden()
                    K9ActionButtonLabel(
                        title: String(localized: "Run Hands-on Test"),
                        symbolName: "wrench.and.screwdriver",
                        iconSize: 10.5,
                        weight: .semibold
                    )
                    .hidden()
                    K9ActionButtonLabel(
                        title: testedAge != nil ? String(localized: "Re-run Hands-on Test") : String(localized: "Run Hands-on Test"),
                        symbolName: "wrench.and.screwdriver",
                        iconSize: 10.5,
                        weight: .semibold,
                        isLoading: isTesting
                    )
                }
            }
            .buttonStyle(.bordered)
            .tint(recommended ? K9Hue.amber.solidFillColor : nil)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(isBusy)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    recommended
                        ? Color(nsColor: .systemOrange).opacity(0.11)
                        : (testedAge != nil ? Color(nsColor: .systemGreen).opacity(0.08) : K9Surface.subtleFill(colorScheme))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    recommended
                        ? Color(nsColor: .systemOrange).opacity(0.32)
                        : (testedAge != nil ? Color(nsColor: .systemGreen).opacity(0.25) : K9Surface.hairlineBorder(colorScheme)),
                    lineWidth: 0.5
                )
        )
    }

    private func issueResolutionCard(task: TaskRecord) -> some View {
        let isFeature = task.kind == .issueFeature
        let isImplementing = store.implementingTaskId == task.id
        let isDisabled = isImplementing || store.implementingTaskId != nil || store.isPerformingAction || !store.connectionState.isConnected
        let actionTitle = isFeature
            ? String(localized: "Implement & Prepare PR")
            : String(localized: "Fix & Prepare PR")
        let actionSymbol = isFeature ? "hammer.fill" : "wrench.and.screwdriver.fill"
        let guidanceBinding = Binding<String>(
            get: { issueGuidanceByTaskId[task.id] ?? "" },
            set: { issueGuidanceByTaskId[task.id] = $0 }
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                K9SheetHeaderIcon(
                    symbolName: actionSymbol,
                    color: K9Hue.green.symbolColor,
                    size: 30
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(actionTitle)
                        .font(.k9(.body, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(
                        task.isIOSRepo
                            ? String(localized: "Dispatch Rex on a fresh branch from \(task.baseRef) to implement, verify on Simulator, and commit locally. You review and confirm before creating a PR.")
                            : String(localized: "Dispatch Rex on a fresh branch from \(task.baseRef) to implement, verify, and commit locally. You review and confirm before creating a PR.")
                    )
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }

            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                TextField(
                    "Optional guidance (e.g. keep backward compatibility, preferred approach)...",
                    text: guidanceBinding
                )
                .textFieldStyle(.plain)
                .font(.k9(.caption))
                .padding(.horizontal, 10)
                .frame(minWidth: 160, maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
                )
                .disabled(isDisabled)
                .onSubmit {
                    triggerImplementIssue(task: task)
                }
            } trailing: {
                Button {
                    triggerImplementIssue(task: task)
                } label: {
                    K9ActionButtonLabel(
                        title: actionTitle,
                        symbolName: actionSymbol,
                        iconSize: 11,
                        weight: .semibold,
                        isLoading: isImplementing
                    )
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(K9Hue.green.solidFillColor.opacity(isDisabled ? 0.45 : 1.0))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(K9PressableStyle())
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isDisabled)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemGreen).opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemGreen).opacity(0.28), lineWidth: 0.75)
        )
    }

    private func trackingPRCallout(task: TaskRecord) -> some View {
        K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: "eye.fill",
                    color: K9Hue.blue.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Display-Only Tracking (Self-Authored PR)")
                        .font(.k9(.body, weight: .bold))
                    Text(
                        task.isIOSRepo
                            ? String(localized: "K9 syncs live CI and merge conflicts without automatically screening or running Rex. Click to hand off to K9 when you want simulator QA or fixes.")
                            : String(localized: "K9 syncs live CI and merge conflicts without automatically screening or running Rex. Click to hand off to K9 when you want QA or fixes.")
                    )
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            Button {
                Task { await store.approveAndRunTask(task.id) }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Run K9 QA"),
                    symbolName: "play.fill",
                    iconSize: 10.5,
                    weight: .semibold
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentColor)
            .controlSize(.regular)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(store.isPerformingAction || !store.connectionState.isConnected)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemBlue).opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemBlue).opacity(0.28), lineWidth: 0.75)
        )
    }

    private func readyForPRBanner(task: TaskRecord, artifacts: TaskArtifacts) -> some View {
        let branchLabel = nonEmpty(task.branchName) ?? (task.hasGitHubItem ? "k9/issue-\(String(task.number))" : "k9/\(task.baseTaskId)")
        let aheadCount = artifacts.diffSummary?.aheadCommits.count ?? 0
        let autoPrError = task.isFeatureEval && task.repoGitHubSync ? nonEmpty(task.lastError) : nil
        let showCreatePR = task.repoGitHubSync && isReadyForPR(task: task, artifacts: artifacts)
        let showMergeLocal = canMergeLocally(task: task, artifacts: artifacts)

        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: showCreatePR ? "arrow.up.doc.fill" : "arrow.triangle.merge",
                    color: K9Hue.green.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        showCreatePR
                            ? String(localized: "Fix Verified & Ready for PR")
                            : String(localized: "Changes Ready to Merge")
                    )
                    .font(.k9(.body, weight: .bold))
                    if let autoPrError {
                        Text(String(localized: "Auto-PR did not complete: \(autoPrError)"))
                            .font(.k9(.caption))
                            .foregroundStyle(K9Hue.red.textColor)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    K9FlowLayout(spacing: 6, lineSpacing: 4) {
                        K9MetaTag(text: branchLabel, symbolName: "arrow.branch", monospaced: true)
                        if let stat = artifacts.diffSummary?.statLabel {
                            K9MetaTag(text: stat, symbolName: "doc.badge.plus", monospaced: true)
                        }
                        if aheadCount > 0 {
                            K9MetaTag(
                                text: aheadCount == 1
                                    ? String(localized: "1 commit")
                                    : String(localized: "\(String(aheadCount)) commits"),
                                symbolName: "arrow.up",
                                hue: .purple
                            )
                        }
                    }
                }
            }
        } trailing: {
            K9FlowLayout(spacing: 6, lineSpacing: 6) {
                if showCreatePR && showMergeLocal {
                    Button {
                        onRequestMergeLocal(makeMergeLocalContext(task: task, artifacts: artifacts))
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Locally"),
                            symbolName: "arrow.triangle.merge",
                            iconSize: 11,
                            weight: .medium,
                            isLoading: store.mergingLocalTaskId == task.id
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.mergingLocalTaskId != nil || !store.connectionState.isConnected)
                }

                if showCreatePR {
                    Button {
                        onRequestCreatePR(makeCreatePRContext(task: task, artifacts: artifacts))
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Create PR"),
                            symbolName: "arrow.up.doc.fill",
                            iconSize: 11,
                            weight: .semibold,
                            isLoading: store.creatingPRTaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(K9Hue.green.solidFillColor)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.creatingPRTaskId != nil || !store.connectionState.isConnected)
                } else if showMergeLocal {
                    Button {
                        onRequestMergeLocal(makeMergeLocalContext(task: task, artifacts: artifacts))
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge into \(task.effectiveBaseBranch)"),
                            symbolName: "arrow.triangle.merge",
                            iconSize: 11,
                            weight: .semibold,
                            isLoading: store.mergingLocalTaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(K9Hue.green.solidFillColor)
                    .controlSize(.regular)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.mergingLocalTaskId != nil || !store.connectionState.isConnected)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemGreen).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemGreen).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func linkedPRBanner(task: TaskRecord, prNumber: Int) -> some View {
        let number = String(prNumber)
        let isStandaloneEvaluation = task.isFeatureEval && !task.hasGitHubItem
        return taskLinkBanner(
            hue: task.hasCompetingPR ? .amber : .blue,
            symbolName: "arrow.triangle.pull",
            title: task.hasCompetingPR
                ? (isStandaloneEvaluation
                    ? String(localized: "PR #\(number) also addresses this evaluation")
                    : String(localized: "PR #\(number) also addresses this issue"))
                : String(localized: "Handed off to PR #\(number)"),
            detail: task.hasCompetingPR
                ? (isStandaloneEvaluation
                    ? String(localized: "Autonomy is paused here. Keep one of them: archive this evaluation or close the PR.")
                    : String(localized: "Autonomy is paused here. Keep one of them: archive this issue or close the PR."))
                : (task.isLocal
                    ? String(localized: "Created PR #\(number) and handed off to PR queue")
                    : isStandaloneEvaluation
                    ? String(localized: "This evaluation continues in PR #\(number). If this PR closes without merging, this evaluation returns here.")
                    : String(localized: "This issue continues in PR #\(number). It returns here if the PR closes without merging.")),
            buttonTitle: String(localized: "Open PR #\(number)"),
            buttonSymbol: "arrow.triangle.pull"
        ) {
            store.openLinkedPR(for: task)
        }
    }

    private func linkedIssueBanner(issue: TaskRecord) -> some View {
        let number = String(issue.number)
        let hasIssueNumber = issue.hasGitHubItem
        let symbolName = issue.isIssue ? "exclamationmark.circle" : issue.kind.symbolName
        let title: String = issue.hasCompetingPR
            ? (hasIssueNumber
                ? String(localized: "K9 is also working on Issue #\(number)")
                : String(localized: "K9 is also working on \(issue.displayBadgeTag)"))
            : (hasIssueNumber
                ? String(localized: "Resolves Issue #\(number)")
                : issue.isLocal
                ? issue.displayBadgeTag
                : String(localized: "Implemented from Feature Evaluation"))
        return taskLinkBanner(
            hue: issue.hasCompetingPR ? .amber : .blue,
            symbolName: symbolName,
            title: title,
            detail: issue.hasCompetingPR
                ? (hasIssueNumber
                    ? String(localized: "Autonomy is paused on that issue. Keep one of them: archive the issue or close this PR.")
                    : String(localized: "Autonomy is paused on that evaluation. Keep one of them: archive the evaluation or close this PR."))
                : issue.title,
            buttonTitle: hasIssueNumber
                ? String(localized: "Open Issue #\(number)")
                : issue.isLocal
                ? String(localized: "View Task")
                : String(localized: "Open Evaluation"),
            buttonSymbol: symbolName
        ) {
            store.jumpToTaskDetail(issue)
        }
    }

    private func taskLinkBanner(
        hue: K9Hue,
        symbolName: String,
        title: String,
        detail: String,
        buttonTitle: String,
        buttonSymbol: String,
        action: @escaping () -> Void
    ) -> some View {
        K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: symbolName,
                    color: hue.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.k9(.body, weight: .bold))
                    Text(detail)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            Button(action: action) {
                K9ActionButtonLabel(
                    title: buttonTitle,
                    symbolName: buttonSymbol,
                    iconSize: 11,
                    weight: .semibold
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(hue.solidFillColor)
            .controlSize(.regular)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hue.baseColor.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(hue.baseColor.opacity(0.30), lineWidth: 0.75)
        )
    }

    private func inertRepoBanner(task: TaskRecord) -> some View {
        let message: String
        if let key = task.repoKey, !key.isEmpty {
            message = String(localized: "Repository \(key) is not configured. Add it back in Settings › Projects, or archive the task.")
        } else {
            message = String(localized: "This task has no repository assigned. Archive it.")
        }

        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: "shippingbox",
                    color: K9Hue.amber.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "No repository"))
                        .font(.k9(.body, weight: .bold))
                    Text(message)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            if task.status != .archived {
                Button {
                    Task { await store.archiveTask(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Archive"),
                        symbolName: "archivebox",
                        iconSize: 11.5,
                        weight: .semibold
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!store.connectionState.isConnected || store.isPerformingAction)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.3), lineWidth: 0.6)
        )
    }

    private func physicalDeviceBanner(task: TaskRecord, hasWorktree: Bool) -> some View {
        let isInstalling = store.installingTaskId == task.id
        let installCommand = task.repoDeviceInstallCommand

        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: "iphone.gen3.radiowaves.left.and.right",
                    color: K9Hue.amber.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Physical Device Verification Recommended")
                        .font(.k9(.body, weight: .bold))
                    Text("Simulator verification completed, but hardware-dependent behavior should be verified on a real iPhone.")
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if installCommand.isEmpty {
                        Text("To install from K9, set a device install command for this repository in Settings › Projects.")
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } trailing: {
            if !installCommand.isEmpty {
                Button {
                    Task { await store.installOnDevice(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Install on iPhone"),
                        symbolName: "iphone.and.arrow.forward",
                        iconSize: 11.5,
                        weight: .semibold,
                        isLoading: isInstalling
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!hasWorktree || !store.connectionState.isConnected || store.isPerformingAction)
                .help(
                    hasWorktree
                        ? String(localized: "Run \(installCommand) in this task's worktree to deploy to a connected iPhone")
                        : String(localized: "Worktree not available on disk")
                )
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.3), lineWidth: 0.6)
        )
    }

    private func draftCard(draft: DraftRecord, task: TaskRecord?, highlighted: Bool) -> some View {
        DraftReviewCard(
            store: store,
            draft: draft,
            highlighted: highlighted,
            onRequestPublishDraft: onRequestPublishDraft
        )
        .id(draft.id)
    }

    private func fixesAppliedCard(taskId: String, fixes: [String]) -> some View {
        let isExpanded = fixesExpandedByTaskId[taskId] ?? false

        return K9CollapsibleSectionCard(
            title: String(localized: "Agent Fixes Applied"),
            symbolName: "wrench.and.screwdriver",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                fixesExpandedByTaskId[taskId] = !isExpanded
            }
        ) {
            K9StatusBadge(
                text: fixes.count == 1
                    ? String(localized: "1 fix")
                    : String(localized: "\(String(fixes.count)) fixes"),
                tone: .purple
            )
        } content: {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(fixes.enumerated()), id: \.offset) { idx, fix in
                    HStack(alignment: .top, spacing: 9) {
                        Text(String(idx + 1))
                            .font(.k9(.micro, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(K9Hue.purple.textColor)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(K9Hue.purple.baseColor.opacity(0.15)))
                        Text(fix)
                            .font(.k9(.caption))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(13)
        }
    }

    private func staleCommitBadge(_ staleHead: String) -> some View {
        K9StatusBadge(
            text: staleHead.isEmpty
                ? String(localized: "Earlier Commit")
                : String(localized: "Based on Earlier Commit \(staleHead)"),
            tone: .gray,
            symbolName: "clock.arrow.circlepath"
        )
        .help(String(localized: "This analysis describes an earlier commit. The PR has changed since then; the Decision Briefing describes the current commit."))
    }

    private func checksChecklistCard(
        task: TaskRecord,
        checks: [RunCheckItem],
        screenshotChecks: [RunCheckItem],
        screenshots: [TaskScreenshot],
        simulatorName: String?,
        pairs: [TaskScreenshotPair]
    ) -> some View {
        let lightboxChecks = screenshotChecks.isEmpty ? checks : screenshotChecks
        let passedCount = checks.filter(\.passed).count
        let failedCount = checks.count - passedCount
        let isExpanded = checksExpandedByTaskId[task.id] ?? false
        let staleHead = task.decisionBriefing?.staleHead

        return K9CollapsibleSectionCard(
            title: String(localized: "Verification Checks"),
            symbolName: "checkmark.seal",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                checksExpandedByTaskId[task.id] = !isExpanded
            }
        ) {
            HStack(alignment: .center, spacing: 6) {
                if let staleHead {
                    staleCommitBadge(staleHead)
                }
                if failedCount > 0 {
                    K9StatusBadge(
                        text: String(localized: "\(String(passedCount)) / \(String(checks.count)) passed · \(String(failedCount)) failed"),
                        tone: staleHead == nil ? .amber : .gray
                    )
                } else {
                    K9StatusBadge(
                        text: String(localized: "\(String(passedCount)) / \(String(checks.count)) passed"),
                        tone: staleHead == nil ? .green : .gray
                    )
                }
            }
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(checks.enumerated()), id: \.element.id) { idx, check in
                    HStack(alignment: .top, spacing: 10) {
                        K9LineAlignedIcon(
                            symbolName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill",
                            color: check.passed ? K9Hue.green.symbolColor : K9Hue.red.symbolColor,
                            iconSize: 14,
                            boxWidth: 16,
                            lineHeight: 17
                        )

                        VStack(alignment: .leading, spacing: 3) {
                            Text(check.name)
                                .font(.k9(.caption, weight: .semibold))
                                .foregroundStyle(.primary)
                            if let notes = nonEmpty(check.notes) {
                                Text(notes)
                                    .font(.k9(.caption))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Spacer(minLength: 8)

                        if let shotIndex = screenshotIndex(for: check, screenshotChecks: screenshotChecks, screenshots: screenshots) {
                            Button {
                                onOpenLightbox(
                                    ScreenshotLightboxContext(
                                        task: task,
                                        screenshots: screenshots,
                                        checks: lightboxChecks,
                                        simulatorName: simulatorName,
                                        initialIndex: shotIndex,
                                        pairs: pairs,
                                        allowsChat: allowsAgentChat(task)
                                    )
                                )
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "Shot"),
                                    symbolName: "photo",
                                    iconSize: 10.5,
                                    textStyle: .meta
                                )
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)

                    if idx < checks.count - 1 {
                        Divider()
                            .padding(.leading, 37)
                    }
                }
            }
        }
    }

    private func screenshotIndex(
        for check: RunCheckItem,
        screenshotChecks: [RunCheckItem],
        screenshots: [TaskScreenshot]
    ) -> Int? {
        guard let reference = nonEmpty(check.screenshot) else { return nil }
        let basename = URL(fileURLWithPath: reference).lastPathComponent
        let resolved = screenshotChecks.first { candidate in
            guard candidate.name == check.name, let path = nonEmpty(candidate.screenshot) else { return false }
            return URL(fileURLWithPath: path).lastPathComponent == basename
        }
        if let path = resolved?.screenshot, let index = screenshots.index(matchingReference: path) {
            return index
        }
        return screenshots.index(matchingReference: reference)
    }

    private func detailsMarkdownCard(taskId: String, markdown: String) -> some View {
        let isExpanded = detailsExpandedByTaskId[taskId] ?? false

        return K9CollapsibleSectionCard(
            title: String(localized: "Detailed Verification Notes"),
            symbolName: "doc.plaintext",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                detailsExpandedByTaskId[taskId] = !isExpanded
            }
        ) {
            EmptyView()
        } content: {
            Text(markdown)
                .font(.k9(.caption))
                .foregroundStyle(.primary)
                .lineSpacing(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
        }
    }

    private func bottomActionBar(
        task: TaskRecord,
        artifacts: TaskArtifacts,
        hasWorktree: Bool,
        conflictState: MergeConflictState,
        includesPrimary: Bool
    ) -> some View {
        let hasReport: Bool = {
            if artifacts.hasReport {
                return true
            }
            if let path = nonEmpty(task.reportPath) {
                return FileManager.default.fileExists(atPath: path)
            }
            return false
        }()
        let canOpenRex = task.canOpenInRex || hasWorktree
        let hasLiveRexTab = task.rexSessionId != nil

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 6) {
                bottomUtilityButtons(
                    task: task,
                    hasReport: hasReport,
                    hasWorktree: hasWorktree,
                    canOpenRex: canOpenRex,
                    hasLiveRexTab: hasLiveRexTab
                )
                Spacer(minLength: 6)
                if includesPrimary {
                    bottomPrimaryActions(
                        task: task,
                        artifacts: artifacts,
                        conflictState: conflictState
                    )
                }
            }
            HStack(alignment: .center, spacing: 6) {
                bottomUtilityMenu(
                    task: task,
                    hasReport: hasReport,
                    hasWorktree: hasWorktree,
                    canOpenRex: canOpenRex
                )
                Spacer(minLength: 6)
                if includesPrimary {
                    bottomPrimaryActions(
                        task: task,
                        artifacts: artifacts,
                        conflictState: conflictState
                    )
                }
            }
            K9FlowLayout(spacing: 6, lineSpacing: 6) {
                bottomUtilityMenu(
                    task: task,
                    hasReport: hasReport,
                    hasWorktree: hasWorktree,
                    canOpenRex: canOpenRex
                )
                if includesPrimary {
                    bottomPrimaryActions(
                        task: task,
                        artifacts: artifacts,
                        conflictState: conflictState
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, horizontalContentPadding)
        .padding(.vertical, 9)
        .frame(minHeight: 50)
        .background(K9Surface.canvasBackground(colorScheme))
        .animation(nil, value: task.status)
        .animation(nil, value: task.evalStage)
    }

    @ViewBuilder
    private func bottomUtilityButtons(
        task: TaskRecord,
        hasReport: Bool,
        hasWorktree: Bool,
        canOpenRex: Bool,
        hasLiveRexTab: Bool
    ) -> some View {
            Button {
                store.openHTMLReport(for: task)
            } label: {
                K9ActionButtonLabel(title: String(localized: "Report"), symbolName: "doc.text.magnifyingglass")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(!hasReport)
            .help(String(localized: "Open HTML Report"))

            if task.hasGitHubItem {
                Button {
                    store.openGitHubURL(for: task)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "GitHub"), symbolName: "safari")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .help(String(localized: "Open on GitHub"))
            }

            Button {
                store.revealWorktreeInFinder(for: task)
            } label: {
                K9ActionButtonLabel(title: String(localized: "Worktree"), symbolName: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(!hasWorktree)
            .help(String(localized: "Reveal Worktree in Finder"))

            if canOpenRex || task.isFeatureEval {
                Button {
                    store.openInRex(for: task)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rex"), symbolName: "terminal")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!canOpenRex)
                .help(
                    canOpenRex
                        ? (hasLiveRexTab
                            ? String(localized: "Focus \(task.rexDisplayTabLabel) tab in Rex (k9 session)")
                            : String(localized: "Open \(task.rexDisplayTabLabel) tab in Rex (k9 session)"))
                        : String(localized: "No active Rex session or worktree yet")
                )
            }

            if task.isPR || task.isIssue || task.isFeatureEval || task.isLocal {
                Button {
                    store.openInWorkbench(task)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "K9 Agent"), symbolName: "sparkles")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .help(String(localized: "Open a new K9 Agent conversation with this task attached"))
            }

            if task.status != .archived && task.status != .onHold && task.status != .needsDecision && !task.isFeatureEval {
                Button {
                    Task { await store.holdTask(task) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Hold"), symbolName: "pause.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                .help(String(localized: "Put on hold (auto-wakes on new reply or commit)"))
            }

            if task.status != .archived && !task.isFeatureEval {
                Button {
                    Task { await store.archiveTask(task) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Archive"), symbolName: "archivebox")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                .help(String(localized: "Archive locally and clean up worktree & Rex tab (leaves GitHub item open)"))
            }
    }

    private func bottomUtilityMenu(
        task: TaskRecord,
        hasReport: Bool,
        hasWorktree: Bool,
        canOpenRex: Bool
    ) -> some View {
        Menu {
            Button {
                store.openHTMLReport(for: task)
            } label: {
                Label(String(localized: "Report"), systemImage: "doc.text.magnifyingglass")
            }
            .disabled(!hasReport)

            if task.hasGitHubItem {
                Button {
                    store.openGitHubURL(for: task)
                } label: {
                    Label(String(localized: "GitHub"), systemImage: "safari")
                }
            }

            Button {
                store.revealWorktreeInFinder(for: task)
            } label: {
                Label(String(localized: "Worktree"), systemImage: "folder")
            }
            .disabled(!hasWorktree)

            if canOpenRex || task.isFeatureEval {
                Button {
                    store.openInRex(for: task)
                } label: {
                    Label(String(localized: "Rex"), systemImage: "terminal")
                }
                .disabled(!canOpenRex)
            }

            if task.isPR || task.isIssue || task.isFeatureEval || task.isLocal {
                Button {
                    store.openInWorkbench(task)
                } label: {
                    Label(String(localized: "K9 Agent"), systemImage: "sparkles")
                }
            }

            if (task.status != .archived && task.status != .onHold && task.status != .needsDecision)
                || (task.status != .archived && !task.isFeatureEval)
            {
                Divider()
            }

            if task.status != .archived && task.status != .onHold && task.status != .needsDecision {
                Button {
                    Task { await store.holdTask(task) }
                } label: {
                    Label(String(localized: "Hold"), systemImage: "pause.circle")
                }
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }

            if task.status != .archived && !task.isFeatureEval {
                Button {
                    Task { await store.archiveTask(task) }
                } label: {
                    Label(String(localized: "Archive"), systemImage: "archivebox")
                }
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }
        } label: {
            K9ActionButtonLabel(
                title: String(localized: "Actions"),
                symbolName: "ellipsis.circle"
            )
        }
        .menuStyle(.borderedButton)
        .controlSize(.regular)
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func bottomPrimaryActions(
        task: TaskRecord,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState
    ) -> some View {
            if task.status == .archived {
                Button {
                    Task { await store.unarchiveTask(task) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Restore"), symbolName: "arrow.uturn.backward.circle")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.status == .onHold {
                Button {
                    Task { await store.unholdTask(task) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Resume Processing"), symbolName: "play.circle")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button {
                    Task { await store.approveAndRunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Run in Rex"),
                        symbolName: "play.fill",
                        iconSize: 10.5,
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.isFeatureEval && !isReadyForPR(task: task, artifacts: artifacts) {
                let isPendingEvalRun = task.isRunningInRex || task.status == .queued || task.status == .triaging || task.evalStageEnum == .implementing
                if task.status == .failed || task.status == .stalled {
                    Button {
                        Task { await store.rerunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }

                Button {
                    Task { await store.holdTask(task, reason: String(localized: "Deferred by the maintainer")) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Defer for Later"), symbolName: "tray.and.arrow.down")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isPendingEvalRun || store.isPerformingAction || !store.connectionState.isConnected)
                .help(
                    task.hasGitHubItem
                        ? String(localized: "Move it out of Needs You; a new comment on the issue brings it back")
                        : String(localized: "Move it out of Needs You until you resume it")
                )

                Button(role: .destructive) {
                    onRequestRejectEvaluation(RejectEvaluationContext(task: task))
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Reject…"), symbolName: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button {
                    Task { await store.testEvaluation(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Hands-on Test"),
                        symbolName: "wrench.and.screwdriver",
                        isLoading: store.testingEvaluationTaskId == task.id
                    )
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isPendingEvalRun || store.isPerformingAction || store.testingEvaluationTaskId != nil || !store.connectionState.isConnected)

                let approveLabel = task.repoGitHubSync
                    ? String(localized: "Approve & Create PR")
                    : String(localized: "Approve & Implement")
                if task.isRunningInRex {
                    Button(role: .destructive) {
                        Task { await store.killTask(task.id) }
                    } label: {
                        ZStack {
                            K9ActionButtonLabel(
                                title: approveLabel,
                                symbolName: "checkmark.circle.fill",
                                iconSize: 10.5,
                                weight: .semibold
                            )
                            .hidden()
                            K9ActionButtonLabel(title: String(localized: "Stop Rex"), symbolName: "stop.fill", weight: .semibold)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                } else {
                    Button {
                        triggerApproveEvaluation(task: task)
                    } label: {
                        ZStack {
                            K9ActionButtonLabel(title: String(localized: "Stop Rex"), symbolName: "stop.fill", weight: .semibold)
                                .hidden()
                            K9ActionButtonLabel(
                                title: approveLabel,
                                symbolName: "checkmark.circle.fill",
                                iconSize: 10.5,
                                weight: .semibold,
                                isLoading: store.approvingEvaluationTaskId == task.id
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(isPendingEvalRun || store.isPerformingAction || store.approvingEvaluationTaskId != nil || !store.connectionState.isConnected)
                }
            } else if task.isRunningInRex {
                Button(role: .destructive) {
                    Task { await store.killTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Stop Rex"), symbolName: "stop.fill", weight: .semibold)
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.status == .needsDecision {
                if !task.isPR && (task.kind == .issueFeature || task.kind == .issueBug) {
                    Button {
                        Task { await store.holdTask(task) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Hold"), symbolName: "pause.circle")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.implementingTaskId != nil || !store.connectionState.isConnected)

                    Button {
                        Task { await store.approveAndRunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(
                            title: task.kind == .issueFeature ? String(localized: "Evaluate") : String(localized: "Reproduce"),
                            symbolName: "play.fill",
                            iconSize: 10.5
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.implementingTaskId != nil || !store.connectionState.isConnected)

                    Button {
                        Task { await store.implementIssue(task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: task.kind == .issueFeature
                                ? String(localized: "Implement & Prepare PR")
                                : String(localized: "Fix & Prepare PR"),
                            symbolName: task.kind == .issueFeature ? "hammer.fill" : "wrench.and.screwdriver.fill",
                            iconSize: 10.5,
                            weight: .semibold,
                            isLoading: store.implementingTaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.implementingTaskId != nil || !store.connectionState.isConnected)
                } else {
                    if task.isParkedForDecisionAfterRun && task.hasGitHubItem {
                        Button(role: .destructive) {
                            onRequestCloseTask(CloseTaskContext(task: task, defaultComment: ""))
                        } label: {
                            K9ActionButtonLabel(title: String(localized: "Close PR"), symbolName: "xmark.octagon")
                        }
                        .buttonStyle(.bordered)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                    }

                    Button {
                        Task { await store.holdTask(task) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Hold"), symbolName: "pause.circle")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        if task.isParkedForDecisionAfterRun {
                            Task { await store.approveTaskAfterRun(task.id) }
                        } else {
                            Task { await store.approveAndRunTask(task.id) }
                        }
                    } label: {
                        K9ActionButtonLabel(
                            title: task.isParkedForDecisionAfterRun ? String(localized: "Approve") : String(localized: "Approve → Rex"),
                            symbolName: task.isParkedForDecisionAfterRun ? "checkmark.circle.fill" : "play.fill",
                            iconSize: 10.5,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
            } else if !task.repoGitHubSync && canMergeLocally(task: task, artifacts: artifacts) {
                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button {
                    onRequestMergeLocal(makeMergeLocalContext(task: task, artifacts: artifacts))
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Merge into \(task.effectiveBaseBranch)"),
                        symbolName: "arrow.triangle.merge",
                        weight: .semibold,
                        isLoading: store.mergingLocalTaskId == task.id
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || store.mergingLocalTaskId != nil || !store.connectionState.isConnected)
            } else if task.repoGitHubSync && isReadyForPR(task: task, artifacts: artifacts) {
                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                if canMergeLocally(task: task, artifacts: artifacts) {
                    Button {
                        onRequestMergeLocal(makeMergeLocalContext(task: task, artifacts: artifacts))
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Locally"),
                            symbolName: "arrow.triangle.merge",
                            isLoading: store.mergingLocalTaskId == task.id
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.mergingLocalTaskId != nil || !store.connectionState.isConnected)
                }

                Button {
                    onRequestCreatePR(makeCreatePRContext(task: task, artifacts: artifacts))
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Create PR"),
                        symbolName: "arrow.up.doc.fill",
                        weight: .semibold,
                        isLoading: store.creatingPRTaskId == task.id
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || store.creatingPRTaskId != nil || !store.connectionState.isConnected)
            } else if !task.isPR && task.hasGitHubItem && (task.status == .reproduced || task.status == .needsReview) {
                Button {
                    onRequestCloseTask(makeCloseTaskContext(task: task, artifacts: artifacts))
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Close Issue"), symbolName: "xmark.octagon")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.status == .closeRecommended && task.hasGitHubItem {
                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button(role: .destructive) {
                    onRequestCloseTask(makeCloseTaskContext(task: task, artifacts: artifacts))
                } label: {
                    K9ActionButtonLabel(
                        title: task.isPR ? String(localized: "Close PR") : String(localized: "Close Issue"),
                        symbolName: "xmark.octagon.fill",
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.isPR && task.isCIFixLoopActive {
                Button {
                    Task { await store.cancelFixCILoop(for: task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Stop Auto-Fix"),
                        symbolName: "xmark.circle"
                    )
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                if conflictState != .conflicting {
                    Button {
                        onRequestMergePR(
                            MergePRContext(
                                task: task,
                                decisionCard: artifacts.decisionCard,
                                diffSummary: artifacts.diffSummary,
                                pushFixes: artifacts.diffSummary?.hasAheadCommits == true,
                                defaultWaitForCI: true
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge PR"),
                            symbolName: "arrow.triangle.merge"
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
            } else if task.isPR && conflictState == .conflicting {
                if task.isAutoMergeArmed {
                    Button {
                        Task { await store.cancelAutoMerge(task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Cancel Auto-Merge"),
                            symbolName: "xmark.circle"
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }

                Button {
                    Task { await store.fixCI(for: task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Resolve Conflicts"),
                        symbolName: "arrow.triangle.branch",
                        weight: .semibold,
                        isLoading: store.fixingCITaskId == task.id
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)
            } else if task.isPR && task.isAutoMergeArmed {
                Button {
                    Task { await store.cancelAutoMerge(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Cancel Auto-Merge"),
                        symbolName: "xmark.circle"
                    )
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                if task.ciStatus == .failing {
                    Button {
                        Task { await store.fixCI(for: task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Fix CI"),
                            symbolName: "wrench.and.screwdriver.fill",
                            iconSize: 10.5,
                            weight: .semibold,
                            isLoading: store.fixingCITaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)

                    Button {
                        onRequestMergePR(
                            MergePRContext(
                                task: task,
                                decisionCard: artifacts.decisionCard,
                                diffSummary: artifacts.diffSummary,
                                pushFixes: artifacts.diffSummary?.hasAheadCommits == true,
                                defaultWaitForCI: false
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Now"),
                            symbolName: "arrow.triangle.merge"
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                } else {
                    Button {
                        onRequestMergePR(
                            MergePRContext(
                                task: task,
                                decisionCard: artifacts.decisionCard,
                                diffSummary: artifacts.diffSummary,
                                pushFixes: artifacts.diffSummary?.hasAheadCommits == true,
                                defaultWaitForCI: false
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Now"),
                            symbolName: "arrow.triangle.merge",
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
            } else if task.isPR && task.status == .tracking {
                Button {
                    Task { await store.approveAndRunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Run K9 QA"),
                        symbolName: "play.fill",
                        iconSize: 10.5
                    )
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                if task.ciStatus == .failing {
                    Button {
                        Task { await store.fixCI(for: task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Fix CI"),
                            symbolName: "wrench.and.screwdriver.fill",
                            iconSize: 10.5,
                            weight: .semibold,
                            isLoading: store.fixingCITaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)

                    Button {
                        onRequestMergePR(
                            MergePRContext(
                                task: task,
                                decisionCard: nil,
                                diffSummary: artifacts.diffSummary,
                                pushFixes: false
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge PR"),
                            symbolName: "arrow.triangle.merge"
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                } else {
                    Button {
                        onRequestMergePR(
                            MergePRContext(
                                task: task,
                                decisionCard: nil,
                                diffSummary: artifacts.diffSummary,
                                pushFixes: false
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge PR"),
                            symbolName: "arrow.triangle.merge",
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
            } else if task.isPR && (task.status == .readyToMerge || task.status == .tookOverAndFixed || task.status == .needsDevice) {
                let shouldPushFixes = artifacts.diffSummary?.hasAheadCommits == true
                    || conflictState == .resolvedLocally

                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                if task.ciStatus == .failing {
                    Button {
                        Task { await store.fixCI(for: task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Fix CI"),
                            symbolName: "wrench.and.screwdriver.fill",
                            iconSize: 10.5,
                            weight: .semibold,
                            isLoading: store.fixingCITaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)

                    Button {
                        onRequestMergePR(
                            MergePRContext(
                                task: task,
                                decisionCard: artifacts.decisionCard,
                                diffSummary: artifacts.diffSummary,
                                pushFixes: shouldPushFixes
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: shouldPushFixes ? String(localized: "Push & Merge") : String(localized: "Merge PR"),
                            symbolName: shouldPushFixes ? "arrow.up.circle.fill" : "arrow.triangle.merge"
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                } else {
                    Button {
                        onRequestMergePR(
                            MergePRContext(
                                task: task,
                                decisionCard: artifacts.decisionCard,
                                diffSummary: artifacts.diffSummary,
                                pushFixes: shouldPushFixes
                            )
                        )
                    } label: {
                        K9ActionButtonLabel(
                            title: shouldPushFixes ? String(localized: "Push & Merge") : String(localized: "Merge PR"),
                            symbolName: shouldPushFixes ? "arrow.up.circle.fill" : "arrow.triangle.merge",
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
            } else if !task.isPR && task.hasGitHubItem && (task.status == .needsInfo || task.status == .failed) {
                Button {
                    onRequestCloseTask(makeCloseTaskContext(task: task, artifacts: artifacts))
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Close Issue"), symbolName: "xmark.octagon")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                if task.status == .failed && (task.kind == .issueBug || task.kind == .issueFeature) {
                    Button {
                        Task { await store.rerunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        triggerImplementIssue(task: task)
                    } label: {
                        K9ActionButtonLabel(
                            title: task.kind == .issueFeature
                                ? String(localized: "Implement & Prepare PR")
                                : String(localized: "Fix & Prepare PR"),
                            symbolName: task.kind == .issueFeature ? "hammer.fill" : "wrench.and.screwdriver.fill",
                            iconSize: 10.5,
                            weight: .semibold,
                            isLoading: store.implementingTaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.implementingTaskId != nil || !store.connectionState.isConnected)
                } else if canMergeLocally(task: task, artifacts: artifacts) {
                    Button {
                        Task { await store.rerunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        onRequestMergeLocal(makeMergeLocalContext(task: task, artifacts: artifacts))
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Locally"),
                            symbolName: "arrow.triangle.merge",
                            isLoading: store.mergingLocalTaskId == task.id
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.mergingLocalTaskId != nil || !store.connectionState.isConnected)
                } else {
                    Button {
                        Task { await store.rerunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise", weight: .semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
            } else {
                if task.isPR && task.ciStatus == .failing {
                    Button {
                        Task { await store.rerunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        Task { await store.fixCI(for: task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Fix CI"),
                            symbolName: "wrench.and.screwdriver.fill",
                            iconSize: 10.5,
                            weight: .semibold,
                            isLoading: store.fixingCITaskId == task.id
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.fixingCITaskId != nil || !store.connectionState.isConnected)
                } else if canMergeLocally(task: task, artifacts: artifacts) {
                    Button {
                        Task { await store.rerunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        onRequestMergeLocal(makeMergeLocalContext(task: task, artifacts: artifacts))
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Locally"),
                            symbolName: "arrow.triangle.merge",
                            isLoading: store.mergingLocalTaskId == task.id
                        )
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.mergingLocalTaskId != nil || !store.connectionState.isConnected)
                } else {
                    Button {
                        Task { await store.rerunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise", weight: .semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
            }
    }

    private var emptyInspector: some View {
        VStack(spacing: 10) {
            Image(systemName: "sidebar.right")
                .font(.k9Icon(32, weight: .ultraLight))
                .foregroundStyle(K9TextColor.tertiary)
            Text("Select a Task or Draft")
                .font(.k9(.headline, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
            Text("Choose an item from the list to inspect verification checks, simulator screenshots, and live Rex activity.")
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shortRepoName: String {
        guard let repo = store.snapshot?.repo, !repo.isEmpty else { return "K9" }
        return repo.split(separator: "/").last.map(String.init) ?? repo
    }

    private func worktreeExists(for task: TaskRecord) -> Bool {
        guard let path = nonEmpty(task.worktreePath) else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    private func mergedFixes(task: TaskRecord, runResult: RunResult?) -> [String] {
        if let resultFixes = runResult?.fixesAppliedByAgent, !resultFixes.isEmpty {
            return resultFixes
        }
        return task.fixes
    }

    private func mergedChangedFiles(card: DecisionCard, diffSummary: WorktreeDiffSummary?) -> [String] {
        if let files = diffSummary?.files, !files.isEmpty {
            return files
        }
        return card.filesChanged
    }

    private func mergedDrafts(taskId: String, focusedDraft: DraftRecord?) -> [DraftRecord] {
        var list = store.drafts(for: taskId)
        if let focusedDraft, !list.contains(where: { $0.id == focusedDraft.id }) {
            list.insert(focusedDraft, at: 0)
        }
        return list
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func isReadyForPR(task: TaskRecord, artifacts: TaskArtifacts) -> Bool {
        !task.isPR
            && (task.status == .fixReadyForPr
                || (task.status == .needsDevice && artifacts.diffSummary?.hasAheadCommits == true))
    }

    private func canMergeLocally(task: TaskRecord, artifacts: TaskArtifacts) -> Bool {
        guard !task.isPR,
              task.status != .archived,
              !task.isRunningInRex,
              worktreeExists(for: task)
        else {
            return false
        }
        return artifacts.diffSummary?.hasAheadCommits == true
            || task.status == .fixReadyForPr
            || task.status == .readyToMerge
    }

    private func makeMergeLocalContext(task: TaskRecord, artifacts: TaskArtifacts) -> MergeLocalContext {
        let defaultMessage = nonEmpty(artifacts.runResult?.prTitle) ?? task.title
        let branchName = nonEmpty(task.branchName) ?? (task.hasGitHubItem ? "k9/issue-\(String(task.number))" : "k9/\(task.baseTaskId)")
        return MergeLocalContext(
            task: task,
            decisionCard: artifacts.decisionCard,
            diffSummary: artifacts.diffSummary,
            defaultMessage: defaultMessage,
            branchName: branchName
        )
    }

    private func makeCreatePRContext(task: TaskRecord, artifacts: TaskArtifacts) -> CreatePRContext {
        let defaultTitle = nonEmpty(artifacts.runResult?.prTitle) ?? task.title
        let fallbackDetail = nonEmpty(artifacts.decisionCard?.solutionSummary)
            ?? nonEmpty(task.summary)
            ?? ""
        let defaultBody: String = {
            if let explicit = nonEmpty(artifacts.runResult?.prBody) {
                return explicit
            }
            if task.hasGitHubItem {
                return fallbackDetail.isEmpty
                    ? "Closes #\(String(task.number))"
                    : "Closes #\(String(task.number))\n\n\(fallbackDetail)"
            }
            return fallbackDetail
        }()
        let branchName = nonEmpty(task.branchName) ?? (task.hasGitHubItem ? "k9/issue-\(String(task.number))" : "k9/\(task.baseTaskId)")
        return CreatePRContext(
            task: task,
            decisionCard: artifacts.decisionCard,
            diffSummary: artifacts.diffSummary,
            defaultTitle: defaultTitle,
            defaultBody: defaultBody,
            branchName: branchName
        )
    }

    private func makeCloseTaskContext(task: TaskRecord, artifacts: TaskArtifacts) -> CloseTaskContext {
        CloseTaskContext(
            task: task,
            defaultComment: nonEmpty(artifacts.runResult?.draftGithubComment)
                ?? nonEmpty(task.summary)
                ?? ""
        )
    }

    private func triggerImplementIssue(task: TaskRecord) {
        guard store.implementingTaskId == nil, !store.isPerformingAction, store.connectionState.isConnected else {
            return
        }
        let guidance = nonEmpty(issueGuidanceByTaskId[task.id])
        Task {
            let ok = await store.implementIssue(task, guidance: guidance)
            if ok {
                issueGuidanceByTaskId[task.id] = ""
            }
        }
    }

    private func triggerApproveEvaluation(task: TaskRecord) {
        guard store.approvingEvaluationTaskId == nil, !store.isPerformingAction, store.connectionState.isConnected else {
            return
        }
        let guidance = nonEmpty(issueGuidanceByTaskId[task.id])
        if task.hasBlockingRelatedPR {
            onRequestForceApproveEvaluation(
                ForceApproveEvaluationContext(
                    task: task,
                    guidance: guidance,
                    onApproved: {
                        issueGuidanceByTaskId[task.id] = ""
                    }
                )
            )
            return
        }
        Task {
            let ok = await store.approveEvaluation(task, guidance: guidance, force: false)
            if ok {
                issueGuidanceByTaskId[task.id] = ""
            }
        }
    }
}

private struct RelatedPRRowView: View {
    let pr: RelatedPRRecord
    let isLocalPR: Bool
    let colorScheme: ColorScheme
    let onOpen: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .center, spacing: 8) {
                Text("#\(String(pr.number))")
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: true, vertical: false)

                K9StatusBadge(
                    text: pr.stateBadgeLabel,
                    tone: pr.stateTone,
                    symbolName: pr.stateSymbolName
                )
                .fixedSize(horizontal: true, vertical: false)

                Text(pr.title.isEmpty ? String(localized: "Pull Request #\(String(pr.number))") : pr.title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if let author = pr.author, !author.isEmpty {
                    Text("@\(author)")
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Image(systemName: isLocalPR ? "arrow.right.circle" : "arrow.up.right.square")
                    .font(.k9Icon(11, weight: .medium))
                    .foregroundStyle(isHovered ? Color.primary : K9TextColor.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovered != hovering {
                isHovered = hovering
            }
        }
        .help(
            isLocalPR
                ? String(localized: "Open PR #\(String(pr.number)) in K9")
                : String(localized: "Open PR #\(String(pr.number)) on GitHub")
        )
    }
}

private struct DraftReviewCard: View {
    @Bindable var store: K9Store
    let draft: DraftRecord
    let highlighted: Bool
    let onRequestPublishDraft: (DraftRecord) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.inspector.draftExpanded") private var isExpanded = true
    @State private var guidanceText: String = ""

    private var isRegenerating: Bool {
        store.regeneratingDraftId == draft.id
    }

    var body: some View {
        let tone: K9StatusTone = {
            switch draft.status {
            case .pending: return .amber
            case .approved: return .green
            case .dismissed: return .gray
            }
        }()
        let statusText: String = {
            switch draft.status {
            case .pending: return String(localized: "Pending Approval")
            case .approved: return String(localized: "Published")
            case .dismissed: return String(localized: "Dismissed")
            }
        }()

        return K9CollapsibleSectionCard(
            title: String(localized: "GitHub Draft #\(String(draft.id)) · \(store.targetLabel(for: draft))"),
            symbolName: "doc.text",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            K9StatusBadge(text: statusText, tone: tone)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Text(draft.body)
                    .font(.k9(.caption))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                highlighted ? Color.accentColor.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.6),
                                lineWidth: highlighted ? 1 : 0.5
                            )
                    )

                if draft.status == .pending {
                    K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                        TextField(
                            "Optional guidance (e.g. shorter, friendlier)...",
                            text: $guidanceText
                        )
                        .textFieldStyle(.plain)
                        .font(.k9(.caption))
                        .padding(.horizontal, 10)
                        .frame(minWidth: 160, maxWidth: .infinity)
                .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(nsColor: .windowBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
                        )
                        .disabled(isRegenerating || !store.connectionState.isConnected)
                        .onSubmit {
                            triggerRegenerate()
                        }
                    } trailing: {
                        Button {
                            triggerRegenerate()
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Regenerate"),
                                symbolName: "sparkles",
                                iconSize: 11,
                                weight: .medium,
                                isLoading: isRegenerating
                            )
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color(nsColor: .controlBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(K9PressableStyle())
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(isRegenerating || !store.connectionState.isConnected || store.isPerformingAction)
                    }

                    K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                        Text(String(localized: "Created \(draft.relativeCreatedAge)"))
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                    } trailing: {
                        K9FlowLayout(spacing: 8, lineSpacing: 6) {
                            Button("Dismiss Draft") {
                                Task { await store.dismissDraft(draft.id) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                            Button {
                                onRequestPublishDraft(draft)
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "Approve & Publish..."),
                                    symbolName: "paperplane.fill",
                                    iconSize: 10.5,
                                    weight: .semibold
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func triggerRegenerate() {
        guard !isRegenerating, store.connectionState.isConnected, !store.isPerformingAction else { return }
        let trimmed = guidanceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let instruction = trimmed.isEmpty ? nil : trimmed
        Task {
            let ok = await store.regenerateDraft(draft, instruction: instruction)
            if ok {
                guidanceText = ""
            }
        }
    }
}
