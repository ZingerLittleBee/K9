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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var inspectorWidth: CGFloat = 700
    @State private var highlightsExpandedByTaskId: [String: Bool] = [:]
    @State private var changedFilesExpandedByTaskId: [String: Bool] = [:]
    @K9StoredExpansion("k9.inspector.ciChecksExpanded") private var isCIChecksExpanded = false
    @State private var ciChecksExpandedByTaskId: [String: Bool] = [:]
    @K9StoredExpansion("k9.inspector.relatedPRsExpanded") private var isRelatedPRsExpanded = true
    @K9StoredExpansion("k9.inspector.evaluationExpanded") private var isEvaluationExpanded = true
    @K9StoredExpansion("k9.inspector.checksExpanded") private var isChecksExpanded = false
    @K9StoredExpansion("k9.inspector.fixesExpanded") private var isFixesExpanded = false
    @K9StoredExpansion("k9.inspector.detailsExpanded") private var isDetailsExpanded = false
    @State private var foldedCardKeys: Set<String> = []
    @State private var draftToDismiss: DraftRecord?
    @State private var staleDecisionCardExpandedByTaskId: [String: Bool] = [:]
    @K9StoredExpansion("k9.inspector.decisionCardExpanded") private var isDecisionCardExpanded = true
    @State private var issueGuidanceByTaskId: [String: String] = [:]
    @State private var fsFlagsByTaskId: [String: TaskFSFlags] = [:]
    @State private var overviewPageIdentity = OverviewPageIdentity()

    private static let overviewTopAnchorId = "k9-inspector-overview-top"
    private static let commentsAnchorId = "k9-inspector-comments"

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
        .background(K9Surface.canvasBackground(colorScheme))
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
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - inspectorWidth) >= 1 {
                inspectorWidth = width
            }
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

    private var horizontalContentPadding: CGFloat {
        K9Layout.pageGutter(for: inspectorWidth)
    }

    private func taskInspector(task: TaskRecord) -> some View {
        let artifacts = store.artifacts(for: task.id)
        let hasWorktree = worktreeExists(for: task)
        let conflictState = task.isPR ? task.mergeConflictState(diffSummary: artifacts.diffSummary) : .unknown
        let showsAgentTab = allowsAgentChat(task)
        let showsLiveRexTab = task.canOpenInRex || task.status != .archived
        let showsTabBar = showsAgentTab || showsLiveRexTab || store.isSecondarySidebarCollapsed || onBackToList != nil
        let turn = K9TurnGroup.of(task, diffSummary: artifacts.diffSummary)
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
                    artifacts: artifacts,
                    conflictState: conflictState,
                    hasWorktree: hasWorktree
                )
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
                K9CompactBackButton(title: backLabel ?? String(localized: "Back"), action: onBackToList)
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
            }
        }
        .padding(.horizontal, horizontalContentPadding)
        .frame(height: K9TextScale.shared.scaled(42))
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
            return task.isRunningInRex ? .dot(task.status.tone, label: task.status.displayLabel) : nil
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
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState,
        hasWorktree: Bool
    ) -> some View {
        let runResult = artifacts.runResult
        let simulator = store.simulator(for: task.simulatorUdid)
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
            && turn.map { [.decideAfterRun, .approveRun, .issueDirection].contains($0) } == true

        return ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: K9Layout.cardGap) {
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
                    .padding(.top, 12)
                    .id(Self.overviewTopAnchorId)

                    if let turn {
                        nextStepCard(
                            task: task,
                            group: turn,
                            artifacts: artifacts,
                            conflictState: conflictState,
                            replies: store.drafts(for: task.id),
                            openQuestions: cardCoversDecision ? issueBrief?.openQuestions ?? [] : nil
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
                        interruptionErrorBanner(task: task, conflictState: conflictState)
                    }

                    if let pendingDecision = task.pendingDecisionAfterRun,
                       !task.isParkedForDecisionAfterRun,
                       [.queued, .triaging, .running, .awaitingInput, .needsDecision, .failed, .stalled].contains(task.status) {
                        decisionAfterRunNote(task: task, reason: pendingDecision)
                    }

                    if task.isPR && task.status == .tracking {
                        trackingPRCallout(task: task, conflictState: conflictState)
                    }

                    if needsDevice && task.isIOSRepo {
                        physicalDeviceBanner(task: task, hasWorktree: hasWorktree)
                    }

                    if isReadyForPR(task: task, artifacts: artifacts)
                        || (!task.repoGitHubSync && canMergeLocally(task: task, artifacts: artifacts))
                        || (task.isLocal && canMergeLocally(task: task, artifacts: artifacts))
                    {
                        readyForPRBanner(task: task, artifacts: artifacts)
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

                    if let prNumber = task.linkedPrNumber, task.isHandedToPR || task.hasCompetingPR {
                        linkedPRBanner(task: task, prNumber: prNumber)
                    }

                    if task.isPR {
                        ForEach(store.linkedIssues(for: task)) { issue in
                            linkedIssueBanner(issue: issue)
                        }
                    }

                    if task.isPR && task.isStacked && task.status != .archived {
                        StackedPRCardView(store: store, task: task, onRequestMergeStack: onRequestMergeStack)
                    }

                    if task.latestCommentAt != nil || task.acceptsGitHubComments {
                        TaskCommentsCardView(store: store, task: task)
                            .id(Self.commentsAnchorId)
                    }

                    if task.isPR && task.status != .archived && task.reviewThreads.contains(where: { !$0.isResolved }) {
                        ReviewThreadsCardView(store: store, task: task)
                    }

                    if task.isFeatureEval && task.status != .archived && !isReadyForPR(task: task, artifacts: artifacts) {
                        featureEvaluationCard(task: task)
                    }

                    if let briefing = task.decisionBriefing,
                       !(isUnprocessed && briefing.attention.isEmpty && !briefing.hasAnalysis) {
                        DecisionBriefingCardView(
                            briefing: briefing,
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
                        fixesAppliedCard(fixes)
                    }

                    if let markdown = nonEmpty(runResult?.detailsMarkdown) {
                        detailsMarkdownCard(markdown)
                    }

                    if let usage = store.taskApiUsageByTaskId[task.id], !usage.entries.isEmpty {
                        TaskApiUsageCardView(usage: usage, reduceMotion: reduceMotion)
                    }

                    DecisionTrailCardView(store: store, taskId: task.id, reduceMotion: reduceMotion)
                }
                .padding(.horizontal, horizontalContentPadding)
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

    private func githubSyncLabel(_ task: TaskRecord) -> some View {
        let isRefreshing = store.refreshingTaskIds.contains(task.id)
        let offlineReason = store.offlineReason
        return TimelineView(.periodic(from: .now, by: 5)) { context in
            if isRefreshing {
                HStack(alignment: .center, spacing: 4) {
                    K9Spinner()
                    Text(String(localized: "Refreshing from GitHub…"))
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
                .frame(minHeight: 20)
            } else {
                K9TextButton(
                    title: task.githubSyncedAtDate.map {
                        String(localized: "GitHub synced \(K9Formatter.formatAge($0, relativeTo: context.date)) ago")
                    } ?? String(localized: "Not synced with GitHub yet"),
                    symbolName: "arrow.clockwise",
                    style: .meta,
                    isQuiet: true,
                    disabledReason: offlineReason
                ) {
                    Task { await store.refreshTaskFromGitHub(task.id, force: true) }
                }
                .help(offlineReason ?? String(localized: "Refresh this task from GitHub"))
            }
        }
    }

    private func identityText(for task: TaskRecord) -> String {
        let tag = task.displayTag
        guard !task.repoLabelSuffix.isEmpty, tag.hasSuffix(task.repoLabelSuffix) else { return tag }
        return String(tag.dropLast(task.repoLabelSuffix.count))
    }

    private func heroSection(
        task: TaskRecord,
        simulator: SimulatorLease?,
        conflictState: MergeConflictState,
        hasAheadCommits: Bool,
        headline: String?,
        summary: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                K9FlowLayout(spacing: 6, lineSpacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        K9Octicon(name: task.kind.octiconName, size: 16)
                            .foregroundStyle(K9TextColor.secondary)
                        Text(verbatim: identityText(for: task))
                            .font(.k9(.caption, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let repo = store.repoTag(for: task) {
                        K9MetaTag(text: repo, symbolName: "shippingbox")
                            .k9Help(nonEmpty(task.repoSlug))
                    }
                    if !task.isLocal, let branch = nonEmpty(task.branchName) {
                        K9MetaTag(text: branch, symbolName: "arrow.triangle.branch", monospaced: true)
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
            } trailing: {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(localized: "Updated \(task.relativeUpdatedAge) ago"))
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                    if task.hasGitHubItem && task.status != .archived {
                        githubSyncLabel(task)
                    }
                }
            }

            Text(task.title)
                .id(task.id)
                .font(.k9(inspectorWidth < 520 ? .title : .largeTitle, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .tracking(-0.3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            if let headline {
                Text(K9MarkdownBlock.inline(headline))
                    .id(task.id)
                    .font(.k9(.body))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
            }

            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                K9FlowLayout(spacing: 6, lineSpacing: 6) {
                    K9StatusBadge(
                        text: task.effectiveStatusDisplayLabel(hasAheadCommits: hasAheadCommits),
                        tone: task.effectiveStatusTone(hasAheadCommits: hasAheadCommits),
                        symbolName: task.effectiveStatusSymbolName(hasAheadCommits: hasAheadCommits)
                    )
                    if task.isPR && task.isAutoMergeArmed && !task.isWaitingForAutoMerge {
                        K9StatusBadge(
                            text: String(localized: "Auto-Merge"),
                            tone: .blue,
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
                        K9MetaTag(text: String(localized: "Auto-PR"), symbolName: "arrow.up.doc.fill")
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
                                text: tier.displayLabel,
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
                    if !task.author.isEmpty {
                        K9MetaTag(text: "@\(task.author)", avatarLogin: task.author)
                    }
                    if let sha = task.shortSha {
                        K9MetaTag(text: sha, symbolName: "number", monospaced: true)
                    }
                    if task.isPR, let additions = task.additions, let deletions = task.deletions {
                        K9DiffStat(additions: additions, deletions: deletions, changedFiles: task.changedFiles)
                    }
                    if task.isPR && task.rebaseAttempts > 0 {
                        K9MetaTag(text: String(localized: "Rebases: \(String(task.rebaseAttempts))"))
                    }
                    if task.rexSessionId != nil {
                        K9MetaTag(text: task.rexDisplayTabLabel, symbolName: "terminal")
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
                K9Card {
                    K9MarkdownBody(markdown: summary)
                        .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                }
            }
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
        .buttonStyle(.bordered)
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
            hue: task.effectiveStatusTone.hue,
            symbolName: task.effectiveStatusSymbolName,
            title: task.isRejected ? String(localized: "Rejected & Archived") : task.effectiveStatusDisplayLabel,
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
            hue: task.status.tone.hue,
            symbolName: task.status.symbolName,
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

        return K9Callout(
            hue: state.tone.hue,
            symbolName: state.symbolName,
            title: String(localized: "Merge Conflict with \(task.baseRef)"),
            message: task.awaitsHeadApproval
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
                            HStack(alignment: .center, spacing: 6) {
                                ForEach(files, id: \.self) { filePath in
                                    K9MetaTag(
                                        text: URL(fileURLWithPath: filePath).lastPathComponent,
                                        symbolName: "doc.text",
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
        diffSummary: WorktreeDiffSummary?,
        conflictState: MergeConflictState
    ) -> some View {
        let staleHead = task.decisionBriefing?.staleHead
        let isExpanded = staleHead == nil
            ? isDecisionCardExpanded
            : (staleDecisionCardExpandedByTaskId[task.id] ?? false)

        return K9CollapsibleSectionCard(
            title: String(localized: "Decision Summary"),
            symbolName: "text.badge.checkmark",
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
            decisionCardFacts(
                task: task,
                card: card,
                verdict: task.effectiveVerdict(for: card, conflictState: conflictState),
                diffSummary: diffSummary,
                staleHead: staleHead
            )
        } content: {
            decisionCardContent(task: task, card: card, diffSummary: diffSummary)
                .padding(K9Layout.cardInset)
        }
    }

    private func decisionCardFacts(
        task: TaskRecord,
        card: DecisionCard,
        verdict: EffectiveVerdict,
        diffSummary: WorktreeDiffSummary?,
        staleHead: String?
    ) -> some View {
        K9FlowLayout(spacing: 6, lineSpacing: 4) {
            if let staleHead {
                staleCommitBadge(staleHead)
            }
            K9StatusBadge(
                text: verdict.displayLabel,
                tone: staleHead == nil ? verdict.tone : .gray,
                symbolName: verdict.symbolName
            )
            K9StatusBadge(
                text: card.riskLevel.displayLabel,
                tone: card.riskLevel.tone,
                style: .subtleDot
            )
            .k9Help(nonEmpty(card.riskReason))
            if let diffSummary {
                K9DiffStat(
                    additions: diffSummary.insertions,
                    deletions: diffSummary.deletions,
                    changedFiles: diffSummary.fileCount
                )
            }
            Button {
                Task { await store.refreshDecisionSummary(for: task) }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Refresh"),
                    symbolName: "arrow.clockwise",
                    isLoading: store.refreshingSummaryTaskId == task.id
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .k9Disabled(
                store.offlineReason,
                when: store.refreshingSummaryTaskId != nil,
                help: String(localized: "Refresh Decision Summary")
            )
        }
    }

    private func decisionCardContent(
        task: TaskRecord,
        card: DecisionCard,
        diffSummary: WorktreeDiffSummary?
    ) -> some View {
        let changedFiles = mergedChangedFiles(card: card, diffSummary: diffSummary)
        let problemText = nonEmpty(card.problemSolved)
        let solutionText = nonEmpty(card.solutionSummary)
        let scopeText = card.scopeSummary == diffSummary?.statLabel ? nil : nonEmpty(card.scopeSummary)
        let hasVerificationDetails = !card.verifiedHighlights.isEmpty
            || !card.unverifiedGaps.isEmpty
            || !card.reviewCaveats.isEmpty

        return VStack(alignment: .leading, spacing: 14) {
            if problemText != nil || solutionText != nil {
                if let problemText {
                    decisionTextBlock(
                        title: task.isPR
                            ? String(localized: "Problem Fixed")
                            : (task.isFeatureEval ? String(localized: "Requirement") : String(localized: "Reported Problem")),
                        symbolName: task.isPR ? "exclamationmark.bubble" : (task.isFeatureEval ? "lightbulb.max" : "ladybug"),
                        markdown: problemText
                    )
                }

                if problemText != nil && solutionText != nil {
                    Divider()
                }

                if let solutionText {
                    decisionTextBlock(
                        title: task.isPR ? String(localized: "Solution & Effect") : String(localized: "Findings & Outcome"),
                        symbolName: task.isPR ? "checkmark.circle" : "doc.text.magnifyingglass",
                        markdown: solutionText
                    )
                }
            } else if !card.problemAndImpact.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "What Changed & Impact"))
                        .font(.k9(.meta, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                    K9MarkdownBody(markdown: card.problemAndImpact)
                        .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                }
            }

            if let scopeText {
                Text(K9MarkdownBlock.inline(scopeText))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
            }

            if hasVerificationDetails || !changedFiles.isEmpty {
                Divider()
            }

            if hasVerificationDetails {
                decisionVerificationSection(task: task, card: card)
            }

            if !changedFiles.isEmpty {
                decisionChangedFilesSection(task: task, changedFiles: changedFiles)
            }
        }
    }

    private func decisionGroupLabel(
        title: String,
        symbolName: String,
        symbolColor: Color = K9TextColor.secondary
    ) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.compact, weight: .medium))
                .foregroundStyle(symbolColor)
                .k9IconSlot(14, height: 14)
                .accessibilityHidden(true)
            Text(title)
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
        }
    }

    private func decisionTextBlock(title: String, symbolName: String, markdown: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            decisionGroupLabel(title: title, symbolName: symbolName)
            K9MarkdownBody(markdown: markdown)
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
        }
    }

    private func decisionVerificationSection(task: TaskRecord, card: DecisionCard) -> some View {
        let isExpanded = highlightsExpandedByTaskId[task.id] ?? false
        let stacksWells = inspectorWidth < 560
        let wellsLayout = stacksWells
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))

        return VStack(alignment: .leading, spacing: 8) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 4) {
                K9DisclosureButton(title: String(localized: "Verification"), isExpanded: isExpanded) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        highlightsExpandedByTaskId[task.id] = !isExpanded
                    }
                }
            } trailing: {
                K9FlowLayout(spacing: 6, lineSpacing: 4) {
                    if !card.verifiedHighlights.isEmpty {
                        K9MetaTag(
                            text: String(localized: "\(card.verifiedHighlights.count) verified"),
                            symbolName: "checkmark.circle"
                        )
                    }
                    if !card.unverifiedGaps.isEmpty {
                        K9MetaTag(
                            text: String(localized: "\(card.unverifiedGaps.count) blind spots"),
                            symbolName: "eye.slash"
                        )
                    }
                    if !card.reviewCaveats.isEmpty {
                        K9MetaTag(
                            text: String(localized: "\(card.reviewCaveats.count) caveats"),
                            symbolName: "info.circle"
                        )
                    }
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    wellsLayout {
                        decisionWell(
                            title: String(localized: "Verified"),
                            symbolName: "checkmark.circle.fill",
                            symbolColor: K9Hue.green.symbolColor,
                            items: card.verifiedHighlights,
                            emptyText: String(localized: "No automated verification highlights recorded."),
                            fillsHeight: !stacksWells
                        )
                        decisionWell(
                            title: String(localized: "Blind Spots"),
                            symbolName: "eye.slash",
                            items: card.unverifiedGaps,
                            emptyText: String(localized: "No blind spots reported."),
                            fillsHeight: !stacksWells
                        )
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    if !card.reviewCaveats.isEmpty {
                        decisionWell(
                            title: String(localized: "Review Caveats"),
                            symbolName: "info.circle",
                            items: card.reviewCaveats
                        )
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func decisionWell(
        title: String,
        symbolName: String,
        symbolColor: Color = K9TextColor.secondary,
        items: [String],
        emptyText: String = "",
        fillsHeight: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            decisionGroupLabel(title: title, symbolName: symbolName, symbolColor: symbolColor)
            if items.isEmpty {
                Text(emptyText)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                IssueBulletList(items: items)
            }
        }
        .padding(K9Layout.wellInset)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .k9WellSurface()
    }

    private func decisionChangedFilesSection(task: TaskRecord, changedFiles: [String]) -> some View {
        let isExpanded = changedFilesExpandedByTaskId[task.id] ?? false
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                K9DisclosureButton(title: String(localized: "Changed Files"), isExpanded: isExpanded) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        changedFilesExpandedByTaskId[task.id] = !isExpanded
                    }
                }
                K9CountBadge(count: changedFiles.count)
            }

            if isExpanded {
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

    private func ciChecksCard(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        let status = task.ciStatus ?? CIStatus.none
        let sortedChecks = task.ciChecks.sorted { lhs, rhs in
            let rank: (CICheckItem) -> Int = { item in
                if item.isFailing { return 0 }
                if item.isActionRequired { return 1 }
                if item.isPending { return 2 }
                return 3
            }
            return rank(lhs) < rank(rhs)
        }
        let opensByItself = status == .failing || status == .actionRequired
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

        return K9CollapsibleSectionCard(
            title: String(localized: "GitHub CI Checks"),
            symbolName: "gearshape.2",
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

                ForEach(Array(sortedChecks.enumerated()), id: \.element.id) { idx, check in
                    CICheckRowView(check: check) { url in
                        store.openURL(url)
                    }
                    if idx < sortedChecks.count - 1 {
                        K9RowDivider(followsIcon: true)
                    }
                }
            }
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

    private func interruptionErrorBanner(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        let nextStepOmitsRerun = task.isPR
            && (conflictState == .conflicting || task.isAutoMergeArmed || task.isCIFixLoopActive)
        let titleText: String = task.retryCount > 0
            ? String(localized: "Interrupted After \(String(task.retryCount))/\(String(task.maxRetries)) Auto-Retries")
            : (task.status == .failed ? String(localized: "Run Failed") : String(localized: "Run Stalled"))

        return K9Callout(
            hue: task.status.tone.hue,
            symbolName: task.status.symbolName,
            title: titleText,
            message: nonEmpty(task.lastError) ?? nonEmpty(task.summary) ?? String(localized: "The agent stopped unexpectedly."),
            actions: {
                if nextStepOmitsRerun || task.rexSessionId != nil {
                    K9FlowLayout(spacing: 8, lineSpacing: 6) {
                        if task.rexSessionId != nil {
                            openLiveRexButton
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
        .buttonStyle(.bordered)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func awaitingInputCallout(task: TaskRecord) -> some View {
        K9Callout(
            hue: task.status.tone.hue,
            symbolName: task.status.symbolName,
            title: String(localized: "Action Needed in Rex"),
            message: nonEmpty(task.liveActivity)
                ?? String(localized: "The agent waits for you to confirm something or to trust its folder."),
            actions: {
                Button {
                    store.openInRex(for: task)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Open in Rex.app"), symbolName: "arrow.up.forward.app")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .k9Disabled(store.offlineReason)
            }
        )
    }

    @ViewBuilder
    private func decisionGuidance(task: TaskRecord, openQuestions: [String]) -> some View {
        let engineLabel = K9HarnessMark.displayTitle(for: store.defaultEngine(for: task))
        let isActionableIssue = !task.isPR && (task.kind == .issueFeature || task.kind == .issueBug)
        let guidance: String = {
            if isActionableIssue {
                return task.kind == .issueFeature
                    ? String(localized: "Run \(engineLabel) in Rex to implement this feature and prepare a PR, evaluate it first, or hold it.")
                    : String(localized: "Run \(engineLabel) in Rex to fix this bug and prepare a PR, reproduce it first, or hold it.")
            }
            if task.isParkedForDecisionAfterRun {
                return task.capturesScreenshots
                    ? String(localized: "K9 ran this PR. Review its screenshots and report, then approve to continue (verification and pushing K9's fixes follow your autonomy settings), hold it, or close it.")
                    : String(localized: "K9 ran this PR. Review its report, then approve to continue (verification and pushing K9's fixes follow your autonomy settings), hold it, or close it.")
            }
            return task.isIOSRepo
                ? String(localized: "Approve to create an isolated worktree, lease an available simulator, and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives.")
                : String(localized: "Approve to create an isolated worktree and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives.")
        }()
        if !openQuestions.isEmpty {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "questionmark.circle")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .k9IconSlot(14, height: 14)
                    .accessibilityHidden(true)
                Text(String(localized: "Open Questions"))
                    .font(.k9(.meta, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            .foregroundStyle(K9TextColor.secondary)
            .padding(.top, 4)
            IssueBulletList(items: openQuestions)
                .padding(.bottom, 4)
        }
        Text(guidance)
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func nextStepCard(
        task: TaskRecord,
        group: K9TurnGroup,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState,
        replies: [DraftRecord],
        openQuestions: [String]?
    ) -> some View {
        let isYours = group.owner == .you
        let headline: String = {
            switch group {
            case .decideAfterRun, .approveRun, .issueDirection:
                return nonEmpty(task.decisionReason) ?? group.headline
            case .queued:
                return task.pausedProjectNotice ?? group.headline
            default:
                return group.headline
            }
        }()
        let nextTask = isYours ? store.nextWaitingItem(after: task.id)?.task : nil
        let handoff = isYours ? store.turnHandoff.flatMap { $0.nextItemId == task.id ? $0 : nil } : nil
        return K9Card {
            VStack(alignment: .leading, spacing: 8) {
                if let handoff {
                    K9Callout(hue: .green, symbolName: "checkmark.circle.fill", message: handoff.message)
                }
                HStack(alignment: .center, spacing: 8) {
                    K9StatusBadge(text: group.owner.title, tone: group.tone)
                        .fixedSize()
                    Text(group.title)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
                Text(K9MarkdownBlock.inline(headline))
                    .font(.k9(.title, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let openQuestions {
                    VStack(alignment: .leading, spacing: 4) {
                        decisionGuidance(task: task, openQuestions: openQuestions)
                    }
                }
                if group == .merge, !replies.isEmpty {
                    mergeCommentsBlock(replies)
                }
                if task.isIssue, [.reproduced, .needsReview].contains(task.status) {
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
                } else if task.isFeatureEval,
                          !isReadyForPR(task: task, artifacts: artifacts),
                          !isEvaluationRunPending(task) {
                    agentGuidanceField(for: task, isBlocked: store.approvingEvaluationTaskId != nil) {
                        triggerApproveEvaluation(task: task)
                    }
                }
                Divider()
                HStack(alignment: .center, spacing: 8) {
                    K9FlowLayout(spacing: 8, lineSpacing: 6) {
                        bottomPrimaryActions(
                            task: task,
                            artifacts: artifacts,
                            conflictState: conflictState
                        )
                    }
                    Spacer(minLength: 8)
                    if let nextTask {
                        HStack(alignment: .center, spacing: 4) {
                            Text(String(localized: "Then opens \(nextTask.displayNumber)"))
                            Image(systemName: "arrow.right.circle")
                                .font(.k9Icon(K9IconSize.compact, weight: .medium))
                                .accessibilityHidden(true)
                        }
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .help(String(localized: "After you act on this task, K9 opens the next one waiting on you."))
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Next step"))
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
            )
        )
        .textFieldStyle(.roundedBorder)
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
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(String(localized: "Comment Sent with the Merge"))
                            .font(.k9(.meta, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                        Button(role: .destructive) {
                            draftToDismiss = draft
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Don't Send…"),
                                symbolName: "xmark",
                                isLoading: store.isPerforming(.dismissDraft, on: draft.taskId)
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .k9Disabled(store.offlineReason, when: store.isPerformingAction)
                    }
                    Text(draft.body)
                        .font(.k9(.body))
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(K9Layout.wellInset)
            }
        }
        .k9WellSurface()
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
        let waitsForYou = hasBlocking && K9TurnGroup.of(task)?.owner == .you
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

        return K9CollapsibleSectionCard(
            title: String(localized: "Related PRs"),
            symbolName: "link",
            isExpanded: expansion.wrappedValue,
            reduceMotion: reduceMotion,
            onToggle: {
                expansion.wrappedValue.toggle()
            }
        ) {
            K9CountBadge(count: relatedPRs.count)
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
                K9Callout(
                    hue: waitsForYou ? .amber : nil,
                    symbolName: hasBlocking ? "exclamationmark.triangle.fill" : "info.circle",
                    message: hasBlocking
                        ? String(localized: "An open or merged PR already references this issue. Review it before implementing to avoid duplicate work.")
                        : String(localized: "Previously closed PRs referenced this issue.")
                )
                .padding(K9Layout.cardInset)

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
        let expansion = cardExpansion(
            "evaluation",
            taskId: task.id,
            opensByItself: K9TurnGroup.of(task)?.owner == .you,
            stored: Binding(get: { isEvaluationExpanded }, set: { isEvaluationExpanded = $0 })
        )

        return K9CollapsibleSectionCard(
            title: String(localized: "Evaluation"),
            symbolName: "lightbulb.max",
            isExpanded: expansion.wrappedValue,
            reduceMotion: reduceMotion,
            onToggle: {
                expansion.wrappedValue.toggle()
            }
        ) {
            if let recommendation = task.evalRecommendationEnum {
                K9StatusBadge(
                    text: recommendation.displayLabel,
                    tone: recommendation.tone,
                    symbolName: recommendation.symbolName
                )
                .fixedSize(horizontal: true, vertical: false)
            }
            if task.evalTestedAt != nil {
                K9StatusBadge(
                    text: String(localized: "Hands-on Tested"),
                    tone: .green,
                    symbolName: "checkmark.circle.fill"
                )
                .fixedSize(horizontal: true, vertical: false)
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                Text(evaluationStageSubtitle(task: task, isRunning: isRunning))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if isRunning || isImplementing {
                    evaluationProgressBlock(task: task, isRunning: isRunning)
                } else {
                    handsOnTestCallout(task: task)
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
                    .buttonStyle(.bordered)
                    .fixedSize(horizontal: true, vertical: false)

                    if task.status == .onHold {
                        rejectEvaluationButton(task)
                        approveEvaluationButton(task, isFilled: false, isBlocked: isImplementing)
                    }
                }
                .controlSize(.small)
            }
            .padding(K9Layout.cardInset)
        }
        .animation(nil, value: task.status)
        .animation(nil, value: task.evalStage)
        .animation(nil, value: task.progressPercent)
    }

    private func evaluationProgressBlock(task: TaskRecord, isRunning: Bool) -> some View {
        let title: String = {
            switch task.evalStageEnum {
            case .implementing:
                return task.repoGitHubSync
                    ? String(localized: "Implementing, Then Creating a PR")
                    : String(localized: "Implementing Locally")
            case .testing:
                return String(localized: "Hands-on Test in Progress")
            default:
                return String(localized: "Read-Only Evaluation in Progress")
            }
        }()
        let step = task.pausedProjectNotice
            ?? nonEmpty(task.progressStep)
            ?? nonEmpty(task.liveActivity)
            ?? (task.status == .queued
                ? String(localized: "Queued. K9 starts it when a slot frees up.")
                : String(localized: "Working…"))

        return HStack(alignment: .top, spacing: K9Layout.rowIconGap) {
            K9Spinner(size: .area)
                .k9IconSlot(18, height: 16)

            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(.k9(.caption, weight: .medium))
                            .foregroundStyle(K9TextColor.primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if task.clampedProgress > 0 {
                            Text(verbatim: "\(task.clampedProgress)%")
                                .font(.k9(.meta, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(K9TextColor.secondary)
                        }
                    }

                    Text(step)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(step)
                }

                K9ProgressBar(percent: task.clampedProgress)
                    .opacity(isRunning ? 1 : K9Layout.disabledOpacity)
            }
        }
        .padding(K9Layout.wellInset)
        .frame(maxWidth: .infinity, minHeight: K9TextScale.shared.scaled(68), alignment: .leading)
        .k9WellSurface()
    }

    private func evaluationStageSubtitle(task: TaskRecord, isRunning: Bool) -> String {
        if task.evalStageEnum == .implementing {
            if let step = nonEmpty(task.progressStep), isRunning {
                return task.repoGitHubSync
                    ? String(localized: "Approved. K9 implements it and then creates a PR. Now: \(step)")
                    : String(localized: "Approved. K9 implements it locally. Now: \(step)")
            }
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

    private func handsOnTestCallout(task: TaskRecord) -> some View {
        let isRecommended = task.evalNeedsHandsOnTest && task.evalTestedAt == nil
        let testedAge = task.evalTestedAt.map { K9Formatter.formatAge($0) }
        let plan = isRecommended ? nonEmpty(task.evalHandsOnTestPlan) : nil
        let title: String = {
            if isRecommended {
                return String(localized: "Hands-on Test Recommended")
            }
            return testedAge != nil
                ? String(localized: "Hands-on Test Completed")
                : String(localized: "Read-Only Evaluation")
        }()
        let message: String = {
            if let plan {
                return plan
            }
            if let testedAge {
                return String(localized: "Tested \(testedAge) ago. Rerun the test if the requirements changed.")
            }
            return task.isIOSRepo
                ? String(localized: "K9 only read the code, without a build or the Simulator. Run a hands-on test when you need more certainty.")
                : String(localized: "K9 only read the code, without a build or tests. Run a hands-on test when you need more certainty.")
        }()

        return K9Callout(
            hue: isRecommended && K9TurnGroup.of(task)?.owner == .you ? .amber : nil,
            symbolName: isRecommended
                ? "exclamationmark.triangle.fill"
                : (testedAge != nil ? "checkmark.circle.fill" : "info.circle"),
            title: title,
            message: message,
            isAgentText: plan != nil,
            actions: {
                if task.status == .onHold {
                    handsOnTestButton(task)
                        .controlSize(.small)
                }
            }
        )
    }

    private func trackingPRCallout(task: TaskRecord, conflictState: MergeConflictState) -> some View {
        let nextStepOmitsRun = conflictState == .conflicting || task.isAutoMergeArmed || task.isCIFixLoopActive
        return K9Callout(
            hue: nil,
            symbolName: "eye",
            title: String(localized: "Tracking Only"),
            message: String(localized: "You opened this PR, so K9 only follows its CI and merge conflicts. Run the task when you want K9 to check or fix it."),
            actions: {
                if nextStepOmitsRun {
                    runButton(task, title: String(localized: "Run Task"))
                }
            }
        )
    }

    private func readyForPRBanner(task: TaskRecord, artifacts: TaskArtifacts) -> some View {
        let isReady = isReadyForPR(task: task, artifacts: artifacts)
        let showsCreatePR = task.repoGitHubSync && isReady
        let nextStepOmitsMerge = [.onHold, .needsDecision].contains(task.status) || (task.isFeatureEval && !isReady)
        let createPRError = task.isFeatureEval && task.repoGitHubSync ? nonEmpty(task.lastError) : nil
        let commitCount = artifacts.diffSummary?.aheadCommits.count ?? 0
        let facts = [
            commitCount > 0 ? String(localized: "\(commitCount) commits") : nil,
            artifacts.diffSummary?.statLabel
        ].compactMap { $0 }.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: K9Layout.cardGap) {
            if let createPRError {
                K9Callout(
                    hue: .red,
                    symbolName: "exclamationmark.triangle.fill",
                    message: K9Failure.message(String(localized: "Couldn't create the PR."), reason: createPRError)
                )
            }
            K9Callout(
                hue: .green,
                symbolName: "checkmark.circle.fill",
                title: showsCreatePR
                    ? String(localized: "Fix Verified, Ready for a PR")
                    : String(localized: "Changes Ready to Merge"),
                message: facts.isEmpty
                    ? String(localized: "K9 committed the changes on \(worktreeBranchName(for: task)).")
                    : facts,
                actions: {
                    if nextStepOmitsMerge, canMergeLocally(task: task, artifacts: artifacts) {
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
        .buttonStyle(.bordered)
        .fixedSize(horizontal: true, vertical: false)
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
        let installCommand = task.repoDeviceInstallCommand
        let advice = String(localized: "Simulator verification completed, but hardware-dependent behavior should be verified on a real iPhone.")
        let setupHint = String(localized: "To install from K9, set a device install command for this repository in Settings › Projects.")

        return K9Callout(
            hue: K9TurnGroup.of(task)?.owner == .you ? .amber : nil,
            symbolName: "iphone",
            title: String(localized: "Physical Device Verification Recommended"),
            message: installCommand.isEmpty ? "\(advice)\n\(setupHint)" : advice,
            actions: {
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
        )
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
        K9CollapsibleSectionCard(
            title: String(localized: "Agent Fixes Applied"),
            symbolName: "wrench.and.screwdriver",
            isExpanded: isFixesExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                isFixesExpanded.toggle()
            }
        ) {
            K9CountBadge(count: fixes.count)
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
        let lightboxChecks = screenshotChecks.isEmpty ? checks : screenshotChecks
        let passedCount = checks.filter(\.passed).count
        let failedCount = checks.count - passedCount
        let staleHead = task.decisionBriefing?.staleHead
        let expansion = cardExpansion(
            "checks",
            taskId: task.id,
            opensByItself: failedCount > 0 && staleHead == nil && task.status != .archived,
            stored: Binding(get: { isChecksExpanded }, set: { isChecksExpanded = $0 })
        )

        return K9CollapsibleSectionCard(
            title: String(localized: "Verification Checks"),
            symbolName: "checkmark.seal",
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
            VStack(spacing: 0) {
                ForEach(Array(checks.enumerated()), id: \.element.id) { idx, check in
                    HStack(alignment: .top, spacing: K9Layout.rowIconGap) {
                        K9LineAlignedIcon(
                            symbolName: check.symbolName,
                            color: staleHead == nil ? check.tone.symbolColor : K9TextColor.secondary,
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
                                K9ActionButtonLabel(title: String(localized: "Screenshot"), symbolName: "photo")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                        }
                    }
                    .padding(.horizontal, K9Layout.cardInset)
                    .padding(.vertical, 8)

                    if idx < checks.count - 1 {
                        K9RowDivider(followsIcon: true)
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

    private func detailsMarkdownCard(_ markdown: String) -> some View {
        K9CollapsibleSectionCard(
            title: String(localized: "Detailed Verification Notes"),
            symbolName: "doc.plaintext",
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
        let showsFullUtilityBar = includesPrimary ? inspectorWidth >= 680 : inspectorWidth >= 460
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
            if showsFullUtilityBar {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 0) {
                        HStack(alignment: .center, spacing: 8) {
                            bottomUtilityButtons(
                                task: task,
                                hasReport: hasReport,
                                hasWorktree: hasWorktree,
                                canOpenRex: canOpenRex,
                                offersHold: offersHold
                            )
                        }
                        Spacer(minLength: includesPrimary ? 8 : 0)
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
        .padding(.horizontal, horizontalContentPadding)
        .padding(.vertical, 8)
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
        offersHold: Bool
    ) -> some View {
        let canArchive = task.status != .archived && !task.isFeatureEval

        utilityButton(
            String(localized: "Report"),
            symbolName: "doc.text.magnifyingglass",
            label: String(localized: "Open HTML Report"),
            disabledReason: hasReport ? nil : String(localized: "This task has no report yet.")
        ) {
            store.openHTMLReport(for: task)
        }

        if task.hasGitHubItem {
            utilityButton(
                String(localized: "GitHub"),
                symbolName: "arrow.up.right.square",
                label: String(localized: "Open on GitHub")
            ) {
                store.openGitHubURL(for: task)
            }
        }

        utilityButton(
            String(localized: "Worktree"),
            symbolName: "folder",
            label: String(localized: "Reveal Worktree in Finder"),
            disabledReason: hasWorktree ? nil : String(localized: "This task's worktree isn't on this Mac.")
        ) {
            store.revealWorktreeInFinder(for: task)
        }

        utilityButton(
            String(localized: "Rex.app"),
            symbolName: "arrow.up.forward.app",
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
                label: String(localized: "Open a new K9 Agent conversation with this task attached")
            ) {
                store.openInWorkbench(task)
            }
        }

        if offersHold || canArchive {
            Divider()
                .frame(height: 16)
        }

        if offersHold {
            holdButton(task)
        }

        if canArchive {
            taskActionButton(
                String(localized: "Archive"),
                symbolName: "archivebox",
                isLoading: store.isPerforming(.archiveTask, on: task.id),
                help: String(localized: "Archive locally and clean up worktree & Rex tab (leaves GitHub item open)")
            ) {
                store.requestArchive(task)
            }
        }
    }

    private func utilityButton(
        _ title: String,
        symbolName: String,
        label: String,
        disabledReason: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            K9ActionButtonLabel(title: title, symbolName: symbolName)
        }
        .buttonStyle(.bordered)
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
            K9ActionButtonLabel(title: String(localized: "Actions"), symbolName: "ellipsis")
        }
        .menuStyle(.borderedButton)
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func bottomPrimaryActions(
        task: TaskRecord,
        artifacts: TaskArtifacts,
        conflictState: MergeConflictState
    ) -> some View {
        let group = K9TurnGroup.of(task, diffSummary: artifacts.diffSummary)
        let isYours = group?.owner == .you
        let hasFailed = group == .failed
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
        } else if task.isFeatureEval && !isReadyForPR(task: task, artifacts: artifacts) {
            evaluationActions(task, isYours: isYours, hasFailed: hasFailed)
        } else if task.isRunningInRex {
            stopRunButton(task)
            answerInLiveRexButton(task)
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
                if task.isParkedForDecisionAfterRun && task.hasGitHubItem {
                    closeOnGitHubButton(CloseTaskContext(task: task, defaultComment: ""))
                }
                holdButton(task)
                if task.isParkedForDecisionAfterRun {
                    taskActionButton(
                        String(localized: "Approve"),
                        symbolName: "checkmark.circle.fill",
                        isFilled: true,
                        isLoading: store.isPerforming(.dispatchTask, on: task.id)
                    ) {
                        Task { await store.approveTaskAfterRun(task.id) }
                    }
                } else {
                    runButton(task, title: String(localized: "Approve & Run"), isFilled: true)
                }
            }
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
            let pushesFixes = artifacts.diffSummary?.hasAheadCommits == true || conflictState == .resolvedLocally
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
        isLoading: Bool = false,
        isBlocked: Bool = false,
        help: String? = nil,
        reservesWidthOf alternative: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let button = Button(role: role, action: action) {
            ZStack {
                if let alternative {
                    K9ActionButtonLabel(title: alternative, symbolName: symbolName, weight: .semibold)
                        .hidden()
                }
                K9ActionButtonLabel(
                    title: title,
                    symbolName: symbolName,
                    weight: isFilled ? .semibold : .medium,
                    isLoading: isLoading
                )
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .k9Disabled(store.offlineReason, when: store.isPerformingAction || isBlocked, help: help)

        if isFilled {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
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
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func holdButton(_ task: TaskRecord, isBlocked: Bool = false, help: String? = nil) -> some View {
        taskActionButton(
            String(localized: "Hold"),
            symbolName: "pause.circle",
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

    private func mergedChangedFiles(card: DecisionCard, diffSummary: WorktreeDiffSummary?) -> [String] {
        if let files = diffSummary?.files, !files.isEmpty {
            return files
        }
        return card.filesChanged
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
                        K9RowBackground(kind: .place, isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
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

            K9StatusBadge(text: check.stateLabel, tone: check.tone)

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
                K9RowBackground(kind: .place, isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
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
        K9CollapsibleSectionCard(
            title: String(localized: "GitHub Draft #\(String(draft.id)) · \(store.targetLabel(for: draft))"),
            symbolName: "doc.text",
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
                    .padding(K9Layout.wellInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .k9WellSurface()

                if draft.status == .pending {
                    K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                        TextField(String(localized: "How to rewrite it (optional)"), text: $guidanceText)
                            .textFieldStyle(.roundedBorder)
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
                        .buttonStyle(.bordered)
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
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .k9Disabled(store.offlineReason, when: store.isPerformingAction)

                            Button {
                                onRequestPublishDraft(draft)
                            } label: {
                                K9ActionButtonLabel(title: String(localized: "Approve & Publish…"), symbolName: "paperplane.fill")
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .k9Disabled(store.offlineReason, when: store.isPerformingAction)
                        }
                    }
                }
            }
            .controlSize(.small)
            .padding(K9Layout.cardInset)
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
