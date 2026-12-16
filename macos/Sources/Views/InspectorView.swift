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
    @K9StoredExpansion("k9.inspector.decisionCardExpanded") private var isDecisionCardExpanded = true
    @K9StoredExpansion("k9.inspector.screenshotsExpanded") private var isScreenshotsExpanded = true
    @State private var issueGuidanceByTaskId: [String: String] = [:]
    @State private var screenshotStripModeByTaskId: [String: Bool] = [:]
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
        let showsAgentTab = task.isFeatureEval || task.status != .archived || !store.followupMessages(for: task).isEmpty
        let showsLiveRexTab = task.canOpenInRex || task.status != .archived
        let showsTabBar = showsAgentTab || showsLiveRexTab || store.isSecondarySidebarCollapsed || onBackToList != nil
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
                bottomActionBar(task: task, artifacts: artifacts, hasWorktree: hasWorktree, conflictState: conflictState)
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
                                            .font(K9Type.micro)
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
                    .font(.system(size: 10.5, weight: .medium))
                ZStack {
                    Text(tab.title)
                        .font(K9Type.captionSemibold)
                        .hidden()
                    Text(tab.title)
                        .font(isActive ? K9Type.captionSemibold : K9Type.caption)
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
            && (task.isIssue || task.isFeatureEval || task.status == .needsDecision)
        let issueBrief = task.issueBrief
        let showDecisionCard = (task.isFinishedForDecisionCard || task.isFeatureEval) && artifacts.decisionCard != nil && !isUnprocessed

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
                        || (isUnprocessed && (issueBrief != nil || task.status == .needsDecision)))
                        ? nil
                        : effectiveSummary
                )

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
                            reason: isUnprocessed ? task.decisionReason : nil
                        )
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

                    if let briefing = task.decisionBriefing, !(isUnprocessed && briefing.attention.isEmpty) {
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
                        screenshotGalleryCard(
                            task: task,
                            artifacts: artifacts,
                            checks: artifacts.screenshotChecks.isEmpty ? checks : artifacts.screenshotChecks,
                            simulatorName: screenshotSimulatorName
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
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(K9TextColor.secondary)
                            Text("/")
                                .foregroundStyle(K9TextColor.tertiary)
                            Text(String(localized: "Draft #\(String(draft.id))"))
                                .font(.system(size: 12, weight: .semibold))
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
                        .font(.system(size: 12, weight: .semibold))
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
                Text(String(localized: "Updated \(task.relativeUpdatedAge)"))
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
            }

            Text(task.title)
                .font(.system(size: inspectorWidth < 520 ? 16.5 : 18, weight: .bold))
                .tracking(-0.3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if let headline {
                Text(K9MarkdownBlock.inline(headline))
                    .font(.system(size: 14, weight: .medium))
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
                    .font(.system(size: 12.5))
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
                        .font(.system(size: 12.5, weight: .bold))
                        if isRejected {
                            K9StatusBadge(
                                text: String(localized: "Rejection Reason"),
                                tone: .red,
                                style: .subtleDot
                            )
                        }
                    }
                    Text(reasonText)
                        .font(.system(size: 12.5))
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
                    fontSize: 11.5,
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
                        .font(.system(size: 12.5, weight: .bold))
                    Text(reasonText)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Will automatically wake when a new GitHub comment, commit, or Ready-for-Review update arrives.")
                        .font(.system(size: 11))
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
                        fontSize: 11.5,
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
                        fontSize: 11.5,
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

        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 11, verticalSpacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: isConflicting ? "exclamationmark.triangle.fill" : "clock.badge.checkmark",
                    color: isConflicting ? K9Hue.amber.symbolColor : K9Hue.cyan.symbolColor,
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "Auto-Merge Armed (\(methodTitle))"))
                        .font(.system(size: 12.5, weight: .bold))
                    Text(
                        isConflicting
                            ? String(localized: "Paused for merge conflicts with \(task.baseRef). K9 will resolve conflicts first before waiting for CI to auto-merge.")
                            : String(localized: "Monitoring GitHub CI every 20s. K9 will merge and clean up automatically once all checks pass.")
                    )
                        .font(.system(size: 12))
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
                        iconSize: 11,
                        fontSize: 11.5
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
                                fontSize: 11.5,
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
                            fontSize: 11.5,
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
                            .font(.system(size: 12.5, weight: .bold))
                        K9StatusBadge(
                            text: badgeText,
                            tone: .amber
                        )
                    }
                    Text(subtitle)
                        .font(.system(size: 12))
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
                            fontSize: 11.5,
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
                        iconSize: 11,
                        fontSize: 11.5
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
                                .font(.system(size: 12.5, weight: .bold))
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
                            hasActiveCI
                                ? String(localized: "Resolve conflicts with \(task.baseRef) first in Rex. K9 will push the clean merge and re-run GitHub CI automatically.")
                                : String(localized: "Direct merge is blocked until conflicts with the latest \(task.baseRef) are resolved.")
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } trailing: {
                if !isBusy {
                    Button {
                        Task { await store.fixCI(for: task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Resolve Conflicts"),
                            symbolName: "arrow.triangle.branch",
                            iconSize: 11.5,
                            fontSize: 11.5,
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

        return VStack(alignment: .leading, spacing: 0) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        isDecisionCardExpanded.toggle()
                    }
                } label: {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                            .rotationEffect(.degrees(isDecisionCardExpanded ? 90 : 0))
                            .frame(width: 12, height: 15, alignment: .center)
                        K9FlowLayout(spacing: 6, lineSpacing: 4) {
                            K9StatusBadge(
                                text: effectiveVerdict.text,
                                tone: effectiveVerdict.tone,
                                symbolName: effectiveVerdict.symbol
                            )
                            K9StatusBadge(
                                text: card.riskLevel.displayLabel,
                                tone: card.riskLevel.tone,
                                style: .subtleDot
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isDecisionCardExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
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
                            fontSize: 11,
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
            .background(effectiveVerdict.tone.baseColor.opacity(0.08))

            if isDecisionCardExpanded {
                Divider()

                VStack(alignment: .leading, spacing: 12) {
                    if problemText != nil || solutionText != nil {
                        if let problemText {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(alignment: .center, spacing: 6) {
                                    Image(systemName: task.isPR ? "exclamationmark.bubble.fill" : (task.isFeatureEval ? "lightbulb.fill" : "ladybug.fill"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(K9Hue.amber.symbolColor)
                                        .frame(width: 14, height: 14, alignment: .center)
                                    Text(task.isPR ? String(localized: "Problem Fixed") : (task.isFeatureEval ? String(localized: "Requirement") : String(localized: "Reported Problem")))
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(K9TextColor.secondary)
                                }
                                Text(problemText)
                                    .font(.system(size: 13))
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
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(task.isPR ? K9Hue.green.symbolColor : K9Hue.blue.symbolColor)
                                        .frame(width: 14, height: 14, alignment: .center)
                                    Text(task.isPR ? String(localized: "Solution & Effect") : String(localized: "Findings & Outcome"))
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(K9TextColor.secondary)
                                }
                                Text(solutionText)
                                    .font(.system(size: 13))
                                    .lineSpacing(4)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    } else if !card.problemAndImpact.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(String(localized: "What Changed & Impact").uppercased())
                                .font(.system(size: 10, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(K9TextColor.tertiary)
                            Text(card.problemAndImpact)
                                .font(.system(size: 13))
                                .lineSpacing(4)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if let scope = nonEmpty(card.scopeSummary), scope != diffSummary?.statLabel {
                                Text(scope)
                                    .font(.system(size: 11.5))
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
                                            .font(.system(size: 10, weight: .bold))
                                            .rotationEffect(.degrees(showHighlights ? 90 : 0))
                                            .foregroundStyle(K9TextColor.secondary)
                                            .frame(width: 12, height: 14, alignment: .center)
                                        Image(systemName: "checklist")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(K9TextColor.secondary)
                                            .frame(width: 14, height: 14, alignment: .center)
                                        Text(String(localized: "Verification Highlights & Blind Spots"))
                                            .font(.system(size: 11.5, weight: .semibold))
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
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(K9Hue.green.symbolColor)
                                                    .frame(width: 14, height: 14, alignment: .center)
                                                Text(String(localized: "Verified").uppercased())
                                                    .font(.system(size: 10.5, weight: .bold))
                                                    .tracking(0.5)
                                                    .foregroundStyle(K9Hue.green.textColor)
                                            }
                                            if card.verifiedHighlights.isEmpty {
                                                Text("No automated verification highlights recorded.")
                                                    .font(.system(size: 11.5))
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
                                                                .font(.system(size: 11.5))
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
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(card.unverifiedGaps.isEmpty ? K9TextColor.secondary : K9Hue.amber.symbolColor)
                                                    .frame(width: 14, height: 14, alignment: .center)
                                                Text(String(localized: "Unverified / Blind Spots").uppercased())
                                                    .font(.system(size: 10.5, weight: .bold))
                                                    .tracking(0.5)
                                                    .foregroundStyle(card.unverifiedGaps.isEmpty ? K9TextColor.secondary : K9Hue.amber.textColor)
                                            }
                                            if card.unverifiedGaps.isEmpty {
                                                Text("No unverified blind spots reported.")
                                                    .font(.system(size: 11.5))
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
                                                                .font(.system(size: 11.5))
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
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(K9Hue.purple.symbolColor)
                                                    .frame(width: 14, height: 14, alignment: .center)
                                                Text(String(localized: "Review Caveats").uppercased())
                                                    .font(.system(size: 10.5, weight: .bold))
                                                    .tracking(0.5)
                                                    .foregroundStyle(K9TextColor.secondary)
                                            }
                                            ForEach(Array(card.reviewCaveats.enumerated()), id: \.offset) { _, caveat in
                                                Text(caveat)
                                                    .font(.system(size: 11.5))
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
                                        .font(.system(size: 10, weight: .bold))
                                        .rotationEffect(.degrees(showChangedFiles ? 90 : 0))
                                        .foregroundStyle(K9TextColor.secondary)
                                        .frame(width: 12, height: 14, alignment: .center)
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(K9TextColor.secondary)
                                        .frame(width: 14, height: 14, alignment: .center)
                                    Text(String(localized: "Changed Files (\(String(changedFiles.count)))"))
                                        .font(.system(size: 11.5, weight: .semibold))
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
                    .font(.system(size: 11.5))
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
                                    .font(.system(size: 11.5))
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
                                        fontSize: 11.5,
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
                                    .font(.system(size: 11.5))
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
                                    fontSize: 11.5,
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
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(check.tone.symbolColor)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(check.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let workflow = nonEmpty(check.workflow), workflow != check.name {
                    Text(workflow)
                        .font(.system(size: 10.5))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 8)

            K9StatusBadge(text: check.stateLabel, tone: check.tone)

            if check.url != nil {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11.5, weight: .medium))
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
                    .font(.system(size: 12.5, weight: .bold))
                Text(errorText)
                    .font(.system(size: 11.5, design: .monospaced))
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
                            fontSize: 11.5,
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
                                fontSize: 11.5,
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
                    .font(.system(size: 12.5, weight: .bold))
                Text(
                    nonEmpty(task.liveActivity)
                        ?? String(localized: "The active Rex session is paused waiting for interactive confirmation or folder trust.")
                )
                .font(.system(size: 12))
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
                            fontSize: 11.5,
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
                            fontSize: 11.5,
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
                Text("Maintainer Decision Needed")
                    .font(K9Type.sectionTitle)
                if let reason {
                    Text(K9MarkdownBlock.inline(reason))
                        .font(K9Type.body)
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
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(width: 14, height: 14, alignment: .center)
                            Text("Open Questions")
                                .font(K9Type.captionSemibold)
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
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(
                        task.isIOSRepo
                            ? String(localized: "Approve to create an isolated worktree, lease an available simulator, and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives.")
                            : String(localized: "Approve to create an isolated worktree and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives.")
                    )
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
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
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(hasBlocking ? K9Hue.amber.symbolColor : K9TextColor.secondary)
                        .frame(width: 16, height: 16, alignment: .center)

                    Text(
                        hasBlocking
                            ? String(localized: "Existing PR Found · Check Before Implementing")
                            : String(localized: "Related Closed PRs")
                    )
                    .font(.system(size: 12.5, weight: .bold))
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
                            fontSize: 11,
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
            .font(.system(size: 11.5))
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
                            .font(.system(size: 12.5, weight: .bold))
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
                        .font(.system(size: 11.5))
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
                .font(.system(size: 12))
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
                                fontSize: 11.5,
                                weight: .semibold
                            )
                            .hidden()
                            K9ActionButtonLabel(
                                title: String(localized: "Implementing..."),
                                symbolName: "hammer.fill",
                                iconSize: 11,
                                fontSize: 11.5,
                                weight: .semibold
                            )
                            .hidden()
                            K9ActionButtonLabel(
                                title: isImplementing ? String(localized: "Implementing...") : approveLabel,
                                symbolName: isImplementing ? "hammer.fill" : "checkmark.circle.fill",
                                iconSize: 11,
                                fontSize: 11.5,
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
                            fontSize: 11.5,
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
                            fontSize: 11.5,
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
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(String(task.clampedProgress))%")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .opacity(task.clampedProgress > 0 ? 1 : 0)
                }

                Text(stepText)
                    .font(.system(size: 11.5))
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
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)

                    if let planText, recommended {
                        Text(planText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(K9TextColor.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let testedAge {
                        Text(String(localized: "Last verified \(testedAge) ago. You can re-run hands-on testing if requirements changed."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(K9TextColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(
                            task.isIOSRepo
                                ? String(localized: "Initial evaluation skips builds and Simulator. Trigger hands-on testing manually if you need deep verification.")
                                : String(localized: "Initial evaluation skips builds and runtime tests. Trigger hands-on testing manually if you need deep verification.")
                        )
                        .font(.system(size: 11.5))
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
                        fontSize: 11.5,
                        weight: .semibold
                    )
                    .hidden()
                    K9ActionButtonLabel(
                        title: String(localized: "Run Hands-on Test"),
                        symbolName: "wrench.and.screwdriver",
                        iconSize: 10.5,
                        fontSize: 11.5,
                        weight: .semibold
                    )
                    .hidden()
                    K9ActionButtonLabel(
                        title: testedAge != nil ? String(localized: "Re-run Hands-on Test") : String(localized: "Run Hands-on Test"),
                        symbolName: "wrench.and.screwdriver",
                        iconSize: 10.5,
                        fontSize: 11.5,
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
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(
                        task.isIOSRepo
                            ? String(localized: "Dispatch Rex on a fresh branch from \(task.baseRef) to implement, verify on Simulator, and commit locally. You review and confirm before creating a PR.")
                            : String(localized: "Dispatch Rex on a fresh branch from \(task.baseRef) to implement, verify, and commit locally. You review and confirm before creating a PR.")
                    )
                    .font(.system(size: 11.5))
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
                .font(.system(size: 12))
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
                        fontSize: 11.5,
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
                        .font(.system(size: 12.5, weight: .bold))
                    Text(
                        task.isIOSRepo
                            ? String(localized: "K9 syncs live CI and merge conflicts without automatically screening or running Rex. Click to hand off to K9 when you want simulator QA or fixes.")
                            : String(localized: "K9 syncs live CI and merge conflicts without automatically screening or running Rex. Click to hand off to K9 when you want QA or fixes.")
                    )
                    .font(.system(size: 12))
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
                    fontSize: 11.5,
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
                    .font(.system(size: 12.5, weight: .bold))
                    if let autoPrError {
                        Text(String(localized: "Auto-PR did not complete: \(autoPrError)"))
                            .font(.system(size: 11.5))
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
                            fontSize: 11.5,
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
                            fontSize: 11.5,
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
                            fontSize: 11.5,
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
                        .font(.system(size: 12.5, weight: .bold))
                    Text(detail)
                        .font(.system(size: 12))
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
                    fontSize: 11.5,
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
                        .font(.system(size: 12.5, weight: .bold))
                    Text(message)
                        .font(.system(size: 12))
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
                        fontSize: 11.5,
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
                        .font(.system(size: 12.5, weight: .bold))
                    Text("Simulator verification completed, but hardware-dependent behavior should be verified on a real iPhone.")
                        .font(.system(size: 12))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if installCommand.isEmpty {
                        Text("To install from K9, set a device install command for this repository in Settings › Projects.")
                            .font(.system(size: 11))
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
                        fontSize: 11.5,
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

    private func screenshotGalleryCard(
        task: TaskRecord,
        artifacts: TaskArtifacts,
        checks: [RunCheckItem],
        simulatorName: String?
    ) -> some View {
        let screenshots = artifacts.screenshots
        let beforeCount = screenshots.filter { $0.phase == .before }.count
        let afterCount = screenshots.filter { $0.phase == .after }.count
        let pairs = comparePairs(screenshots: screenshots, pairs: artifacts.screenshotPairs)
        let useStripMode = screenshotStripModeByTaskId[task.id] ?? false
        let showPairedLayout = !pairs.isEmpty && !useStripMode
        let pairedIds: Set<String> = showPairedLayout
            ? Set(pairs.flatMap { [$0.before.shot.id, $0.after.shot.id] })
            : []
        let groups = screenshotGroups(screenshots: screenshots, excluding: pairedIds, unpaired: showPairedLayout)
        let layoutsById: [String: K9ScreenshotLayout] = Dictionary(
            uniqueKeysWithValues: screenshots.map { shot in
                (shot.id, K9ScreenshotLayout(task: task, simulatorName: simulatorName, url: shot.url))
            }
        )
        let fallbackLayout = K9ScreenshotLayout(task: task, simulatorName: simulatorName)
        let layoutFor: (TaskScreenshot) -> K9ScreenshotLayout = { shot in
            layoutsById[shot.id] ?? fallbackLayout
        }
        let headerSymbolName = K9ScreenshotLayout.collectionSymbolName(
            task: task,
            simulatorName: simulatorName,
            layouts: screenshots.map(layoutFor)
        )
        let pairCardHeights: [CGFloat] = showPairedLayout
            ? pairs.map { pair in
                104 + max(layoutFor(pair.before.shot).compareBoxHeight, layoutFor(pair.after.shot).compareBoxHeight)
            }
            : []
        let groupCardHeights: [CGFloat] = groups.flatMap { group in
            group.entries.map { entry in
                74 + layoutFor(entry.shot).thumbnailBoxHeight
            }
        }
        let maxPairCardHeight = pairCardHeights.max() ?? 0
        let maxGroupCardHeight = groupCardHeights.max() ?? 0
        let groupHeaderExtra: CGFloat = groups.contains { $0.title != nil } ? 24 : 0
        let pairCardHeight = maxPairCardHeight > 0 ? maxPairCardHeight : maxGroupCardHeight
        let groupCardHeight = maxGroupCardHeight > 0 ? maxGroupCardHeight : maxPairCardHeight
        let stripContentHeight = max(maxPairCardHeight, maxGroupCardHeight + groupHeaderExtra)
        let stripHeight: CGFloat = (stripContentHeight > 0 ? stripContentHeight : 400) + 32
        let openLightbox: (Int, Bool, ScreenshotComparePair?) -> Void = { index, compare, pair in
            onOpenLightbox(
                ScreenshotLightboxContext(
                    task: task,
                    screenshots: screenshots,
                    checks: checks,
                    simulatorName: simulatorName,
                    initialIndex: index,
                    initialCompareMode: compare,
                    initialCompareLeftIndex: pair?.before.index,
                    initialCompareRightIndex: pair?.after.index,
                    pairs: artifacts.screenshotPairs
                )
            )
        }

        return K9CollapsibleSectionCard(
            title: task.isWebRepo
                ? String(localized: "Browser Screenshot Gallery")
                : String(localized: "Simulator Screenshot Gallery"),
            symbolName: headerSymbolName,
            isExpanded: isScreenshotsExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isScreenshotsExpanded.toggle() }
        ) {
            K9FlowLayout(spacing: 8, lineSpacing: 6) {
                if beforeCount > 0 && afterCount > 0 {
                    Text(String(localized: "Before \(String(beforeCount)) · After \(String(afterCount))"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(K9TextColor.secondary)
                } else {
                    Text(
                        screenshots.count == 1
                            ? String(localized: "1 capture · Click to inspect")
                            : String(localized: "\(String(screenshots.count)) captures · Click to inspect")
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.secondary)
                }

                if !pairs.isEmpty && isScreenshotsExpanded {
                    HStack(spacing: 2) {
                        galleryModeToggleButton(
                            title: String(localized: "Side by Side"),
                            symbolName: "rectangle.split.2x1",
                            isSelected: !useStripMode
                        ) {
                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                screenshotStripModeByTaskId[task.id] = false
                            }
                        }
                        galleryModeToggleButton(
                            title: String(localized: "All"),
                            symbolName: "square.grid.2x2",
                            isSelected: useStripMode
                        ) {
                            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                screenshotStripModeByTaskId[task.id] = true
                            }
                        }
                    }
                    .padding(2)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                    )
                }

                if let firstPair = pairs.first {
                    Button {
                        openLightbox(firstPair.before.index, true, firstPair)
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Compare Before / After"),
                            symbolName: "arrow.up.left.and.arrow.down.right",
                            iconSize: 10,
                            fontSize: 11,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                screenshotBaselineNotice(artifacts: artifacts)

                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .top, spacing: 14) {
                        if showPairedLayout {
                            ForEach(pairs) { pair in
                                ScreenshotComparePairCard(
                                    pair: pair,
                                    beforeLayout: layoutFor(pair.before.shot),
                                    afterLayout: layoutFor(pair.after.shot),
                                    cardHeight: pairCardHeight,
                                    reduceMotion: reduceMotion,
                                    onTapShot: { index in
                                        openLightbox(index, false, pair)
                                    },
                                    onExpandCompare: {
                                        openLightbox(pair.before.index, true, pair)
                                    }
                                )
                            }
                        }

                        ForEach(groups) { group in
                            screenshotGroupColumn(
                                group: group,
                                cardHeight: groupCardHeight,
                                layoutsById: layoutsById,
                                fallbackLayout: fallbackLayout
                            ) { index in
                                openLightbox(index, false, nil)
                            }
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                }
                .frame(height: stripHeight, alignment: .top)
            }
        }
    }

    @ViewBuilder
    private func screenshotBaselineNotice(artifacts: TaskArtifacts) -> some View {
        let hasBefore = artifacts.screenshots.contains { $0.phase == .before }
        let pairedAfterIds = Set(artifacts.screenshotPairs.map(\.after.id))
        let hasUnpairedAfter = artifacts.screenshots.contains { $0.phase == .after && !pairedAfterIds.contains($0.id) }
        if let reason = artifacts.baselineSkipReason {
            if !hasBefore {
                screenshotBaselineNoticeRow(
                    symbolName: "info.circle",
                    tint: K9TextColor.secondary,
                    text: String(localized: "No before screenshot: \(reason)")
                )
            } else if hasUnpairedAfter {
                screenshotBaselineNoticeRow(
                    symbolName: "info.circle",
                    tint: K9TextColor.secondary,
                    text: String(localized: "Some after shots have no before shot: \(reason)")
                )
            }
        } else if artifacts.missingBaseline {
            screenshotBaselineNoticeRow(
                symbolName: "exclamationmark.triangle.fill",
                tint: K9Hue.amber.symbolColor,
                text: String(localized: "No before screenshot was captured to compare against")
            )
        }
    }

    private func screenshotBaselineNoticeRow(symbolName: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            K9LineAlignedIcon(
                symbolName: symbolName,
                color: tint,
                iconSize: 11.5,
                boxWidth: 14,
                lineHeight: 16
            )
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(K9TextColor.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.top, 11)
    }

    private func screenshotGroupColumn(
        group: ScreenshotGroup,
        cardHeight: CGFloat,
        layoutsById: [String: K9ScreenshotLayout],
        fallbackLayout: K9ScreenshotLayout,
        onTap: @escaping (Int) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = group.title {
                HStack(alignment: .center, spacing: 5) {
                    Circle()
                        .fill(group.hue?.symbolColor ?? K9TextColor.tertiary)
                        .frame(width: 6, height: 6)
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(group.hue?.textColor ?? K9TextColor.secondary)
                    Text(String(group.entries.count))
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .frame(height: 18)
            }

            HStack(alignment: .top, spacing: 12) {
                ForEach(group.entries, id: \.shot.id) { entry in
                    ScreenshotThumbnailCard(
                        index: entry.index,
                        shot: entry.shot,
                        layout: layoutsById[entry.shot.id] ?? fallbackLayout,
                        cardHeight: cardHeight,
                        reduceMotion: reduceMotion
                    ) {
                        onTap(entry.index)
                    }
                }
            }
        }
    }

    private func galleryModeToggleButton(
        title: String,
        symbolName: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: symbolName)
                    .font(.system(size: 10, weight: .semibold))
                ZStack {
                    Text(title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .hidden()
                    Text(title)
                        .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                }
            }
            .foregroundStyle(isSelected ? Color.primary : K9TextColor.secondary)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isSelected ? K9Surface.sidebarSelectedFill(colorScheme) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func comparePairs(screenshots: [TaskScreenshot], pairs: [TaskScreenshotPair]) -> [ScreenshotComparePair] {
        var indexById: [String: Int] = [:]
        for (index, shot) in screenshots.enumerated() where indexById[shot.id] == nil {
            indexById[shot.id] = index
        }
        return pairs.compactMap { pair in
            guard let beforeIndex = indexById[pair.before.id],
                  let afterIndex = indexById[pair.after.id],
                  beforeIndex != afterIndex else {
                return nil
            }
            return ScreenshotComparePair(
                before: (beforeIndex, screenshots[beforeIndex]),
                after: (afterIndex, screenshots[afterIndex]),
                label: pair.label
            )
        }
    }

    private func screenshotGroups(
        screenshots: [TaskScreenshot],
        excluding excluded: Set<String>,
        unpaired: Bool
    ) -> [ScreenshotGroup] {
        var before: [(index: Int, shot: TaskScreenshot)] = []
        var after: [(index: Int, shot: TaskScreenshot)] = []
        var other: [(index: Int, shot: TaskScreenshot)] = []
        for (index, shot) in screenshots.enumerated() where !excluded.contains(shot.id) {
            switch shot.phase {
            case .before:
                before.append((index, shot))
            case .after:
                after.append((index, shot))
            case nil:
                other.append((index, shot))
            }
        }

        var groups: [ScreenshotGroup] = []
        if !before.isEmpty {
            groups.append(
                ScreenshotGroup(
                    id: "before",
                    title: unpaired ? String(localized: "Unpaired Before") : String(localized: "Before"),
                    hue: .amber,
                    entries: before
                )
            )
        }
        if !after.isEmpty {
            groups.append(
                ScreenshotGroup(
                    id: "after",
                    title: unpaired ? String(localized: "Unpaired After") : String(localized: "After"),
                    hue: .green,
                    entries: after
                )
            )
        }
        if !other.isEmpty {
            groups.append(
                ScreenshotGroup(
                    id: "other",
                    title: (unpaired || !groups.isEmpty) ? String(localized: "Other") : nil,
                    hue: nil,
                    entries: other
                )
            )
        }
        return groups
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
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(K9Hue.purple.textColor)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(K9Hue.purple.baseColor.opacity(0.15)))
                        Text(fix)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(13)
        }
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

        return K9CollapsibleSectionCard(
            title: String(localized: "Verification Checks"),
            symbolName: "checkmark.seal",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                checksExpandedByTaskId[task.id] = !isExpanded
            }
        ) {
            if failedCount > 0 {
                K9StatusBadge(
                    text: String(localized: "\(String(passedCount)) / \(String(checks.count)) passed · \(String(failedCount)) failed"),
                    tone: .amber
                )
            } else {
                K9StatusBadge(
                    text: String(localized: "\(String(passedCount)) / \(String(checks.count)) passed"),
                    tone: .green
                )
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
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                            if let notes = nonEmpty(check.notes) {
                                Text(notes)
                                    .font(.system(size: 11.5))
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
                                        pairs: pairs
                                    )
                                )
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "Shot"),
                                    symbolName: "photo",
                                    iconSize: 10.5,
                                    fontSize: 11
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
                .font(.system(size: 12))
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
        conflictState: MergeConflictState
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
                bottomPrimaryActions(
                    task: task,
                    artifacts: artifacts,
                    conflictState: conflictState
                )
            }
            HStack(alignment: .center, spacing: 6) {
                bottomUtilityMenu(
                    task: task,
                    hasReport: hasReport,
                    hasWorktree: hasWorktree,
                    canOpenRex: canOpenRex
                )
                Spacer(minLength: 6)
                bottomPrimaryActions(
                    task: task,
                    artifacts: artifacts,
                    conflictState: conflictState
                )
            }
            K9FlowLayout(spacing: 6, lineSpacing: 6) {
                bottomUtilityMenu(
                    task: task,
                    hasReport: hasReport,
                    hasWorktree: hasWorktree,
                    canOpenRex: canOpenRex
                )
                bottomPrimaryActions(
                    task: task,
                    artifacts: artifacts,
                    conflictState: conflictState
                )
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

            if task.status != .archived && task.status != .onHold && task.status != .needsDecision {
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
                .tint(task.isAIHeld ? K9Hue.purple.solidFillColor : K9Hue.indigo.solidFillColor)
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

                Button(role: .destructive) {
                    onRequestRejectEvaluation(RejectEvaluationContext(task: task))
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Reject…"), symbolName: "xmark.circle")
                }
                .buttonStyle(.bordered)
                .tint(K9Hue.red.solidFillColor)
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
                    .tint(K9Hue.red.solidFillColor)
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
                    .tint(K9Hue.green.solidFillColor)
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
                .tint(K9Hue.red.solidFillColor)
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
                    .tint(K9Hue.green.solidFillColor)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || store.implementingTaskId != nil || !store.connectionState.isConnected)
                } else {
                    Button {
                        Task { await store.holdTask(task) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Hold"), symbolName: "pause.circle")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        Task { await store.approveAndRunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Approve → Rex"), symbolName: "play.fill", iconSize: 10.5, weight: .semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(K9Hue.purple.solidFillColor)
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
                .tint(K9Hue.green.solidFillColor)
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
                .tint(K9Hue.green.solidFillColor)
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
                .tint(K9Hue.red.solidFillColor)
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
                .tint(K9Hue.amber.solidFillColor)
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
                    .tint(K9Hue.amber.solidFillColor)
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
                    .tint(K9Hue.green.solidFillColor)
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
                    .tint(K9Hue.amber.solidFillColor)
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
                    .tint(K9Hue.green.solidFillColor)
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
                    .tint(K9Hue.amber.solidFillColor)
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
                    .tint(K9Hue.green.solidFillColor)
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
                    .tint(K9Hue.green.solidFillColor)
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
                    .tint(K9Hue.amber.solidFillColor)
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
                .font(.system(size: 32, weight: .ultraLight))
                .foregroundStyle(K9TextColor.tertiary)
            Text("Select a Task or Draft")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
            Text("Choose an item from the list to inspect verification checks, simulator screenshots, and live Rex activity.")
                .font(.system(size: 12))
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
                    .font(K9Type.code)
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
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if let author = pr.author, !author.isEmpty {
                    Text("@\(author)")
                        .font(K9Type.caption)
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Image(systemName: isLocalPR ? "arrow.right.circle" : "arrow.up.right.square")
                    .font(.system(size: 11, weight: .medium))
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
                    .font(.system(size: 12))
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
                        .font(.system(size: 12))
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
                                fontSize: 11.5,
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
                            .font(.system(size: 11))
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
                                    fontSize: 11.5,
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

private struct ScreenshotComparePair: Identifiable {
    let before: (index: Int, shot: TaskScreenshot)
    let after: (index: Int, shot: TaskScreenshot)
    let label: String?

    var id: String {
        "\(before.shot.id)::\(after.shot.id)"
    }
}

private struct ScreenshotGroup: Identifiable {
    let id: String
    let title: String?
    let hue: K9Hue?
    let entries: [(index: Int, shot: TaskScreenshot)]
}

private struct ScreenshotComparePairCard: View {
    let pair: ScreenshotComparePair
    let beforeLayout: K9ScreenshotLayout
    let afterLayout: K9ScreenshotLayout
    let cardHeight: CGFloat
    let reduceMotion: Bool
    let onTapShot: (Int) -> Void
    let onExpandCompare: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredSide: String?
    @State private var isCardHovered = false

    private var visualSlotHeight: CGFloat {
        max(cardHeight - 104, max(beforeLayout.compareBoxHeight, afterLayout.compareBoxHeight))
    }

    private var arrowTopOffset: CGFloat {
        20 + max(0, (visualSlotHeight - 22) / 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(pair.label ?? "\(pair.before.shot.filename) → \(pair.after.shot.filename)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(pair.label ?? "\(pair.before.shot.path) → \(pair.after.shot.path)")

                if pair.label != nil {
                    Text("\(pair.before.shot.filename) → \(pair.after.shot.filename)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                Button(action: onExpandCompare) {
                    HStack(alignment: .center, spacing: 4) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(String(localized: "Expand Compare"))
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .foregroundStyle(isCardHovered ? Color.primary : K9TextColor.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .frame(height: 22)

            HStack(alignment: .top, spacing: 10) {
                compareColumn(
                    sideId: "before",
                    entry: pair.before,
                    layout: beforeLayout,
                    phaseLabel: String(localized: "Before"),
                    hue: .amber
                )

                VStack {
                    Spacer()
                        .frame(height: arrowTopOffset)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(K9Surface.subtleFill(colorScheme)))
                        .overlay(Circle().strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5))
                }

                compareColumn(
                    sideId: "after",
                    entry: pair.after,
                    layout: afterLayout,
                    phaseLabel: String(localized: "After"),
                    hue: .green
                )
            }
        }
        .padding(10)
        .frame(height: cardHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isCardHovered ? K9Surface.strongBorder(colorScheme) : K9Surface.hairlineBorder(colorScheme),
                    lineWidth: 0.75
                )
        )
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isCardHovered = hovering
            }
        }
    }

    private func compareColumn(
        sideId: String,
        entry: (index: Int, shot: TaskScreenshot),
        layout: K9ScreenshotLayout,
        phaseLabel: String,
        hue: K9Hue
    ) -> some View {
        let isSideHovered = hoveredSide == sideId
        let imageSize = layout.compareImageSize
        let bezelPadding = layout.cardBezelPadding
        let innerRadius = layout.cardInnerRadius
        let outerRadius = layout.cardOuterRadius
        let columnWidth = imageSize.width + bezelPadding * 2
        return Button {
            onTapShot(entry.index)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 5) {
                    Circle()
                        .fill(hue.symbolColor)
                        .frame(width: 6, height: 6)
                    Text(phaseLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(hue.textColor)
                    Spacer(minLength: 4)
                    Text(entry.shot.filename)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(height: 14)

                ZStack {
                    K9AsyncThumbnailImage(url: entry.shot.url, contentMode: layout.thumbnailContentMode)
                        .frame(width: imageSize.width, height: imageSize.height, alignment: .center)
                        .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                        .padding(bezelPadding)
                        .background(
                            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                                .fill(Color(red: 0.06, green: 0.06, blue: 0.075))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                                .strokeBorder(
                                    isSideHovered ? hue.baseColor.opacity(0.65) : hue.baseColor.opacity(0.24),
                                    lineWidth: isSideHovered ? 1.25 : 0.75
                                )
                        )
                        .shadow(color: Color.black.opacity(isSideHovered ? 0.28 : 0.14), radius: isSideHovered ? 10 : 4, y: isSideHovered ? 4 : 2)
                        .offset(y: (!reduceMotion && isSideHovered) ? -2 : 0)
                }
                .frame(width: columnWidth, height: visualSlotHeight, alignment: .center)

                Text(entry.shot.caption ?? entry.shot.filename)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: columnWidth, height: 28, alignment: .topLeading)
            }
            .frame(width: columnWidth, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.985))
        .help(entry.shot.path)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredSide = hovering ? sideId : (hoveredSide == sideId ? nil : hoveredSide)
            }
        }
    }
}

private struct ScreenshotThumbnailCard: View {
    let index: Int
    let shot: TaskScreenshot
    let layout: K9ScreenshotLayout
    let cardHeight: CGFloat
    let reduceMotion: Bool
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    private var phaseHue: K9Hue? {
        shot.phase?.tone.hue
    }

    private var imageSize: CGSize {
        layout.thumbnailImageSize
    }

    private var bezelPadding: CGFloat {
        layout.cardBezelPadding
    }

    private var innerRadius: CGFloat {
        layout.cardInnerRadius
    }

    private var outerRadius: CGFloat {
        layout.cardOuterRadius
    }

    private var columnWidth: CGFloat {
        imageSize.width + bezelPadding * 2
    }

    private var visualSlotHeight: CGFloat {
        max(cardHeight - 74, layout.thumbnailBoxHeight)
    }

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                if let phase = shot.phase, let hue = phaseHue {
                    HStack(alignment: .center, spacing: 5) {
                        Circle()
                            .fill(hue.symbolColor)
                            .frame(width: 6, height: 6)
                        Text(phase.shortLabel)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(hue.textColor)
                        Spacer(minLength: 4)
                        Text(shot.filename)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(K9TextColor.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(height: 14)
                }

                ZStack {
                    K9AsyncThumbnailImage(url: shot.url, contentMode: layout.thumbnailContentMode)
                        .frame(width: imageSize.width, height: imageSize.height, alignment: .center)
                        .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                        .padding(bezelPadding)
                        .background(
                            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                                .fill(Color(red: 0.06, green: 0.06, blue: 0.075))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
                                .strokeBorder(
                                    isHovered
                                        ? (phaseHue?.baseColor.opacity(0.6) ?? Color.accentColor.opacity(0.55))
                                        : Color.white.opacity(0.14),
                                    lineWidth: isHovered ? 1.1 : 0.75
                                )
                        )
                }
                .frame(width: columnWidth, height: visualSlotHeight, alignment: .center)

                Text("\(String(index + 1)). \(shot.caption ?? shot.filename)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: 28, alignment: .topLeading)

                if shot.phase == nil {
                    Text(shot.filename)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(height: 14, alignment: .leading)
                }
            }
            .frame(width: columnWidth, alignment: .topLeading)
            .padding(10)
            .frame(height: cardHeight, alignment: .top)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(K9Surface.cardFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.48) : K9Surface.hairlineBorder(colorScheme),
                        lineWidth: isHovered ? 1 : 0.5
                    )
            )
            .shadow(color: Color.black.opacity(isHovered ? 0.14 : 0.04), radius: isHovered ? 8 : 2, y: isHovered ? 4 : 1)
            .offset(y: (!reduceMotion && isHovered) ? -2 : 0)
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.98))
        .help(shot.path)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
    }
}
