import SwiftUI

struct InspectorView: View {
    @Bindable var store: K9Store
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void
    var onRequestPublishDraft: (DraftRecord) -> Void
    var onRequestMergePR: (MergePRContext) -> Void
    var onRequestMergeStack: (MergeStackContext) -> Void
    var onRequestCreatePR: (CreatePRContext) -> Void
    var onRequestMergeLocal: (MergeLocalContext) -> Void = { _ in }
    var onRequestCloseTask: (CloseTaskContext) -> Void
    var onRequestRejectEvaluation: (RejectEvaluationContext) -> Void
    var onRequestForceApproveEvaluation: (ForceApproveEvaluationContext) -> Void
    var onBackToList: (() -> Void)? = nil
    var backLabel: String? = nil
    let inspectorWidth: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var highlightsExpandedByTaskId: [String: Bool] = [:]
    @State private var changedFilesExpandedByTaskId: [String: Bool] = [:]
    @K9StoredExpansion("k9.inspector.ciChecksExpanded") private var isCIChecksExpanded = false
    @State private var ciChecksExpandedByTaskId: [String: Bool] = [:]
    @K9StoredExpansion("k9.inspector.relatedPRsExpanded") private var isRelatedPRsExpanded = true
    @K9StoredExpansion("k9.inspector.evaluationExpanded") private var isEvaluationExpanded = false
    @K9StoredExpansion("k9.inspector.checksExpanded") private var isChecksExpanded = false
    @K9StoredExpansion("k9.inspector.requirementsExpanded") private var isRequirementsExpanded = false
    @K9StoredExpansion("k9.inspector.fixesExpanded") private var isFixesExpanded = false
    @K9StoredExpansion("k9.inspector.detailsExpanded") private var isDetailsExpanded = false
    @K9StoredExpansion("k9.inspector.taskDetailsExpanded") private var showsTaskDetails = false
    @State private var passedChecksShownTaskIds: Set<String> = []
    @State private var doneRequirementsShownTaskIds: Set<String> = []
    @State private var settledCIChecksShownTaskIds: Set<String> = []
    @State private var foldedCardKeys: Set<String> = []
    @State private var draftToDismiss: DraftRecord?
    @State private var staleDecisionCardExpandedByTaskId: [String: Bool] = [:]
    @K9StoredExpansion("k9.inspector.decisionBriefingExpanded") private var isDecisionBriefingExpanded = true
    @K9StoredExpansion("k9.inspector.decisionCardExpanded") private var isDecisionCardExpanded = true
    @State private var issueGuidanceByTaskId: [String: String] = [:]
    @State private var fsFlagsByTaskId: [String: TaskFSFlags] = [:]
    @State private var overviewPageIdentity = OverviewPageIdentity()
    @State private var overviewScroll = OverviewScrollState()

    private static let overviewTopAnchorId = "k9-inspector-overview-top"
    private static let commentsAnchorId = "k9-inspector-comments"
    private static let calloutBottomInset: CGFloat = 12

    private struct TaskFSFlags: Equatable {
        let worktreePath: String?
        let reportPath: String?
        let worktreeExists: Bool
        let reportExists: Bool
    }

    var body: some View {
        Group {
            if let task = store.selectedTask {
                taskInspector(task: task)
            } else if store.snapshot == nil {
                unloadedInspector
            } else {
                emptyInspector
            }
        }
        .background(K9Surface.panelBackground(colorScheme))
        .confirmationDialog(
            String(localized: "Dismiss this draft?"),
            isPresented: Binding(
                get: { draftToDismiss != nil },
                set: { isPresented in
                    if !isPresented {
                        draftToDismiss = nil
                    }
                }
            ),
            presenting: draftToDismiss
        ) { draft in
            Button(String(localized: "Dismiss Draft"), role: .destructive) {
                Task { await store.dismissDraft(draft.id) }
            }
        } message: { _ in
            Text(String(localized: "The text is removed from K9. Nothing is posted on GitHub."))
        }
    }

    @ViewBuilder
    private var unloadedInspector: some View {
        if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "sidebar.right",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "Tasks show up here once the K9 server is running.")
            )
        } else {
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func taskInspector(task: TaskRecord) -> some View {
        let artifacts = store.artifacts(for: task.id)
        let hasWorktree = worktreeExists(for: task)
        let conflictState = task.isPR ? task.mergeConflictState : .unknown
        let showsAgentTab = allowsAgentChat(task)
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
            }
            switch tab {
            case .overview:
                overviewContent(
                    task: task,
                    artifacts: artifacts,
                    conflictState: conflictState,
                    hasWorktree: hasWorktree
                )
                .overlay(alignment: .top) {
                    InspectorTopFade(scroll: overviewScroll)
                }
            case .agent:
                FollowupConversationPane(
                    store: store,
                    task: task,
                    onOpenScreenshotFilename: { filename in
                        openScreenshot(filename, task: task, artifacts: artifacts)
                    }
                )
            case .liveRex:
                InspectorLiveRexPane(
                    store: store,
                    task: task
                )
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomActionBar(
                task: task,
                artifacts: artifacts,
                hasWorktree: hasWorktree,
                conflictState: conflictState,
                includesPrimary: !(tab == .overview && task.step != nil)
            )
            .overlay(alignment: .top) {
                if tab == .overview {
                    K9EdgeFade(
                        color: K9Surface.panelBackground(colorScheme),
                        side: .bottom,
                        height: K9Layout.actionBarFadeHeight
                    )
                    .offset(y: -K9Layout.actionBarFadeHeight)
                }
            }
        }
        .task(id: "\(task.id)|\(task.worktreePath ?? "")|\(task.reportPath ?? "")") {
            let worktreePath = nonEmpty(task.worktreePath)
            let reportPath = nonEmpty(task.reportPath)
            if let cached = fsFlagsByTaskId[task.id],
               cached.worktreePath == worktreePath,
               cached.reportPath == reportPath
            {
                return
            }
            let probed = await Task.detached(priority: .utility) {
                let wt = worktreePath.map { FileManager.default.fileExists(atPath: $0) } ?? false
                let rep = reportPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
                return (wt, rep)
            }.value
            guard !Task.isCancelled else { return }
            fsFlagsByTaskId[task.id] = TaskFSFlags(
                worktreePath: worktreePath,
                reportPath: reportPath,
                worktreeExists: probed.0,
                reportExists: probed.1
            )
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
        let tabs = [InspectorTab.overview, .agent, .liveRex].filter { tab in
            switch tab {
            case .overview: true
            case .agent: showsAgentTab
            case .liveRex: showsLiveRexTab
            }
        }
        let options = tabs.map { tab in
            K9SegmentOption(
                id: String(describing: tab),
                title: tab.title,
                symbolName: tab.symbolName,
                accessory: tabAccessory(tab, task: task, isReplying: isReplying, followupCount: followupCount)
            )
        }
        return HStack(spacing: 8) {
            if let onBackToList {
                K9CompactBackButton(
                    title: backLabel.map { String(localized: "Back to \($0)") } ?? String(localized: "Back"),
                    showsTitle: false,
                    action: onBackToList
                )
                .padding(.leading, -K9QuietButtonStyle.inset)
            }
            ViewThatFits(in: .horizontal) {
                ForEach([true, false], id: \.self) { showsTitles in
                    K9SegmentedControl(
                        options: options,
                        selection: String(describing: selection),
                        showsTitles: showsTitles
                    ) { id in
                        if let tab = tabs.first(where: { String(describing: $0) == id }) {
                            store.inspectorTab = tab
                        }
                    }
                }
            }
            .padding(.leading, onBackToList == nil ? -K9SegmentedControl.inset : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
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
                .padding(.trailing, -6)
            }
        }
        .k9PageColumn(width: inspectorWidth)
        .padding(.top, 6)
        .frame(height: K9TextScale.shared.scaled(44))
        .animation(nil, value: isReplying)
        .animation(nil, value: followupCount)
        .animation(nil, value: task.status)
    }

    private func tabAccessory(
        _ tab: InspectorTab,
        task: TaskRecord,
        isReplying: Bool,
        followupCount: Int
    ) -> K9SegmentAccessory? {
        switch tab {
        case .overview:
            return nil
        case .agent:
            if isReplying {
                return .working(label: String(localized: "Replying…"))
            }
            return followupCount > 0 ? .count(followupCount) : nil
        case .liveRex:
            return task.isRunningInRex ? .dot(task.state.tone, label: task.state.title) : nil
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
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState,
        hasWorktree: Bool
    ) -> some View {
        let runResult = artifacts.runResult
        let simulator = store.simulator(for: task.simulatorUdid)
        let cloudTests = store.cloudTests(forTaskId: task.id)
        let fixes = mergedFixes(task: task, runResult: runResult)
        let checks = runResult?.checks ?? []
        let taskDrafts = store.drafts(for: task.id)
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
        let cardCoversDecision = task.status == .needsDecision
            && task.step.map { [.acceptRun, .approveRun, .chooseDirection].contains($0) } == true
        let nextStepDetail = task.step.flatMap {
            nextStepDetail(
                task: task,
                step: $0,
                artifacts: artifacts,
                conflictState: conflictState,
                summary: effectiveSummary
            )
        }
        let heroSummary: String? = {
            let isSaidBelow = showDecisionCard
                || task.isRunningInRex
                || [.tracking, .archived].contains(task.status)
                || (task.isFeatureEval && (issueBrief != nil || task.decisionBriefing != nil))
                || (task.status == .needsDecision && !task.isParkedForDecisionAfterRun)
                || (isUnprocessed && issueBrief != nil)
            return isSaidBelow ? nil : effectiveSummary
        }()
        let saidAbove = DecisionSaidTexts([
            heroSummary,
            nextStepDetail,
            task.status == .onHold ? task.holdReason : nil,
            [.failed, .stalled].contains(task.status) ? interruptionReason(task) : nil,
            task.existingFixRef
        ] + task.parkedReasons)
        let briefing = task.decisionBriefing.flatMap { briefing in
            isUnprocessed && briefing.attention.isEmpty && !briefing.hasAnalysis ? nil : briefing
        }
        let decisionCard = showDecisionCard ? artifacts.decisionCard : nil
        let decisionCardContent = decisionCard.map { card in
            DecisionCardContent(
                task: task,
                card: card,
                diffSummary: artifacts.diffSummary,
                briefing: isDecisionBriefingExpanded ? briefing : nil,
                saidAbove: saidAbove
            )
        }
        let briefingHoldsDecision = briefing != nil && decisionCardContent?.isEmpty == true
        let hasComments = store.taskCommentsByTaskId[task.id].map { !$0.comments.isEmpty } ?? (task.latestCommentAt != nil)

        return ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: K9Layout.sectionGap) {
                    heroSection(
                        task: task,
                        simulator: simulator,
                        cloudTests: cloudTests,
                        conflictState: conflictState,
                        headline: nonEmpty(issueBrief?.headline),
                        summary: heroSummary
                    )
                    .padding(.top, 20)
                    .id(Self.overviewTopAnchorId)

                    if let step = task.step {
                        nextStepCard(
                            task: task,
                            step: step,
                            artifacts: artifacts,
                            conflictState: conflictState,
                            detail: nextStepDetail,
                            replies: store.drafts(for: task.id),
                            openQuestions: cardCoversDecision ? (task.isParkedForDecisionAfterRun ? [] : issueBrief?.openQuestions ?? []) : nil
                        )
                    }

                    Group {
                        if !task.repoConfigured {
                            inertRepoBanner(task: task)
                        }

                        if task.status == .archived && !task.isHandedToPR {
                            archivedBanner(task: task)
                        }

                        if task.status == .onHold {
                            onHoldBanner(task: task)
                        }

                        if (task.isIssue || task.isFeatureEval),
                           let fixRef = nonEmpty(task.existingFixRef),
                           !task.blockingRelatedPRs.contains(where: { mentions(fixRef, prNumber: $0.number) }) {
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

                        if task.status == .failed || task.status == .stalled {
                            interruptionErrorBanner(task: task, conflictState: conflictState)
                        }

                        if let pendingDecision = task.pendingDecisionAfterRun,
                           !task.isParkedForDecisionAfterRun,
                           [.queued, .triaging, .running, .awaitingInput, .needsDecision, .failed, .stalled].contains(task.status) {
                            decisionAfterRunNote(task: task, reason: pendingDecision)
                        }

                        if task.isPR, task.status == .tracking,
                           task.step != .track || nextStepOmitsRun(task, conflictState: conflictState) {
                            trackingPRCallout(task: task, conflictState: conflictState)
                        }

                        if needsDevice && task.isIOSRepo && task.step != .testOnDevice {
                            physicalDeviceBanner(task: task, hasWorktree: hasWorktree)
                        }

                        if isReadyForPR(task: task, artifacts: artifacts)
                            || (!task.repoGitHubSync && canMergeLocally(task: task, artifacts: artifacts))
                            || (task.isLocal && canMergeLocally(task: task, artifacts: artifacts))
                        {
                            readyForPRBanner(task: task, artifacts: artifacts)
                        }
                    }
                    .padding(.bottom, Self.calloutBottomInset)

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

                    if let prNumber = task.linkedPrNumber, task.isHandedToPR || task.hasCompetingPR {
                        linkedPRBanner(task: task, prNumber: prNumber)
                            .padding(.bottom, Self.calloutBottomInset)
                    }

                    if task.isPR {
                        ForEach(store.linkedIssues(for: task)) { issue in
                            linkedIssueBanner(issue: issue)
                        }
                        .padding(.bottom, Self.calloutBottomInset)
                    }

                    let requirements = task.requirements.filter { !task.openRequirements.contains($0) }
                    if !requirements.isEmpty {
                        requirementsCard(task: task, requirements: requirements)
                    }

                    if task.isPR && task.isStacked && task.status != .archived {
                        StackedPRCardView(store: store, task: task, onRequestMergeStack: onRequestMergeStack)
                    }

                    if hasComments {
                        TaskCommentsCardView(store: store, task: task)
                            .id(Self.commentsAnchorId)
                    }

                    if task.isPR && task.status != .archived && task.reviewThreads.contains(where: { !$0.isResolved }) {
                        ReviewThreadsCardView(store: store, task: task)
                    }

                    if let briefing {
                        DecisionBriefingCardView(
                            briefing: briefing,
                            saidAbove: saidAbove,
                            isExpanded: isDecisionBriefingExpanded,
                            reduceMotion: reduceMotion,
                            onToggle: { isDecisionBriefingExpanded.toggle() }
                        ) {
                            if let decisionCard, briefingHoldsDecision {
                                decisionCardFacts(
                                    task: task,
                                    card: decisionCard,
                                    diffSummary: artifacts.diffSummary,
                                    conflictState: conflictState
                                )
                            }
                        }
                    }

                    if let decisionCard, let decisionCardContent, !briefingHoldsDecision {
                        decisionCardView(
                            task: task,
                            card: decisionCard,
                            content: decisionCardContent,
                            diffSummary: artifacts.diffSummary,
                            conflictState: conflictState
                        )
                    }

                    if task.isFeatureEval
                        && task.status != .archived
                        && !task.isParkedForDecisionAfterRun
                        && !isReadyForPR(task: task, artifacts: artifacts) {
                        featureEvaluationCard(task: task)
                    }

                    if task.isPR && (!task.ciChecks.isEmpty || (task.ciStatus ?? CIStatus.none) != CIStatus.none) {
                        ciChecksCard(task: task, conflictState: conflictState)
                    }

                    if task.showsQualityGates {
                        QualityGatesCardView(store: store, task: task)
                    }

                    ForEach(taskDrafts) { draft in
                        draftCard(draft: draft)
                    }

                    let screenshotSimulatorName = simulator?.name ?? store.simulator(for: runResult?.simulatorUdid)?.name

                    if task.capturesScreenshots && artifacts.noVisualChange {
                        NonVisualVerificationCardView(
                            reason: artifacts.visualSkipReason,
                            reduceMotion: reduceMotion
                        )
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
                        fixesAppliedCard(fixes)
                    }

                    if let markdown = nonEmpty(runResult?.detailsMarkdown) {
                        detailsMarkdownCard(markdown)
                    }

                    if !hasComments && task.acceptsGitHubComments {
                        TaskCommentsCardView(store: store, task: task)
                            .id(Self.commentsAnchorId)
                    }

                    if let usage = store.taskApiUsageByTaskId[task.id], !usage.entries.isEmpty {
                        TaskApiUsageCardView(usage: usage, reduceMotion: reduceMotion)
                    }

                    DecisionTrailCardView(store: store, taskId: task.id, reduceMotion: reduceMotion)
                }
                .k9PageColumn(width: inspectorWidth)
                .padding(.bottom, K9Layout.pageBottomInset)
                .id(overviewPageIdentity.value(for: task.id))
                .task(id: "\(task.id)|\(task.updatedAt)|\(task.issueBriefJson ?? "")") {
                    await store.fetchTaskApiUsage(for: task.id)
                }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y > 1
            } action: { _, isScrolled in
                overviewPageIdentity.isScrolled = isScrolled
                overviewScroll.isScrolled = isScrolled
            }
            .onChange(of: task.id) { _, _ in
                scrollProxy.scrollTo(Self.overviewTopAnchorId, anchor: .top)
            }
            .task(id: store.commentFocus) {
                guard let focus = store.commentFocus, focus.taskId == task.id else { return }
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                scrollProxy.scrollTo(Self.commentsAnchorId, anchor: .top)
                for _ in 0..<30 {
                    if store.taskCommentsByTaskId[task.id]?.comments.contains(where: { $0.id == focus.commentId }) == true {
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled else { return }
                }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    scrollProxy.scrollTo(TaskCommentsCardView.anchorId(focus.commentId), anchor: .center)
                }
            }
        }
    }

    private func githubSyncButton(_ task: TaskRecord) -> some View {
        let isRefreshing = store.refreshingTaskIds.contains(task.id)
        let offlineReason = store.offlineReason
        return TimelineView(.periodic(from: .now, by: 5)) { context in
            let syncedAge = task.githubSyncedAtDate.map {
                String(localized: "GitHub synced \(K9Formatter.formatAge($0, relativeTo: context.date)) ago")
            } ?? String(localized: "Not synced with GitHub yet")
            K9IconButton(
                symbolName: "arrow.clockwise",
                label: isRefreshing
                    ? String(localized: "Refreshing from GitHub…")
                    : "\(String(localized: "Refresh this task from GitHub"))\n\(syncedAge)",
                size: .compact,
                isLoading: isRefreshing,
                disabledReason: offlineReason
            ) {
                Task { await store.refreshTaskFromGitHub(task.id, force: true) }
            }
            .disabled(offlineReason != nil)
        }
        .padding(.trailing, -5)
    }

    private func identityText(for task: TaskRecord) -> String {
        let tag = task.displayTag
        guard !task.repoLabelSuffix.isEmpty, tag.hasSuffix(task.repoLabelSuffix) else { return tag }
        return String(tag.dropLast(task.repoLabelSuffix.count))
    }

    private func heroSection(
        task: TaskRecord,
        simulator: SimulatorLease?,
        cloudTests: [CloudTestSlotStatus],
        conflictState: MergeConflictState,
        headline: String?,
        summary: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            K9SectionHeader {
                HStack(alignment: .center, spacing: 6) {
                    Text(verbatim: identityLine(for: task))
                        .layoutPriority(1)
                    if !task.author.isEmpty {
                        K9AvatarView(login: task.author, size: 18)
                            .id(task.author)
                        Text(verbatim: "@\(task.author)")
                    }
                }
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .k9Help(nonEmpty(task.repoSlug))
            } trailing: {
                HStack(alignment: .center, spacing: 4) {
                    let updatedAge = task.relativeUpdatedAge
                    Text(String(localized: "Updated \(updatedAge) ago"))
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .contentTransition(.identity)
                        .transaction(value: updatedAge) { $0.animation = nil }
                    if task.hasGitHubItem && task.status != .archived {
                        githubSyncButton(task)
                    }
                }
            }

            Text(task.title)
                .id(task.id)
                .font(.k9(inspectorWidth < 520 ? .title : .largeTitle, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .tracking(-0.4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 4)

            if let headline {
                Text(K9MarkdownBlock.inline(headline))
                    .id(task.id)
                    .font(.k9(.body))
                    .lineSpacing(5)
                    .foregroundStyle(K9TextColor.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }

            K9AdaptiveRow(
                alignment: .center,
                horizontalSpacing: 16,
                verticalSpacing: 4,
                stackedTrailingInset: -K9QuietButtonStyle.inset
            ) {
                heroState(task: task, conflictState: conflictState)
            } trailing: {
                if task.status != .archived {
                    InspectorAutonomyMenu(store: store, task: task)
                }
            }
            .frame(minHeight: 26)
            .padding(.top, 10)

            if showsTaskDetails, hasTaskDetails(task) {
                heroDetails(task: task)
                    .padding(.top, 6)
                    .transition(.opacity)
            }

            heroLiveFacts(task: task, simulator: simulator, cloudTests: cloudTests)

            if let summary {
                K9MarkdownBody(markdown: summary)
                    .padding(.top, 20)
            }
        }
        .animation(nil, value: task.status)
        .animation(nil, value: task.evalStage)
    }

    private func identityLine(for task: TaskRecord) -> String {
        var parts = [identityText(for: task)]
        if let repo = store.repoTag(for: task) {
            parts.append(repo)
        }
        let line = parts.joined(separator: " · ")
        return task.author.isEmpty ? line : "\(line) ·"
    }

    private func heroState(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        K9FlowLayout(spacing: 16, lineSpacing: 6) {
            if task.step == nil {
                K9StatusBadge(
                    text: task.state.title,
                    tone: task.state.tone,
                    symbolName: task.state.symbolName,
                    textStyle: .caption,
                    isLeading: true
                )
            }
            if task.isPR && task.isAutoMergeArmed && !task.isWaitingForAutoMerge {
                K9StatusBadge(
                    text: String(localized: "Auto-Merge"),
                    tone: .blue,
                    symbolName: "clock.badge.checkmark",
                    textStyle: .caption
                )
            }
            if task.isFeatureEval, task.status != .archived, let rec = task.evalRecommendationEnum {
                K9StatusBadge(
                    text: rec.displayLabel,
                    tone: rec.tone,
                    symbolName: rec.symbolName,
                    textStyle: .caption
                )
                .fixedSize(horizontal: true, vertical: false)
            }
            if task.isFeatureEval && task.evalAutoPr && task.status != .archived {
                K9StatusBadge(
                    text: String(localized: "Auto-PR"),
                    tone: .gray,
                    symbolName: "arrow.up.doc.fill",
                    textStyle: .caption
                )
                .fixedSize(horizontal: true, vertical: false)
            }
            if task.isPR, task.step != .resolveConflicts, conflictState == .conflicting || conflictState == .resolvedLocally {
                K9StatusBadge(
                    text: conflictState.displayLabel,
                    tone: conflictState.tone,
                    symbolName: conflictState.symbolName,
                    textStyle: .caption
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
                        text: tier.displayLabel,
                        tone: tier.tone,
                        symbolName: tier.symbolName,
                        textStyle: .caption
                    )
                }
            }
            if !task.showsQualityGates, let verdict = task.verifierVerdictEnum {
                K9StatusBadge(
                    text: verdict.displayLabel,
                    tone: verdict.tone,
                    symbolName: verdict.symbolName,
                    textStyle: .caption
                )
            }
            if task.isPR, let additions = task.additions, let deletions = task.deletions {
                K9DiffStat(additions: additions, deletions: deletions, changedFiles: task.changedFiles)
            }
            if hasTaskDetails(task) {
                K9DisclosureButton(title: String(localized: "Details"), isExpanded: showsTaskDetails) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsTaskDetails.toggle()
                    }
                }
            }
        }
    }

    private func hasTaskDetails(_ task: TaskRecord) -> Bool {
        (!task.isLocal && nonEmpty(task.branchName) != nil)
            || nonEmpty(task.headSha) != nil
            || task.rexSessionId != nil
            || nonEmpty(task.worktreePath) != nil
            || nonEmpty(task.engine) != nil
            || (task.isPR && task.rebaseAttempts > 0)
    }

    private func heroDetails(task: TaskRecord) -> some View {
        K9FlowLayout(spacing: 16, lineSpacing: 4) {
            if !task.isLocal, let branch = nonEmpty(task.branchName) {
                K9MetaTag(text: branch, symbolName: "arrow.triangle.branch", monospaced: true)
            }
            if let sha = nonEmpty(task.headSha) {
                InspectorShaTag(sha: sha)
            }
            if task.rexSessionId != nil {
                Button {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        store.inspectorTab = .liveRex
                    }
                } label: {
                    K9MetaTag(text: "Rex", symbolName: "terminal")
                }
                .buttonStyle(K9TagButtonStyle())
                .help("\(String(localized: "Open in Live Rex"))\n\(task.rexDisplayTabLabel)")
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
                .buttonStyle(K9TagButtonStyle())
                .help(String(localized: "Reveal worktree in Finder: \(worktree)"))
            }
            if let engine = nonEmpty(task.engine) {
                K9HarnessMetaTag(name: engine)
            }
            if task.isPR && task.rebaseAttempts > 0 {
                K9MetaTag(text: String(localized: "Rebases: \(String(task.rebaseAttempts))"))
            }
        }
    }

    @ViewBuilder
    private func heroLiveFacts(
        task: TaskRecord,
        simulator: SimulatorLease?,
        cloudTests: [CloudTestSlotStatus]
    ) -> some View {
        if task.isWebRepo
            || (task.isIOSRepo && (simulator != nil || nonEmpty(task.simulatorUdid) != nil))
            || !cloudTests.isEmpty
        {
            heroLiveTags(task: task, simulator: simulator, cloudTests: cloudTests)
                .padding(.top, 4)
        }
    }

    private func heroLiveTags(
        task: TaskRecord,
        simulator: SimulatorLease?,
        cloudTests: [CloudTestSlotStatus]
    ) -> some View {
        K9FlowLayout(spacing: 16, lineSpacing: 4) {
            ForEach(cloudTests) { cloudTest in
                heroCloudTestTag(cloudTest)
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
                .buttonStyle(K9TagButtonStyle())
                .help(String(localized: "Open \(sim.name) live inside K9"))
            } else if task.isIOSRepo, let udid = nonEmpty(task.simulatorUdid) {
                Button {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        store.toggleSimulator(udid)
                    }
                } label: {
                    K9MetaTag(text: String(localized: "Simulator"), symbolName: "iphone")
                }
                .buttonStyle(K9TagButtonStyle())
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
                    if let preview {
                        K9StatusBadge(
                            text: "\(String(localized: "Preview")) :\(String(preview.port)) · \(preview.displayLabel)",
                            tone: preview.tone,
                            style: .subtleDot
                        )
                    } else {
                        K9MetaTag(text: String(localized: "Preview"), symbolName: "globe")
                    }
                }
                .buttonStyle(K9TagButtonStyle())
                .help(String(localized: "Open this task's live preview inside K9"))
            }
        }
    }

    @ViewBuilder
    private func heroCloudTestTag(_ cloudTest: CloudTestSlotStatus) -> some View {
        let label = HStack(alignment: .center, spacing: 5) {
            K9StatusBadge(
                text: cloudTest.detailLabel,
                tone: cloudTest.tone,
                symbolName: cloudTest.symbolName
            )
            .fixedSize()
            if !cloudTest.conciseCommand.isEmpty {
                Text(verbatim: "·")
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize()
                Text(verbatim: cloudTest.conciseCommand)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if cloudTest.sessionURL != nil {
                Image(systemName: "arrow.up.right.square")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
                    .k9IconSlot(12, height: 12)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 16)

        if let url = cloudTest.sessionURL {
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                label
            }
            .buttonStyle(K9TagButtonStyle())
            .help("\(cloudTest.tooltipText)\n\(String(localized: "Click to open the cloud test in your browser."))")
            .accessibilityLabel("\(cloudTest.tooltipText), \(String(localized: "Open in Browser"))")
        } else {
            label
                .help(cloudTest.tooltipText)
                .accessibilityElement(children: .combine)
        }
    }

    private func calloutButton(
        title: String,
        symbolName: String,
        isLoading: Bool = false,
        isBusy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            K9ActionButtonLabel(title: title, symbolName: symbolName, isLoading: isLoading)
        }
        .buttonStyle(.k9Filled)
        .fixedSize(horizontal: true, vertical: false)
        .k9Disabled(store.offlineReason, when: isBusy || store.isPerformingAction)
    }

    private func nextStepOmitsPRActions(_ task: TaskRecord) -> Bool {
        [.onHold, .running, .awaitingInput, .needsDecision, .closeRecommended].contains(task.status)
    }

    private func archivedBanner(task: TaskRecord) -> some View {
        let note = nonEmpty(task.archiveNote)
        let message: String = {
            if task.isMergedLocally, note == nil {
                return String(localized: "K9 merged this branch into \(task.effectiveBaseBranch) on this Mac.")
            }
            return task.resolvedArchiveReasonText
                ?? (task.isRejected
                    ? String(localized: "No rejection reason recorded.")
                    : String(localized: "K9 cleaned up the worktree and closed the Rex tab of this task."))
        }()

        return K9Callout(
            hue: nil,
            symbolName: "info.circle",
            title: task.isRejected ? String(localized: "Rejected & Archived") : nil,
            message: message,
            isAgentText: note == nil
        )
    }

    private func onHoldBanner(task: TaskRecord) -> some View {
        let isAI = task.isAIHeld
        let reason = nonEmpty(task.holdReason)
            ?? (isAI
                ? String(localized: "K9 set this task aside while triaging it.")
                : String(localized: "You set this task aside."))
        let wakeNote = String(localized: "K9 takes it up again when a GitHub comment or a commit arrives, or when a draft PR becomes ready for review.")

        return K9Callout(
            hue: task.state.tone.hue,
            symbolName: task.state.symbolName,
            title: isAI ? String(localized: "On Hold by K9") : String(localized: "On Hold by You"),
            message: task.hasGitHubItem ? "\(reason)\n\(wakeNote)" : reason,
            isAgentText: isAI
        )
    }

    private func autoMergeArmedBanner(
        task: TaskRecord,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState
    ) -> some View {
        let methodTitle = (task.autoMergeMethodEnum ?? .merge).title
        let isConflicting = conflictState == .conflicting
        let omitsPRActions = nextStepOmitsPRActions(task)
        let ciWait = task.autoMergeCIWait ?? .all
        let detail: String = switch (isConflicting, ciWait) {
        case (true, .nothing):
            String(localized: "Paused for merge conflicts with \(task.baseRef). K9 will resolve conflicts first, then merge without waiting for CI.")
        case (true, _):
            String(localized: "Paused for merge conflicts with \(task.baseRef). K9 will resolve conflicts first before waiting for CI to auto-merge.")
        case (false, .nothing):
            String(localized: "K9 will merge and clean up as soon as GitHub allows it, without waiting for CI to finish.")
        case (false, _) where task.hasNoCIChecks:
            String(localized: "This PR has no CI checks so far. K9 will merge and clean up once none have shown up for 5 minutes and GitHub allows the merge.")
        case (false, .required) where task.hasRequiredCI || task.ciChecks.isEmpty:
            String(localized: "Monitoring GitHub CI every 20s. K9 will merge and clean up automatically once the required CI checks pass.")
        case (false, _):
            String(localized: "Monitoring GitHub CI every 20s. K9 will merge and clean up automatically once all checks pass.")
        }

        return K9Callout(
            hue: .blue,
            symbolName: "clock.badge.checkmark",
            title: String(localized: "Auto-Merge On (\(methodTitle))"),
            message: detail,
            actions: {
                if omitsPRActions || task.isCIFixLoopActive {
                    K9FlowLayout(spacing: 8, lineSpacing: 6) {
                        calloutButton(
                            title: String(localized: "Cancel Auto-Merge"),
                            symbolName: "clock.badge.xmark",
                            isLoading: store.isPerforming(.cancelAutoMerge, on: task.id)
                        ) {
                            Task { await store.cancelAutoMerge(task) }
                        }

                        if isConflicting, task.status == .closeRecommended, !task.isCIFixLoopActive {
                            calloutButton(
                                title: String(localized: "Resolve Conflicts"),
                                symbolName: "arrow.triangle.branch",
                                isLoading: store.fixingCITaskId == task.id,
                                isBusy: store.fixingCITaskId != nil
                            ) {
                                Task { await store.fixCI(for: task) }
                            }
                        }

                        if !isConflicting, omitsPRActions {
                            calloutButton(
                                title: String(localized: "Merge Now…"),
                                symbolName: "arrow.triangle.merge"
                            ) {
                                onRequestMergePR(
                                    MergePRContext(
                                        task: task,
                                        decisionCard: artifacts.decisionCard,
                                        diffSummary: artifacts.diffSummary,
                                        pushFixes: artifacts.diffSummary?.hasAheadCommits == true,
                                        defaultCIWait: .nothing
                                    )
                                )
                            }
                        }
                    }
                }
            }
        )
    }

    private func ciFixLoopBanner(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        let round = max(1, task.ciFixAttempt)
        let maxRounds = max(1, task.ciFixMaxAttempts)
        let isWaitingCI = task.isWaitingOnCIFixLoopChecks
        let shortSha = task.ciFixShortSha ?? task.shortSha ?? ""
        let failedCount = task.ciFailedCount
        let pendingCount = task.ciPendingCount
        let hasConflict = conflictState == .conflicting
        let isConflictMode = hasConflict || store.activeResolveConflictsRun(for: task.id) != nil
        let canRetryNow = isWaitingCI && (failedCount > 0 || hasConflict || (task.ciStatus == .none && pendingCount == 0)) && round < maxRounds
        let omitsPRActions = nextStepOmitsPRActions(task)

        let titleText = isConflictMode
            ? String(localized: "Auto-Resolving Conflicts · Round \(String(round))/\(String(maxRounds))")
            : String(localized: "Auto-Fixing CI · Round \(String(round))/\(String(maxRounds))")

        let subtitle: String = {
            if isWaitingCI {
                if hasConflict {
                    return String(
                        localized: "Pushed \(shortSha), but merge conflicts with \(task.baseRef) remain. K9 is prioritizing conflict resolution instead of waiting for pending CI checks."
                    )
                }
                if failedCount > 0 && pendingCount > 0 {
                    return String(
                        localized: "Pushed \(shortSha). Failed checks: \(String(failedCount)), still running: \(String(pendingCount)). K9 starts the next round once all of them finish."
                    )
                }
                return String(
                    localized: "Pushed \(shortSha). K9 watches GitHub CI and starts another round if a check fails."
                )
            }
            if isConflictMode {
                return String(
                    localized: "The agent is resolving the merge conflicts with \(task.baseRef) in Rex. When it is done, K9 pushes the result and GitHub CI runs again."
                )
            }
            return String(
                localized: "The agent is fixing the failing checks in Rex. When it is done, K9 pushes the fix and watches GitHub CI."
            )
        }()

        return K9Callout(
            hue: .blue,
            symbolName: isConflictMode ? "arrow.triangle.branch" : "wrench.and.screwdriver.fill",
            title: titleText,
            message: subtitle,
            actions: {
                if canRetryNow || omitsPRActions {
                    K9FlowLayout(spacing: 8, lineSpacing: 6) {
                        if omitsPRActions {
                            calloutButton(
                                title: String(localized: "Stop Auto-Fix"),
                                symbolName: "stop.fill",
                                isLoading: store.isPerforming(.cancelFixCi, on: task.id)
                            ) {
                                Task { await store.cancelFixCILoop(for: task) }
                            }
                        }

                        if canRetryNow {
                            calloutButton(
                                title: String(localized: "Start Next Round"),
                                symbolName: isConflictMode ? "arrow.triangle.branch" : "wrench.and.screwdriver.fill",
                                isLoading: store.fixingCITaskId == task.id,
                                isBusy: store.fixingCITaskId != nil
                            ) {
                                Task { await store.fixCI(for: task, attempt: round + 1) }
                            }
                        }
                    }
                }
            }
        )
    }

    private func mergeConflictBanner(task: TaskRecord) -> some View {
        let files = task.conflictFiles
        let state = MergeConflictState.conflicting
        let hasActiveCI = task.ciStatus == .pending || task.ciStatus == .failing || task.ciStatus == .actionRequired
        let offersResolution = !task.isCIFixLoopActive
            && !task.awaitsHeadApproval
            && [.onHold, .needsDecision, .archived].contains(task.status)

        let title = String(localized: "Merge Conflict with \(task.baseRef)")
        let isSaidByNextStep = task.step == .resolveConflicts && !task.awaitsHeadApproval && !hasActiveCI

        return K9Callout(
            hue: state.tone.hue,
            symbolName: state.symbolName,
            title: isSaidByNextStep ? nil : title,
            message: isSaidByNextStep
                ? title
                : task.awaitsHeadApproval
                ? String(localized: "Once you approve this commit, K9 can resolve the conflicts with \(task.baseRef) in Rex.")
                : hasActiveCI
                ? String(localized: "Resolve the conflicts with \(task.baseRef) in Rex first. K9 then pushes the clean merge and reruns GitHub CI.")
                : String(localized: "Direct merge is blocked until conflicts with the latest \(task.baseRef) are resolved."),
            content: {
                if !files.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "\(files.count) conflicting files"))
                            .font(.k9(.meta, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .center, spacing: K9Layout.factGap) {
                                ForEach(files, id: \.self) { filePath in
                                    K9MetaTag(
                                        text: URL(fileURLWithPath: filePath).lastPathComponent,
                                        monospaced: true
                                    )
                                    .help(filePath)
                                }
                            }
                        }
                    }
                }
            },
            actions: {
                if offersResolution {
                    calloutButton(
                        title: String(localized: "Resolve Conflicts"),
                        symbolName: "arrow.triangle.branch",
                        isLoading: store.fixingCITaskId == task.id,
                        isBusy: store.fixingCITaskId != nil
                    ) {
                        Task { await store.fixCI(for: task) }
                    }
                }
            }
        )
    }

    private func decisionCardView(
        task: TaskRecord,
        card: DecisionCard,
        content: DecisionCardContent,
        diffSummary: WorktreeDiffSummary?,
        conflictState: MergeConflictState
    ) -> some View {
        let staleHead = task.decisionBriefing?.staleHead
        let isExpanded = staleHead == nil
            ? isDecisionCardExpanded
            : (staleDecisionCardExpandedByTaskId[task.id] ?? false)
        let facts = decisionCardFacts(
            task: task,
            card: card,
            diffSummary: diffSummary,
            conflictState: conflictState
        )

        return Group {
            if content.isEmpty {
                K9Section(title: String(localized: "Decision Summary")) {
                    EmptyView()
                } content: {
                    facts
                        .padding(K9Layout.cardInset)
                }
            } else {
                K9CollapsibleSection(
                    title: String(localized: "Decision Summary"),
                    isExpanded: isExpanded,
                    reduceMotion: reduceMotion,
                    onToggle: {
                        if staleHead == nil {
                            isDecisionCardExpanded.toggle()
                        } else {
                            staleDecisionCardExpandedByTaskId[task.id] = !isExpanded
                        }
                    }
                ) {
                    facts
                } content: {
                    decisionCardContent(task: task, content: content)
                        .padding(K9Layout.cardInset)
                }
            }
        }
    }

    private func decisionCardFacts(
        task: TaskRecord,
        card: DecisionCard,
        diffSummary: WorktreeDiffSummary?,
        conflictState: MergeConflictState
    ) -> some View {
        let staleHead = task.decisionBriefing?.staleHead
        let verdict = task.effectiveVerdict(for: card, conflictState: conflictState)
        let isSaidByState = verdict == EffectiveVerdict(.needsReview)
            || (staleHead == nil
                && ((task.step == .merge && verdict == EffectiveVerdict(.merge))
                    || (task.step == .confirmClose && verdict == EffectiveVerdict(.close))
                    || (task.step == .resolveConflicts && conflictState == .conflicting)))
        let isDiffSaidAbove = task.isPR && task.additions != nil && task.deletions != nil
        return K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 4) {
            if let staleHead {
                staleCommitBadge(staleHead)
            }
            if task.decisionBriefing?.risk != card.riskLevel {
                K9StatusBadge(
                    text: card.riskLevel.displayLabel,
                    tone: card.riskLevel.tone,
                    style: .subtleDot
                )
                .k9Help(nonEmpty(card.riskReason))
            }
            if !isSaidByState {
                K9StatusBadge(
                    text: verdict.displayLabel,
                    tone: staleHead == nil ? verdict.tone : .gray,
                    symbolName: verdict.symbolName
                )
            }
            if let diffSummary, !isDiffSaidAbove {
                K9DiffStat(
                    additions: diffSummary.insertions,
                    deletions: diffSummary.deletions,
                    changedFiles: diffSummary.fileCount
                )
            }
            K9IconButton(
                symbolName: "arrow.clockwise",
                label: String(localized: "Refresh Decision Summary"),
                size: .compact,
                isLoading: store.refreshingSummaryTaskId == task.id,
                disabledReason: store.offlineReason
            ) {
                Task { await store.refreshDecisionSummary(for: task) }
            }
            .disabled(store.offlineReason != nil || store.refreshingSummaryTaskId != nil)
            .padding(.trailing, -5)
        }
    }

    private func decisionCardContent(task: TaskRecord, content: DecisionCardContent) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(content.texts, id: \.title) { text in
                decisionTextBlock(
                    title: text.title,
                    markdown: text.markdown,
                    footnote: text.title == content.texts.last?.title ? content.scope : nil
                )
            }

            if content.hasVerification {
                decisionVerificationSection(task: task, content: content)
            }

            if !content.files.isEmpty {
                decisionChangedFilesSection(task: task, changedFiles: content.files)
            }
        }
    }

    private func decisionGroupLabel(_ title: String) -> some View {
        Text(title)
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func decisionTextBlock(title: String, markdown: String, footnote: String?) -> some View {
        K9LabeledRow(title: title) {
            VStack(alignment: .leading, spacing: 6) {
                K9MarkdownBody(markdown: markdown)
                if let footnote {
                    decisionFootnote(footnote)
                }
            }
        }
    }

    private func decisionFootnote(_ text: String) -> some View {
        Text(K9MarkdownBlock.inline(text))
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func decisionVerificationSection(task: TaskRecord, content: DecisionCardContent) -> some View {
        let isExpanded = highlightsExpandedByTaskId[task.id] ?? false
        let stacksPoints = inspectorWidth < 680
        let points = [
            content.verified.map { (String(localized: "Verified"), $0, String(localized: "No automated verification highlights recorded.")) },
            content.gaps.map { (String(localized: "Blind Spots"), $0, String(localized: "No blind spots reported.")) }
        ].compactMap { $0 }
        let facts = [
            content.verified.flatMap { $0.isEmpty ? nil : String(localized: "\($0.count) verified") },
            content.gaps.flatMap { $0.isEmpty ? nil : String(localized: "\($0.count) blind spots") },
            content.caveats.isEmpty ? nil : String(localized: "\(content.caveats.count) caveats")
        ].compactMap { $0 }.joined(separator: " · ")
        let pointsLayout = stacksPoints
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 32))

        return K9LabeledRow(title: String(localized: "Verification")) {
            VStack(alignment: .leading, spacing: 8) {
                if content.texts.isEmpty, let scope = content.scope {
                    decisionFootnote(scope)
                }

                if !facts.isEmpty {
                    K9DisclosureButton(title: facts, isExpanded: isExpanded) {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            highlightsExpandedByTaskId[task.id] = !isExpanded
                        }
                    }
                }

                if isExpanded, !facts.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        if !points.isEmpty {
                            pointsLayout {
                                ForEach(points, id: \.0) { title, items, emptyText in
                                    decisionPoints(title: title, items: items, emptyText: emptyText)
                                }
                            }
                        }

                        if !content.caveats.isEmpty {
                            decisionPoints(
                                title: String(localized: "Review Caveats"),
                                items: content.caveats
                            )
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private func decisionPoints(title: String, items: [String], emptyText: String = "") -> some View {
        VStack(alignment: .leading, spacing: 6) {
            decisionGroupLabel(title)
            if items.isEmpty {
                Text(emptyText)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                IssueBulletList(items: items)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func decisionChangedFilesSection(task: TaskRecord, changedFiles: [String]) -> some View {
        let isExpanded = changedFilesExpandedByTaskId[task.id] ?? false
        return K9LabeledRow(title: String(localized: "Changed Files")) {
            VStack(alignment: .leading, spacing: 8) {
                K9DisclosureButton(
                    title: String(localized: "\(changedFiles.count) files"),
                    isExpanded: isExpanded
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        changedFilesExpandedByTaskId[task.id] = !isExpanded
                    }
                }

                if isExpanded {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(changedFiles, id: \.self) { path in
                            K9FilePathRow(path: path)
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private func ciChecksCard(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        let status = task.ciStatus ?? CIStatus.none
        let rank: (CICheckItem) -> Int = { item in
            if item.isFailing { return 0 }
            if item.isActionRequired { return 1 }
            if item.isPending { return 2 }
            return 3
        }
        let sortedChecks = task.ciChecks.sorted { rank($0) < rank($1) }
        let openChecks = sortedChecks.filter { rank($0) < 3 }
        let settledCount = sortedChecks.count - openChecks.count
        let opensByItself = status == .failing || status == .actionRequired
        let foldsSettled = opensByItself && !openChecks.isEmpty && settledCount > 0
        let showsSettled = !foldsSettled || settledCIChecksShownTaskIds.contains(task.id)
        let leadingChecks = foldsSettled ? openChecks : sortedChecks
        let foldedChecks = foldsSettled && showsSettled ? Array(sortedChecks.dropFirst(openChecks.count)) : []
        let isExpanded = opensByItself ? (ciChecksExpandedByTaskId[task.id] ?? true) : isCIChecksExpanded
        let statusText: String = {
            guard !sortedChecks.isEmpty else { return status.displayLabel }
            let total = String(sortedChecks.count)
            switch status {
            case .passing, .pending:
                return "\(status.displayLabel) · \(String(task.ciPassedCount))/\(total)"
            case .failing:
                return "\(status.displayLabel) · \(String(task.ciFailedCount))/\(total)"
            case .actionRequired, .none:
                return status.displayLabel
            }
        }()
        let asksForApproval = status == .actionRequired
            && task.status != .archived
            && task.status != .closeRecommended
        let offersFix = status == .failing
            && conflictState != .conflicting
            && !task.isCIFixLoopActive
            && [.onHold, .needsDecision].contains(task.status)

        return K9CollapsibleSection(
            title: String(localized: "GitHub CI Checks"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                if opensByItself {
                    ciChecksExpandedByTaskId[task.id] = !isExpanded
                } else {
                    isCIChecksExpanded.toggle()
                }
            }
        ) {
            K9StatusBadge(
                text: statusText,
                tone: status.tone,
                symbolName: status.symbolName
            )
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if asksForApproval {
                    ciApprovalCallout(task: task, status: status, conflictState: conflictState)
                        .padding(K9Layout.cardInset)
                } else if offersFix {
                    ciFixCallout(task: task)
                        .padding(K9Layout.cardInset)
                } else if sortedChecks.isEmpty {
                    K9EmptyRow(String(localized: "No GitHub Actions or status checks reported for this PR."))
                }

                ForEach(leadingChecks) { check in
                    if check.id != leadingChecks.first?.id {
                        K9RowDivider(followsIcon: true)
                    }
                    CICheckRowView(check: check) { url in
                        store.openURL(url)
                    }
                }
                if foldsSettled {
                    foldedChecksRow(
                        title: String(localized: "Other Checks"),
                        count: settledCount,
                        isExpanded: showsSettled
                    ) {
                        settledCIChecksShownTaskIds.formSymmetricDifference([task.id])
                    }
                }
                ForEach(foldedChecks) { check in
                    K9RowDivider(followsIcon: true)
                    CICheckRowView(check: check) { url in
                        store.openURL(url)
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    private func ciApprovalCallout(
        task: TaskRecord,
        status: CIStatus,
        conflictState: MergeConflictState
    ) -> some View {
        let isConflicting = conflictState == .conflicting
        return K9Callout(
            hue: .amber,
            symbolName: isConflicting ? conflictState.symbolName : status.symbolName,
            message: isConflicting
                ? String(localized: "Resolve merge conflicts with \(task.baseRef) first before approving GitHub Actions workflows.")
                : String(localized: "Fork PR workflow requires maintainer approval on GitHub before CI can run."),
            actions: {
                if !isConflicting {
                    calloutButton(
                        title: String(localized: "Approve & Run CI"),
                        symbolName: "checkmark.circle.fill",
                        isLoading: store.approvingCIWorkflowsTaskId == task.id,
                        isBusy: store.approvingCIWorkflowsTaskId != nil
                    ) {
                        Task { await store.approvePRWorkflows(task) }
                    }
                    .controlSize(.small)
                }
            }
        )
    }

    private func ciFixCallout(task: TaskRecord) -> some View {
        K9Callout(
            hue: nil,
            symbolName: "wrench.and.screwdriver.fill",
            message: String(localized: "K9 reads the failing logs, fixes the code in Rex, pushes, and repeats until CI passes."),
            actions: {
                calloutButton(
                    title: String(localized: "Fix CI"),
                    symbolName: "wrench.and.screwdriver.fill",
                    isLoading: store.fixingCITaskId == task.id,
                    isBusy: store.fixingCITaskId != nil
                ) {
                    Task { await store.fixCI(for: task) }
                }
                .controlSize(.small)
            }
        )
    }

    private func interruptionReason(_ task: TaskRecord) -> String? {
        nonEmpty(task.lastError) ?? nonEmpty(task.summary)
    }

    private func interruptionErrorBanner(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        let nextStepOmitsRerun = task.isPR
            && (conflictState == .conflicting || task.isAutoMergeArmed || task.isCIFixLoopActive)
        let titleText: String = task.retryCount > 0
            ? String(localized: "Interrupted After \(String(task.retryCount))/\(String(task.maxRetries)) Auto-Retries")
            : (task.status == .failed ? String(localized: "Run Failed") : String(localized: "Run Stalled"))

        return K9Callout(
            hue: .red,
            symbolName: "xmark.circle.fill",
            title: titleText,
            message: interruptionReason(task) ?? String(localized: "The agent stopped unexpectedly."),
            actions: {
                if nextStepOmitsRerun || task.rexSessionId != nil {
                    K9FlowLayout(spacing: 8, lineSpacing: 6) {
                        if task.rexSessionId != nil {
                            openLiveRexButton
                                .padding(.trailing, nextStepOmitsRerun ? 0 : -K9QuietButtonStyle.inset)
                        }
                        if nextStepOmitsRerun {
                            calloutButton(
                                title: String(localized: "Rerun"),
                                symbolName: "arrow.clockwise",
                                isLoading: store.isPerforming(.rerunTask, on: task.id)
                            ) {
                                Task { await store.rerunTask(task.id) }
                            }
                        }
                    }
                }
            }
        )
    }

    private var openLiveRexButton: some View {
        Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                store.inspectorTab = .liveRex
            }
        } label: {
            K9ActionButtonLabel(title: String(localized: "Open in Live Rex"), symbolName: "terminal")
        }
        .buttonStyle(K9QuietButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func decisionGuidance(task: TaskRecord, openQuestions: [String]) -> some View {
        let engineLabel = K9HarnessMark.displayTitle(for: store.defaultEngine(for: task))
        let isActionableIssue = !task.isPR && (task.kind == .issueFeature || task.kind == .issueBug)
        let guidance: String = {
            if !task.openRequirements.isEmpty {
                return String(localized: "Finish the Rest sends the open parts to the agent, and K9 verifies the change again. Approve as Is continues without them.")
            }
            if isActionableIssue && !task.isParkedForDecisionAfterRun {
                return task.kind == .issueFeature
                    ? String(localized: "Run \(engineLabel) in Rex to implement this feature and prepare a PR, evaluate it first, or hold it.")
                    : String(localized: "Run \(engineLabel) in Rex to fix this bug and prepare a PR, reproduce it first, or hold it.")
            }
            if task.isParkedForDecisionAfterRun {
                guard task.isPR else {
                    return String(localized: "Once you approve, K9 continues as your autonomy settings allow.")
                }
                return String(localized: "Once you approve, K9 verifies the PR and pushes its fixes as your autonomy settings allow.")
            }
            return task.isIOSRepo
                ? String(localized: "Approve to create an isolated worktree, lease an available simulator, and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives.")
                : String(localized: "Approve to create an isolated worktree and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives.")
        }()
        if !openQuestions.isEmpty {
            decisionGroupLabel(String(localized: "Open Questions"))
                .padding(.top, 4)
            IssueBulletList(items: openQuestions)
                .padding(.bottom, 4)
        }
        Text(guidance)
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func nextStepDetail(
        task: TaskRecord,
        step: K9TaskStep,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState,
        summary: String?
    ) -> String? {
        if task.isRunningInRex {
            guard task.status == .awaitingInput else { return summary }
            let reason = nonEmpty(task.progressStep)
            let question = nonEmpty(task.liveActivity)
            let facts = [reason, question == reason ? nil : question].compactMap { $0 }
            return facts.isEmpty
                ? String(localized: "The agent waits for you to confirm something or to trust its folder.")
                : facts.joined(separator: "\n")
        }
        switch step {
        case .track where !nextStepOmitsRun(task, conflictState: conflictState):
            return trackingExplanation
        case .acceptRun where !task.openRequirements.isEmpty:
            return task.pendingDecisionAfterRun
        case .acceptRun, .approveRun, .chooseDirection, .confirmFix:
            return nonEmpty(task.decisionReason)
        case .waitForSlot where task.isFeatureEval && task.pausedProjectNotice == nil:
            return nonEmpty(task.progressStep)
        case .openPR:
            return committedChangesText(task: task, artifacts: artifacts)
        case .merge where hasUnpushedFixes(task: task, artifacts: artifacts):
            return String(localized: "K9's fixes are only on this Mac so far. K9 pushes them before it merges.")
        case .testOnDevice where task.isIOSRepo:
            return deviceTestAdvice(for: task)
        default:
            return nil
        }
    }

    private func hasUnpushedFixes(task: TaskRecord, artifacts: TaskArtifacts) -> Bool {
        artifacts.diffSummary?.hasAheadCommits == true || task.mergeConflictState == .resolvedLocally
    }

    private var trackingExplanation: String {
        String(localized: "You opened this PR, so K9 only follows its CI and merge conflicts. Run the task when you want K9 to check or fix it.")
    }

    private func nextStepOmitsRun(_ task: TaskRecord, conflictState: MergeConflictState) -> Bool {
        conflictState == .conflicting || task.isAutoMergeArmed || task.isCIFixLoopActive
    }

    private func committedChangesText(task: TaskRecord, artifacts: TaskArtifacts) -> String {
        let commitCount = artifacts.diffSummary?.aheadCommits.count ?? 0
        let facts = [
            commitCount > 0 ? String(localized: "\(commitCount) commits") : nil,
            artifacts.diffSummary?.statLabel
        ].compactMap { $0 }.joined(separator: " · ")
        return facts.isEmpty
            ? String(localized: "K9 committed the changes on \(worktreeBranchName(for: task)).")
            : facts
    }

    private func deviceTestAdvice(for task: TaskRecord) -> String {
        let advice = String(localized: "Simulator verification completed, but hardware-dependent behavior should be verified on a real iPhone.")
        guard task.repoDeviceInstallCommand.isEmpty else { return advice }
        let setupHint = String(localized: "To install from K9, set a device install command for this repository in Settings › Projects.")
        return "\(advice)\n\(setupHint)"
    }

    private func nextStepCard(
        task: TaskRecord,
        step: K9TaskStep,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState,
        detail: String?,
        replies: [DraftRecord],
        openQuestions: [String]?
    ) -> some View {
        let isYours = task.state.owner == .you
        let pausedNotice = step == .waitForSlot ? task.pausedProjectNotice : nil
        let headline = pausedNotice
            ?? (task.openRequirements.isEmpty
                ? step.headline
                : String(localized: "Part of the request is not done. Have the agent finish it, or approve the change as it is."))
        let detailColor = [.answer, .acceptRun, .approveRun, .chooseDirection, .confirmFix].contains(step)
            ? K9TextColor.primary
            : K9TextColor.secondary
        let nextTask = isYours ? store.nextWaitingItem(after: task.id)?.task : nil
        let handoff = isYours ? store.turnHandoff.flatMap { $0.nextItemId == task.id ? $0 : nil } : nil
        let startsAgent = task.isIssue && [.reproduced, .needsReview].contains(task.status)
        let takesGuidance = !startsAgent
            && task.isFeatureEval
            && !task.isParkedForDecisionAfterRun
            && !isReadyForPR(task: task, artifacts: artifacts)
            && !isEvaluationRunPending(task)
        let sendsReplies = step == .merge && !replies.isEmpty
        let hasContent = openQuestions != nil || startsAgent || task.isFeatureEval || sendsReplies

        return K9Card(padding: K9Layout.raisedInset) {
            VStack(alignment: .leading, spacing: 16) {
                if let handoff {
                    K9Callout(hue: .green, symbolName: "checkmark.circle.fill", message: handoff.message)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        K9StatusBadge(
                            text: [task.state.owner?.title, task.state.title].compactMap { $0 }.joined(separator: " · "),
                            tone: task.state.tone,
                            tintsText: isYours
                        )
                        .fixedSize()
                        Spacer(minLength: 8)
                        if let nextTask {
                            Text(String(localized: "Then opens \(nextTask.displayNumber)"))
                                .font(.k9(.meta))
                                .monospacedDigit()
                                .foregroundStyle(K9TextColor.tertiary)
                                .lineLimit(1)
                                .help(String(localized: "After you act on this task, K9 opens the next one waiting on you."))
                        }
                    }
                    if hasContent {
                        nextStepText(headline: headline, detail: detail, detailColor: detailColor)
                    } else {
                        K9AdaptiveRow(alignment: .bottom, horizontalSpacing: 20, verticalSpacing: 14) {
                            nextStepText(headline: headline, detail: detail, detailColor: detailColor)
                        } trailing: {
                            nextStepActions(task: task, step: step, artifacts: artifacts, conflictState: conflictState)
                        }
                    }
                }
                if task.isRunningInRex, task.status != .awaitingInput {
                    K9ProgressBar(percent: task.clampedProgress)
                }
                if !task.openRequirements.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(task.openRequirements.enumerated()), id: \.offset) { _, requirement in
                            requirementRow(requirement)
                        }
                    }
                }
                if let openQuestions {
                    VStack(alignment: .leading, spacing: 4) {
                        decisionGuidance(task: task, openQuestions: openQuestions)
                    }
                }
                if sendsReplies {
                    mergeCommentsBlock(replies)
                }
                if startsAgent {
                    Text(
                        task.isIOSRepo
                            ? String(localized: "K9 starts an agent on a new branch from \(task.baseRef). It makes the change, checks it in the Simulator, and commits locally. You confirm before K9 creates a PR.")
                            : String(localized: "K9 starts an agent on a new branch from \(task.baseRef). It makes the change, verifies it, and commits locally. You confirm before K9 creates a PR.")
                    )
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    agentGuidanceField(for: task, isBlocked: store.implementingTaskId != nil) {
                        triggerImplementIssue(task: task)
                    }
                } else if takesGuidance {
                    agentGuidanceField(for: task, isBlocked: store.approvingEvaluationTaskId != nil) {
                        triggerApproveEvaluation(task: task)
                    }
                }
                if hasContent {
                    nextStepActions(
                        task: task,
                        step: step,
                        artifacts: artifacts,
                        conflictState: conflictState
                    )
                }
            }
        }
        .padding(.horizontal, -K9Layout.raisedInset)
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Next step"))
    }

    private func nextStepText(headline: String, detail: String?, detailColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(K9MarkdownBlock.inline(headline))
                .font(.k9(.title, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(K9MarkdownBlock.inline(detail))
                    .font(.k9(.body))
                    .lineSpacing(3)
                    .monospacedDigit()
                    .foregroundStyle(detailColor)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func nextStepActions(
        task: TaskRecord,
        step: K9TaskStep,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState
    ) -> some View {
        K9FlowLayout(spacing: 8, lineSpacing: 8, lineAlignment: .trailing) {
            if step == .testOnDevice, task.isIOSRepo {
                installOnDeviceButton(task, hasWorktree: worktreeExists(for: task))
            }
            bottomPrimaryActions(
                task: task,
                artifacts: artifacts,
                conflictState: conflictState
            )
        }
        .controlSize(.large)
    }

    private func agentGuidanceField(
        for task: TaskRecord,
        isBlocked: Bool,
        onSubmit: @escaping () -> Void
    ) -> some View {
        TextField(
            String(localized: "Guidance for the agent (optional)"),
            text: Binding(
                get: { issueGuidanceByTaskId[task.id] ?? "" },
                set: { issueGuidanceByTaskId[task.id] = $0 }
            ),
            prompt: Text(String(localized: "Guidance for the agent (optional)")).foregroundStyle(K9TextColor.tertiary)
        )
        .textFieldStyle(K9FieldStyle())
        .font(.k9(.caption))
        .frame(maxWidth: K9Layout.readingWidth)
        .k9Disabled(store.offlineReason, when: store.isPerformingAction || isBlocked)
        .onSubmit(onSubmit)
    }

    private func mergeCommentsBlock(_ replies: [DraftRecord]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(replies.enumerated()), id: \.element.id) { index, draft in
                if index > 0 {
                    Divider()
                        .padding(.vertical, 12)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        decisionGroupLabel(String(localized: "Comment Sent with the Merge"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(role: .destructive) {
                            draftToDismiss = draft
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Don't Send…"),
                                symbolName: "xmark",
                                isLoading: store.isPerforming(.dismissDraft, on: draft.taskId)
                            )
                        }
                        .buttonStyle(.k9Filled)
                        .controlSize(.small)
                        .fixedSize()
                        .k9Disabled(store.offlineReason, when: store.isPerformingAction)
                    }
                    Text(draft.body)
                        .font(.k9(.body))
                        .foregroundStyle(K9TextColor.primary)
                        .lineSpacing(3)
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func decisionAfterRunNote(task: TaskRecord, reason: String) -> some View {
        K9Callout(
            hue: nil,
            symbolName: "info.circle",
            title: String(localized: "Your Decision Follows the Run"),
            message: task.capturesScreenshots
                ? String(localized: "K9 runs this PR first. When the run finishes, it waits for you to review the report and screenshots before it continues.")
                : String(localized: "K9 runs this PR first. When the run finishes, it waits for you to review the report before it continues."),
            content: {
                K9MarkdownBody(markdown: reason)
                    .equatable()
            }
        )
    }

    private func relatedPRsCard(task: TaskRecord) -> some View {
        let hasBlocking = !task.blockingRelatedPRs.isEmpty
        let relatedPRs = task.sortedRelatedPRs
        let waitsForYou = hasBlocking && task.state.owner == .you
        let canArchiveAsDuplicate = task.isFeatureEval
            && hasBlocking
            && task.status != .archived
            && task.evalStageEnum != .implementing
        let expansion = cardExpansion(
            "relatedPRs",
            taskId: task.id,
            opensByItself: waitsForYou,
            stored: Binding(get: { isRelatedPRsExpanded }, set: { isRelatedPRsExpanded = $0 })
        )

        return K9CollapsibleSection(
            title: String(localized: "Related PRs"),
            count: relatedPRs.count,
            isExpanded: expansion.wrappedValue,
            reduceMotion: reduceMotion,
            onToggle: {
                expansion.wrappedValue.toggle()
            }
        ) {
            if canArchiveAsDuplicate {
                calloutButton(title: String(localized: "Archive as Duplicate…"), symbolName: "archivebox") {
                    onRequestRejectEvaluation(
                        RejectEvaluationContext(
                            task: task,
                            defaultReason: duplicateArchiveReason(for: task)
                        )
                    )
                }
                .controlSize(.small)
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if !task.hasCompetingPR {
                    K9Callout(
                        hue: waitsForYou ? .amber : nil,
                        symbolName: hasBlocking ? "exclamationmark.triangle.fill" : "info.circle",
                        message: hasBlocking
                            ? String(localized: "An open or merged PR already references this issue. Review it before implementing to avoid duplicate work.")
                            : String(localized: "Previously closed PRs referenced this issue.")
                    )
                    .padding(K9Layout.cardInset)
                }

                ForEach(Array(relatedPRs.enumerated()), id: \.element.id) { index, pr in
                    RelatedPRRowView(
                        pr: pr,
                        isLocalPR: store.hasLocalPRTask(number: pr.number, repoKey: task.repoKey),
                        colorScheme: colorScheme,
                        onOpen: {
                            store.openRelatedPR(pr, for: task)
                        },
                        onOpenURL: { url in
                            store.openURL(url)
                        }
                    )
                    if index < relatedPRs.count - 1 {
                        K9RowDivider()
                    }
                }
            }
        }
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

    private func featureEvaluationCard(task: TaskRecord) -> some View {
        let isRunning = task.isRunningInRex || task.status == .queued || task.status == .triaging
        let isImplementing = task.evalStageEnum == .implementing
        let recommendsTest = task.evalNeedsHandsOnTest && task.evalTestedAt == nil
        let expansion = cardExpansion(
            "evaluation",
            taskId: task.id,
            opensByItself: task.status == .onHold || (recommendsTest && task.state.owner == .you),
            stored: Binding(get: { isEvaluationExpanded }, set: { isEvaluationExpanded = $0 })
        )

        return K9CollapsibleSection(
            title: String(localized: "Evaluation"),
            isExpanded: expansion.wrappedValue,
            reduceMotion: reduceMotion,
            onToggle: {
                expansion.wrappedValue.toggle()
            }
        ) {
            if task.evalTestedAt != nil {
                K9StatusBadge(
                    text: String(localized: "Hands-on Tested"),
                    tone: .green,
                    symbolName: "checkmark.circle.fill"
                )
                .fixedSize(horizontal: true, vertical: false)
            } else if !isRunning, !isImplementing, !recommendsTest {
                K9MetaTag(text: String(localized: "Read-Only Evaluation"))
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                Text(evaluationStageSubtitle(task: task, isRunning: isRunning))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !isRunning && !isImplementing {
                    handsOnTestRow(task: task)
                }

                if task.status == .onHold {
                    agentGuidanceField(
                        for: task,
                        isBlocked: isImplementing || store.approvingEvaluationTaskId != nil
                    ) {
                        triggerApproveEvaluation(task: task)
                    }
                }

                K9FlowLayout(spacing: 8, lineSpacing: 6) {
                    Button {
                        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                            store.inspectorTab = .agent
                        }
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Discuss with Agent"), symbolName: "ellipsis.bubble")
                    }
                    .buttonStyle(K9QuietButtonStyle())
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.leading, -K9QuietButtonStyle.inset)

                    if task.status == .onHold {
                        rejectEvaluationButton(task)
                        approveEvaluationButton(task, isFilled: false, isBlocked: isImplementing)
                    }
                }
            }
            .padding(K9Layout.cardInset)
        }
        .animation(nil, value: task.status)
        .animation(nil, value: task.evalStage)
        .animation(nil, value: task.progressPercent)
    }

    private func evaluationStageSubtitle(task: TaskRecord, isRunning: Bool) -> String {
        if task.evalStageEnum == .implementing {
            return task.repoGitHubSync
                ? String(localized: "Approved. K9 implements it, commits locally, and creates a PR when it is done.")
                : String(localized: "Approved. K9 implements it, verifies it, and commits locally, so you can review and merge.")
        }
        if isRunning {
            if task.evalStageEnum == .testing {
                return String(localized: "K9 is running a hands-on test in its own worktree. It creates no PR until you approve.")
            }
            return String(localized: "K9 is reading the code to evaluate this. It runs no builds, tests, or simulator.")
        }
        return task.repoGitHubSync
            ? String(localized: "Read the findings, or discuss the scope with the agent. If you approve, K9 implements it and creates a PR. If you reject, K9 archives it with your reason.")
            : String(localized: "Read the findings, or discuss the scope with the agent. If you approve, K9 implements it locally for you to merge. If you reject, K9 archives it with your reason.")
    }

    private func handsOnTestRow(task: TaskRecord) -> some View {
        let isRecommended = task.evalNeedsHandsOnTest && task.evalTestedAt == nil
        let testedAge = task.evalTestedAt.map { K9Formatter.formatAge($0) }
        let title: String = {
            if isRecommended {
                return String(localized: "Hands-on Test Recommended")
            }
            return testedAge != nil
                ? String(localized: "Hands-on Test Completed")
                : String(localized: "Read-Only Evaluation")
        }()
        let message: String = {
            if isRecommended, let plan = nonEmpty(task.evalHandsOnTestPlan) {
                return plan
            }
            if let testedAge {
                return String(localized: "Tested \(testedAge) ago. Rerun the test if the requirements changed.")
            }
            return task.isIOSRepo
                ? String(localized: "K9 only read the code, without a build or the Simulator. Run a hands-on test when you need more certainty.")
                : String(localized: "K9 only read the code, without a build or tests. Run a hands-on test when you need more certainty.")
        }()

        return K9LabeledRow(
            title: title,
            color: isRecommended && task.state.owner == .you ? K9Hue.amber.textColor : K9TextColor.secondary
        ) {
            VStack(alignment: .leading, spacing: 10) {
                K9MarkdownBody(markdown: message)
                    .equatable()
                if task.status == .onHold {
                    handsOnTestButton(task)
                        .controlSize(.small)
                }
            }
        }
    }

    private func trackingPRCallout(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        K9Callout(
            hue: nil,
            symbolName: "info.circle",
            message: trackingExplanation,
            actions: {
                if nextStepOmitsRun(task, conflictState: conflictState) {
                    runButton(task, title: String(localized: "Run Task"))
                }
            }
        )
    }

    @ViewBuilder
    private func readyForPRBanner(task: TaskRecord, artifacts: TaskArtifacts) -> some View {
        let isReady = isReadyForPR(task: task, artifacts: artifacts)
        let offersMerge = ([.onHold, .needsDecision].contains(task.status) || (task.isFeatureEval && !isReady))
            && canMergeLocally(task: task, artifacts: artifacts)

        if task.isFeatureEval, task.repoGitHubSync, let createPRError = nonEmpty(task.lastError) {
            K9Callout(
                hue: .red,
                symbolName: "exclamationmark.triangle.fill",
                message: K9Failure.message(String(localized: "Couldn't create the PR."), reason: createPRError)
            )
        }
        if task.step != .openPR || offersMerge {
            K9Callout(
                hue: .green,
                symbolName: "checkmark.circle.fill",
                title: task.repoGitHubSync && isReady
                    ? String(localized: "Fix Verified, Ready for a PR")
                    : String(localized: "Changes Ready to Merge"),
                message: committedChangesText(task: task, artifacts: artifacts),
                actions: {
                    if offersMerge {
                        mergeIntoBaseButton(task, artifacts: artifacts)
                    }
                }
            )
        }
    }

    private func linkedPRBanner(task: TaskRecord, prNumber: Int) -> some View {
        let number = String(prNumber)
        let isStandaloneEvaluation = task.isFeatureEval && !task.hasGitHubItem
        let isInK9 = store.hasLocalPRTask(number: prNumber, repoKey: task.repoKey)
        let title: String = {
            guard task.hasCompetingPR else {
                return String(localized: "Handed off to PR #\(number)")
            }
            return isStandaloneEvaluation
                ? String(localized: "PR #\(number) also addresses this evaluation")
                : String(localized: "PR #\(number) also addresses this issue")
        }()
        let message: String = {
            if task.hasCompetingPR {
                return isStandaloneEvaluation
                    ? String(localized: "Autonomy is paused here. Keep one of them: archive this evaluation or close the PR.")
                    : String(localized: "Autonomy is paused here. Keep one of them: archive this issue or close the PR.")
            }
            if task.isLocal {
                return String(localized: "K9 created PR #\(number). The work continues there.")
            }
            return isStandaloneEvaluation
                ? String(localized: "This evaluation continues in PR #\(number). If this PR closes without merging, this evaluation returns here.")
                : String(localized: "This issue continues in PR #\(number). It returns here if the PR closes without merging.")
        }()

        return K9Callout(
            hue: task.hasCompetingPR ? .amber : nil,
            symbolName: task.hasCompetingPR ? "exclamationmark.triangle.fill" : "arrow.right.circle",
            title: title,
            message: message,
            actions: {
                openObjectButton(
                    String(localized: "Open PR #\(number)"),
                    symbolName: isInK9 ? "arrow.right.circle" : "arrow.up.right.square"
                ) {
                    store.openLinkedPR(for: task)
                }
            }
        )
    }

    private func linkedIssueBanner(issue: TaskRecord) -> some View {
        let number = String(issue.number)
        let hasIssueNumber = issue.hasGitHubItem
        let title: String = {
            if issue.hasCompetingPR {
                return hasIssueNumber
                    ? String(localized: "K9 is also working on Issue #\(number)")
                    : String(localized: "K9 is also working on \(issue.displayTag)")
            }
            if hasIssueNumber {
                return String(localized: "Resolves Issue #\(number)")
            }
            return issue.isLocal ? issue.displayTag : String(localized: "Implemented from an Evaluation")
        }()
        let message: String = {
            guard issue.hasCompetingPR else { return issue.title }
            return hasIssueNumber
                ? String(localized: "Autonomy is paused on that issue. Keep one of them: archive the issue or close this PR.")
                : String(localized: "Autonomy is paused on that evaluation. Keep one of them: archive the evaluation or close this PR.")
        }()
        let buttonTitle: String = {
            if hasIssueNumber {
                return String(localized: "Open Issue #\(number)")
            }
            return issue.isLocal ? String(localized: "Open Task") : String(localized: "Open Evaluation")
        }()

        return K9Callout(
            hue: issue.hasCompetingPR ? .amber : nil,
            symbolName: issue.hasCompetingPR ? "exclamationmark.triangle.fill" : "arrow.right.circle",
            title: title,
            message: message,
            actions: {
                openObjectButton(buttonTitle, symbolName: "arrow.right.circle") {
                    store.jumpToTaskDetail(issue)
                }
            }
        )
    }

    private func openObjectButton(
        _ title: String,
        symbolName: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            K9ActionButtonLabel(title: title, symbolName: symbolName)
        }
        .buttonStyle(K9QuietButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .padding(.trailing, -K9QuietButtonStyle.inset)
    }

    private func inertRepoBanner(task: TaskRecord) -> some View {
        let message: String
        if let key = task.repoKey, !key.isEmpty {
            message = String(localized: "Repository \(key) is not configured. Add it back in Settings › Projects, or archive the task.")
        } else {
            message = String(localized: "This task has no repository assigned. Archive it.")
        }

        return K9Callout(
            hue: task.status == .archived ? nil : .amber,
            symbolName: "shippingbox",
            title: String(localized: "No Repository"),
            message: message,
            actions: {
                if task.status != .archived {
                    calloutButton(title: String(localized: "Archive"), symbolName: "archivebox") {
                        store.requestArchive(task)
                    }
                }
            }
        )
    }

    private func physicalDeviceBanner(task: TaskRecord, hasWorktree: Bool) -> some View {
        K9Callout(
            hue: task.state.owner == .you ? .amber : nil,
            symbolName: "iphone",
            title: String(localized: "Physical Device Verification Recommended"),
            message: deviceTestAdvice(for: task),
            actions: {
                installOnDeviceButton(task, hasWorktree: hasWorktree)
            }
        )
    }

    @ViewBuilder
    private func installOnDeviceButton(_ task: TaskRecord, hasWorktree: Bool) -> some View {
        let installCommand = task.repoDeviceInstallCommand
        if !installCommand.isEmpty {
            taskActionButton(
                String(localized: "Install on iPhone"),
                symbolName: "iphone.and.arrow.forward",
                isLoading: store.installingTaskId == task.id,
                isBlocked: !hasWorktree,
                help: hasWorktree
                    ? String(localized: "Run \(installCommand) in this task's worktree to deploy to a connected iPhone")
                    : String(localized: "This task's worktree isn't on this Mac.")
            ) {
                Task { await store.installOnDevice(task) }
            }
        }
    }

    private func draftCard(draft: DraftRecord) -> some View {
        DraftReviewCard(
            store: store,
            draft: draft,
            onRequestPublishDraft: onRequestPublishDraft,
            onRequestDismissDraft: { draftToDismiss = $0 }
        )
        .id(draft.id)
    }

    private func fixesAppliedCard(_ fixes: [String]) -> some View {
        K9CollapsibleSection(
            title: String(localized: "Agent Fixes Applied"),
            count: fixes.count,
            isExpanded: isFixesExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                isFixesExpanded.toggle()
            }
        ) {
            EmptyView()
        } content: {
            IssueBulletList(items: fixes)
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(K9Layout.cardInset)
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
        let gallery: (RunCheckItem) -> ScreenshotLightboxContext? = { check in
            screenshotIndex(for: check, screenshotChecks: screenshotChecks, screenshots: screenshots).map { index in
                ScreenshotLightboxContext(
                    task: task,
                    screenshots: screenshots,
                    checks: screenshotChecks.isEmpty ? checks : screenshotChecks,
                    simulatorName: simulatorName,
                    initialIndex: index,
                    pairs: pairs,
                    allowsChat: allowsAgentChat(task)
                )
            }
        }
        let passedCount = checks.filter(\.passed).count
        let failedCount = checks.count - passedCount
        let staleHead = task.decisionBriefing?.staleHead
        let foldsPassed = failedCount > 0 && passedCount > 0
        let showsPassed = !foldsPassed || passedChecksShownTaskIds.contains(task.id)
        let leadingChecks = foldsPassed ? checks.filter { !$0.passed } : checks
        let foldedChecks = foldsPassed && showsPassed ? checks.filter(\.passed) : []
        let expansion = cardExpansion(
            "checks",
            taskId: task.id,
            opensByItself: failedCount > 0 && staleHead == nil && task.status != .archived,
            stored: Binding(get: { isChecksExpanded }, set: { isChecksExpanded = $0 })
        )

        return K9CollapsibleSection(
            title: String(localized: "Verification Checks"),
            isExpanded: expansion.wrappedValue,
            reduceMotion: reduceMotion,
            onToggle: {
                expansion.wrappedValue.toggle()
            }
        ) {
            if let staleHead {
                staleCommitBadge(staleHead)
            }
            if failedCount > 0 {
                K9StatusBadge(
                    text: String(localized: "\(passedCount) / \(checks.count) Passed · \(failedCount) Failed"),
                    tone: staleHead == nil ? .red : .gray,
                    symbolName: "xmark.circle.fill"
                )
            } else {
                K9StatusBadge(
                    text: String(localized: "\(passedCount) / \(checks.count) Passed"),
                    tone: staleHead == nil ? .green : .gray,
                    symbolName: "checkmark.circle.fill"
                )
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(leadingChecks.enumerated()), id: \.element.id) { index, check in
                    if index > 0 {
                        K9RowDivider(followsIcon: true)
                    }
                    checkRow(check, isStale: staleHead != nil, gallery: gallery)
                }
                if foldsPassed {
                    foldedChecksRow(
                        title: String(localized: "\(passedCount) checks passed"),
                        isExpanded: showsPassed
                    ) {
                        passedChecksShownTaskIds.formSymmetricDifference([task.id])
                    }
                }
                ForEach(foldedChecks) { check in
                    K9RowDivider(followsIcon: true)
                    checkRow(check, isStale: staleHead != nil, gallery: gallery)
                }
            }
            .padding(.top, 6)
        }
    }

    private func finishRequirementsRequest(_ requirements: [RequirementCheck]) -> String {
        let parts = requirements.map { requirement in
            requirement.evidence.isEmpty ? "- \(requirement.text)" : "- \(requirement.text)\n  \(requirement.evidence)"
        }
        return [
            String(localized: "The independent verifier found that this change does not do everything the request asks for. Finish the parts below, then commit locally. If a part should stay out, say why instead of changing code."),
            "",
            parts.joined(separator: "\n")
        ].joined(separator: "\n")
    }

    private func requirementsCard(task: TaskRecord, requirements: [RequirementCheck]) -> some View {
        let done = requirements.filter { $0.status == .done }
        let open = requirements.filter { $0.status != .done }
        let foldsDone = !open.isEmpty && !done.isEmpty
        let showsDone = !foldsDone || doneRequirementsShownTaskIds.contains(task.id)
        let expansion = cardExpansion(
            "requirements",
            taskId: task.id,
            opensByItself: open.contains { !$0.isAccepted } && task.status != .archived,
            stored: Binding(get: { isRequirementsExpanded }, set: { isRequirementsExpanded = $0 })
        )

        return K9CollapsibleSection(
            title: String(localized: "Requirements"),
            isExpanded: expansion.wrappedValue,
            reduceMotion: reduceMotion,
            onToggle: {
                expansion.wrappedValue.toggle()
            }
        ) {
            K9StatusBadge(
                text: String(localized: "\(done.count) / \(task.requirements.count) Done"),
                tone: done.count == task.requirements.count ? .green : .gray,
                symbolName: done.count == task.requirements.count
                    ? RequirementStatus.done.symbolName
                    : RequirementStatus.partial.symbolName
            )
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array((foldsDone ? open : requirements).enumerated()), id: \.offset) { index, requirement in
                    if index > 0 {
                        K9RowDivider(followsIcon: true)
                    }
                    requirementRow(requirement)
                        .padding(.horizontal, K9Layout.cardInset)
                        .padding(.vertical, 8)
                }
                if foldsDone {
                    foldedChecksRow(
                        title: String(localized: "\(done.count) requirements done"),
                        isExpanded: showsDone
                    ) {
                        doneRequirementsShownTaskIds.formSymmetricDifference([task.id])
                    }
                    if showsDone {
                        ForEach(Array(done.enumerated()), id: \.offset) { _, requirement in
                            K9RowDivider(followsIcon: true)
                            requirementRow(requirement)
                                .padding(.horizontal, K9Layout.cardInset)
                                .padding(.vertical, 8)
                        }
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    private func requirementRow(_ requirement: RequirementCheck) -> some View {
        HStack(alignment: .top, spacing: K9Layout.rowIconGap) {
            K9LineAlignedIcon(
                symbolName: requirement.status.symbolName,
                color: requirement.tone.symbolColor,
                boxWidth: 18,
                lineHeight: 16
            )
            .accessibilityLabel(requirement.status.displayLabel)

            VStack(alignment: .leading, spacing: 2) {
                Text(K9MarkdownBlock.inline(requirement.text))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let evidence = nonEmpty(requirement.evidence) {
                    Text(K9MarkdownBlock.inline(evidence))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            if requirement.status != .done {
                K9MetaTag(
                    text: requirement.isAccepted
                        ? String(localized: "\(requirement.status.displayLabel) · Accepted")
                        : requirement.status.displayLabel
                )
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func foldedChecksRow(
        title: String,
        count: Int? = nil,
        isExpanded: Bool,
        onToggle: @escaping () -> Void
    ) -> some View {
        K9RowDivider(followsIcon: true)
        K9DisclosureButton(title: title, count: count, isExpanded: isExpanded) {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion), onToggle)
        }
        .padding(.leading, K9Layout.rowTextInset)
        .padding(.vertical, 6)
    }

    private func checkRow(
        _ check: RunCheckItem,
        isStale: Bool,
        gallery: (RunCheckItem) -> ScreenshotLightboxContext?
    ) -> some View {
        let screenshot = gallery(check)
        return HStack(alignment: .top, spacing: K9Layout.rowIconGap) {
            K9LineAlignedIcon(
                symbolName: check.symbolName,
                color: isStale ? K9TextColor.secondary : check.tone.symbolColor,
                boxWidth: 18,
                lineHeight: 16
            )
            .accessibilityLabel(check.displayLabel)

            VStack(alignment: .leading, spacing: 2) {
                Text(check.name)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let notes = nonEmpty(check.notes) {
                    Text(K9MarkdownBlock.inline(notes))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            if let screenshot {
                Button {
                    onOpenLightbox(screenshot)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Screenshot"), symbolName: "photo", weight: .regular)
                }
                .buttonStyle(K9QuietButtonStyle())
                .fixedSize()
                .padding(.vertical, -5)
                .padding(.trailing, -K9QuietButtonStyle.inset)
            }
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 8)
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

    private func detailsMarkdownCard(_ markdown: String) -> some View {
        K9CollapsibleSection(
            title: String(localized: "Detailed Verification Notes"),
            isExpanded: isDetailsExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                isDetailsExpanded.toggle()
            }
        ) {
            EmptyView()
        } content: {
            K9MarkdownBody(markdown: markdown)
                .equatable()
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(K9Layout.cardInset)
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
            guard let path = nonEmpty(task.reportPath) else {
                return false
            }
            if let cached = fsFlagsByTaskId[task.id], cached.reportPath == path {
                return cached.reportExists
            }
            return false
        }()
        let canOpenRex = task.canOpenInRex || hasWorktree
        let offersHold = ![.archived, .onHold, .needsDecision].contains(task.status)
            && (!task.isFeatureEval || isReadyForPR(task: task, artifacts: artifacts))
        let showsUtilityButtons = includesPrimary ? inspectorWidth >= 680 : inspectorWidth >= 460
        let stacksBottomBar = includesPrimary && inspectorWidth < 460

        let menuBar = HStack(alignment: .center, spacing: 8) {
            bottomUtilityMenu(
                task: task,
                hasReport: hasReport,
                hasWorktree: hasWorktree,
                canOpenRex: canOpenRex,
                offersHold: offersHold
            )
            Spacer(minLength: 8)
            if includesPrimary {
                bottomPrimaryActions(
                    task: task,
                    artifacts: artifacts,
                    conflictState: conflictState
                )
            }
        }

        return Group {
            if showsUtilityButtons {
                ViewThatFits(in: .horizontal) {
                    ForEach([true, false], id: \.self) { showsUtilityTitles in
                        HStack(alignment: .center, spacing: 4) {
                            bottomUtilityButtons(
                                task: task,
                                hasReport: hasReport,
                                hasWorktree: hasWorktree,
                                canOpenRex: canOpenRex,
                                showsTitles: showsUtilityTitles
                            )
                            Spacer(minLength: 12)
                            bottomTaskButtons(task: task, offersHold: offersHold)
                                .padding(.trailing, includesPrimary ? 8 : 0)
                            if includesPrimary {
                                HStack(alignment: .center, spacing: 8) {
                                    bottomPrimaryActions(
                                        task: task,
                                        artifacts: artifacts,
                                        conflictState: conflictState
                                    )
                                }
                            }
                        }
                        .padding(.leading, -K9QuietButtonStyle.inset)
                    }
                    menuBar
                }
            } else if !stacksBottomBar {
                menuBar
            } else {
                K9FlowLayout(spacing: 8, lineSpacing: 6) {
                    bottomUtilityMenu(
                        task: task,
                        hasReport: hasReport,
                        hasWorktree: hasWorktree,
                        canOpenRex: canOpenRex,
                        offersHold: offersHold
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
        }
        .modifier(SideChatPillClearance(
            store: store,
            width: inspectorWidth,
            trailingInset: showsUtilityButtons && !includesPrimary ? K9QuietButtonStyle.inset : 0
        ))
        .k9PageColumn(width: inspectorWidth)
        .padding(.vertical, 8)
        .frame(minHeight: K9Layout.actionBarHeight)
        .background(K9Surface.panelBackground(colorScheme))
        .animation(nil, value: task.status)
        .animation(nil, value: task.evalStage)
    }

    @ViewBuilder
    private func bottomUtilityButtons(
        task: TaskRecord,
        hasReport: Bool,
        hasWorktree: Bool,
        canOpenRex: Bool,
        showsTitles: Bool
    ) -> some View {
        utilityButton(
            String(localized: "Report"),
            symbolName: "doc.text.magnifyingglass",
            showsTitle: showsTitles,
            label: String(localized: "Open HTML Report"),
            disabledReason: hasReport ? nil : String(localized: "This task has no report yet.")
        ) {
            store.openHTMLReport(for: task)
        }

        if task.hasGitHubItem {
            utilityButton(
                String(localized: "GitHub"),
                symbolName: "arrow.up.right.square",
                showsTitle: showsTitles,
                label: String(localized: "Open on GitHub")
            ) {
                store.openGitHubURL(for: task)
            }
        }

        utilityButton(
            String(localized: "Worktree"),
            symbolName: "folder",
            showsTitle: showsTitles,
            label: String(localized: "Reveal Worktree in Finder"),
            disabledReason: hasWorktree ? nil : String(localized: "This task's worktree isn't on this Mac.")
        ) {
            store.revealWorktreeInFinder(for: task)
        }

        utilityButton(
            String(localized: "Rex.app"),
            symbolName: showsTitles ? "arrow.up.forward.app" : "terminal",
            showsTitle: showsTitles,
            label: String(localized: "Open in Rex.app"),
            disabledReason: canOpenRex
                ? store.offlineReason
                : String(localized: "This task has no active Rex session or worktree yet.")
        ) {
            store.openInRex(for: task)
        }

        if task.isPR || task.isIssue || task.isFeatureEval || task.isLocal {
            utilityButton(
                String(localized: "K9 Agent"),
                symbolName: "sparkles",
                showsTitle: showsTitles,
                label: String(localized: "Open a new K9 Agent conversation with this task attached")
            ) {
                store.openInWorkbench(task)
            }
        }
    }

    private func bottomTaskButtons(task: TaskRecord, offersHold: Bool) -> some View {
        HStack(alignment: .center, spacing: 4) {
            if offersHold {
                holdButton(task, isQuiet: true)
            }

            if task.status != .archived && !task.isFeatureEval {
                taskActionButton(
                    String(localized: "Archive"),
                    symbolName: "archivebox",
                    isQuiet: true,
                    isLoading: store.isPerforming(.archiveTask, on: task.id),
                    help: String(localized: "Archive locally and clean up worktree & Rex tab (leaves GitHub item open)")
                ) {
                    store.requestArchive(task)
                }
            }
        }
    }

    private func utilityButton(
        _ title: String,
        symbolName: String,
        showsTitle: Bool,
        label: String,
        disabledReason: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            if showsTitle {
                K9ActionButtonLabel(title: title, symbolName: symbolName, weight: .regular)
            } else {
                Image(systemName: symbolName)
                    .font(.k9Icon(K9IconSize.standard, weight: .medium))
                    .k9IconSlot(14, height: 14)
            }
        }
        .buttonStyle(K9QuietButtonStyle())
        .fixedSize(horizontal: true, vertical: false)
        .k9Disabled(disabledReason, help: label)
        .accessibilityLabel(label)
    }

    private func bottomUtilityMenu(
        task: TaskRecord,
        hasReport: Bool,
        hasWorktree: Bool,
        canOpenRex: Bool,
        offersHold: Bool
    ) -> some View {
        let canArchive = task.status != .archived && !task.isFeatureEval
        let isBusy = store.isPerformingAction || store.offlineReason != nil

        return Menu {
            Button {
                store.openHTMLReport(for: task)
            } label: {
                Label(String(localized: "Open Report"), systemImage: "doc.text.magnifyingglass")
            }
            .disabled(!hasReport)

            if task.hasGitHubItem {
                Button {
                    store.openGitHubURL(for: task)
                } label: {
                    Label(String(localized: "Open on GitHub"), systemImage: "arrow.up.right.square")
                }
            }

            Button {
                store.revealWorktreeInFinder(for: task)
            } label: {
                Label(String(localized: "Reveal Worktree in Finder"), systemImage: "folder")
            }
            .disabled(!hasWorktree)

            if canOpenRex {
                Button {
                    store.openInRex(for: task)
                } label: {
                    Label(String(localized: "Open in Rex.app"), systemImage: "arrow.up.forward.app")
                }
                .disabled(store.offlineReason != nil)
            }

            if task.isPR || task.isIssue || task.isFeatureEval || task.isLocal {
                Button {
                    store.openInWorkbench(task)
                } label: {
                    Label(String(localized: "Ask K9 Agent"), systemImage: "sparkles")
                }
            }

            if offersHold || canArchive {
                Divider()
            }

            if offersHold {
                Button {
                    Task { await store.holdTask(task) }
                } label: {
                    Label(String(localized: "Hold"), systemImage: "pause.circle")
                }
                .disabled(isBusy)
            }

            if canArchive {
                Button {
                    store.requestArchive(task)
                } label: {
                    Label(String(localized: "Archive"), systemImage: "archivebox")
                }
                .disabled(isBusy)
            }
        } label: {
            K9ActionButtonLabel(title: String(localized: "Actions"), symbolName: "ellipsis", weight: .regular)
        }
        .menuStyle(.button)
        .buttonStyle(K9QuietButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.leading, -K9QuietButtonStyle.inset)
    }

    @ViewBuilder
    private func bottomPrimaryActions(
        task: TaskRecord,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState
    ) -> some View {
        let isYours = task.state.owner == .you
        let hasFailed = task.step == .handleFailure
        let isCIFailing = task.ciStatus == .failing
        if task.status == .archived {
            taskActionButton(
                String(localized: "Restore"),
                symbolName: "arrow.uturn.backward.circle",
                isLoading: store.isPerforming(.unarchiveTask, on: task.id)
            ) {
                Task { await store.unarchiveTask(task) }
            }
            rerunButton(task)
        } else if task.status == .onHold {
            taskActionButton(
                String(localized: "Resume Task"),
                symbolName: "play.circle",
                isLoading: store.isPerforming(.unholdTask, on: task.id)
            ) {
                Task { await store.unholdTask(task) }
            }
            runButton(task, title: String(localized: "Run Task"))
        } else if task.isFeatureEval && !task.isParkedForDecisionAfterRun && !isReadyForPR(task: task, artifacts: artifacts) {
            evaluationActions(task, isYours: isYours, hasFailed: hasFailed)
        } else if task.isRunningInRex {
            stopRunButton(task)
            answerInLiveRexButton(task)
        } else if task.isParkedForDecisionAfterRun {
            if task.isPR {
                closeOnGitHubButton(CloseTaskContext(task: task, defaultComment: ""))
            }
            holdButton(task)
            taskActionButton(
                task.openRequirements.isEmpty ? String(localized: "Approve") : String(localized: "Approve as Is"),
                symbolName: "checkmark.circle.fill",
                isFilled: task.openRequirements.isEmpty,
                isLoading: store.isPerforming(.dispatchTask, on: task.id)
            ) {
                Task { await store.approveTaskAfterRun(task.id) }
            }
            if !task.openRequirements.isEmpty {
                taskActionButton(
                    String(localized: "Finish the Rest"),
                    symbolName: "sparkles",
                    isFilled: true,
                    isLoading: store.sendingFollowupTaskId == task.id
                ) {
                    Task { await store.followupTask(task, message: finishRequirementsRequest(task.openRequirements)) }
                }
            }
        } else if task.status == .needsDecision {
            if task.kind == .issueFeature || task.kind == .issueBug {
                holdButton(task, isBlocked: store.implementingTaskId != nil)
                runButton(
                    task,
                    title: task.kind == .issueFeature ? String(localized: "Evaluate") : String(localized: "Reproduce"),
                    isBlocked: store.implementingTaskId != nil
                )
                implementButton(task, isFilled: true) {
                    Task { await store.implementIssue(task) }
                }
            } else {
                holdButton(task)
                runButton(task, title: String(localized: "Approve & Run"), isFilled: true)
            }
        } else if task.step == .confirmClose && task.hasGitHubItem {
            rerunButton(task)
            closeOnGitHubButton(makeCloseTaskContext(task: task, artifacts: artifacts))
        } else if !task.repoGitHubSync && canMergeLocally(task: task, artifacts: artifacts) {
            if task.isIssue && (task.status == .reproduced || task.status == .needsReview) {
                implementButton(task) {
                    triggerImplementIssue(task: task)
                }
            }
            if hasFailed {
                mergeIntoBaseButton(task, artifacts: artifacts)
                rerunButton(task, isFilled: true)
            } else {
                rerunButton(task)
                mergeIntoBaseButton(task, artifacts: artifacts, isFilled: isYours)
            }
        } else if task.repoGitHubSync && isReadyForPR(task: task, artifacts: artifacts) {
            rerunButton(task)
            if canMergeLocally(task: task, artifacts: artifacts) {
                mergeLocallyButton(task, artifacts: artifacts)
            }
            taskActionButton(
                String(localized: "Create PR…"),
                symbolName: "arrow.up.doc.fill",
                isFilled: true,
                isLoading: store.creatingPRTaskId == task.id,
                isBlocked: store.creatingPRTaskId != nil
            ) {
                onRequestCreatePR(makeCreatePRContext(task: task, artifacts: artifacts))
            }
        } else if !task.isPR && (task.isIssue || task.hasGitHubItem) && (task.status == .reproduced || task.status == .needsReview) {
            if task.hasGitHubItem {
                closeOnGitHubButton(makeCloseTaskContext(task: task, artifacts: artifacts))
            }
            rerunButton(task)
            if task.isIssue {
                implementButton(task, isFilled: true) {
                    triggerImplementIssue(task: task)
                }
            }
        } else if task.status == .closeRecommended && task.hasGitHubItem {
            rerunButton(task)
            closeOnGitHubButton(makeCloseTaskContext(task: task, artifacts: artifacts))
        } else if task.isPR && task.isCIFixLoopActive {
            taskActionButton(
                String(localized: "Stop Auto-Fix"),
                symbolName: "stop.fill",
                isLoading: store.isPerforming(.cancelFixCi, on: task.id)
            ) {
                Task { await store.cancelFixCILoop(for: task) }
            }
            if conflictState != .conflicting {
                mergePRButton(task, artifacts: artifacts, title: String(localized: "Merge PR…"))
            }
        } else if task.isPR && conflictState == .conflicting {
            if task.isAutoMergeArmed {
                cancelAutoMergeButton(task)
            }
            repairButton(
                task,
                title: String(localized: "Resolve Conflicts"),
                symbolName: "arrow.triangle.branch",
                isFilled: isYours
            )
        } else if task.isPR && task.isAutoMergeArmed {
            cancelAutoMergeButton(task)
            mergePRButton(task, artifacts: artifacts, title: String(localized: "Merge Now…"), ciWait: .nothing)
            if isCIFailing {
                fixCIButton(task, isFilled: isYours)
            }
        } else if task.isPR && task.status == .tracking {
            runButton(task, title: String(localized: "Run Task"))
            mergePRButton(task, artifacts: artifacts, title: String(localized: "Merge PR…"), isFilled: !isCIFailing)
            if isCIFailing {
                fixCIButton(task, isFilled: true)
            }
        } else if task.isPR && (task.status == .readyToMerge || task.status == .tookOverAndFixed || task.status == .needsDevice) {
            let pushesFixes = hasUnpushedFixes(task: task, artifacts: artifacts)
            rerunButton(task)
            mergePRButton(
                task,
                artifacts: artifacts,
                title: pushesFixes ? String(localized: "Push & Merge…") : String(localized: "Merge PR…"),
                pushesFixes: pushesFixes,
                isFilled: !isCIFailing
            )
            if isCIFailing {
                fixCIButton(task, isFilled: true)
            }
        } else if !task.isPR && task.hasGitHubItem && (task.status == .needsInfo || task.status == .failed) {
            closeOnGitHubButton(makeCloseTaskContext(task: task, artifacts: artifacts))
            if task.status == .failed && (task.kind == .issueBug || task.kind == .issueFeature) {
                rerunButton(task)
                implementButton(task, isFilled: true) {
                    triggerImplementIssue(task: task)
                }
            } else {
                if canMergeLocally(task: task, artifacts: artifacts) {
                    mergeLocallyButton(task, artifacts: artifacts)
                }
                rerunButton(task, isFilled: hasFailed)
            }
        } else if task.isPR && isCIFailing {
            rerunButton(task)
            fixCIButton(task, isFilled: isYours)
        } else {
            if canMergeLocally(task: task, artifacts: artifacts) {
                mergeLocallyButton(task, artifacts: artifacts)
            }
            rerunButton(task, isFilled: hasFailed)
        }
    }

    @ViewBuilder
    private func evaluationActions(_ task: TaskRecord, isYours: Bool, hasFailed: Bool) -> some View {
        let isPending = isEvaluationRunPending(task)
        let waitReason = isPending ? String(localized: "Available once the current run finishes.") : nil
        holdButton(
            task,
            isBlocked: isPending,
            help: waitReason ?? (task.hasGitHubItem
                ? String(localized: "Moves it out of Your Turn. A new comment on the issue brings it back.")
                : nil)
        )
        rejectEvaluationButton(task)
        handsOnTestButton(task, isBlocked: isPending, help: waitReason)
        if task.isRunningInRex {
            stopRunButton(task, reservesWidthOf: approveEvaluationTitle(for: task))
            answerInLiveRexButton(task)
        } else {
            approveEvaluationButton(
                task,
                isFilled: isYours && !hasFailed,
                isBlocked: isPending,
                help: waitReason
            )
        }
        if hasFailed {
            rerunButton(task, isFilled: true)
        }
    }

    @ViewBuilder
    private func taskActionButton(
        _ title: String,
        symbolName: String,
        role: ButtonRole? = nil,
        isFilled: Bool = false,
        isQuiet: Bool = false,
        isLoading: Bool = false,
        isBlocked: Bool = false,
        help: String? = nil,
        reservesWidthOf alternative: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let weight: Font.Weight = isFilled ? .semibold : (isQuiet ? .regular : .medium)
        let button = Button(role: role, action: action) {
            ZStack {
                if let alternative {
                    K9ActionButtonLabel(title: alternative, symbolName: symbolName, weight: .semibold)
                        .hidden()
                }
                K9ActionButtonLabel(
                    title: title,
                    symbolName: symbolName,
                    weight: weight,
                    isLoading: isLoading
                )
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .k9Disabled(store.offlineReason, when: store.isPerformingAction || isBlocked, help: help)

        if isFilled {
            button.buttonStyle(.k9Primary)
        } else if isQuiet {
            button.buttonStyle(K9QuietButtonStyle())
        } else {
            button.buttonStyle(.k9Filled)
        }
    }

    private func rerunButton(_ task: TaskRecord, isFilled: Bool = false) -> some View {
        taskActionButton(
            String(localized: "Rerun"),
            symbolName: "arrow.clockwise",
            isFilled: isFilled,
            isLoading: store.isPerforming(.rerunTask, on: task.id)
        ) {
            Task { await store.rerunTask(task.id) }
        }
    }

    private func runButton(
        _ task: TaskRecord,
        title: String,
        isFilled: Bool = false,
        isBlocked: Bool = false
    ) -> some View {
        taskActionButton(
            title,
            symbolName: "play.fill",
            isFilled: isFilled,
            isLoading: store.isPerforming(.dispatchTask, on: task.id),
            isBlocked: isBlocked
        ) {
            Task { await store.approveAndRunTask(task.id) }
        }
    }

    private func stopRunButton(_ task: TaskRecord, reservesWidthOf alternative: String? = nil) -> some View {
        taskActionButton(
            String(localized: "Stop Run"),
            symbolName: "stop.fill",
            role: .destructive,
            isLoading: store.isPerforming(.killTask, on: task.id),
            reservesWidthOf: alternative
        ) {
            Task { await store.killTask(task.id) }
        }
    }

    @ViewBuilder
    private func answerInLiveRexButton(_ task: TaskRecord) -> some View {
        if task.status == .awaitingInput && store.inspectorTab != .liveRex {
            Button {
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    store.inspectorTab = .liveRex
                }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Open in Live Rex"),
                    symbolName: "terminal",
                    weight: .semibold
                )
            }
            .buttonStyle(.k9Primary)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func holdButton(
        _ task: TaskRecord,
        isQuiet: Bool = false,
        isBlocked: Bool = false,
        help: String? = nil
    ) -> some View {
        taskActionButton(
            String(localized: "Hold"),
            symbolName: "pause.circle",
            isQuiet: isQuiet,
            isLoading: store.isPerforming(.holdTask, on: task.id),
            isBlocked: isBlocked,
            help: help ?? (task.hasGitHubItem
                ? String(localized: "Put on hold. A new reply or commit wakes it up.")
                : String(localized: "Moves it out of Your Turn until you resume it."))
        ) {
            Task { await store.holdTask(task) }
        }
    }

    private func implementButton(
        _ task: TaskRecord,
        isFilled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        taskActionButton(
            task.kind == .issueFeature
                ? String(localized: "Implement & Prepare PR")
                : String(localized: "Fix & Prepare PR"),
            symbolName: "hammer.fill",
            isFilled: isFilled,
            isLoading: store.implementingTaskId == task.id,
            isBlocked: store.implementingTaskId != nil,
            action: action
        )
    }

    private func closeOnGitHubButton(_ context: CloseTaskContext) -> some View {
        taskActionButton(
            context.task.isPR ? String(localized: "Close PR…") : String(localized: "Close Issue…"),
            symbolName: "xmark.octagon",
            role: .destructive
        ) {
            onRequestCloseTask(context)
        }
    }

    private func mergeIntoBaseButton(
        _ task: TaskRecord,
        artifacts: TaskArtifacts,
        isFilled: Bool = false
    ) -> some View {
        mergeLocallyButton(
            task,
            artifacts: artifacts,
            title: String(localized: "Merge into \(task.effectiveBaseBranch)…"),
            isFilled: isFilled
        )
    }

    private func mergeLocallyButton(
        _ task: TaskRecord,
        artifacts: TaskArtifacts,
        title: String = String(localized: "Merge Locally…"),
        isFilled: Bool = false
    ) -> some View {
        taskActionButton(
            title,
            symbolName: "arrow.triangle.merge",
            isFilled: isFilled,
            isLoading: store.mergingLocalTaskId == task.id,
            isBlocked: store.mergingLocalTaskId != nil
        ) {
            onRequestMergeLocal(makeMergeLocalContext(task: task, artifacts: artifacts))
        }
    }

    private func mergePRButton(
        _ task: TaskRecord,
        artifacts: TaskArtifacts,
        title: String,
        pushesFixes: Bool? = nil,
        ciWait: MergeCIWait? = nil,
        isFilled: Bool = false
    ) -> some View {
        let isTracking = task.status == .tracking
        return taskActionButton(title, symbolName: "arrow.triangle.merge", isFilled: isFilled) {
            onRequestMergePR(
                MergePRContext(
                    task: task,
                    decisionCard: isTracking ? nil : artifacts.decisionCard,
                    diffSummary: artifacts.diffSummary,
                    pushFixes: pushesFixes ?? (!isTracking && artifacts.diffSummary?.hasAheadCommits == true),
                    defaultCIWait: ciWait
                )
            )
        }
    }

    private func cancelAutoMergeButton(_ task: TaskRecord) -> some View {
        taskActionButton(
            String(localized: "Cancel Auto-Merge"),
            symbolName: "clock.badge.xmark",
            isLoading: store.isPerforming(.cancelAutoMerge, on: task.id)
        ) {
            Task { await store.cancelAutoMerge(task) }
        }
    }

    private func fixCIButton(_ task: TaskRecord, isFilled: Bool) -> some View {
        repairButton(
            task,
            title: String(localized: "Fix CI"),
            symbolName: "wrench.and.screwdriver.fill",
            isFilled: isFilled
        )
    }

    private func repairButton(
        _ task: TaskRecord,
        title: String,
        symbolName: String,
        isFilled: Bool
    ) -> some View {
        taskActionButton(
            title,
            symbolName: symbolName,
            isFilled: isFilled,
            isLoading: store.fixingCITaskId == task.id,
            isBlocked: store.fixingCITaskId != nil
        ) {
            Task { await store.fixCI(for: task) }
        }
    }

    private func rejectEvaluationButton(_ task: TaskRecord) -> some View {
        taskActionButton(String(localized: "Reject…"), symbolName: "xmark.circle", role: .destructive) {
            onRequestRejectEvaluation(RejectEvaluationContext(task: task))
        }
    }

    private func handsOnTestButton(_ task: TaskRecord, isBlocked: Bool = false, help: String? = nil) -> some View {
        taskActionButton(
            task.evalTestedAt == nil
                ? String(localized: "Run Hands-on Test")
                : String(localized: "Rerun Hands-on Test"),
            symbolName: "hand.tap",
            isLoading: store.testingEvaluationTaskId == task.id,
            isBlocked: isBlocked || store.testingEvaluationTaskId != nil,
            help: help
        ) {
            Task { await store.testEvaluation(task) }
        }
    }

    private func approveEvaluationTitle(for task: TaskRecord) -> String {
        switch (task.repoGitHubSync, task.hasBlockingRelatedPR) {
        case (true, true): String(localized: "Approve & Create PR…")
        case (true, false): String(localized: "Approve & Create PR")
        case (false, true): String(localized: "Approve & Implement…")
        case (false, false): String(localized: "Approve & Implement")
        }
    }

    private func approveEvaluationButton(
        _ task: TaskRecord,
        isFilled: Bool,
        isBlocked: Bool,
        help: String? = nil
    ) -> some View {
        taskActionButton(
            approveEvaluationTitle(for: task),
            symbolName: "checkmark.circle.fill",
            isFilled: isFilled,
            isLoading: store.approvingEvaluationTaskId == task.id,
            isBlocked: isBlocked || store.approvingEvaluationTaskId != nil,
            help: help,
            reservesWidthOf: String(localized: "Stop Run")
        ) {
            triggerApproveEvaluation(task: task)
        }
    }

    private var emptyInspector: some View {
        K9EmptyState(
            symbolName: "doc.text",
            title: String(localized: "Select a Task"),
            message: String(localized: "Pick a task to see its next step, checks, screenshots, and live Rex output here.")
        )
    }

    private func cardExpansion(
        _ card: String,
        taskId: String,
        opensByItself: Bool,
        stored: Binding<Bool>
    ) -> Binding<Bool> {
        guard opensByItself else { return stored }
        let key = "\(taskId)|\(card)"
        return Binding(
            get: { !foldedCardKeys.contains(key) },
            set: { isExpanded in
                foldedCardKeys = isExpanded
                    ? foldedCardKeys.subtracting([key])
                    : foldedCardKeys.union([key])
            }
        )
    }

    private func isEvaluationRunPending(_ task: TaskRecord) -> Bool {
        task.isRunningInRex
            || task.status == .queued
            || task.status == .triaging
            || task.evalStageEnum == .implementing
    }

    private func worktreeBranchName(for task: TaskRecord) -> String {
        nonEmpty(task.branchName)
            ?? (task.hasGitHubItem ? "k9/issue-\(String(task.number))" : "k9/\(task.baseTaskId)")
    }

    private func worktreeExists(for task: TaskRecord) -> Bool {
        guard let path = nonEmpty(task.worktreePath) else { return false }
        if let cached = fsFlagsByTaskId[task.id], cached.worktreePath == path {
            return cached.worktreeExists
        }
        return task.status != .archived
    }

    private func mergedFixes(task: TaskRecord, runResult: RunResult?) -> [String] {
        if let resultFixes = runResult?.fixesAppliedByAgent, !resultFixes.isEmpty {
            return resultFixes
        }
        return task.fixes
    }

    private func mentions(_ text: String, prNumber: Int) -> Bool {
        text.range(of: "#\(prNumber)(?!\\d)", options: .regularExpression) != nil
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
        MergeLocalContext(
            task: task,
            decisionCard: artifacts.decisionCard,
            diffSummary: artifacts.diffSummary,
            defaultMessage: nonEmpty(artifacts.runResult?.prTitle) ?? task.title,
            branchName: worktreeBranchName(for: task)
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
        return CreatePRContext(
            task: task,
            decisionCard: artifacts.decisionCard,
            diffSummary: artifacts.diffSummary,
            defaultTitle: defaultTitle,
            defaultBody: defaultBody,
            branchName: worktreeBranchName(for: task)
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

private struct DecisionCardContent {
    struct TextRow {
        let title: String
        let markdown: String
    }

    let texts: [TextRow]
    let scope: String?
    let verified: [String]?
    let gaps: [String]?
    let caveats: [String]
    let files: [String]

    var hasVerification: Bool {
        verified?.isEmpty == false
            || gaps?.isEmpty == false
            || !caveats.isEmpty
            || (texts.isEmpty && scope != nil)
    }

    var isEmpty: Bool {
        texts.isEmpty && !hasVerification && files.isEmpty
    }

    init(
        task: TaskRecord,
        card: DecisionCard,
        diffSummary: WorktreeDiffSummary?,
        briefing: DecisionBriefing?,
        saidAbove: DecisionSaidTexts
    ) {
        let briefingTexts = DecisionSaidTexts([briefing?.why, briefing?.whatChanged])

        func unsaid(_ title: String, _ text: String) -> TextRow? {
            DecisionSaidTexts.normalized(text).isEmpty || briefingTexts.contains(text) || saidAbove.contains(text)
                ? nil
                : TextRow(title: title, markdown: text)
        }

        func unsaid(_ items: [String], in briefingItems: [String]?) -> [String]? {
            guard !items.isEmpty else { return [] }
            let said = DecisionSaidTexts(briefingItems ?? [])
            return items.allSatisfy(said.contains) ? nil : items
        }

        let splitsProblem = [card.problemSolved, card.solutionSummary].contains { !DecisionSaidTexts.normalized($0).isEmpty }
        texts = splitsProblem
            ? [
                unsaid(
                    task.isPR
                        ? String(localized: "Problem Fixed")
                        : (task.isFeatureEval ? String(localized: "Requirement") : String(localized: "Reported Problem")),
                    card.problemSolved
                ),
                unsaid(
                    task.isPR ? String(localized: "Solution & Effect") : String(localized: "Findings & Outcome"),
                    card.solutionSummary
                )
            ].compactMap { $0 }
            : [unsaid(String(localized: "What Changed & Impact"), card.problemAndImpact)].compactMap { $0 }

        let scopeText = DecisionSaidTexts.normalized(card.scopeSummary)
        scope = scopeText.isEmpty
            || card.scopeSummary == diffSummary?.statLabel
            || scopeText == briefing.map { DecisionSaidTexts.normalized($0.scope) }
            ? nil
            : card.scopeSummary

        verified = unsaid(card.verifiedHighlights, in: briefing?.verified)
        gaps = unsaid(card.unverifiedGaps, in: briefing?.gaps)
        caveats = unsaid(card.reviewCaveats, in: briefing?.tradeoffs) ?? []

        let changedFiles = diffSummary.flatMap { $0.files.isEmpty ? nil : $0.files } ?? card.filesChanged
        files = Set(changedFiles) == Set(briefing?.files ?? []) ? [] : changedFiles
    }
}

private struct CICheckRowView: View {
    let check: CICheckItem
    let onOpen: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var url: String? {
        guard let url = check.url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty else { return nil }
        return url
    }

    private var detail: String? {
        guard let workflow = check.workflow, !workflow.isEmpty, workflow != check.name else { return nil }
        return workflow
    }

    var body: some View {
        if let url {
            Button {
                onOpen(url)
            } label: {
                row
                    .background(
                        K9RowBackground(isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
                            .padding(4)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHovered = hovering
            }
            .help(String(localized: "Open CI job on GitHub"))
            .contextMenu {
                Button(String(localized: "Open on GitHub")) {
                    onOpen(url)
                }
                Button(String(localized: "Copy Link")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url, forType: .string)
                }
            }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(alignment: .center, spacing: K9Layout.rowIconGap) {
            Image(systemName: check.symbolName)
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(check.tone.symbolColor)
                .k9IconSlot(18)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(check.name)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                if let detail {
                    Text(detail)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.secondary)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)

            Spacer(minLength: 8)

            Text(check.stateLabel)
                .font(.k9(.meta))
                .foregroundStyle(check.tone == .red ? K9Hue.red.textColor : K9TextColor.secondary)
                .lineLimit(1)

            if url != nil {
                Image(systemName: "arrow.up.right.square")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 8)
    }
}

private struct RelatedPRRowView: View {
    let pr: RelatedPRRecord
    let isLocalPR: Bool
    let colorScheme: ColorScheme
    let onOpen: () -> Void
    let onOpenURL: (String) -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: "#\(pr.number)")
                    .font(.k9(.meta, weight: .medium))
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
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 8)

                if let author = pr.author, !author.isEmpty {
                    HStack(alignment: .center, spacing: 6) {
                        K9AvatarView(login: author, size: 18)
                        Text(verbatim: author)
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }

                Image(systemName: isLocalPR ? "chevron.right" : "arrow.up.right.square")
                    .font(
                        isLocalPR
                            ? .k9Icon(K9IconSize.mini, weight: .semibold)
                            : .k9Icon(K9IconSize.compact, weight: .medium)
                    )
                    .foregroundStyle(isHovered ? K9TextColor.primary : K9TextColor.tertiary)
                    .k9IconSlot(14)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, K9Layout.cardInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                K9RowBackground(isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
                    .padding(4)
            )
            .contentShape(Rectangle())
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
        .contextMenu {
            if isLocalPR {
                Button(String(localized: "Open in K9"), action: onOpen)
            }
            if !pr.url.isEmpty {
                Button(String(localized: "Open on GitHub")) {
                    onOpenURL(pr.url)
                }
                Button(String(localized: "Copy Link")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pr.url, forType: .string)
                }
            }
        }
    }
}

private struct DraftReviewCard: View {
    @Bindable var store: K9Store
    let draft: DraftRecord
    let onRequestPublishDraft: (DraftRecord) -> Void
    let onRequestDismissDraft: (DraftRecord) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.inspector.draftExpanded") private var isDecidedDraftExpanded = true
    @State private var isPendingDraftExpanded = true
    @State private var guidanceText: String = ""

    private var isRegenerating: Bool {
        store.regeneratingDraftId == draft.id
    }

    private var isExpanded: Bool {
        draft.status == .pending ? isPendingDraftExpanded : isDecidedDraftExpanded
    }

    var body: some View {
        K9CollapsibleSection(
            title: String(localized: "GitHub Draft #\(String(draft.id)) · \(store.targetLabel(for: draft))"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                if draft.status == .pending {
                    isPendingDraftExpanded.toggle()
                } else {
                    isDecidedDraftExpanded.toggle()
                }
            }
        ) {
            K9StatusBadge(
                text: draft.status.displayLabel,
                tone: draft.status.tone,
                symbolName: draft.status.symbolName
            )
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                K9MarkdownBody(markdown: draft.body)
                    .equatable()
                    .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                    .k9QuoteSurface()

                if draft.status == .pending {
                    K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                        TextField(
                            String(localized: "How to rewrite it (optional)"),
                            text: $guidanceText,
                            prompt: Text(String(localized: "How to rewrite it (optional)")).foregroundStyle(K9TextColor.tertiary)
                        )
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.caption))
                        .frame(minWidth: 160, maxWidth: .infinity)
                        .k9Disabled(store.offlineReason, when: isRegenerating)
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
                                isLoading: isRegenerating
                            )
                        }
                        .buttonStyle(.k9Filled)
                        .fixedSize(horizontal: true, vertical: false)
                        .k9Disabled(store.offlineReason, when: isRegenerating || store.isPerformingAction)
                    }

                    K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                        Text(String(localized: "Created \(draft.relativeCreatedAge) ago"))
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                    } trailing: {
                        K9FlowLayout(spacing: 8, lineSpacing: 6) {
                            Button(role: .destructive) {
                                onRequestDismissDraft(draft)
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "Dismiss Draft…"),
                                    symbolName: "xmark",
                                    isLoading: store.isPerforming(.dismissDraft, on: draft.taskId)
                                )
                            }
                            .buttonStyle(.k9Filled)
                            .fixedSize()
                            .k9Disabled(store.offlineReason, when: store.isPerformingAction)

                            Button {
                                onRequestPublishDraft(draft)
                            } label: {
                                K9ActionButtonLabel(title: String(localized: "Approve & Publish…"), symbolName: "paperplane.fill")
                            }
                            .buttonStyle(.k9Filled)
                            .fixedSize()
                            .k9Disabled(store.offlineReason, when: store.isPerformingAction)
                        }
                    }
                }
            }
            .padding(.horizontal, K9Layout.cardInset)
            .padding(.top, 10)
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

private struct InspectorShaTag: View {
    let sha: String

    @State private var isCopied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sha, forType: .string)
            isCopied = true
        } label: {
            K9MetaTag(
                text: String(sha.prefix(7)),
                symbolName: isCopied ? "checkmark" : "number",
                monospaced: true
            )
        }
        .buttonStyle(K9TagButtonStyle())
        .help("\(String(localized: "Copy")) \(sha)")
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }
}

private struct SideChatPillClearance: ViewModifier {
    let store: K9Store
    let width: CGFloat
    let trailingInset: CGFloat

    private var overlap: CGFloat {
        guard store.isSideChatPillInActionBar else { return -trailingInset }
        let pillReach = K9Layout.floatingInset - K9Layout.panelMargin + store.sideChatPillWidth + 8
        return max(pillReach - K9Layout.pageColumnInset(for: width), -trailingInset)
    }

    func body(content: Content) -> some View {
        content.padding(.trailing, overlap)
    }
}

@Observable
private final class OverviewScrollState {
    var isScrolled = false
}

private struct InspectorTopFade: View {
    let scroll: OverviewScrollState

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        K9EdgeFade(color: K9Surface.panelBackground(colorScheme))
            .opacity(scroll.isScrolled ? 1 : 0)
            .animation(K9Motion.hoverEase, value: scroll.isScrolled)
    }
}

private final class OverviewPageIdentity {
    var isScrolled = false
    private var taskId: String?
    private var generation = 0

    func value(for taskId: String) -> Int {
        if self.taskId != taskId {
            if isScrolled {
                generation += 1
                isScrolled = false
            }
            self.taskId = taskId
        }
        return generation
    }
}
