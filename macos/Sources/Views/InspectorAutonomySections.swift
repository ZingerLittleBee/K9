import AppKit
import SwiftUI

struct InspectorAutonomyMenu: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    private var effectiveLevel: AutonomyLevel {
        task.autonomyLevelEnum ?? store.inheritedAutonomy(for: task).level
    }

    private var buttonTitle: String {
        if let explicit = task.autonomyLevelEnum {
            return explicit.displayLabel
        }
        let inherited = store.inheritedAutonomy(for: task)
        return inherited.source.label(inherited.level.displayLabel)
    }

    private var followTitle: String {
        let inherited = store.inheritedAutonomy(for: task)
        return inherited.source.followLabel(inherited.level.displayLabel)
    }

    var body: some View {
        Menu {
            Section(String(localized: "Task Autonomy Level")) {
                Button {
                    Task { await store.setTaskAutonomy(task, level: nil) }
                } label: {
                    if task.autonomyLevelEnum == nil {
                        Label(followTitle, systemImage: "checkmark")
                    } else {
                        Text(followTitle)
                    }
                }

                Divider()

                ForEach(AutonomyLevel.allCases) { level in
                    Button {
                        Task { await store.setTaskAutonomy(task, level: level) }
                    } label: {
                        if task.autonomyLevelEnum == level {
                            Label(level.displayLabel, systemImage: "checkmark")
                        } else {
                            Text(level.displayLabel)
                        }
                    }
                }
            }
        } label: {
            HStack(alignment: .center, spacing: 5) {
                K9ActionButtonLabel(title: buttonTitle, symbolName: effectiveLevel.symbolName, weight: .regular)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(K9IconSize.mini, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .menuStyle(.button)
        .buttonStyle(K9QuietButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.trailing, -K9QuietButtonStyle.inset)
        .k9Disabled(
            store.offlineReason,
            when: store.isPerformingAction,
            help: String(localized: "Set the autonomy level for this task only.")
        )
    }
}

struct NonVisualVerificationCardView: View {
    let reason: String?
    let reduceMotion: Bool
    @K9StoredExpansion("k9.inspector.nonVisualExpanded") private var isExpanded = false

    var body: some View {
        K9CollapsibleSection(
            title: String(localized: "Screenshots"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            K9MetaTag(text: String(localized: "No Screenshots Needed"))
        } content: {
            Text(
                K9MarkdownBlock.inline(
                    reason
                        ?? String(localized: "This change does not touch the interface, so K9 checked it with build and runtime checks instead of screenshots.")
                )
            )
            .font(.k9(.body))
            .lineSpacing(3)
            .foregroundStyle(K9TextColor.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(K9Layout.cardInset)
        }
    }
}

struct ExistingFixBannerView: View {
    let fixRef: String
    let baseBranch: String

    var body: some View {
        K9Callout(
            hue: nil,
            symbolName: "info.circle",
            title: String(localized: "Possible Fix on \(baseBranch)"),
            message: String(localized: "\(fixRef) may already solve this. Check it before you start another fix.")
        )
    }
}

struct DecisionSaidTexts {
    private static let decisionPrefix = "needs decision: "
    private static let shortestRepeat = 8

    private let texts: Set<String>

    init(_ texts: [String?]) {
        self.texts = Set(texts.compactMap { $0 }.map(Self.normalized).filter { !$0.isEmpty })
    }

    func contains(_ text: String) -> Bool {
        texts.contains(Self.normalized(text))
    }

    func isRepeated(in text: String) -> Bool {
        let words = Self.normalized(text)
        return texts.contains { $0.count >= Self.shortestRepeat && words.contains($0) }
    }

    static func normalized(_ text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.lowercased().hasPrefix(decisionPrefix) ? String(words.dropFirst(decisionPrefix.count)) : words
    }
}

struct DecisionBriefingCardView<Facts: View>: View {
    let briefing: DecisionBriefing
    let saidAbove: DecisionSaidTexts
    let showsAction: Bool
    let isExpanded: Bool
    let reduceMotion: Bool
    let onToggle: () -> Void
    @ViewBuilder let facts: () -> Facts
    @State private var showsFullChange = false
    @State private var collapsedChangeHeight: CGFloat = 0
    @State private var fullChangeHeight: CGFloat = 0
    @State private var openTopics: Set<Topic> = []

    private enum Topic: Hashable {
        case scope
        case tradeoffs
        case gaps
        case verification
    }

    private var attention: [String] {
        briefing.attention.filter { !saidAbove.isRepeated(in: $0) }
    }

    var body: some View {
        K9CollapsibleSection(
            title: String(localized: "Decision Briefing"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: onToggle
        ) {
            if let risk = briefing.risk {
                K9StatusBadge(text: risk.displayLabel, tone: risk.tone, style: .subtleDot)
                    .fixedSize()
                    .k9Help(briefing.riskReason)
            }
            if showsAction, !briefing.recommendedAction.isEmpty {
                K9MetaTag(text: briefing.recommendedAction)
            }
            facts()
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                if !briefing.hasAnalysis {
                    Text(String(localized: "Not analyzed yet. Once the first run finishes, this explains why the change exists, what it changes and what it touches."))
                        .font(.k9(.body))
                        .lineSpacing(3)
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !attention.isEmpty {
                    briefRow(String(localized: "Needs Attention"), color: K9Hue.amber.textColor) {
                        bulletList(attention)
                    }
                }
                if !briefing.why.isEmpty, !leavesOut(briefing.why) {
                    briefRow(String(localized: "Why")) {
                        paragraph(briefing.why)
                    }
                }
                if !briefing.whatChanged.isEmpty, !leavesOut(briefing.whatChanged) {
                    briefRow(String(localized: "What Changed")) {
                        changeParagraph
                    }
                }
                if let riskReason = briefing.riskReason, !riskReason.isEmpty {
                    briefRow(String(localized: "Risk")) {
                        paragraph(riskReason)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    if !briefing.scope.isEmpty || !briefing.files.isEmpty {
                        foldedRow(
                            .scope,
                            title: String(localized: "Blast Radius"),
                            summary: briefing.files.isEmpty
                                ? String(localized: "Details")
                                : String(localized: "\(briefing.files.count) files")
                        ) {
                            scopeContent
                        }
                    }
                    if !briefing.tradeoffs.isEmpty {
                        foldedRow(
                            .tradeoffs,
                            title: String(localized: "Tradeoffs"),
                            summary: String(localized: "\(briefing.tradeoffs.count) items")
                        ) {
                            bulletList(briefing.tradeoffs)
                        }
                    }
                    if !briefing.gaps.isEmpty {
                        foldedRow(
                            .gaps,
                            title: String(localized: "Blind Spots"),
                            summary: String(localized: "\(briefing.gaps.count) items")
                        ) {
                            bulletList(briefing.gaps)
                        }
                    }
                    if !briefing.verified.isEmpty {
                        foldedRow(
                            .verification,
                            title: String(localized: "Verification Verdict"),
                            summary: String(localized: "\(briefing.verified.count) verified")
                        ) {
                            VStack(alignment: .leading, spacing: 8) {
                                signalTags
                                bulletList(briefing.verified, isVerified: true)
                            }
                        }
                    } else if !briefing.signals.isEmpty {
                        briefRow(String(localized: "Verification Verdict")) {
                            signalTags
                        }
                    }
                }
            }
            .padding(K9Layout.cardInset)
        }
        .onChange(of: briefing) { _, _ in
            showsFullChange = false
            openTopics = []
        }
    }

    private var collapsedChangeLineLimit: Int { 3 }

    private func leavesOut(_ text: String) -> Bool {
        saidAbove.contains(text)
            && (!attention.isEmpty
                || !briefing.signals.isEmpty
                || [briefing.why, briefing.whatChanged].contains { !$0.isEmpty && !saidAbove.contains($0) })
    }

    private var changeParagraph: some View {
        VStack(alignment: .leading, spacing: 4) {
            paragraph(briefing.whatChanged)
                .lineLimit(showsFullChange ? nil : collapsedChangeLineLimit)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .top) {
                    changeMeasure(lineLimit: collapsedChangeLineLimit, height: $collapsedChangeHeight)
                }
                .background(alignment: .top) {
                    changeMeasure(lineLimit: nil, height: $fullChangeHeight)
                }
            if fullChangeHeight > collapsedChangeHeight + 1 {
                K9TextButton(title: showsFullChange ? String(localized: "Show Less") : String(localized: "Show All")) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsFullChange.toggle()
                    }
                }
                .accessibilityValue(showsFullChange ? String(localized: "Expanded") : String(localized: "Collapsed"))
            }
        }
    }

    private func changeMeasure(lineLimit: Int?, height: Binding<CGFloat>) -> some View {
        paragraph(briefing.whatChanged)
            .lineLimit(lineLimit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                height.wrappedValue = newHeight
            }
    }

    private var scopeContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !briefing.scope.isEmpty {
                Text(K9MarkdownBlock.inline(briefing.scope))
                    .font(.k9(.body))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !briefing.files.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(briefing.files, id: \.self) { path in
                        K9FilePathRow(path: path)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var signalTags: some View {
        if !briefing.signals.isEmpty {
            K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 6) {
                ForEach(Array(briefing.signals.enumerated()), id: \.offset) { _, signal in
                    K9StatusBadge(
                        text: signal.label,
                        tone: signal.tone.statusTone,
                        symbolName: signal.tone.symbolName
                    )
                    .k9Help(signal.detail)
                }
            }
        }
    }

    private func briefRow<Content: View>(
        _ title: String,
        color: Color = K9TextColor.secondary,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        K9LabeledRow(title: title, color: color, content: content)
    }

    private func paragraph(_ text: String) -> some View {
        Text(K9MarkdownBlock.inline(text))
            .font(.k9(.body))
            .lineSpacing(3)
            .foregroundStyle(K9TextColor.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func bulletList(_ items: [String], isVerified: Bool = false) -> some View {
        if items.count == 1, !isVerified, let item = items.first {
            paragraph(item)
        } else {
            IssueBulletList(items: items, isVerified: isVerified)
        }
    }

    private func foldedRow<Content: View>(
        _ topic: Topic,
        title: String,
        summary: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        let isOpen = openTopics.contains(topic)
        return briefRow(title) {
            VStack(alignment: .leading, spacing: 6) {
                K9DisclosureButton(title: summary, isExpanded: isOpen) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        openTopics.formSymmetricDifference([topic])
                    }
                }
                if isOpen {
                    content()
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }
            }
        }
    }
}

struct StackedPRCardView: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    let onRequestMergeStack: (MergeStackContext) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.inspector.stackedPRExpanded") private var isExpanded = true

    private var stackKey: String {
        task.stackId ?? task.id
    }

    private var isRestacking: Bool {
        store.restackingId == stackKey
    }

    private var isShipping: Bool {
        store.shippingStackId == stackKey
    }

    private var parentTask: TaskRecord? {
        guard let parentId = task.parentTaskId, !parentId.isEmpty else { return nil }
        return store.task(for: parentId)
    }

    var body: some View {
        K9CollapsibleSection(
            title: String(localized: "Stacked PR"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            if let position = task.stackPositionLabel {
                K9MetaTag(text: position)
                    .monospacedDigit()
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                K9LabeledRow(title: String(localized: "Base Branch")) {
                    Text(task.effectiveBaseBranch)
                        .font(.k9(.caption, design: .monospaced))
                        .foregroundStyle(K9TextColor.primary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let parentTask {
                    K9LabeledRow(title: String(localized: "Depends on")) {
                        Button {
                            store.jumpToTaskDetail(parentTask)
                        } label: {
                            K9LinkTag(text: parentTask.displayTag)
                        }
                        .buttonStyle(K9TagButtonStyle())
                        .help(String(localized: "Open Task"))
                    }
                }
                K9AdaptiveRow(alignment: .center, horizontalSpacing: 16, verticalSpacing: 8) {
                    Text(String(localized: "Restacking rebases the PRs above this one. Passed checks stay valid as long as the diff does not change."))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    K9FlowLayout(spacing: 8, lineSpacing: 6) {
                        Button {
                            Task { await store.restackStack(for: task) }
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Restack PRs"),
                                symbolName: "square.stack",
                                isLoading: isRestacking
                            )
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .k9Disabled(store.offlineReason, when: isRestacking || isShipping || store.isPerformingAction)

                        Button {
                            onRequestMergeStack(MergeStackContext(task: task))
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Merge Stack…"),
                                symbolName: "arrow.triangle.merge",
                                isLoading: isShipping
                            )
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .k9Disabled(store.offlineReason, when: isRestacking || isShipping || store.isPerformingAction)
                    }
                    .buttonStyle(.k9Filled)
                }
            }
            .padding(K9Layout.cardInset)
        }
    }
}

struct ReviewThreadsCardView: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.inspector.reviewThreadsExpanded") private var isExpanded = true
    @State private var resolvingThreadId: String?

    private var unresolvedThreads: [ReviewThreadItem] {
        task.reviewThreads.filter { !$0.isResolved }
    }

    private var isTriaging: Bool {
        store.triagingThreadsTaskId == task.id
    }

    var body: some View {
        let threads = unresolvedThreads
        K9CollapsibleSection(
            title: String(localized: "Review Threads"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 4) {
                if let decision = task.reviewDecisionEnum {
                    K9StatusBadge(
                        text: decision.displayLabel,
                        tone: decision.tone,
                        symbolName: decision.symbolName
                    )
                }

                K9MetaTag(text: String(localized: "\(String(threads.count)) unresolved"))

                Button {
                    Task { await store.triageReviewThreads(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Triage Threads"),
                        symbolName: "sparkles",
                        isLoading: isTriaging
                    )
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .k9Disabled(store.offlineReason, when: isTriaging || store.isPerformingAction)
            }
        } content: {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(threads) { thread in
                    if thread.id != threads.first?.id {
                        K9RowDivider()
                    }
                    threadRow(thread)
                }
            }
        }
    }

    private func threadRow(_ thread: ReviewThreadItem) -> some View {
        let isReplying = store.replyingThreadId == thread.id
        let isResolving = isReplying && resolvingThreadId == thread.id
        let replyBinding = Binding<String>(
            get: { store.reviewReplyDraftByThreadId[thread.id] ?? "" },
            set: { store.reviewReplyDraftByThreadId[thread.id] = $0 }
        )
        let trimmedReply = (store.reviewReplyDraftByThreadId[thread.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sendDisabledReason = store.offlineReason
            ?? (trimmedReply.isEmpty ? String(localized: "Write a reply first.") : nil)
        let bodyInset = K9TextScale.shared.scaled(22) + 8

        return VStack(alignment: .leading, spacing: 8) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 6, verticalSpacing: 4) {
                K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        K9AvatarView(login: thread.author, size: 22)
                        Text(verbatim: thread.author)
                            .font(.k9(.caption, weight: .semibold))
                            .foregroundStyle(K9TextColor.primary)
                            .lineLimit(1)
                    }
                    if thread.isBugbot {
                        K9MetaTag(text: "Bugbot")
                    } else if thread.isBot {
                        K9MetaTag(text: String(localized: "Bot"))
                    }
                    if let loc = thread.locationLabel {
                        K9MetaTag(text: loc, symbolName: "doc.text", monospaced: true)
                    }
                    if thread.isOutdated {
                        K9MetaTag(text: String(localized: "Outdated"))
                    }
                }
            } trailing: {
                if let url = thread.url, !url.isEmpty {
                    K9RowHoverButton(
                        symbolName: "arrow.up.right.square",
                        help: String(localized: "Open on GitHub"),
                        iconSize: K9IconSize.compact
                    ) {
                        store.openURL(url)
                    }
                    .padding(.trailing, -5)
                }
            }

            K9MarkdownBody(markdown: thread.body)
                .equatable()
                .padding(.leading, bodyInset)

            VStack(alignment: .leading, spacing: 8) {
                TextField(
                    String(localized: "Reply to this thread"),
                    text: replyBinding,
                    prompt: Text(String(localized: "Reply to this thread")).foregroundStyle(K9TextColor.tertiary),
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.k9(.body))
                .lineLimit(1...6)
                .padding(.horizontal, 4)
                .padding(.top, 2)
                .k9Disabled(store.offlineReason, when: isReplying)

                K9FlowLayout(spacing: 8, lineSpacing: 6, lineAlignment: .trailing) {
                    Button {
                        sendReply(thread: thread, resolve: false)
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Reply"),
                            symbolName: "paperplane.fill",
                            isLoading: isReplying && !isResolving
                        )
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .k9Disabled(sendDisabledReason, when: isReplying || store.isPerformingAction)

                    Button {
                        sendReply(thread: thread, resolve: true)
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Reply & Resolve"),
                            symbolName: "checkmark.circle",
                            isLoading: isResolving
                        )
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .k9Disabled(sendDisabledReason, when: isReplying || store.isPerformingAction)
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(8)
            .k9InputSurface(radius: K9Radius.block)
            .padding(.leading, bodyInset)
            .padding(.top, 4)
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 16)
    }

    private func sendReply(thread: ReviewThreadItem, resolve: Bool) {
        let text = (store.reviewReplyDraftByThreadId[thread.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        resolvingThreadId = resolve ? thread.id : nil
        Task {
            let ok = await store.replyReviewThread(task: task, thread: thread, body: text, resolve: resolve)
            if ok {
                store.reviewReplyDraftByThreadId[thread.id] = ""
            }
        }
    }
}

struct QualityGatesCardView: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.inspector.qualityGatesExpanded") private var isExpanded = false
    @State private var concernExpansion: Bool?
    @State private var isSlopExpanded = false
    @State private var verifierExpansion: Bool?
    @State private var isInterrogateExpanded = false
    @State private var requestedFix: Gate?

    private var taskBaseRoots: [URL] {
        store.candidateFileRoots(taskId: task.id, projectId: task.projectId)
    }

    private var isCardOpen: Bool {
        task.qualityGateConcern == nil ? isExpanded : (concernExpansion ?? true)
    }

    private var effectiveLevel: AutonomyLevel {
        task.autonomyLevelEnum ?? store.inheritedAutonomy(for: task).level
    }

    private var riskLevelNormalized: String {
        (task.decisionBriefing?.riskLevel ?? store.artifacts(for: task.id).decisionCard?.riskLevel.rawValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private var isMediumOrHighRisk: Bool {
        riskLevelNormalized == "medium" || riskLevelNormalized == "high"
    }

    private var isVerifying: Bool {
        store.verifyingTaskId == task.id
    }

    private var isInterrogating: Bool {
        store.interrogatingTaskId == task.id
    }

    private var isScanningSlop: Bool {
        store.scanningSlopTaskId == task.id
    }

    private enum Gate {
        case comments
        case verification
        case review
    }

    private enum GateRunState {
        case running
        case queued

        var tone: K9StatusTone {
            self == .running ? .blue : .gray
        }
    }

    private func gateRunState(_ kind: String) -> GateRunState? {
        let runs = store.openRuns(for: task.id).filter { $0.kind == kind }
        if runs.contains(where: \.isRunning) {
            return .running
        }
        return runs.isEmpty ? nil : .queued
    }

    private var isAnyGateRunning: Bool {
        isScanningSlop
            || isVerifying
            || isInterrogating
            || gateRunState("verify") == .running
            || gateRunState("interrogate") == .running
    }

    private var hasOpenAuthoringRun: Bool {
        store.openRuns(for: task.id).contains { ["default", "followup", "threads"].contains($0.kind) }
    }

    private var isRequestingFix: Bool {
        store.sendingFollowupTaskId == task.id
    }

    private var fixDisabledReason: String? {
        if let reason = store.offlineReason {
            return reason
        }
        let isAgentBusy = !store.openRuns(for: task.id).isEmpty
            || task.status == .running
            || task.status == .awaitingInput
        return isAgentBusy ? String(localized: "The agent hasn't finished yet.") : nil
    }

    private func requestFix(_ gate: Gate, _ request: String) {
        requestedFix = gate
        Task {
            await store.followupTask(task, message: request, screenshots: [])
            requestedFix = nil
        }
    }

    private func commentCleanupRequest(_ slop: CommentSlopReport) -> String {
        let limit = 40
        var lines = [
            String(localized: "Clean up the \(slop.totalFindings) items flagged by the comment hygiene scan so it passes: remove the added comments, lint suppressions and TODO markers listed below without changing behavior. If removing a suppression needs a code fix, make that fix. Commit locally when done."),
            ""
        ]
        lines += slop.findings.prefix(limit).map { "- \($0.file):\(String($0.line)) [\($0.rule)] \($0.snippet)" }
        if slop.findings.count > limit {
            lines.append("- … +\(String(slop.findings.count - limit))")
        }
        return lines.joined(separator: "\n")
    }

    private func verifierFixRequest(_ summary: String) -> String {
        [
            String(localized: "The independent verifier failed this change. Fix what it reported below, then commit locally. If a point is wrong, say why instead of changing code."),
            "",
            summary
        ].joined(separator: "\n")
    }

    private func interrogateFixRequest(_ report: InterrogateReport) -> String {
        var lines = [
            String(localized: "Fix the \(report.findings.count) findings from the adversarial review below with the smallest change that resolves each, then commit locally. If a finding is wrong, say why instead of changing code."),
            ""
        ]
        for finding in report.findings {
            var entry = "- "
            if let severity = finding.severity, !severity.isEmpty {
                entry += "[\(severity.uppercased())] "
            }
            entry += finding.title
            if let file = finding.file, !file.isEmpty {
                entry += " (\(file)\(finding.line.map { ":\(String($0))" } ?? ""))"
            }
            lines.append(entry)
            if let recommendation = finding.recommendation, !recommendation.isEmpty {
                lines.append("  \(recommendation)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private var summaryBadge: K9StatusBadge {
        if let concern = task.qualityGateConcern {
            return K9StatusBadge(
                text: String(localized: "Needs Attention"),
                tone: concern.tone,
                symbolName: concern.symbolName
            )
        }
        if isAnyGateRunning {
            return K9StatusBadge(text: String(localized: "Checking"), tone: .blue)
        }
        let verdict = task.verifierVerdictEnum
        let verifierPassed = verdict == .pass || verdict == .passNotes
        let commentsPassed = !store.autonomyConfig.commentGate || task.commentSlopReport?.passed == true
        if commentsPassed, verdict == .passNotes, let verdict {
            return K9StatusBadge(text: verdict.displayLabel, tone: verdict.tone, symbolName: verdict.symbolName)
        }
        if commentsPassed && verifierPassed {
            return K9StatusBadge(
                text: String(localized: "All Passed"),
                tone: .green,
                symbolName: "checkmark.circle.fill"
            )
        }
        return K9StatusBadge(text: String(localized: "Not Checked Yet"), tone: .gray)
    }

    var body: some View {
        K9CollapsibleSection(
            title: String(localized: "Quality Gates"),
            isExpanded: isCardOpen,
            reduceMotion: reduceMotion,
            onToggle: {
                if task.qualityGateConcern == nil {
                    isExpanded.toggle()
                } else {
                    concernExpansion = !isCardOpen
                }
            }
        ) {
            summaryBadge
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if store.autonomyConfig.commentGate {
                    commentHygieneRow
                    K9RowDivider()
                }
                independentVerifyRow
                K9RowDivider()
                interrogateRow
            }
            .padding(.top, 4)
        }
        .onChange(of: task.id) { _, _ in
            concernExpansion = nil
            isSlopExpanded = false
            verifierExpansion = nil
            isInterrogateExpanded = false
            requestedFix = nil
        }
    }

    private func toggle(_ change: () -> Void) {
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion), change)
    }

    private var commentHygieneRow: some View {
        let slop = task.commentSlopReport
        let findings = slop?.findings ?? []

        return QualityGateRow(
            gate: .commentHygiene,
            isExpandable: !findings.isEmpty,
            isExpanded: isSlopExpanded,
            onToggle: { toggle { isSlopExpanded.toggle() } }
        ) {
            if let slop {
                K9StatusBadge(
                    text: slop.passed
                        ? String(localized: "Passed · \(slop.scannedFiles) files")
                        : String(localized: "\(String(slop.totalFindings)) to clean"),
                    tone: slop.tone
                )
            } else {
                K9MetaTag(text: String(localized: "Auto Scan"))
            }
        } actions: {
            gateButton(
                title: slop != nil ? String(localized: "Rescan") : String(localized: "Scan"),
                symbolName: slop != nil ? "arrow.clockwise" : "play.fill",
                isLoading: isScanningSlop,
                disabledReason: store.offlineReason
            ) {
                Task { await store.scanCommentSlop(task) }
            }

            if let slop, !slop.passed {
                fixButton(
                    .comments,
                    title: String(localized: "Clean Up Comments"),
                    help: String(localized: "Ask the agent to remove the flagged items in a follow-up run.")
                ) {
                    commentCleanupRequest(slop)
                }
            }
        } details: {
            ForEach(findings) { item in
                VStack(alignment: .leading, spacing: 4) {
                    K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 4) {
                        K9StatusBadge(
                            text: item.isMustKill ? String(localized: "Must Remove") : String(localized: "Warning"),
                            tone: item.isMustKill ? .red : .amber
                        )
                        K9MetaTag(text: item.ruleLabel)
                            .help(item.rule)
                        if let fileTarget = K9AgentLinkResolver.resolvePathString(
                            "\(item.file):\(item.line)",
                            baseRoots: taskBaseRoots,
                            requireExisting: true
                        ) {
                            K9FileLinkButton(
                                target: fileTarget,
                                label: "\(URL(fileURLWithPath: item.file).lastPathComponent):\(String(item.line))",
                                showsIcon: false
                            ) {
                                store.openFileInK9(fileTarget)
                            }
                        } else {
                            Text(verbatim: "\(URL(fileURLWithPath: item.file).lastPathComponent):\(String(item.line))")
                                .font(.k9(.meta, design: .monospaced))
                                .foregroundStyle(K9TextColor.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(item.file)
                        }
                    }
                    Text(item.snippet)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var independentVerifyRow: some View {
        let verdict = task.verifierVerdictEnum
        let summaryText = (task.verifierSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSummary = !summaryText.isEmpty
        let verifyRun = gateRunState("verify")
        let isAutoAfterQA = effectiveLevel != .manual && store.autonomyConfig.autoVerifyAfterQA && hasOpenAuthoringRun
        let isOpen = verifierExpansion ?? (verdict == .fail)

        return QualityGateRow(
            gate: .independentVerification,
            isExpandable: hasSummary,
            isExpanded: isOpen,
            onToggle: { toggle { verifierExpansion = !isOpen } }
        ) {
            if let verifyRun {
                K9StatusBadge(
                    text: verifyRun == .running ? String(localized: "Verifying") : String(localized: "Queued"),
                    tone: verifyRun.tone
                )
            } else if let verdict {
                K9StatusBadge(text: verdict.displayLabel, tone: verdict.tone, symbolName: verdict.symbolName)

                if let engine = task.verifierEngine, !engine.isEmpty {
                    K9HarnessMetaTag(name: engine)
                }

                if task.isVerdictRetainedViaPatchId {
                    K9MetaTag(text: String(localized: "Still Valid After Rebase"))
                        .k9Help(verifiedPatchHelp)
                }
            } else if isAutoAfterQA {
                K9MetaTag(text: String(localized: "Auto after QA"))
            } else {
                K9MetaTag(text: String(localized: "On Demand"))
            }
        } actions: {
            gateButton(
                title: verdict != nil ? String(localized: "Rerun") : String(localized: "Verify"),
                symbolName: verdict != nil ? "arrow.clockwise" : "play.fill",
                isLoading: isVerifying || verifyRun != nil,
                disabledReason: store.offlineReason
            ) {
                Task { await store.runIndependentVerify(task) }
            }

            if verdict == .fail, hasSummary, verifyRun == nil {
                fixButton(
                    .verification,
                    title: String(localized: "Fix Findings"),
                    help: String(localized: "Ask the agent to fix what the verifier reported in a follow-up run.")
                ) {
                    verifierFixRequest(summaryText)
                }
            }
        } details: {
            let linkedSummary = K9AgentLinkResolver.linkifyMarkdown(
                summaryText,
                baseRoots: taskBaseRoots
            ) { _ in nil }
            K9MarkdownBody(markdown: linkedSummary)
                .equatable()
                .environment(\.openURL, OpenURLAction { url in
                    store.openAgentURL(url, baseRoots: taskBaseRoots) ? .handled : .systemAction
                })
                .environment(\.k9MarkdownLinkContext, K9MarkdownLinkContext(
                    baseRoots: taskBaseRoots,
                    onOpenFileInK9: { store.openFileInK9($0) },
                    onNotice: { store.noticeMessage = $0 }
                ))
        }
    }

    private var verifiedPatchHelp: String? {
        guard let patchId = task.verifiedPatchId, !patchId.isEmpty else { return nil }
        return String(localized: "The diff is the same as when it was verified (patch \(String(patchId.prefix(8)))).")
    }

    private var interrogateRow: some View {
        let report = task.interrogateReport
        let reportSummary = (report?.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let findings = report?.findings ?? []
        let interrogateRun = gateRunState("interrogate")
        let isAutoRiskGated = effectiveLevel != .manual
            && store.autonomyConfig.autoInterrogateHighRisk
            && isMediumOrHighRisk
            && (hasOpenAuthoringRun || gateRunState("verify") != nil)

        return QualityGateRow(
            gate: .adversarialReview,
            isExpandable: !findings.isEmpty || !reportSummary.isEmpty,
            isExpanded: isInterrogateExpanded,
            onToggle: { toggle { isInterrogateExpanded.toggle() } }
        ) {
            if let interrogateRun {
                K9StatusBadge(
                    text: interrogateRun == .running ? String(localized: "Reviewing") : String(localized: "Queued"),
                    tone: interrogateRun.tone
                )
            } else if let report {
                K9StatusBadge(
                    text: findings.isEmpty
                        ? String(localized: "No Findings")
                        : String(localized: "\(findings.count) findings"),
                    tone: report.isOutdated ? .gray : findings.isEmpty ? .green : .amber
                )
                if report.isOutdated {
                    outdatedReviewTag(fix: report.fix)
                }
                if let engine = report.engine, !engine.isEmpty {
                    K9HarnessMetaTag(name: engine)
                }
            } else if isAutoRiskGated {
                K9MetaTag(text: String(localized: "Runs at Medium and High Risk"))
            } else if riskLevelNormalized == "low" {
                K9MetaTag(text: String(localized: "Low Risk · On Demand"))
            } else {
                K9MetaTag(text: String(localized: "On Demand"))
            }
        } actions: {
            gateButton(
                title: report != nil ? String(localized: "Rerun") : String(localized: "Run Review"),
                symbolName: report != nil ? "arrow.clockwise" : "play.fill",
                isLoading: isInterrogating || interrogateRun != nil,
                disabledReason: store.offlineReason
            ) {
                Task { await store.runInterrogate(task) }
            }

            if let report, !report.isOutdated, !findings.isEmpty, interrogateRun == nil {
                fixButton(
                    .review,
                    title: String(localized: "Fix Findings"),
                    help: String(localized: "Ask the agent to fix these findings in a follow-up run.")
                ) {
                    interrogateFixRequest(report)
                }
            }
        } details: {
            if let fix = report?.fix {
                Text(String(localized: "The review below is from before the fix in \(fix.shortSha)."))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !reportSummary.isEmpty {
                let linkedSummary = K9AgentLinkResolver.linkifyMarkdown(
                    reportSummary,
                    baseRoots: taskBaseRoots
                ) { _ in nil }
                K9MarkdownBody(markdown: linkedSummary)
                    .equatable()
                    .environment(\.openURL, OpenURLAction { url in
                        store.openAgentURL(url, baseRoots: taskBaseRoots) ? .handled : .systemAction
                    })
                    .environment(\.k9MarkdownLinkContext, K9MarkdownLinkContext(
                        baseRoots: taskBaseRoots,
                        onOpenFileInK9: { store.openFileInK9($0) },
                        onNotice: { store.noticeMessage = $0 }
                    ))
            }
            ForEach(findings) { finding in
                interrogateFindingRow(finding, isOutdated: report?.isOutdated == true)
            }
        }
    }

    @ViewBuilder
    private func outdatedReviewTag(fix: InterrogateFix?) -> some View {
        if let fix, fix.isVerified {
            K9StatusBadge(
                text: String(localized: "Fixed in \(fix.shortSha) · Verification Passed"),
                tone: .green,
                symbolName: "checkmark.circle.fill"
            )
            .k9Help(String(localized: "An agent got these findings and committed its changes in \(fix.shortSha). The current commit passed independent verification."))
        } else if let fix {
            K9MetaTag(text: String(localized: "Fix Committed in \(fix.shortSha)"))
                .k9Help(String(localized: "An agent got these findings and committed its changes in \(fix.shortSha). The current commit has not passed independent verification."))
        } else {
            K9MetaTag(text: String(localized: "Earlier Commit"))
                .k9Help(String(localized: "This review describes an earlier commit. The change was updated since then."))
        }
    }

    private func interrogateFindingRow(_ finding: InterrogateFinding, isOutdated: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 6, verticalSpacing: 4) {
                if let severity = finding.severityLabel {
                    K9StatusBadge(text: severity, tone: isOutdated ? .gray : finding.severityTone)
                }
                Text(K9MarkdownBlock.inline(finding.title))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                if let file = finding.file, !file.isEmpty {
                    let name = URL(fileURLWithPath: file).lastPathComponent
                    let displayLabel = finding.line.map { "\(name):\(String($0))" } ?? name
                    let rawTarget = finding.line.map { "\(file):\($0)" } ?? file
                    if let fileTarget = K9AgentLinkResolver.resolvePathString(
                        rawTarget,
                        baseRoots: taskBaseRoots,
                        requireExisting: true
                    ) {
                        K9FileLinkButton(
                            target: fileTarget,
                            label: displayLabel,
                            showsIcon: false
                        ) {
                            store.openFileInK9(fileTarget)
                        }
                    } else {
                        K9MetaTag(
                            text: displayLabel,
                            monospaced: true
                        )
                        .help(file)
                    }
                }
            }
            if !finding.command.isEmpty {
                Text(finding.command)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
            }
            if let recommendation = finding.recommendation, !recommendation.isEmpty {
                Text(K9MarkdownBlock.inline(recommendation))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func gateButton(
        title: String,
        symbolName: String,
        isLoading: Bool,
        disabledReason: String?,
        isDisabled: Bool = false,
        help: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            K9ActionButtonLabel(title: title, symbolName: symbolName, isLoading: isLoading)
        }
        .buttonStyle(.k9Filled)
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
        .k9Disabled(disabledReason, when: isLoading || isDisabled || store.isPerformingAction, help: help)
    }

    private func fixButton(_ gate: Gate, title: String, help: String, request: @escaping () -> String) -> some View {
        gateButton(
            title: title,
            symbolName: "sparkles",
            isLoading: isRequestingFix && requestedFix == gate,
            disabledReason: fixDisabledReason,
            isDisabled: isRequestingFix,
            help: help
        ) {
            requestFix(gate, request())
        }
    }
}

private enum QualityGate: CaseIterable {
    case commentHygiene
    case independentVerification
    case adversarialReview

    var title: String {
        switch self {
        case .commentHygiene: String(localized: "Comment Hygiene")
        case .independentVerification: String(localized: "Independent Verification")
        case .adversarialReview: String(localized: "Adversarial Review")
        }
    }
}

private struct QualityGateRow<Tags: View, Actions: View, Details: View>: View {
    let gate: QualityGate
    let isExpandable: Bool
    let isExpanded: Bool
    let onToggle: () -> Void
    @ViewBuilder let tags: () -> Tags
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let details: () -> Details

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                if isExpandable {
                    Button(action: onToggle) {
                        label
                    }
                    .buttonStyle(.plain)
                    .onHover { isHovered = $0 }
                    .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
                } else {
                    label
                }
            } trailing: {
                HStack(alignment: .center, spacing: 8) {
                    actions()
                }
            }
            .padding(.horizontal, K9Layout.cardInset)
            .padding(.vertical, 6)
            .frame(minHeight: 40)
            .background {
                K9RowBackground(
                    isSelected: false,
                    isHovered: isHovered && isExpandable,
                    colorScheme: colorScheme
                )
                .padding(4)
            }

            if isExpandable && isExpanded {
                K9LabeledRowLayout(labelWidth: K9Layout.labelWidth, gap: K9Layout.labelGap) {
                    Color.clear
                        .frame(height: 0)
                    VStack(alignment: .leading, spacing: 12) {
                        details()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, K9Layout.cardInset)
                .padding(.top, 2)
                .padding(.bottom, 14)
            }
        }
    }

    private var label: some View {
        K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 4) {
            ZStack(alignment: .leading) {
                ForEach(QualityGate.allCases, id: \.self) { gate in
                    Text(gate.title)
                        .hidden()
                }
                Text(gate.title)
            }
            .font(.k9(.body))
            .foregroundStyle(K9TextColor.primary)
            .lineLimit(1)
            .frame(minWidth: K9Layout.labelWidth + K9Layout.labelGap - K9Layout.factGap, alignment: .leading)

            tags()

            if isExpandable {
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHovered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct DecisionTrailCardView: View {
    @Bindable var store: K9Store
    let taskId: String
    let reduceMotion: Bool

    @K9StoredExpansion("k9.inspector.decisionTrailExpanded") private var isExpanded = false

    private var entries: [DecisionLogEntry] {
        store.decisionLogByTaskId[taskId] ?? []
    }

    private var isLoading: Bool {
        store.loadingDecisionLogTaskId == taskId
    }

    private var loadError: String? {
        store.decisionLogLoadErrors[taskId]
    }

    private var isReadyToLoad: Bool {
        isExpanded && store.connectionState.isConnected
    }

    var body: some View {
        K9CollapsibleSection(
            title: String(localized: "Decision Trail"),
            count: entries.isEmpty ? nil : entries.count,
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            if isExpanded {
                K9IconButton(
                    symbolName: "arrow.clockwise",
                    label: String(localized: "Refresh"),
                    size: .compact,
                    isLoading: isLoading,
                    disabledReason: store.offlineReason
                ) {
                    Task { await store.fetchDecisionLog(for: taskId) }
                }
                .disabled(store.offlineReason != nil || isLoading)
                .padding(.trailing, -5)
            }
        } content: {
            content
        }
        .task(id: isReadyToLoad ? taskId : nil) {
            guard isReadyToLoad else { return }
            await store.fetchDecisionLog(for: taskId)
        }
    }

    @ViewBuilder
    private var content: some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if let loadError {
                    loadErrorCallout(loadError)
                }
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(entries.reversed()) { entry in
                        entryRow(entry)
                    }
                }
            }
            .padding(K9Layout.cardInset)
        } else if store.connectionState == .serverStopped {
            K9EmptyRow(String(localized: "K9's decisions about this task show up here once the K9 server is running."))
        } else if store.connectionState.isConnected, !isLoading, let loadError {
            loadErrorCallout(loadError)
                .padding(K9Layout.cardInset)
        } else if store.connectionState.isConnected, !isLoading, store.decisionLogByTaskId[taskId] != nil {
            K9EmptyRow(String(localized: "K9's decisions about this task show up here."))
        } else {
            K9LoadingRow(message: String(localized: "Loading decisions…"))
                .padding(K9Layout.cardInset)
        }
    }

    private func loadErrorCallout(_ message: String) -> some View {
        K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: message) {
            Button {
                Task { await store.fetchDecisionLog(for: taskId) }
            } label: {
                K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise", isLoading: isLoading)
            }
            .buttonStyle(.k9Filled)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .k9Disabled(store.offlineReason, when: isLoading)
        }
    }

    private func entryRow(_ entry: DecisionLogEntry) -> some View {
        let title = entry.why.isEmpty ? entry.decision : entry.why
        let facts = [
            entry.why.isEmpty ? "" : entry.decision,
            entry.result == entry.decision ? "" : entry.result,
            entry.evidence
        ]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return K9LabeledRow(title: entry.phaseLabel) {
            VStack(alignment: .leading, spacing: 4) {
                K9AdaptiveRow(alignment: .top, horizontalSpacing: 16, verticalSpacing: 4) {
                    Text(title)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    Text(K9Formatter.formatStamp(entry.ts))
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
                if !facts.isEmpty {
                    Text(facts)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .help(facts)
                }
            }
        }
    }
}

struct FollowupFailedTurn: Hashable {
    let text: String
    let rawAttachments: [String]
    let engine: String?
}

struct FollowupThreadListView: View {
    let store: K9Store
    let taskId: String
    let messages: [FollowupMessage]
    let liveActivity: String?
    let progressStep: String?
    let gutter: CGFloat
    var scrollToBottomTrigger: Int = 0
    var onSelectScreenshot: ((String) -> Void)?
    var onRetryFailed: ((FollowupFailedTurn) -> Void)? = nil
    var onEditFailedDraft: ((FollowupFailedTurn) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var isFollowing = true
    @State private var isAtBottom = true
    @State private var isUserScrolling = false
    @State private var isOverflowing = false
    @State private var bottomSettleRequest = 0
    @State private var settleDeadline = Date.distantPast

    private static let bottomAnchorId = "k9-followup-bottom-anchor"
    private static let bottomTolerance: CGFloat = 28
    private static let settleDuration: TimeInterval = 1.5

    private var lastTranscriptRowCount: Int {
        guard let lastId = messages.last?.id else { return 0 }
        return store.followupTranscriptsByMessageId[lastId]?.rows.count ?? 0
    }

    private var showsJumpToBottom: Bool {
        isOverflowing && !isAtBottom && !isFollowing
    }

    private static func scrollMetrics(for geometry: ScrollGeometry) -> FollowupScrollMetrics {
        let visibleHeight = geometry.visibleRect.height
        guard visibleHeight > 0 else {
            return FollowupScrollMetrics(
                visibleMinY: 0,
                visibleHeight: 0,
                contentHeight: geometry.contentSize.height,
                distanceFromBottom: 0,
                isAtBottom: true,
                isOverflowing: false
            )
        }
        let nonScrollable = geometry.contentSize.height <= visibleHeight + 2
        let distance = nonScrollable
            ? 0
            : max(0, geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY)
        let scrollableExcess = geometry.contentSize.height
            + geometry.contentInsets.top
            + geometry.contentInsets.bottom
            - visibleHeight
        let overflowing = !nonScrollable && scrollableExcess > Self.bottomTolerance
        let atBottom = nonScrollable || !overflowing || distance <= Self.bottomTolerance
        return FollowupScrollMetrics(
            visibleMinY: geometry.visibleRect.minY,
            visibleHeight: visibleHeight,
            contentHeight: geometry.contentSize.height,
            distanceFromBottom: distance,
            isAtBottom: atBottom,
            isOverflowing: overflowing
        )
    }

    private func failedTurn(for index: Int) -> FollowupFailedTurn? {
        guard messages.indices.contains(index) else { return nil }
        let message = messages[index]
        guard message.role == .assistant, message.status == .failed else { return nil }
        var userMessages: [FollowupMessage] = []
        var cursor = index - 1
        while cursor >= 0, messages[cursor].role == .user {
            userMessages.append(messages[cursor])
            cursor -= 1
        }
        userMessages.reverse()
        guard !userMessages.isEmpty else { return nil }
        let combinedText = userMessages
            .map { $0.content.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        var seen = Set<String>()
        var attachments: [String] = []
        for msg in userMessages {
            for raw in msg.attachments where !raw.isEmpty && !seen.contains(raw) {
                seen.insert(raw)
                attachments.append(raw)
            }
        }
        guard !combinedText.isEmpty || !attachments.isEmpty else { return nil }
        return FollowupFailedTurn(text: combinedText, rawAttachments: attachments, engine: message.engine)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            let turn = failedTurn(for: index)
                            FollowupMessageBubbleView(
                                store: store,
                                taskId: taskId,
                                message: message,
                                liveActivity: message.status == .running ? liveActivity : nil,
                                progressStep: message.status == .running ? progressStep : nil,
                                failedTurn: turn,
                                onSelectScreenshot: onSelectScreenshot,
                                onRetryFailed: turn == nil ? nil : onRetryFailed,
                                onEditFailedDraft: turn == nil ? nil : onEditFailedDraft
                            )
                            .id(message.id)
                        }
                        Color.clear
                            .frame(height: 20)
                            .id(Self.bottomAnchorId)
                    }
                    .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                    .padding(.top, 12)
                    .padding(.horizontal, gutter)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .onScrollPhaseChange { _, newPhase, context in
                    isUserScrolling = newPhase == .interacting
                    let metrics = Self.scrollMetrics(for: context.geometry)
                    if isOverflowing != metrics.isOverflowing {
                        isOverflowing = metrics.isOverflowing
                    }
                    if metrics.isAtBottom {
                        if !isAtBottom {
                            isAtBottom = true
                        }
                        if !isFollowing {
                            isFollowing = true
                        }
                    } else if newPhase == .interacting {
                        if isAtBottom {
                            isAtBottom = false
                        }
                        if isFollowing {
                            isFollowing = false
                        }
                    }
                }
                .onScrollGeometryChange(for: FollowupScrollMetrics.self) { geometry in
                    Self.scrollMetrics(for: geometry)
                } action: { previous, current in
                    if isOverflowing != current.isOverflowing {
                        isOverflowing = current.isOverflowing
                    }
                    if current.isAtBottom {
                        if !isAtBottom {
                            isAtBottom = true
                        }
                        if !isFollowing {
                            isFollowing = true
                        }
                        return
                    }
                    if isAtBottom {
                        isAtBottom = false
                    }
                    guard isFollowing else { return }
                    let wasLaidOutAgain = current.contentHeight != previous.contentHeight
                        || current.visibleHeight != previous.visibleHeight
                    if isUserScrolling || (!wasLaidOutAgain && current.visibleMinY < previous.visibleMinY - 0.1) {
                        isFollowing = false
                    } else if wasLaidOutAgain, Date.now < settleDeadline {
                        bottomSettleRequest &+= 1
                    }
                }
                .onAppear {
                    jumpToBottom(proxy: proxy, animated: false)
                }
                .onChange(of: taskId) { _, _ in
                    jumpToBottom(proxy: proxy, animated: false)
                }
                .onChange(of: scrollToBottomTrigger) { _, _ in
                    jumpToBottom(proxy: proxy, animated: !reduceMotion)
                }
                .onChange(of: bottomSettleRequest) { _, _ in
                    if isFollowing && !isUserScrolling && !isAtBottom {
                        proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
                    }
                }
                .onChange(of: lastTranscriptRowCount) { _, _ in
                    if isFollowing && !isUserScrolling {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                }
                .onChange(of: messages.last?.id) { _, _ in
                    if isFollowing && !isUserScrolling {
                        scrollToBottom(proxy: proxy, animated: !reduceMotion)
                    }
                }
                .onChange(of: messages.last?.status) { _, _ in
                    if isFollowing && !isUserScrolling {
                        scrollToBottom(proxy: proxy, animated: !reduceMotion)
                    }
                }
                .onChange(of: messages.last?.content) { _, _ in
                    if isFollowing && !isUserScrolling {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                }
                .onChange(of: messages.count) { _, _ in
                    if isFollowing && !isUserScrolling {
                        scrollToBottom(proxy: proxy, animated: false)
                    }
                }
                .k9ScrollEdgeFade(K9Surface.panelBackground(colorScheme), bottom: 40)

                if showsJumpToBottom {
                    K9FloatingButton(title: String(localized: "Jump to Latest"), symbolName: "arrow.down") {
                        jumpToBottom(proxy: proxy, animated: !reduceMotion)
                    }
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: showsJumpToBottom)
        }
    }

    private func jumpToBottom(proxy: ScrollViewProxy, animated: Bool) {
        isUserScrolling = false
        isFollowing = true
        isAtBottom = true
        scrollToBottom(proxy: proxy, animated: animated)
        Task {
            try? await Task.sleep(for: .milliseconds(animated ? 320 : 50))
            bottomSettleRequest &+= 1
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        settleDeadline = Date.now.addingTimeInterval(Self.settleDuration)
        if animated {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
        }
    }
}

private struct FollowupEngineGlyph: View {
    let engine: String?
    let size: CGFloat
    var isActive: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        K9HarnessIcon(name: engine, size: size)
            .symbolEffect(.pulse, options: .repeating, isActive: isActive && !reduceMotion)
            .accessibilityHidden(true)
    }
}

private struct FollowupScrollMetrics: Equatable {
    let visibleMinY: CGFloat
    let visibleHeight: CGFloat
    let contentHeight: CGFloat
    let distanceFromBottom: CGFloat
    let isAtBottom: Bool
    let isOverflowing: Bool
}

private enum FollowupAuthor {
    case k9Agent
    case automation

    var label: String {
        switch self {
        case .k9Agent: String(localized: "K9 Agent")
        case .automation: String(localized: "K9 Automation")
        }
    }

    init?(source: String?) {
        switch source {
        case "k9_agent": self = .k9Agent
        case "autonomy", "system": self = .automation
        default: return nil
        }
    }
}

struct FollowupMessageBubbleView: View {
    let store: K9Store
    let taskId: String
    let message: FollowupMessage
    let liveActivity: String?
    let progressStep: String?
    var failedTurn: FollowupFailedTurn? = nil
    var onSelectScreenshot: ((String) -> Void)?
    var onRetryFailed: ((FollowupFailedTurn) -> Void)? = nil
    var onEditFailedDraft: ((FollowupFailedTurn) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false
    @State private var isHovered = false
    @State private var copiedFeedback = false
    @State private var lightboxItem: K9ImageLightboxItem?

    private static let collapsedLineLimit = 12

    private var isUser: Bool {
        message.role == .user
    }

    private var runKind: RunKind? {
        guard message.runId != nil, let kind = message.runKind, !kind.isEmpty, kind != "followup" else { return nil }
        return RunKind(kind)
    }

    private var isLongContent: Bool {
        message.content.count > 900
            || message.content.split(separator: "\n", omittingEmptySubsequences: false).count > Self.collapsedLineLimit
    }

    private var taskBaseRoots: [URL] {
        store.candidateFileRoots(taskId: taskId)
    }

    private func userBodyText(lineLimit: Int?) -> some View {
        let linked = K9AgentLinkResolver.linkifyMarkdown(message.content, baseRoots: taskBaseRoots) { _ in nil }
        return Text(K9MarkdownBlock.inline(linked))
            .font(.k9(.body))
            .foregroundStyle(K9TextColor.primary)
            .tint(K9Hue.blue.textColor)
            .lineSpacing(3)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var hasCopyableContent: Bool {
        !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isMarker: Bool {
        message.content.isEmpty && message.attachments.isEmpty
    }

    private var canCopyResponse: Bool {
        hasCopyableContent && message.status != .running && message.status != .queued
    }

    private var showsCopyAction: Bool {
        (isHovered || copiedFeedback) && hasCopyableContent
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if isUser {
                Spacer(minLength: 96)
                K9MaxWidthContainer(maxWidth: 560, alignment: .trailing) {
                    userColumn
                }
            } else {
                assistantBubble
                    .contentShape(Rectangle())
                    .contextMenu {
                        if canCopyResponse {
                            copyMenuItem(String(localized: "Copy Response"))
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityActions {
                        if canCopyResponse {
                            Button(String(localized: "Copy Response"), action: copyContent)
                        }
                    }
                    .onHover { hovering in
                        isHovered = hovering
                    }
                    .task(id: FollowupRunActivityView.loadKey(for: message)) {
                        await FollowupRunActivityView.load(store: store, taskId: taskId, message: message)
                    }
                Spacer(minLength: 28)
            }
        }
        .onChange(of: message.id) { _, _ in
            isExpanded = false
        }
        .sheet(item: $lightboxItem) { item in
            K9ImageLightboxSheet(urls: item.urls, initialIndex: item.initialIndex, title: item.title)
                .focusEffectDisabled()
        }
    }

    private var userColumn: some View {
        let author = FollowupAuthor(source: message.source)
        return VStack(alignment: .trailing, spacing: 4) {
            if author != nil || runKind != nil {
                Text(
                    [
                        author?.label,
                        runKind?.displayLabel,
                        isMarker ? K9Formatter.formatShortTime(message.createdAt) : nil
                    ]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                )
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .fixedSize()
            }
            if !message.attachments.isEmpty {
                attachmentImageGrid(
                    filenames: message.attachments,
                    symbolName: "photo",
                    alignment: .trailing
                )
                .padding(.bottom, !message.content.isEmpty ? 4 : 0)
            }
            if !message.content.isEmpty {
                userBubble
            }
            if isMarker {
                userStatusBadge
            } else {
                userFooterRow
            }
        }
        .padding(.top, 12)
        .padding(.bottom, isMarker ? 8 : 0)
        .contentShape(Rectangle())
        .contextMenu {
            if hasCopyableContent {
                copyMenuItem(String(localized: "Copy Message"))
            }
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }

    @ViewBuilder
    private var userStatusBadge: some View {
        if let status = message.status, status != .done {
            statusBadge(status)
        }
    }

    private func statusBadge(_ status: FollowupMessageStatus) -> some View {
        K9StatusBadge(text: status.displayLabel, tone: status.tone, symbolName: status.symbolName)
    }

    private func copyMenuItem(_ title: String) -> some View {
        Button(action: copyContent) {
            Label(title, systemImage: "doc.on.doc")
        }
    }

    private func copyContent() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.content, forType: .string)
    }

    private var userFooterRow: some View {
        let showsFooter = isHovered || copiedFeedback
        return HStack(alignment: .center, spacing: 8) {
            userStatusBadge
            HStack(alignment: .center, spacing: 8) {
                Text(K9Formatter.formatShortTime(message.createdAt))
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                if hasCopyableContent {
                    K9MessageCopyButton(
                        text: message.content,
                        helpText: String(localized: "Copy Message"),
                        isCopied: $copiedFeedback
                    )
                }
            }
            .opacity(showsFooter ? 1 : 0)
            .allowsHitTesting(showsFooter)
            .accessibilityHidden(!showsFooter)
            .animation(reduceMotion ? nil : K9Motion.hoverEase, value: showsFooter)
        }
        .padding(.trailing, 4)
        .frame(minHeight: 24)
    }

    private var userBubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            userBodyText(lineLimit: isExpanded || !isLongContent ? nil : Self.collapsedLineLimit)
                .foregroundStyle(K9TextColor.primary)
                .textSelection(.enabled)
                .accessibilityAction(named: Text(String(localized: "Copy Message")), copyContent)

            if isLongContent {
                K9TextButton(
                    title: isExpanded ? String(localized: "Show Less") : String(localized: "Show More"),
                    style: .caption
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        isExpanded.toggle()
                    }
                }
                .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.bubble, style: .continuous)
                .fill(K9Surface.userMessageBubbleFill(colorScheme))
        )
    }

    private var assistantBubble: some View {
        let isQueued = message.status == .queued
        let isRunning = message.status == .running
        let isFailed = message.status == .failed
        let runningFallback = (liveActivity?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? liveActivity : nil)
            ?? (progressStep?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? progressStep : nil)
            ?? String(localized: "The agent is working in Rex…")
        let engineTitle = message.engine.flatMap { $0.isEmpty ? nil : K9HarnessMark.displayTitle(for: $0) }
            ?? String(localized: "Agent")

        return HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                K9FlowLayout(spacing: 8, lineSpacing: 4) {
                    HStack(alignment: .center, spacing: 6) {
                        FollowupEngineGlyph(engine: message.engine, size: 14, isActive: isRunning)
                        Text(engineTitle)
                            .font(.k9(.body, weight: .semibold))
                            .foregroundStyle(K9TextColor.primary)
                    }
                    Text(
                        [runKind?.displayLabel, K9Formatter.formatShortTime(message.createdAt)]
                            .compactMap { $0 }
                            .joined(separator: " · ")
                    )
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    if let status = message.status, status != .done, !isRunning {
                        statusBadge(status)
                    }
                    if let sha = message.shortCommitSha {
                        K9MetaTag(text: sha, monospaced: true)
                            .textSelection(.enabled)
                    }
                }
                .padding(.bottom, -2)

                if isQueued {
                    Text(String(localized: "Queued. Will start automatically when the current run finishes."))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    FollowupRunActivityView(
                        store: store,
                        taskId: taskId,
                        message: message,
                        runningFallback: runningFallback
                    )
                }

                if !isRunning && !isQueued || !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if message.status == .done {
                            Text(String(localized: "Finished. See the log of this run."))
                                .font(.k9(.caption))
                                .foregroundStyle(K9TextColor.secondary)
                        }
                    } else if isFailed {
                        K9InlineError(message: message.content)
                    } else {
                        let linked = K9AgentLinkResolver.linkifyMarkdown(
                            message.content,
                            baseRoots: taskBaseRoots
                        ) { _ in nil }
                        K9MarkdownBody(markdown: linked)
                            .equatable()
                    }
                }

                if isFailed, let failedTurn, (onRetryFailed != nil || onEditFailedDraft != nil) {
                    HStack(alignment: .center, spacing: 8) {
                        if let onRetryFailed {
                            Button {
                                onRetryFailed(failedTurn)
                            } label: {
                                K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
                            }
                            .buttonStyle(.k9Filled)
                            .controlSize(.small)
                            .k9Disabled(store.offlineReason, when: store.sendingFollowupTaskId == taskId)
                        }

                        if let onEditFailedDraft {
                            Button {
                                onEditFailedDraft(failedTurn)
                            } label: {
                                K9ActionButtonLabel(title: String(localized: "Edit Draft"), symbolName: "pencil")
                            }
                            .buttonStyle(.k9Filled)
                            .controlSize(.small)
                        }
                    }
                    .padding(.top, 2)
                }

                if !message.newScreenshots.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "New Screenshots"))
                            .font(.k9(.meta, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                        attachmentImageGrid(
                            filenames: message.newScreenshots,
                            symbolName: "photo.badge.checkmark"
                        )
                    }
                    .padding(.top, 2)
                }

                if canCopyResponse {
                    HStack(alignment: .center, spacing: 6) {
                        K9MessageCopyButton(
                            text: message.content,
                            helpText: String(localized: "Copy Response"),
                            isCopied: $copiedFeedback
                        )
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 24)
                    .padding(.leading, -4)
                    .padding(.top, 6)
                    .opacity(showsCopyAction ? 1 : 0)
                    .allowsHitTesting(showsCopyAction)
                    .accessibilityHidden(!showsCopyAction)
                    .animation(reduceMotion ? nil : K9Motion.hoverEase, value: showsCopyAction)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func attachmentImageGrid(
        filenames: [String],
        symbolName: String,
        alignment: HorizontalAlignment = .leading
    ) -> some View {
        let resolved: [(filename: String, url: URL)] = filenames.compactMap { filename in
            guard let url = store.resolveFollowupAttachmentURL(taskId: taskId, attachment: filename) else {
                return nil
            }
            return (filename, url)
        }
        let resolvedSet = Set(resolved.map(\.filename))
        let unresolved = filenames.filter { !resolvedSet.contains($0) }
        let allURLs = resolved.map(\.url)

        VStack(alignment: alignment, spacing: 6) {
            if resolved.count == 1, let single = resolved.first {
                let displayName = URL(fileURLWithPath: single.filename).lastPathComponent
                K9LocalImageThumbnail(
                    url: single.url,
                    title: displayName,
                    height: 240,
                    maxWidth: 420
                ) { _ in
                    handleImageSelection(filename: single.filename, allURLs: allURLs, index: 0)
                }
            } else if resolved.count > 1 {
                K9FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(Array(resolved.enumerated()), id: \.offset) { idx, item in
                        let displayName = URL(fileURLWithPath: item.filename).lastPathComponent
                        K9LocalImageThumbnail(
                            url: item.url,
                            title: displayName,
                            height: 200,
                            maxWidth: 320
                        ) { _ in
                            handleImageSelection(filename: item.filename, allURLs: allURLs, index: idx)
                        }
                    }
                }
            }

            if !unresolved.isEmpty {
                missingAttachmentTags(filenames: unresolved, symbolName: symbolName)
            }
        }
    }

    private func handleImageSelection(filename: String, allURLs: [URL], index: Int) {
        lightboxItem = K9ImageLightboxItem(
            urls: allURLs,
            initialIndex: index,
            title: URL(fileURLWithPath: filename).lastPathComponent
        )
    }

    private func missingAttachmentTags(filenames: [String], symbolName: String) -> some View {
        K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 6) {
            ForEach(filenames, id: \.self) { filename in
                let tag = K9MetaTag(text: URL(fileURLWithPath: filename).lastPathComponent, symbolName: symbolName)
                if let onSelectScreenshot, !filename.hasPrefix("attachments/") {
                    Button {
                        onSelectScreenshot(filename)
                    } label: {
                        tag
                    }
                    .buttonStyle(K9TagButtonStyle())
                    .help(String(localized: "Open Screenshot"))
                } else {
                    tag
                        .help(String(localized: "This file is no longer on this Mac."))
                }
            }
        }
    }
}

struct AskK9AgentButton: View {
    let store: K9Store
    let task: TaskRecord

    var body: some View {
        Button {
            store.openInWorkbench(task)
        } label: {
            K9ActionButtonLabel(title: String(localized: "Ask K9 Agent"), symbolName: "sparkles")
        }
        .buttonStyle(.k9Filled)
        .fixedSize(horizontal: true, vertical: false)
        .help(String(localized: "Open a new K9 Agent conversation with this task attached"))
    }
}

struct FollowupConversationPane: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    var workbenchSessionId: String? = nil
    var onOpenScreenshotFilename: ((String) -> Void)?

    @State private var composerController = K9RichComposerController()
    @State private var scrollToBottomTrigger = 0
    @State private var gutter = K9Layout.pageGutter(for: .infinity)

    private var isOnTaskPage: Bool {
        workbenchSessionId == nil
    }

    private var messages: [FollowupMessage] {
        store.followupMessages(for: task)
    }

    private var isSending: Bool {
        store.sendingFollowupTaskId == task.id
    }

    private var draftTextBinding: Binding<String> {
        Binding<String>(
            get: { store.followupDraftTexts[task.id] ?? "" },
            set: { newValue in
                if newValue.isEmpty {
                    store.followupDraftTexts.removeValue(forKey: task.id)
                    store.restoredFollowupDrafts.removeValue(forKey: task.id)
                } else {
                    store.followupDraftTexts[task.id] = newValue
                }
            }
        )
    }

    private var draftAttachmentsBinding: Binding<[K9ComposerAttachment]> {
        Binding<[K9ComposerAttachment]>(
            get: { store.followupDraftAttachments[task.id] ?? [] },
            set: { newValue in
                if newValue.isEmpty {
                    store.followupDraftAttachments.removeValue(forKey: task.id)
                } else {
                    store.followupDraftAttachments[task.id] = newValue
                }
            }
        )
    }

    private var engineBinding: Binding<String?> {
        Binding<String?>(
            get: {
                guard let value = store.followupDraftEngine[task.id], !value.isEmpty else { return nil }
                return value
            },
            set: { newValue in
                if let newValue, !newValue.isEmpty {
                    store.followupDraftEngine[task.id] = newValue
                } else {
                    store.followupDraftEngine.removeValue(forKey: task.id)
                }
            }
        )
    }

    private var openInRexBinding: Binding<Bool> {
        Binding<Bool>(
            get: { store.followupDraftOpenInRex[task.id] ?? false },
            set: { store.followupDraftOpenInRex[task.id] = $0 }
        )
    }

    private var availableEngines: [String] {
        let configured = store.availableEngines
        return configured.isEmpty ? ["agy", "claude", "codex"] : configured
    }

    private var trimmedLiveActivity: String? {
        guard let raw = task.liveActivity?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private var trimmedProgressStep: String? {
        guard let raw = task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    private var needsPermissionOrInput: Bool {
        if task.status == .awaitingInput {
            return true
        }
        guard task.isRunningInRex || !store.openRuns(for: task.id).isEmpty,
              let activity = trimmedLiveActivity
        else {
            return false
        }
        let lower = activity.lowercased()
        if lower.contains("requires permission")
            || lower.contains("permission required")
            || lower.contains("waiting for input")
            || lower.contains("waiting for approval")
            || lower.contains("trust this folder")
        {
            return true
        }
        return lower.contains("allow ") && (lower.contains(" to read") || lower.contains(" to edit") || lower.contains(" to execute"))
    }

    private var refreshKey: String {
        Self.conversationRefreshKey(store: store, task: task)
    }

    static func conversationRefreshKey(store: K9Store, task: TaskRecord) -> String {
        [
            task.id,
            task.status.rawValue,
            String(task.followupMessages.count),
            String(store.openRuns(for: task.id).count),
            task.updatedAt,
            store.connectionState.isConnected ? "online" : "offline"
        ].joined(separator: "|")
    }

    private var taskBaseRoots: [URL] {
        store.candidateFileRoots(taskId: task.id, projectId: task.projectId)
    }

    var body: some View {
        let messages = self.messages
        let baseRoots = taskBaseRoots
        VStack(spacing: 0) {
            if !messages.isEmpty {
                if let loadError = store.conversationLoadErrors[task.id] {
                    inColumn(loadErrorCallout(loadError))
                        .padding(.top, 12)
                }
                FollowupThreadListView(
                    store: store,
                    taskId: task.id,
                    messages: messages,
                    liveActivity: task.liveActivity,
                    progressStep: task.progressStep,
                    gutter: gutter,
                    scrollToBottomTrigger: scrollToBottomTrigger,
                    onSelectScreenshot: onOpenScreenshotFilename,
                    onRetryFailed: { turn in
                        retryFailedTurn(turn)
                    },
                    onEditFailedDraft: { turn in
                        restoreFailedTurnToDraft(turn)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                noMessagesView
            }

            if needsPermissionOrInput {
                inColumn(permissionCallout)
                    .padding(.bottom, 8)
            } else if task.isRunningInRex || task.canOpenInRex || (task.isFeatureEval && task.status != .archived) {
                inColumn(quickStatusActionBar)
                    .padding(.bottom, 8)
            }

            if task.runNeedsApproval {
                inColumn(runApprovalNotice)
                    .padding(.vertical, 12)
            } else if task.status != .archived {
                inColumn(composer)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            K9Layout.pageGutter(for: proxy.size.width)
        } action: { newGutter in
            gutter = newGutter
        }
        .environment(\.openURL, OpenURLAction { url in
            store.openAgentURL(url, baseRoots: baseRoots) ? .handled : .systemAction
        })
        .environment(\.k9MarkdownLinkContext, K9MarkdownLinkContext(
            baseRoots: baseRoots,
            onOpenFileInK9: { store.openFileInK9($0) },
            onNotice: { store.noticeMessage = $0 }
        ))
        .task(id: refreshKey) {
            await store.fetchTaskConversation(for: task.id)
        }
        .task(id: store.followupComposerFocusRequestTaskId) {
            guard store.followupComposerFocusRequestTaskId == task.id else { return }
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            composerController.focus()
            store.followupComposerFocusRequestTaskId = nil
        }
    }

    private func inColumn(_ content: some View) -> some View {
        content
            .frame(maxWidth: K9Layout.readingWidth)
            .padding(.horizontal, gutter)
            .frame(maxWidth: .infinity)
    }

    private var composer: some View {
        K9RichChatComposer(
            text: draftTextBinding,
            attachments: draftAttachmentsBinding,
            isRunning: task.isRunningInRex,
            isSending: isSending,
            disabledReason: store.offlineReason,
            selectedEngine: engineBinding,
            availableEngines: availableEngines,
            defaultEngine: store.defaultEngine(for: task),
            openInRex: openInRexBinding,
            controller: composerController,
            onSubmit: {
                sendFromInspector()
            },
            onStop: {
                Task { await store.killTask(task.id) }
            }
        )
    }

    @ViewBuilder
    private var noMessagesView: some View {
        if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "ellipsis.bubble",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "The conversation with this task's agent shows up here once the K9 server is running.")
            )
        } else if store.connectionState.isConnected, let loadError = store.conversationLoadErrors[task.id] {
            inColumn(loadErrorCallout(loadError))
                .padding(.top, 12)
                .frame(maxHeight: .infinity, alignment: .top)
        } else if store.connectionState.isConnected, store.taskConversationByTaskId[task.id] != nil {
            emptyState
        } else {
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func loadErrorCallout(_ message: String) -> some View {
        K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: message) {
            Button {
                Task { await store.fetchTaskConversation(for: task.id) }
            } label: {
                K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
            }
            .buttonStyle(.k9Filled)
            .k9Disabled(store.offlineReason)
        }
    }

    private var emptyState: some View {
        let isEvalDiscussion = task.isFeatureEval && task.evalStageEnum != .implementing
        let message = isEvalDiscussion
            ? String(localized: "Discuss scope, trade-offs, or questions with the Agent to refine this evaluation before approving or rejecting.")
            : String(localized: "Ask the Agent a question or request a change. It keeps working in this task's worktree.")
        return K9EmptyState(
            symbolName: isEvalDiscussion ? "lightbulb.max" : "ellipsis.bubble",
            title: isEvalDiscussion ? String(localized: "Discuss This Evaluation") : String(localized: "No Follow-ups Yet"),
            message: task.runNeedsApproval ? "" : message
        )
    }

    private var runApprovalNotice: some View {
        K9Callout(
            hue: .amber,
            symbolName: "exclamationmark.triangle.fill",
            title: String(localized: "Follow-ups start after you approve this PR"),
            message: String(localized: "Coding agents don't run on this commit until you approve it. The K9 Agent can read the PR and answer questions now.")
        ) {
            AskK9AgentButton(store: store, task: task)
        }
    }

    private var permissionCallout: some View {
        let offersLiveRex = task.canOpenInRex && !(isOnTaskPage && task.status == .awaitingInput)
        let offersStop = !isOnTaskPage || !task.isRunningInRex
        return K9Callout(
            hue: .amber,
            symbolName: "exclamationmark.triangle.fill",
            title: String(localized: "Permission or Input Required"),
            message: trimmedLiveActivity
                ?? String(localized: "The agent paused in Rex and waits for your permission or an answer."),
            content: {
                if task.canOpenInRex || offersStop {
                    K9FlowLayout(spacing: offersStop ? 8 : 0, lineSpacing: 6) {
                        if offersStop {
                            stopRunButton
                                .buttonStyle(.k9Filled)
                        }
                        if task.canOpenInRex {
                            openInRexButton
                        }
                        if offersLiveRex {
                            Button {
                                if isOnTaskPage {
                                    store.inspectorTab = .liveRex
                                } else {
                                    Task { await store.openTaskInLiveRex(task) }
                                }
                            } label: {
                                K9ActionButtonLabel(title: String(localized: "Open in Live Rex"), symbolName: "terminal")
                            }
                        }
                    }
                    .buttonStyle(K9QuietButtonStyle())
                    .padding(.leading, offersStop ? 0 : -K9QuietButtonStyle.inset)
                }
            }
        )
    }

    private var openInRexButton: some View {
        Button {
            store.openInRex(for: task)
        } label: {
            K9ActionButtonLabel(title: String(localized: "Open in Rex.app"), symbolName: "arrow.up.forward.app")
        }
        .k9Disabled(store.offlineReason)
    }

    private var stopRunButton: some View {
        let isStopping = store.isPerforming(.killTask, on: task.id)
        return Button(role: .destructive) {
            Task { await store.killTask(task.id) }
        } label: {
            K9ActionButtonLabel(
                title: String(localized: "Stop Run"),
                symbolName: "stop.fill",
                isLoading: isStopping
            )
        }
        .k9Disabled(store.offlineReason, when: store.isPerformingAction)
    }

    private var quickStatusActionBar: some View {
        let isWorking = task.isRunningInRex || task.status == .triaging
        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
            Group {
                if isWorking {
                    K9Spinner()
                } else if task.status == .queued {
                    quickStatusIcon("clock")
                } else if task.canOpenInRex {
                    quickStatusIcon("terminal")
                } else if task.isFeatureEval {
                    quickStatusIcon("lightbulb.max")
                }
            }
            .k9IconSlot(14, height: 14)
            if let label = quickStatusLabel(isWorking: isWorking) {
                Text(label)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(isWorking || task.status == .queued ? .tail : .middle)
            }
        } trailing: {
            HStack(alignment: .center, spacing: 4) {
                if task.canOpenInRex {
                    openInRexButton
                        .buttonStyle(K9QuietButtonStyle())
                        .fixedSize(horizontal: true, vertical: false)
                }

                if task.isRunningInRex, !isOnTaskPage {
                    stopRunButton
                        .buttonStyle(.k9Filled)
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.trailing, task.isRunningInRex && !isOnTaskPage ? 0 : -K9QuietButtonStyle.inset)
        }
        .frame(minHeight: 30)
        .animation(nil, value: task.status)
    }

    private func quickStatusIcon(_ symbolName: String) -> some View {
        Image(systemName: symbolName)
            .font(.k9Icon(K9IconSize.compact, weight: .medium))
            .foregroundStyle(K9TextColor.secondary)
            .accessibilityHidden(true)
    }

    private func quickStatusLabel(isWorking: Bool) -> String? {
        if isWorking || task.status == .queued {
            return trimmedLiveActivity
                ?? trimmedProgressStep
                ?? (isWorking ? String(localized: "Running in Rex…") : String(localized: "Queued"))
        }
        if task.canOpenInRex {
            return task.rexDisplayTabLabel
        }
        return task.isFeatureEval ? String(localized: "This evaluation only reads code") : nil
    }

    private func sendFromInspector() {
        guard !isSending, store.connectionState.isConnected else { return }
        let message = (store.followupDraftTexts[task.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let currentAttachments = store.followupDraftAttachments[task.id] ?? []
        guard !currentAttachments.contains(where: \.isPreparing) else { return }
        let readyAttachments = currentAttachments.filter(\.isReady)
        let screenshotReferences = readyAttachments.compactMap(\.screenshotReference)
        let readyPaths = readyAttachments.filter { $0.screenshotReference == nil }.map(\.url.path)
        guard !message.isEmpty || !readyAttachments.isEmpty else { return }
        let selectedEngine = store.followupDraftEngine[task.id]
        let shouldOpenRex = store.followupDraftOpenInRex[task.id] ?? false
        let isTyped = store.isTypedFollowup(message, for: task.id)

        Task {
            let ok = await store.followupTask(
                task,
                message: message,
                screenshots: screenshotReferences,
                attachments: readyPaths,
                openInRex: shouldOpenRex,
                engine: selectedEngine,
                workbenchSessionId: workbenchSessionId,
                typed: isTyped
            )
            if ok {
                store.clearFollowupDraft(for: task.id)
                scrollToBottomTrigger += 1
            }
        }
    }

    private func retryFailedTurn(_ turn: FollowupFailedTurn) {
        guard !isSending, store.connectionState.isConnected else { return }
        let userAttachments = turn.rawAttachments.filter { $0.hasPrefix("attachments/") }
        let screenshots = turn.rawAttachments.filter { !$0.hasPrefix("attachments/") }
        let engine = store.followupDraftEngine[task.id] ?? turn.engine
        let shouldOpenRex = store.followupDraftOpenInRex[task.id] ?? false

        Task {
            let ok = await store.followupTask(
                task,
                message: turn.text,
                screenshots: screenshots,
                attachments: userAttachments,
                openInRex: shouldOpenRex,
                engine: engine,
                workbenchSessionId: workbenchSessionId
            )
            if ok {
                scrollToBottomTrigger += 1
            }
        }
    }

    private func restoreFailedTurnToDraft(_ turn: FollowupFailedTurn) {
        store.followupDraftTexts[task.id] = turn.text
        store.restoredFollowupDrafts[task.id] = turn.text
        if let engine = turn.engine, !engine.isEmpty {
            store.followupDraftEngine[task.id] = engine
        }
        let taskId = task.id
        let resolvedURLs: [(url: URL, filename: String, reference: String?)] = turn.rawAttachments.compactMap { raw in
            guard let url = store.resolveFollowupAttachmentURL(taskId: taskId, attachment: raw) else {
                return nil
            }
            let reference = raw.hasPrefix("attachments/") ? nil : raw
            return (url, URL(fileURLWithPath: raw).lastPathComponent, reference)
        }
        if resolvedURLs.isEmpty {
            store.followupDraftAttachments.removeValue(forKey: taskId)
            composerController.focus()
            return
        }
        Task {
            var restored: [K9ComposerAttachment] = []
            for item in resolvedURLs {
                var attachment = await K9ComposerAttachment.fromExistingFile(url: item.url, filename: item.filename)
                attachment.screenshotReference = item.reference
                restored.append(attachment)
            }
            store.followupDraftAttachments[taskId] = restored
            composerController.focus()
        }
    }
}
