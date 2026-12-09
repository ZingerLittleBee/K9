import SwiftUI

struct InspectorView: View {
    @Bindable var store: K9Store
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void
    var onRequestPublishDraft: (DraftRecord) -> Void
    var onRequestMergePR: (MergePRContext) -> Void
    var onRequestCloseTask: (CloseTaskContext) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDetailsMarkdown: Bool = false
    @State private var showChangedFiles: Bool = false
    @State private var ciChecksExpandedByTaskId: [String: Bool] = [:]
    @State private var isLiveRexButtonHovered: Bool = false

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
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func taskInspector(task: TaskRecord, focusedDraft: DraftRecord?) -> some View {
        let artifacts = store.artifacts(for: task.id)
        let runResult = artifacts.runResult
        let simulator = store.simulator(for: task.simulatorUdid)
        let fixes = mergedFixes(task: task, runResult: runResult)
        let checks = runResult?.checks ?? []
        let taskDrafts = mergedDrafts(taskId: task.id, focusedDraft: focusedDraft)
        let effectiveSummary = nonEmpty(task.summary) ?? nonEmpty(runResult?.summary)
        let needsDevice = task.needsDevice || (runResult?.needsPhysicalDevice == true)
        let showDecisionCard = task.isFinishedForDecisionCard && artifacts.decisionCard != nil
        let hasWorktree = worktreeExists(for: task)
        let conflictState = task.isPR ? task.mergeConflictState(diffSummary: artifacts.diffSummary) : .unknown

        return VStack(spacing: 0) {
            inspectorSubHeader(task: task, simulator: simulator)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    heroSection(
                        task: task,
                        conflictState: conflictState,
                        summary: showDecisionCard ? nil : effectiveSummary
                    )

                    if task.status == .onHold {
                        onHoldBanner(task: task)
                    }

                    if task.isPR && task.isAutoMergeArmed {
                        autoMergeArmedBanner(task: task, artifacts: artifacts)
                    }

                    if task.isPR && conflictState == .conflicting {
                        mergeConflictBanner(task: task)
                    }

                    if let card = artifacts.decisionCard, showDecisionCard {
                        decisionCardView(
                            task: task,
                            card: card,
                            diffSummary: artifacts.diffSummary,
                            conflictState: conflictState
                        )
                    } else if !task.isFinishedForDecisionCard {
                        progressCard(task: task, artifacts: artifacts)
                    }

                    if task.isPR {
                        ciChecksCard(task: task)
                    }

                    if task.status == .awaitingInput {
                        awaitingInputCallout(task: task)
                    }

                    if task.status == .needsDecision {
                        decisionCallout(task: task)
                    }

                    if needsDevice {
                        physicalDeviceBanner(task: task, hasWorktree: hasWorktree)
                    }

                    ForEach(taskDrafts) { draft in
                        draftCard(draft: draft, task: task, highlighted: focusedDraft?.id == draft.id)
                    }

                    VStack(spacing: 0) {
                        if store.liveRexMode {
                            liveRexConsoleCard(task: task)
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .asymmetric(
                                            insertion: .move(edge: .top).combined(with: .opacity),
                                            removal: .opacity
                                        )
                                )
                        }
                    }
                    .clipped()
                    .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.liveRexMode)

                    if !artifacts.screenshots.isEmpty {
                        screenshotGalleryCard(
                            task: task,
                            screenshots: artifacts.screenshots,
                            checks: checks,
                            simulatorName: simulator?.name
                        )
                    }

                    if !fixes.isEmpty {
                        fixesAppliedCard(fixes: fixes)
                    }

                    if !checks.isEmpty {
                        checksChecklistCard(
                            task: task,
                            checks: checks,
                            screenshots: artifacts.screenshots,
                            simulatorName: simulator?.name
                        )
                    }

                    if let markdown = nonEmpty(runResult?.detailsMarkdown) {
                        detailsMarkdownCard(markdown: markdown)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .id(task.id)

            Divider()
            bottomActionBar(task: task, artifacts: artifacts, hasWorktree: hasWorktree, conflictState: conflictState)
        }
    }

    private func standaloneDraftInspector(draft: DraftRecord) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(shortRepoName)
                    .font(.system(size: 12, weight: .semibold))
                Text("/")
                    .foregroundStyle(.tertiary)
                Text(String(localized: "Draft #\(String(draft.id))"))
                    .font(.system(size: 12, weight: .semibold))
                K9MetaTag(text: draft.targetLabel, monospaced: true)
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    draftCard(draft: draft, task: nil, highlighted: true)
                }
                .padding(20)
            }
        }
    }

    private func inspectorSubHeader(task: TaskRecord, simulator: SimulatorLease?) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(shortRepoName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("/")
                    .foregroundStyle(.tertiary)
                Text("\(task.isPR ? "PR" : "Issue") #\(String(task.number))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                if let branch = nonEmpty(task.branchName) {
                    K9MetaTag(text: branch, symbolName: "arrow.branch", monospaced: true)
                }

                if let engine = nonEmpty(task.engine) {
                    K9MetaTag(text: engine, symbolName: "cpu")
                }
            }
            .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if let simName = simulator?.name {
                    K9MetaTag(
                        text: simName.replacingOccurrences(of: "Heeler ", with: ""),
                        symbolName: "iphone"
                    )
                    .help("\(simName) (\(simulator?.udid ?? ""))")
                } else if let udid = nonEmpty(task.simulatorUdid) {
                    K9MetaTag(text: String(udid.prefix(8)), symbolName: "iphone", monospaced: true)
                }

                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        store.toggleLiveRexMode()
                    }
                } label: {
                    HStack(alignment: .center, spacing: 5) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 13, height: 14, alignment: .center)
                        Text("Live Rex")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(store.liveRexMode ? Color.white : Color.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                store.liveRexMode
                                    ? Color.accentColor
                                    : (isLiveRexButtonHovered ? Color.primary.opacity(0.11) : Color.primary.opacity(0.07))
                            )
                    )
                }
                .buttonStyle(K9PressableStyle())
                .onHover { hovering in
                    withAnimation(K9Motion.hoverEase) {
                        isLiveRexButtonHovered = hovering
                    }
                }
                .help(String(localized: "Toggle Live Rex Output Pane (⌘L)"))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 44)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func heroSection(task: TaskRecord, conflictState: MergeConflictState, summary: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                K9StatusBadge(
                    text: task.status.displayLabel,
                    tone: task.status.tone,
                    symbolName: task.status.symbolName
                )
                if task.isPR && task.isAutoMergeArmed {
                    K9StatusBadge(
                        text: String(localized: "Auto-Merge"),
                        tone: .blue,
                        symbolName: "clock.badge.checkmark"
                    )
                }
                if task.isPR && (conflictState == .conflicting || conflictState == .resolvedLocally) {
                    K9StatusBadge(
                        text: conflictState.displayLabel,
                        tone: conflictState.tone,
                        symbolName: conflictState.symbolName
                    )
                }
                K9MetaTag(text: "@\(task.author)", symbolName: "person")
                if let sha = task.shortSha {
                    K9MetaTag(text: sha, symbolName: "number", monospaced: true)
                }
                if let rexLabel = nonEmpty(task.rexSessionLabel) {
                    K9MetaTag(text: rexLabel, symbolName: "terminal", monospaced: true)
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
                Spacer(minLength: 4)
                Text(String(localized: "Updated \(task.relativeUpdatedAge)"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Text(task.title)
                .font(.system(size: 17, weight: .bold))
                .tracking(-0.25)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if let summary {
                Text(summary)
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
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

    private func onHoldBanner(task: TaskRecord) -> some View {
        let isAI = task.isAIHeld
        let accentColor: Color = isAI ? Color(nsColor: .systemPurple) : Color(nsColor: .systemIndigo)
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
                    color: accentColor,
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
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)
            }

            HStack(spacing: 8) {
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
                .tint(accentColor)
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

                Spacer()
            }
            .padding(.leading, 43)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(accentColor.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(accentColor.opacity(0.32), lineWidth: 0.75)
        )
    }

    private func autoMergeArmedBanner(task: TaskRecord, artifacts: TaskArtifacts) -> some View {
        let methodTitle = task.autoMergeMethodEnum?.title ?? "Squash"
        let hasLocalCommits = artifacts.diffSummary?.hasAheadCommits == true

        return HStack(alignment: .center, spacing: 11) {
            K9SheetHeaderIcon(
                symbolName: "clock.badge.checkmark",
                color: Color(nsColor: .systemCyan),
                size: 32
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "Auto-Merge Armed (\(methodTitle))"))
                    .font(.system(size: 12.5, weight: .bold))
                Text("Monitoring GitHub CI every 20s. K9 will merge and clean up automatically once all checks pass.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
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
                .tint(Color(nsColor: .systemGreen))
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemCyan).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemCyan).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func mergeConflictBanner(task: TaskRecord) -> some View {
        let files = task.conflictFiles

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                K9SheetHeaderIcon(
                    symbolName: "exclamationmark.triangle.fill",
                    color: Color(nsColor: .systemRed),
                    size: 32
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 6) {
                        Text("Merge Conflict with origin/main")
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
                    Text("Direct merge is blocked until conflicts with the latest origin/main are resolved.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Resolve in Rex"),
                        symbolName: "arrow.triangle.branch",
                        iconSize: 11.5,
                        fontSize: 11.5,
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(nsColor: .systemOrange))
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }

            if !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: 6) {
                        ForEach(files, id: \.self) { filePath in
                            K9MetaTag(
                                text: URL(fileURLWithPath: filePath).lastPathComponent,
                                symbolName: "exclamationmark.circle",
                                monospaced: true,
                                tint: Color(nsColor: .systemRed)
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
        let riskSymbol: String = {
            switch card.riskLevel {
            case .low: return "shield.lefthalf.filled.badge.checkmark"
            case .medium: return "exclamationmark.shield.fill"
            case .high: return "flame.fill"
            }
        }()

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                K9StatusBadge(
                    text: card.verdict.displayLabel,
                    tone: card.verdict.tone,
                    symbolName: card.verdict.symbolName
                )
                K9StatusBadge(
                    text: card.riskLevel.displayLabel,
                    tone: card.riskLevel.tone,
                    symbolName: riskSymbol
                )
                Spacer(minLength: 8)
                if let statLabel = diffSummary?.statLabel {
                    K9MetaTag(text: statLabel, symbolName: "doc.badge.plus", monospaced: true)
                } else if !card.scopeSummary.isEmpty {
                    K9MetaTag(text: card.scopeSummary, symbolName: "doc.text")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(card.verdict.tone.foregroundColor.opacity(0.08))

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                if !card.problemAndImpact.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "What Changed & Impact").uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(.tertiary)
                        Text(card.problemAndImpact)
                            .font(.system(size: 13))
                            .lineSpacing(3.5)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if let scope = nonEmpty(card.scopeSummary), scope != diffSummary?.statLabel {
                            Text(scope)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 1)
                        }
                    }
                }

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color(nsColor: .systemGreen))
                                .frame(width: 14, height: 14, alignment: .center)
                            Text(String(localized: "Verified").uppercased())
                                .font(.system(size: 10.5, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(Color(nsColor: .systemGreen))
                        }
                        if card.verifiedHighlights.isEmpty {
                            Text("No automated verification highlights recorded.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        } else {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(Array(card.verifiedHighlights.enumerated()), id: \.offset) { _, item in
                                    HStack(alignment: .top, spacing: 6) {
                                        Circle()
                                            .fill(Color(nsColor: .systemGreen))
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
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                                .foregroundStyle(card.unverifiedGaps.isEmpty ? Color.secondary : Color(nsColor: .systemOrange))
                                .frame(width: 14, height: 14, alignment: .center)
                            Text(String(localized: "Unverified / Blind Spots").uppercased())
                                .font(.system(size: 10.5, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(card.unverifiedGaps.isEmpty ? Color.secondary : Color(nsColor: .systemOrange))
                        }
                        if card.unverifiedGaps.isEmpty {
                            Text("No unverified blind spots reported.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(Array(card.unverifiedGaps.enumerated()), id: \.offset) { _, gap in
                                    HStack(alignment: .top, spacing: 6) {
                                        Circle()
                                            .fill(Color(nsColor: .systemOrange))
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
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                                .foregroundStyle(Color(nsColor: .systemPurple))
                                .frame(width: 14, height: 14, alignment: .center)
                            Text(String(localized: "Review Caveats").uppercased())
                                .font(.system(size: 10.5, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(Array(card.reviewCaveats.enumerated()), id: \.offset) { _, caveat in
                            Text(caveat)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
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

                if !changedFiles.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                                showChangedFiles.toggle()
                            }
                        } label: {
                            HStack(alignment: .center, spacing: 6) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .rotationEffect(.degrees(showChangedFiles ? 90 : 0))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 12, height: 14, alignment: .center)
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 14, height: 14, alignment: .center)
                                Text(String(localized: "Changed Files (\(String(changedFiles.count)))"))
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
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
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(card.verdict.tone.borderColor.opacity(0.85), lineWidth: 0.75)
        )
    }

    private func ciChecksCard(task: TaskRecord) -> some View {
        let status = task.ciStatus ?? .none
        let checks = task.ciChecks
        let isExpanded = ciChecksExpandedByTaskId[task.id] ?? !checks.isEmpty
        let summaryBadgeText: String = {
            switch status {
            case .passing:
                return String(localized: "CI Passed · \(String(task.ciPassedCount))/\(String(checks.count))")
            case .pending:
                return String(localized: "CI Running · \(String(task.ciPassedCount))/\(String(checks.count))")
            case .failing:
                return String(localized: "CI Failed · \(String(task.ciFailedCount)) failed")
            case .none:
                return String(localized: "No CI Checks")
            }
        }()

        return K9SectionCard(title: String(localized: "GitHub CI Checks"), symbolName: "checkmark.shield") {
            HStack(spacing: 8) {
                K9StatusBadge(
                    text: summaryBadgeText,
                    tone: status.tone,
                    symbolName: status.symbolName
                )
                if !checks.isEmpty {
                    Button(isExpanded ? String(localized: "Collapse") : String(localized: "Expand")) {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            ciChecksExpandedByTaskId[task.id] = !isExpanded
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .semibold))
                }
            }
        } content: {
            if checks.isEmpty {
                Text("No GitHub Actions or status checks reported for this PR.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
            } else if isExpanded {
                VStack(spacing: 0) {
                    ForEach(Array(checks.enumerated()), id: \.element.id) { idx, check in
                        ciCheckRow(check: check)
                        if idx < checks.count - 1 {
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
                .foregroundStyle(check.tone.foregroundColor)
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
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 8)

            K9StatusBadge(text: check.stateLabel, tone: check.tone)

            if check.url != nil {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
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

    private func progressCard(task: TaskRecord, artifacts: TaskArtifacts) -> some View {
        let accent: Color = {
            if task.status == .awaitingInput {
                return Color(nsColor: .systemOrange)
            }
            if task.status.isReadyLike {
                return Color(nsColor: .systemGreen)
            }
            return Color.accentColor
        }()
        let shotCount = max(task.screenshotCount, artifacts.screenshots.count)

        return K9SectionCard(title: String(localized: "Execution Progress"), symbolName: "gauge.with.dots.needle.67percent") {
            HStack(spacing: 8) {
                if shotCount > 0 {
                    K9MetaTag(
                        text: shotCount == 1
                            ? String(localized: "1 shot")
                            : String(localized: "\(String(shotCount)) shots"),
                        symbolName: "photo"
                    )
                }
                Text("\(String(task.clampedProgress))%")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(8, geo.size.width * CGFloat(task.clampedProgress) / 100.0))
                            .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: task.clampedProgress)
                    }
                }
                .frame(height: 6)

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        if let step = nonEmpty(task.progressStep) {
                            Text(step)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        if let activity = nonEmpty(task.liveActivity) {
                            Text(activity)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer()
                    Text(String(localized: "Activity \(task.relativeActivityAge)"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(13)
        }
    }

    private func awaitingInputCallout(task: TaskRecord) -> some View {
        HStack(alignment: .top, spacing: 11) {
            K9LineAlignedIcon(
                symbolName: "exclamationmark.triangle.fill",
                color: Color(nsColor: .systemOrange),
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
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

                HStack(spacing: 8) {
                    if let label = nonEmpty(task.rexSessionLabel) {
                        K9MetaTag(text: "rex session: \(label)", symbolName: "terminal", monospaced: true)
                    }
                    Button {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.setLiveRexMode(true)
                        }
                        Task { await store.fetchLiveRexCapture(for: task.id) }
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
                    .tint(Color(nsColor: .systemOrange))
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

    private func decisionCallout(task: TaskRecord) -> some View {
        let engineLabel = store.snapshot?.activeEngine ?? "Rex"

        return HStack(alignment: .top, spacing: 11) {
            K9LineAlignedIcon(
                symbolName: "diamond.fill",
                color: Color(nsColor: .systemPurple),
                iconSize: 14,
                boxWidth: 18,
                lineHeight: 18
            )

            VStack(alignment: .leading, spacing: 7) {
                Text("Maintainer Decision Needed")
                    .font(.system(size: 12.5, weight: .bold))
                Text(String(localized: "Approve to create an isolated worktree, lease an available simulator, and run \(engineLabel) in Rex, or put on hold until a new reply or update arrives."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button {
                        Task { await store.approveAndRunTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Approve & Run in Rex"),
                            symbolName: "play.fill",
                            iconSize: 10.5,
                            fontSize: 12,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(nsColor: .systemPurple))
                    .controlSize(.small)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        Task { await store.holdTask(task) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Hold"),
                            symbolName: "pause.circle",
                            iconSize: 11,
                            fontSize: 12
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
                .padding(.top, 1)
            }
            Spacer(minLength: 4)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemPurple).opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemPurple).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func physicalDeviceBanner(task: TaskRecord, hasWorktree: Bool) -> some View {
        let isInstalling = store.installingTaskId == task.id

        return HStack(alignment: .center, spacing: 11) {
            K9SheetHeaderIcon(
                symbolName: "iphone.gen3.radiowaves.left.and.right",
                color: Color(nsColor: .systemOrange),
                size: 32
            )

            VStack(alignment: .leading, spacing: 3) {
                Text("Physical Device Verification Recommended")
                    .font(.system(size: 12.5, weight: .bold))
                Text("Simulator verification completed, but hardware-dependent behavior should be verified on a real iPhone via `make install` from the task worktree.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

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
                    ? String(localized: "Run `make install` in this task's worktree to deploy to connected iPhone")
                    : String(localized: "Worktree not available on disk")
            )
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

    private func liveRexConsoleCard(task: TaskRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 14, height: 14, alignment: .center)
                    Text("Live Rex Output")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                }
                if let label = nonEmpty(task.rexSessionLabel) {
                    Text(label)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                Spacer()
                if store.liveRexLoading {
                    ProgressView()
                        .controlSize(.small)
                        .colorScheme(.dark)
                }
                Button {
                    Task { await store.fetchLiveRexCapture(for: task.id) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                .buttonStyle(K9PressableStyle())
                .help(String(localized: "Refresh Rex capture now"))

                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        store.setLiveRexMode(false)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .buttonStyle(K9PressableStyle())
                .help(String(localized: "Hide Live Rex Output"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(red: 0.145, green: 0.155, blue: 0.18))

            Divider()
                .overlay(Color.white.opacity(0.1))

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(
                            store.liveRexOutput.isEmpty
                                ? (task.rexSessionId == nil
                                    ? String(localized: "No active Rex session attached to this task.")
                                    : String(localized: "Waiting for Rex pane output..."))
                                : store.liveRexOutput
                        )
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color(red: 0.85, green: 0.87, blue: 0.91))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)

                        Color.clear
                            .frame(height: 1)
                            .id("rex-output-bottom")
                    }
                }
                .onAppear {
                    proxy.scrollTo("rex-output-bottom", anchor: .bottom)
                }
                .onChange(of: store.liveRexOutput) {
                    proxy.scrollTo("rex-output-bottom", anchor: .bottom)
                }
            }
            .frame(minHeight: 160, maxHeight: 280)
            .background(Color(red: 0.095, green: 0.105, blue: 0.125))
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        )
    }

    private func screenshotGalleryCard(
        task: TaskRecord,
        screenshots: [TaskScreenshot],
        checks: [RunCheckItem],
        simulatorName: String?
    ) -> some View {
        K9SectionCard(title: String(localized: "Simulator Screenshot Gallery"), symbolName: "iphone") {
            Text(
                screenshots.count == 1
                    ? String(localized: "1 capture · Click to inspect")
                    : String(localized: "\(String(screenshots.count)) captures · Click to inspect")
            )
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        } content: {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(screenshots.enumerated()), id: \.element.id) { index, shot in
                        ScreenshotThumbnailCard(
                            index: index,
                            shot: shot,
                            reduceMotion: reduceMotion
                        ) {
                            onOpenLightbox(
                                ScreenshotLightboxContext(
                                    task: task,
                                    screenshots: screenshots,
                                    checks: checks,
                                    simulatorName: simulatorName,
                                    initialIndex: index
                                )
                            )
                        }
                    }
                }
                .padding(.horizontal, 13)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fixesAppliedCard(fixes: [String]) -> some View {
        K9SectionCard(title: String(localized: "Agent Fixes Applied"), symbolName: "wrench.and.screwdriver.fill") {
            Text(
                fixes.count == 1
                    ? String(localized: "1 fix")
                    : String(localized: "\(String(fixes.count)) fixes")
            )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        } content: {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(fixes.enumerated()), id: \.offset) { idx, fix in
                    HStack(alignment: .top, spacing: 9) {
                        Text(String(idx + 1))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color(nsColor: .systemPurple))
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color(nsColor: .systemPurple).opacity(0.15)))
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
        screenshots: [TaskScreenshot],
        simulatorName: String?
    ) -> some View {
        let passedCount = checks.filter(\.passed).count

        return K9SectionCard(title: String(localized: "Verification Checks"), symbolName: "checkmark.seal.fill") {
            Text(String(localized: "\(String(passedCount)) / \(String(checks.count)) passed"))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(passedCount == checks.count ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange))
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(checks.enumerated()), id: \.element.id) { idx, check in
                    HStack(alignment: .top, spacing: 10) {
                        K9LineAlignedIcon(
                            symbolName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill",
                            color: check.passed ? Color(nsColor: .systemGreen) : Color(nsColor: .systemRed),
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
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Spacer(minLength: 8)

                        if let shotName = check.screenshot,
                           let shotIndex = screenshots.firstIndex(where: { $0.filename == shotName }) {
                            Button {
                                onOpenLightbox(
                                    ScreenshotLightboxContext(
                                        task: task,
                                        screenshots: screenshots,
                                        checks: checks,
                                        simulatorName: simulatorName,
                                        initialIndex: shotIndex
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

    private func detailsMarkdownCard(markdown: String) -> some View {
        K9SectionCard(title: String(localized: "Detailed Verification Notes"), symbolName: "doc.plaintext") {
            Button(showDetailsMarkdown ? String(localized: "Collapse") : String(localized: "Expand")) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    showDetailsMarkdown.toggle()
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .semibold))
        } content: {
            Text(markdown)
                .font(.system(size: 12))
                .foregroundStyle(showDetailsMarkdown ? .primary : .secondary)
                .lineSpacing(3)
                .lineLimit(showDetailsMarkdown ? nil : 3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .clipped()
                .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: showDetailsMarkdown)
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
        let hasRexSession = nonEmpty(task.rexSessionLabel) != nil || nonEmpty(task.rexSessionId) != nil

        return HStack(alignment: .center, spacing: 6) {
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

            Button {
                store.openGitHubURL(for: task)
            } label: {
                K9ActionButtonLabel(title: String(localized: "GitHub"), symbolName: "safari")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .fixedSize(horizontal: true, vertical: false)
            .help(String(localized: "Open on GitHub"))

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

            if hasRexSession {
                Button {
                    store.openInRex(for: task)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rex"), symbolName: "terminal")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .help(String(localized: "Open in Rex and copy session reference"))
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

            Spacer(minLength: 6)

            if task.status == .onHold {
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
                .tint(task.isAIHeld ? Color(nsColor: .systemPurple) : Color(nsColor: .systemIndigo))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.isRunningInRex {
                Button(role: .destructive) {
                    Task { await store.killTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Stop Rex"), symbolName: "stop.fill", weight: .semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(nsColor: .systemRed))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.status == .needsDecision {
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
                .tint(Color(nsColor: .systemPurple))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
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
                .tint(Color(nsColor: .systemGreen))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.isPR && conflictState == .conflicting {
                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Resolve in Rex"),
                        symbolName: "arrow.triangle.branch",
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(nsColor: .systemOrange))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.isPR && (task.status == .readyToMerge || task.status == .tookOverAndFixed || task.status == .needsDevice) {
                let shouldPushFixes = task.status == .tookOverAndFixed
                    || conflictState == .resolvedLocally
                    || (task.status == .needsDevice && (artifacts.diffSummary?.hasAheadCommits == true || !task.fixes.isEmpty))

                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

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
                .tint(Color(nsColor: .systemGreen))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.status == .closeRecommended {
                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Rerun"), symbolName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button(role: .destructive) {
                    onRequestCloseTask(
                        CloseTaskContext(
                            task: task,
                            defaultComment: nonEmpty(artifacts.runResult?.draftGithubComment)
                                ?? nonEmpty(task.summary)
                                ?? ""
                        )
                    )
                } label: {
                    K9ActionButtonLabel(
                        title: task.isPR ? String(localized: "Close PR") : String(localized: "Close Issue"),
                        symbolName: "xmark.octagon.fill",
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(nsColor: .systemRed))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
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
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    private var emptyInspector: some View {
        VStack(spacing: 10) {
            Image(systemName: "sidebar.right")
                .font(.system(size: 32, weight: .ultraLight))
                .foregroundStyle(.tertiary)
            Text("Select a Task or Draft")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Choose an item from the list to inspect verification checks, simulator screenshots, and live Rex activity.")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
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
}

private struct DraftReviewCard: View {
    @Bindable var store: K9Store
    let draft: DraftRecord
    let highlighted: Bool
    let onRequestPublishDraft: (DraftRecord) -> Void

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

        return K9SectionCard(
            title: String(localized: "GitHub Draft #\(String(draft.id)) · \(draft.targetLabel)"),
            symbolName: "doc.text.fill"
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
                    HStack(alignment: .center, spacing: 8) {
                        TextField(
                            "Optional guidance (e.g. shorter, friendlier)...",
                            text: $guidanceText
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
                        .disabled(isRegenerating || !store.connectionState.isConnected)
                        .onSubmit {
                            triggerRegenerate()
                        }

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

                    HStack(alignment: .center, spacing: 8) {
                        Text(String(localized: "Created \(draft.relativeCreatedAge)"))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        Spacer()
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

private struct ScreenshotThumbnailCard: View {
    let index: Int
    let shot: TaskScreenshot
    let reduceMotion: Bool
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                K9AsyncThumbnailImage(url: shot.url)
                    .frame(width: 112, height: 236)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(Color(red: 0.09, green: 0.095, blue: 0.11))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    )

                Text("\(String(index + 1)). \(shot.caption ?? shot.filename)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .topLeading)

                Text(shot.filename)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 120, alignment: .topLeading)
            .padding(.horizontal, 7)
            .padding(.top, 7)
            .padding(.bottom, 10)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.48) : Color(nsColor: .separatorColor).opacity(0.65),
                        lineWidth: isHovered ? 1 : 0.5
                    )
            )
            .shadow(color: Color.black.opacity(isHovered ? 0.12 : 0.03), radius: isHovered ? 8 : 2, y: isHovered ? 4 : 1)
            .offset(y: (!reduceMotion && isHovered) ? -2 : 0)
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.98))
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
    }
}
