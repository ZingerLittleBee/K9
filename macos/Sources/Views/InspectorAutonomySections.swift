import AppKit
import SwiftUI

struct InspectorAutonomyMenu: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    private var effectiveLevel: AutonomyLevel {
        task.autonomyLevelEnum ?? store.autonomyConfig.defaultLevel
    }

    private var buttonTitle: String {
        if let explicit = task.autonomyLevelEnum {
            return explicit.displayLabel
        }
        return String(localized: "Global (\(store.autonomyConfig.defaultLevel.displayLabel))")
    }

    var body: some View {
        Menu {
            Section(String(localized: "Task Autonomy Level")) {
                Button {
                    Task { await store.setTaskAutonomy(task, level: nil) }
                } label: {
                    if task.autonomyLevelEnum == nil {
                        Label(
                            String(localized: "Follow Global (\(store.autonomyConfig.defaultLevel.displayLabel))"),
                            systemImage: "checkmark"
                        )
                    } else {
                        Text(String(localized: "Follow Global (\(store.autonomyConfig.defaultLevel.displayLabel))"))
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
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: effectiveLevel.symbolName)
                    .font(.system(size: 10, weight: .semibold))
                Text(buttonTitle)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(effectiveLevel.tone.textColor)
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .fixedSize()
        .disabled(store.isPerformingAction || !store.connectionState.isConnected)
        .help(String(localized: "Override autonomy policy for this task"))
    }
}

struct NonVisualVerificationCardView: View {
    let reason: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            K9SheetHeaderIcon(
                symbolName: "checkmark.seal.fill",
                color: K9Hue.green.symbolColor,
                size: 30
            )
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Text(String(localized: "Non-Visual Change"))
                        .font(.system(size: 12.5, weight: .bold))
                    K9MetaTag(
                        text: String(localized: "Screenshots Skipped"),
                        symbolName: "eye.slash"
                    )
                }
                Text(
                    reason
                        ?? String(localized: "This change has no observable UI diff. Verified through non-visual build and runtime checks instead of Simulator screenshots.")
                )
                .font(.system(size: 11.5))
                .foregroundStyle(K9TextColor.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.75)
        )
    }
}

struct ExistingFixBannerView: View {
    let fixRef: String
    let baseBranch: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            K9SheetHeaderIcon(
                symbolName: "checkmark.circle.fill",
                color: K9Hue.green.symbolColor,
                size: 30
            )
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Text(String(localized: "Existing Fix Detected on \(baseBranch)"))
                        .font(.system(size: 12.5, weight: .bold))
                    K9MetaTag(text: fixRef, symbolName: "number", monospaced: true, hue: .green)
                }
                Text(String(localized: "K9 found an existing fix reference that may already resolve this issue. Verify against this commit or PR before writing a duplicate fix."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemGreen).opacity(colorScheme == .dark ? 0.12 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemGreen).opacity(0.30), lineWidth: 0.75)
        )
    }
}

struct DecisionBriefingCardView: View {
    let briefing: DecisionBriefing
    let defaultExpanded: Bool
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var isExpanded: Bool
    @State private var showsFullChange = false
    @State private var changeIsTruncated = false
    @State private var showsFiles = false
    @State private var showsVerified = false
    @State private var showsFixes = false

    init(briefing: DecisionBriefing, defaultExpanded: Bool = true, reduceMotion: Bool = false) {
        self.briefing = briefing
        self.defaultExpanded = defaultExpanded
        self.reduceMotion = reduceMotion
        _isExpanded = State(initialValue: defaultExpanded)
    }

    var body: some View {
        K9CollapsibleSectionCard(
            title: String(localized: "Decision Briefing"),
            symbolName: "doc.plaintext",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                isExpanded.toggle()
            }
        ) {
            HStack(alignment: .center, spacing: 6) {
                if let risk = briefing.riskLevel, !risk.isEmpty {
                    K9StatusBadge(
                        text: localizedRiskLabel(risk),
                        tone: briefing.riskTone
                    )
                }
                if !briefing.recommendedAction.isEmpty {
                    K9MetaTag(
                        text: briefing.recommendedAction,
                        symbolName: "arrow.right.circle",
                        hue: .blue
                    )
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                if !briefing.hasAnalysis {
                    notAnalyzedNote
                }

                Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 14) {
                    if !briefing.why.isEmpty {
                        briefRow(String(localized: "Why")) {
                            paragraph(briefing.why)
                        }
                    }
                    if !briefing.whatChanged.isEmpty {
                        briefRow(String(localized: "What Changed")) {
                            changeParagraph
                        }
                    }
                    if !briefing.scope.isEmpty || !briefing.files.isEmpty {
                        briefRow(String(localized: "Blast Radius")) {
                            scopeContent
                        }
                    }
                    if !briefing.tradeoffs.isEmpty {
                        briefRow(String(localized: "Tradeoffs")) {
                            bulletList(briefing.tradeoffs, hue: .purple)
                        }
                    }
                    if !briefing.gaps.isEmpty {
                        briefRow(String(localized: "Blind Spots")) {
                            bulletList(briefing.gaps, hue: .amber)
                        }
                    }
                    if !briefing.signals.isEmpty || !briefing.verified.isEmpty {
                        briefRow(String(localized: "Verification Verdict")) {
                            verificationContent
                        }
                    }
                    if !briefing.agentFixes.isEmpty {
                        briefRow(String(localized: "K9 Fixes")) {
                            VStack(alignment: .leading, spacing: 8) {
                                disclosure(
                                    String(localized: "\(briefing.agentFixes.count) fixes"),
                                    isOpen: $showsFixes
                                )
                                if showsFixes {
                                    bulletList(briefing.agentFixes, hue: nil)
                                        .transition(.opacity)
                                }
                            }
                        }
                    }
                }

                if !briefing.attention.isEmpty {
                    attentionBox
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var notAnalyzedNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "hourglass")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(K9TextColor.tertiary)
            Text(String(localized: "Not analyzed yet. Once the first run finishes, this explains why the change exists, what it changes and what it touches."))
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var changeParagraph: some View {
        VStack(alignment: .leading, spacing: 4) {
            paragraph(briefing.whatChanged)
                .lineLimit(showsFullChange ? nil : 3)
                .background(
                    GeometryReader { clamped in
                        paragraph(briefing.whatChanged)
                            .frame(width: clamped.size.width, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .background(
                                GeometryReader { full in
                                    Color.clear.preference(
                                        key: BriefTruncationKey.self,
                                        value: full.size.height > clamped.size.height + 1
                                    )
                                }
                            )
                    }
                )
                .onPreferenceChange(BriefTruncationKey.self) { truncated in
                    if !showsFullChange {
                        changeIsTruncated = truncated
                    }
                }
            if changeIsTruncated || showsFullChange {
                Button(showsFullChange ? String(localized: "Show less") : String(localized: "Show all")) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsFullChange.toggle()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(K9Hue.blue.textColor)
            }
        }
    }

    private var scopeContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !briefing.scope.isEmpty {
                Text(briefing.scope)
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !briefing.files.isEmpty {
                disclosure(
                    String(localized: "Changed Files (\(String(briefing.files.count)))"),
                    isOpen: $showsFiles
                )
                if showsFiles {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(briefing.files, id: \.self) { path in
                            fileRow(path)
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private var verificationContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !briefing.signals.isEmpty {
                K9FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(briefing.signals.enumerated()), id: \.offset) { _, signal in
                        K9StatusBadge(
                            text: signal.label,
                            tone: tone(for: signal.tone),
                            symbolName: symbol(for: signal.tone)
                        )
                        .help(signal.detail ?? "")
                    }
                }
            }
            if !briefing.verified.isEmpty {
                disclosure(
                    String(localized: "\(String(briefing.verified.count)) verified"),
                    isOpen: $showsVerified
                )
                if showsVerified {
                    bulletList(briefing.verified, hue: .green)
                        .transition(.opacity)
                }
            }
        }
    }

    private var attentionBox: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(K9Hue.amber.symbolColor)
                Text(String(localized: "Needs Attention"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            bulletList(briefing.attention, hue: .amber)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(colorScheme == .dark ? 0.11 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.26), lineWidth: 0.5)
        )
    }

    private func briefRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .fixedSize()
                .padding(.top, 2)
                .gridColumnAlignment(.leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .lineSpacing(3.5)
            .foregroundStyle(.primary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func bulletList(_ items: [String], hue: K9Hue?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(hue?.symbolColor ?? K9TextColor.tertiary)
                        .frame(width: 5, height: 5)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    Text(item)
                        .font(.system(size: 12.5))
                        .lineSpacing(3)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func disclosure(_ title: String, isOpen: Binding<Bool>) -> some View {
        Button {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                isOpen.wrappedValue.toggle()
            }
        } label: {
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
                    .frame(width: 10, height: 12, alignment: .center)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(K9TextColor.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func fileRow(_ path: String) -> some View {
        let url = URL(fileURLWithPath: path)
        let directory = url.deletingLastPathComponent().relativePath
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "doc.text")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
            Text(url.lastPathComponent)
                .font(K9Type.code)
                .foregroundStyle(.primary)
                .lineLimit(1)
            if !directory.isEmpty, directory != "." {
                Text(directory)
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .help(path)
    }

    private func tone(for tone: DecisionBriefSignal.Tone) -> K9StatusTone {
        switch tone {
        case .pass: return .green
        case .fail: return .red
        case .pending: return .amber
        case .info: return .gray
        }
    }

    private func symbol(for tone: DecisionBriefSignal.Tone) -> String {
        switch tone {
        case .pass: return "checkmark.circle.fill"
        case .fail: return "xmark.octagon.fill"
        case .pending: return "clock.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func localizedRiskLabel(_ risk: String) -> String {
        switch risk.lowercased() {
        case "high": return String(localized: "High Risk")
        case "medium": return String(localized: "Medium Risk")
        case "low": return String(localized: "Low Risk")
        default: return risk.capitalized
        }
    }
}

private struct BriefTruncationKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

struct StackedPRCardView: View {
    @Bindable var store: K9Store
    let task: TaskRecord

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
        K9CollapsibleSectionCard(
            title: String(localized: "Stacked PR"),
            symbolName: "square.stack.3d.up",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            K9FlowLayout(spacing: 6, lineSpacing: 4) {
                if let pos = task.stackPositionLabel {
                    K9StatusBadge(text: pos, tone: .purple, symbolName: "square.stack.3d.up")
                }
                if let base = task.baseBranch, !base.isEmpty {
                    K9MetaTag(text: base, symbolName: "arrow.branch", monospaced: true)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "Base branch: \(task.effectiveBaseBranch)"))
                            .font(.system(size: 12, weight: .semibold))
                        if let parentTask {
                            HStack(spacing: 5) {
                                Text(String(localized: "Depends on"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(K9TextColor.secondary)
                                Button {
                                    store.jumpToTaskDetail(parentTask)
                                } label: {
                                    Text(parentTask.displayBadgeTag)
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(K9Hue.blue.textColor)
                                }
                                .buttonStyle(.plain)
                            }
                        } else {
                            Text(String(localized: "Cascade restack keeps child PRs rebased and preserves patch-id verdicts when diffs stay equivalent."))
                                .font(.system(size: 11.5))
                                .foregroundStyle(K9TextColor.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } trailing: {
                    K9FlowLayout(spacing: 8, lineSpacing: 6) {
                        Button {
                            Task { await store.restackStack(for: task) }
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Cascade Restack"),
                                symbolName: "arrow.triangle.2.circlepath",
                                iconSize: 11,
                                fontSize: 11.5,
                                weight: .semibold,
                                isLoading: isRestacking
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(isRestacking || isShipping || store.isPerformingAction || !store.connectionState.isConnected)

                        Menu {
                            ForEach(PRMergeMethod.allCases) { method in
                                Button {
                                    Task { await store.shipStack(for: task, method: method) }
                                } label: {
                                    Text(String(localized: "Ship Bottom-Up (\(method.title))"))
                                }
                            }
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Ship Stack"),
                                symbolName: "shippingbox.fill",
                                iconSize: 11,
                                fontSize: 11.5,
                                weight: .semibold,
                                isLoading: isShipping
                            )
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(isRestacking || isShipping || store.isPerformingAction || !store.connectionState.isConnected)
                    }
                }
            }
            .padding(12)
        }
    }
}

struct ReviewThreadsCardView: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.inspector.reviewThreadsExpanded") private var isExpanded = true
    @State private var replyDraftByThreadId: [String: String] = [:]

    private var unresolvedThreads: [ReviewThreadItem] {
        task.reviewThreads.filter { !$0.isResolved }
    }

    private var isTriaging: Bool {
        store.triagingThreadsTaskId == task.id
    }

    var body: some View {
        K9CollapsibleSectionCard(
            title: String(localized: "Review Threads"),
            symbolName: "text.bubble",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            K9FlowLayout(spacing: 6, lineSpacing: 5) {
                if let tier = task.blockerTierEnum {
                    K9StatusBadge(
                        text: tier.shortLabel,
                        tone: tier.tone,
                        symbolName: tier.symbolName
                    )
                }

                if unresolvedThreads.count > 0 {
                    K9MetaTag(
                        text: String(localized: "\(String(unresolvedThreads.count)) unresolved"),
                        hue: .amber
                    )
                }

                Button {
                    Task { await store.triageReviewThreads(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "AI Triage"),
                        symbolName: "sparkles",
                        iconSize: 10.5,
                        fontSize: 11,
                        weight: .semibold,
                        isLoading: isTriaging
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isTriaging || store.isPerformingAction || !store.connectionState.isConnected)
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if let tier = task.blockerTierEnum {
                    K9FlowLayout(spacing: 6, lineSpacing: 5) {
                        HStack(alignment: .center, spacing: 6) {
                            Image(systemName: tier.symbolName)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(tier.tone.symbolColor)
                            Text(tier.displayLabel)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        if let reviewDecision = task.reviewDecision, !reviewDecision.isEmpty {
                            K9MetaTag(text: reviewDecision, monospaced: true)
                        }
                        if task.rebaseAttempts > 0 {
                            K9MetaTag(
                                text: String(localized: "Rebases: \(String(task.rebaseAttempts))"),
                                monospaced: true
                            )
                        }
                    }
                }

                if unresolvedThreads.isEmpty {
                    Text(String(localized: "No unresolved review threads on this PR."))
                        .font(.system(size: 12))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(unresolvedThreads) { thread in
                            threadRow(thread)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private func threadRow(_ thread: ReviewThreadItem) -> some View {
        let isReplying = store.replyingThreadId == thread.id
        let replyBinding = Binding<String>(
            get: { replyDraftByThreadId[thread.id] ?? "" },
            set: { replyDraftByThreadId[thread.id] = $0 }
        )
        let trimmedReply = (replyDraftByThreadId[thread.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 7) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 6, verticalSpacing: 4) {
                K9FlowLayout(spacing: 6, lineSpacing: 4) {
                    Text("@\(thread.author)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    if thread.isBugbot {
                        K9StatusBadge(text: "Bugbot", tone: .amber, symbolName: "ant.fill")
                    } else if thread.isBot {
                        K9StatusBadge(text: "Bot", tone: .blue, symbolName: "cpu")
                    }
                    if let loc = thread.locationLabel {
                        K9MetaTag(text: loc, symbolName: "doc.text", monospaced: true)
                    }
                    if thread.isOutdated {
                        K9MetaTag(text: String(localized: "Outdated"))
                    }
                }
            } trailing: {
                if let urlStr = thread.url, let url = URL(string: urlStr) {
                    Link(destination: url) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(K9TextColor.secondary)
                    }
                    .help(String(localized: "Open thread on GitHub"))
                }
            }

            Text(thread.body)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            K9AdaptiveRow(alignment: .center, horizontalSpacing: 6, verticalSpacing: 6) {
                TextField(String(localized: "Reply to thread..."), text: replyBinding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .padding(.horizontal, 8)
                    .frame(minWidth: 140, maxWidth: .infinity)
                    .frame(height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(K9Surface.inputFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                    )
                    .disabled(isReplying || !store.connectionState.isConnected)
            } trailing: {
                K9FlowLayout(spacing: 6, lineSpacing: 6) {
                    Button {
                        sendReply(thread: thread, resolve: false)
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Reply"),
                            symbolName: "arrowshape.turn.up.left",
                            iconSize: 10,
                            fontSize: 11,
                            weight: .medium,
                            isLoading: isReplying
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(trimmedReply.isEmpty || isReplying || store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        sendReply(thread: thread, resolve: true)
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Reply & Resolve"),
                            symbolName: "checkmark.circle",
                            iconSize: 10,
                            fontSize: 11,
                            weight: .semibold,
                            isLoading: isReplying
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(trimmedReply.isEmpty || isReplying || store.isPerformingAction || !store.connectionState.isConnected)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func sendReply(thread: ReviewThreadItem, resolve: Bool) {
        let text = (replyDraftByThreadId[thread.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            let ok = await store.replyReviewThread(task: task, thread: thread, body: text, resolve: resolve)
            if ok {
                replyDraftByThreadId[thread.id] = ""
            }
        }
    }
}

struct QualityGatesCardView: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.inspector.qualityGatesExpanded") private var isExpanded = true
    @State private var isSlopExpanded = false
    @State private var isVerifierExpanded = false
    @State private var isInterrogateExpanded = false
    @State private var hoveredGateId: String?

    private var effectiveLevel: AutonomyLevel {
        task.autonomyLevelEnum ?? store.autonomyConfig.defaultLevel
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

    private enum GateRunState {
        case running
        case queued
    }

    private func gateRunState(_ kind: String) -> GateRunState? {
        let runs = store.openRuns(for: task.id).filter { $0.kind == kind }
        if runs.contains(where: \.isRunning) {
            return .running
        }
        return runs.isEmpty ? nil : .queued
    }

    private var hasOpenAuthoringRun: Bool {
        store.openRuns(for: task.id).contains { ["default", "followup", "threads"].contains($0.kind) }
    }

    private var isRequestingFix: Bool {
        store.sendingFollowupTaskId == task.id
    }

    private var isFixUnavailable: Bool {
        isRequestingFix
            || store.isPerformingAction
            || !store.connectionState.isConnected
            || !store.openRuns(for: task.id).isEmpty
            || task.status == .running
            || task.status == .awaitingInput
    }

    private func requestFix(_ request: String) {
        Task { await store.followupTask(task, message: request, screenshots: []) }
    }

    private func commentCleanupRequest(_ slop: CommentSlopReport) -> String {
        let limit = 40
        var lines = [
            String(localized: "Clean up the \(String(slop.totalFindings)) items flagged by the comment hygiene scan so it passes: remove the added comments, lint suppressions and TODO markers listed below without changing behavior. If removing a suppression needs a code fix, make that fix. Commit locally when done."),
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
            String(localized: "Fix the \(String(report.findings.count)) findings from the adversarial review below with the smallest change that resolves each, then commit locally. If a finding is wrong, say why instead of changing code."),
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

    private var headerSummaryBadge: (text: String, tone: K9StatusTone, symbol: String) {
        let slop = task.commentSlopReport
        let verdict = task.verifierVerdictEnum

        if let concern = task.qualityGateConcern {
            return (String(localized: "Needs Attention"), concern.tone, concern.symbolName)
        }
        let verifierPassed = verdict == .pass || verdict == .passNotes
        let commentsPassed = !store.autonomyConfig.commentGate || slop?.passed == true
        if commentsPassed && verifierPassed {
            return (String(localized: "All Passed"), .green, "checkmark.seal.fill")
        }
        return (String(localized: "Auto Gates"), .gray, "sparkles")
    }

    var body: some View {
        let summary = headerSummaryBadge
        return K9CollapsibleSectionCard(
            title: String(localized: "Quality Gates"),
            symbolName: "checkmark.shield",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            K9StatusBadge(
                text: summary.text,
                tone: summary.tone,
                symbolName: summary.symbol
            )
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if store.autonomyConfig.commentGate {
                    commentHygieneRow
                    Divider().padding(.leading, 38)
                }
                independentVerifyRow
                Divider().padding(.leading, 38)
                interrogateRow
            }
        }
    }

    private var commentHygieneRow: some View {
        let slop = task.commentSlopReport
        let hasExpandableFindings = slop != nil && !(slop?.findings.isEmpty ?? true)
        let iconColor: Color = {
            guard let slop else { return K9TextColor.secondary }
            if slop.passed { return K9Hue.green.symbolColor }
            return slop.mustKillCount > 0 ? K9Hue.red.symbolColor : K9Hue.amber.symbolColor
        }()

        return VStack(alignment: .leading, spacing: 0) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                Button {
                    if hasExpandableFindings {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            isSlopExpanded.toggle()
                        }
                    }
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "text.magnifyingglass")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(iconColor)
                            .frame(width: 18, height: 18, alignment: .center)

                        K9FlowLayout(spacing: 6, lineSpacing: 4) {
                            Text(String(localized: "Comment Hygiene"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if let slop {
                                if slop.passed {
                                    K9StatusBadge(
                                        text: String(localized: "Passed · \(String(slop.scannedFiles)) files"),
                                        tone: .green
                                    )
                                } else {
                                    K9StatusBadge(
                                        text: String(localized: "\(String(slop.totalFindings)) to clean"),
                                        tone: slop.mustKillCount > 0 ? .red : .amber
                                    )
                                }
                            } else {
                                K9MetaTag(text: String(localized: "Auto Scan"))
                            }

                            if hasExpandableFindings {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .rotationEffect(.degrees(isSlopExpanded ? 90 : 0))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } trailing: {
                HStack(spacing: 6) {
                    gateMicroButton(
                        id: "slop",
                        title: slop != nil ? String(localized: "Rescan") : String(localized: "Scan"),
                        symbolName: "arrow.clockwise",
                        isLoading: isScanningSlop,
                        disabled: isScanningSlop || store.isPerformingAction || !store.connectionState.isConnected
                    ) {
                        Task { await store.scanCommentSlop(task) }
                    }

                    if let slop, !slop.passed {
                        gateMicroButton(
                            id: "slop-fix",
                            title: String(localized: "Clean Up"),
                            symbolName: "wand.and.stars",
                            isLoading: isRequestingFix,
                            disabled: isFixUnavailable
                        ) {
                            requestFix(commentCleanupRequest(slop))
                        }
                        .help(String(localized: "Ask the agent to remove the flagged items in a follow-up run"))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 38)

            if isSlopExpanded, let slop, !slop.findings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(slop.findings) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .center, spacing: 6) {
                                K9StatusBadge(
                                    text: item.isMustKill ? String(localized: "Must Kill") : String(localized: "Warn"),
                                    tone: item.isMustKill ? .red : .amber
                                )
                                K9MetaTag(text: item.rule, monospaced: true)
                                Text("\(URL(fileURLWithPath: item.file).lastPathComponent):\(String(item.line))")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(K9TextColor.secondary)
                            }
                            Text(item.snippet)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(K9Surface.subtleFill(colorScheme))
                        )
                    }
                }
                .padding(.leading, 38)
                .padding(.trailing, 12)
                .padding(.bottom, 10)
            }
        }
    }

    private var independentVerifyRow: some View {
        let verdict = task.verifierVerdictEnum
        let summaryText = (task.verifierSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSummary = !summaryText.isEmpty
        let verifyRun = gateRunState("verify")
        let isAutoAfterQA = effectiveLevel != .manual && store.autonomyConfig.autoVerifyAfterQA && hasOpenAuthoringRun
        let iconColor: Color = {
            if verifyRun != nil {
                return K9Hue.blue.symbolColor
            }
            guard let verdict else {
                return isAutoAfterQA ? K9Hue.blue.symbolColor : K9TextColor.secondary
            }
            return verdict.tone.symbolColor
        }()

        return VStack(alignment: .leading, spacing: 0) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                Button {
                    if hasSummary {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            isVerifierExpanded.toggle()
                        }
                    }
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(iconColor)
                            .frame(width: 18, height: 18, alignment: .center)

                        K9FlowLayout(spacing: 6, lineSpacing: 4) {
                            Text(String(localized: "Independent Verify"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if let verifyRun {
                                K9StatusBadge(
                                    text: verifyRun == .running ? String(localized: "Verifying") : String(localized: "Queued"),
                                    tone: .blue
                                )
                            } else if let verdict {
                                if verdict == .fail {
                                    K9StatusBadge(text: String(localized: "Failed"), tone: .red)
                                } else if let engine = task.verifierEngine, !engine.isEmpty {
                                    K9StatusBadge(
                                        text: String(localized: "Passed · \(K9HarnessMark.displayTitle(for: engine))"),
                                        tone: verdict.tone
                                    )
                                } else {
                                    K9StatusBadge(text: String(localized: "Passed"), tone: verdict.tone)
                                }

                                if task.isVerdictRetainedViaPatchId {
                                    K9MetaTag(
                                        text: String(localized: "Patch-ID Retained"),
                                        symbolName: "link.badge.plus",
                                        hue: .green
                                    )
                                }
                            } else if isAutoAfterQA {
                                K9MetaTag(text: String(localized: "Auto after QA"), hue: .blue)
                            } else {
                                K9MetaTag(text: String(localized: "On Demand"))
                            }

                            if hasSummary {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .rotationEffect(.degrees(isVerifierExpanded ? 90 : 0))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } trailing: {
                HStack(spacing: 6) {
                    gateMicroButton(
                        id: "verify",
                        title: verdict != nil ? String(localized: "Re-verify") : String(localized: "Verify"),
                        symbolName: "checkmark.shield",
                        isLoading: isVerifying || verifyRun != nil,
                        disabled: isVerifying || verifyRun != nil || store.isPerformingAction || !store.connectionState.isConnected
                    ) {
                        Task { await store.runIndependentVerify(task) }
                    }

                    if verdict == .fail, hasSummary, verifyRun == nil {
                        gateMicroButton(
                            id: "verify-fix",
                            title: String(localized: "Fix"),
                            symbolName: "wand.and.stars",
                            isLoading: isRequestingFix,
                            disabled: isFixUnavailable
                        ) {
                            requestFix(verifierFixRequest(summaryText))
                        }
                        .help(String(localized: "Ask the agent to fix what the verifier reported in a follow-up run"))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 38)

            if (isVerifierExpanded || verdict == .fail), hasSummary {
                VStack(alignment: .leading, spacing: 5) {
                    if let patchId = task.verifiedPatchId, !patchId.isEmpty {
                        K9MetaTag(text: "patch \(String(patchId.prefix(8)))", monospaced: true)
                    }
                    Text(summaryText)
                        .font(.system(size: 11.5))
                        .lineSpacing(2)
                        .foregroundStyle(K9TextColor.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(K9Surface.subtleFill(colorScheme))
                )
                .padding(.leading, 38)
                .padding(.trailing, 12)
                .padding(.bottom, 10)
            }
        }
    }

    private var interrogateRow: some View {
        let report = task.interrogateReport
        let hasExpandable = report != nil && (!(report?.findings.isEmpty ?? true) || !(report?.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true))
        let interrogateRun = gateRunState("interrogate")
        let isAutoRiskGated = effectiveLevel != .manual
            && store.autonomyConfig.autoInterrogateHighRisk
            && isMediumOrHighRisk
            && (hasOpenAuthoringRun || gateRunState("verify") != nil)
        let iconColor: Color = {
            if interrogateRun != nil {
                return K9Hue.blue.symbolColor
            }
            if let report {
                return report.findings.isEmpty ? K9Hue.green.symbolColor : K9Hue.amber.symbolColor
            }
            return isAutoRiskGated ? K9Hue.blue.symbolColor : K9TextColor.secondary
        }()

        return VStack(alignment: .leading, spacing: 0) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                Button {
                    if hasExpandable {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            isInterrogateExpanded.toggle()
                        }
                    }
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "magnifyingglass.circle")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(iconColor)
                            .frame(width: 18, height: 18, alignment: .center)

                        K9FlowLayout(spacing: 6, lineSpacing: 4) {
                            Text(String(localized: "Interrogate"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if let interrogateRun {
                                K9StatusBadge(
                                    text: interrogateRun == .running ? String(localized: "Interrogating") : String(localized: "Queued"),
                                    tone: .blue
                                )
                            } else if let report {
                                if report.findings.isEmpty {
                                    K9StatusBadge(text: String(localized: "No Issues"), tone: .green)
                                } else {
                                    K9StatusBadge(
                                        text: String(localized: "\(String(report.findings.count)) findings"),
                                        tone: .amber
                                    )
                                }
                                if let engine = report.engine, !engine.isEmpty {
                                    K9HarnessMetaTag(name: engine)
                                }
                            } else if isAutoRiskGated {
                                K9MetaTag(text: String(localized: "Auto on Med/High"), hue: .blue)
                            } else if riskLevelNormalized == "low" {
                                K9MetaTag(text: String(localized: "Low Risk · On Demand"))
                            } else {
                                K9MetaTag(text: String(localized: "On Demand"))
                            }

                            if hasExpandable {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .rotationEffect(.degrees(isInterrogateExpanded ? 90 : 0))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } trailing: {
                HStack(spacing: 6) {
                    gateMicroButton(
                        id: "interrogate",
                        title: report != nil ? String(localized: "Re-audit") : String(localized: "Audit"),
                        symbolName: "magnifyingglass",
                        isLoading: isInterrogating || interrogateRun != nil,
                        disabled: isInterrogating || interrogateRun != nil || store.isPerformingAction || !store.connectionState.isConnected
                    ) {
                        Task { await store.runInterrogate(task) }
                    }

                    if let report, !report.findings.isEmpty, interrogateRun == nil {
                        gateMicroButton(
                            id: "interrogate-fix",
                            title: String(localized: "Fix"),
                            symbolName: "wand.and.stars",
                            isLoading: isRequestingFix,
                            disabled: isFixUnavailable
                        ) {
                            requestFix(interrogateFixRequest(report))
                        }
                        .help(String(localized: "Ask the agent to fix these findings in a follow-up run"))
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 38)

            if isInterrogateExpanded, let report, hasExpandable {
                VStack(alignment: .leading, spacing: 6) {
                    if !report.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(report.summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(K9TextColor.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(report.findings) { finding in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .center, spacing: 6) {
                                if let sev = finding.severity, !sev.isEmpty {
                                    K9StatusBadge(text: sev.uppercased(), tone: finding.severityTone)
                                }
                                Text(finding.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Spacer(minLength: 4)
                                if let file = finding.file, !file.isEmpty {
                                    let loc = finding.line.map { "\(URL(fileURLWithPath: file).lastPathComponent):\(String($0))" } ?? URL(fileURLWithPath: file).lastPathComponent
                                    K9MetaTag(text: loc, monospaced: true)
                                }
                            }
                            if !finding.command.isEmpty {
                                Text(finding.command)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .textSelection(.enabled)
                            }
                            if let rec = finding.recommendation, !rec.isEmpty {
                                Text(rec)
                                    .font(.system(size: 11))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(K9Surface.subtleFill(colorScheme))
                        )
                    }
                }
                .padding(.leading, 38)
                .padding(.trailing, 12)
                .padding(.bottom, 10)
            }
        }
    }

    private func gateMicroButton(
        id: String,
        title: String,
        symbolName: String,
        isLoading: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredGateId == id && !disabled
        return Button(action: action) {
            K9ActionButtonLabel(
                title: title,
                symbolName: symbolName,
                iconSize: 10,
                fontSize: 11,
                weight: .medium,
                isLoading: isLoading
            )
            .foregroundStyle(disabled ? K9TextColor.secondary.opacity(0.45) : (isHovered ? Color.primary : K9TextColor.secondary))
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isHovered ? K9Surface.strongBorder(colorScheme) : K9Surface.hairlineBorder(colorScheme),
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(disabled)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredGateId = hovering ? id : (hoveredGateId == id ? nil : hoveredGateId)
            }
        }
    }
}

struct DecisionTrailCardView: View {
    @Bindable var store: K9Store
    let taskId: String
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var isExpanded = false

    private var entries: [DecisionLogEntry] {
        store.decisionLogByTaskId[taskId] ?? []
    }

    private var isLoading: Bool {
        store.loadingDecisionLogTaskId == taskId
    }

    var body: some View {
        K9CollapsibleSectionCard(
            title: String(localized: "Decision Trail"),
            symbolName: "list.bullet.rectangle.portrait",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: {
                isExpanded.toggle()
                if isExpanded {
                    Task { await store.fetchDecisionLog(for: taskId) }
                }
            }
        ) {
            HStack(alignment: .center, spacing: 6) {
                if !entries.isEmpty {
                    Text(String(entries.count))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                }
                if isExpanded {
                    Button {
                        Task { await store.fetchDecisionLog(for: taskId) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Refresh"),
                            symbolName: "arrow.clockwise",
                            iconSize: 10,
                            fontSize: 10.5,
                            weight: .medium,
                            isLoading: isLoading
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(isLoading || !store.connectionState.isConnected)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                if isLoading && entries.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(String(localized: "Loading decisions.tsv..."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(K9TextColor.secondary)
                    }
                    .padding(12)
                } else if entries.isEmpty {
                    Text(String(localized: "No decision trail entries recorded for this task yet."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(K9TextColor.secondary)
                        .padding(12)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(entries.reversed()) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .center, spacing: 6) {
                                    Text(K9Formatter.formatShortTime(entry.ts))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(K9TextColor.tertiary)
                                    K9MetaTag(text: entry.phase, monospaced: true)
                                    Text(entry.decision)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if !entry.result.isEmpty {
                                        K9MetaTag(text: entry.result)
                                    }
                                }
                                if !entry.why.isEmpty {
                                    Text(entry.why)
                                        .font(.system(size: 11))
                                        .foregroundStyle(K9TextColor.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if !entry.evidence.isEmpty {
                                    Text(entry.evidence)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(K9TextColor.tertiary)
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(K9Surface.subtleFill(colorScheme))
                            )
                        }
                    }
                    .padding(12)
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
    let compact: Bool
    var maxContentWidth: CGFloat? = nil
    var scrollToBottomTrigger: Int = 0
    var onSelectScreenshot: ((String) -> Void)?
    var onRetryFailed: ((FollowupFailedTurn) -> Void)? = nil
    var onEditFailedDraft: ((FollowupFailedTurn) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isFollowing = true
    @State private var isAtBottom = true
    @State private var isUserScrolling = false
    @State private var isOverflowing = false
    @State private var bottomSettleRequest = 0

    private static let bottomAnchorId = "k9-followup-bottom-anchor"
    private static let bottomTolerance: CGFloat = 28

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
                    LazyVStack(alignment: .leading, spacing: compact ? 4 : 6) {
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            let turn = failedTurn(for: index)
                            FollowupMessageBubbleView(
                                store: store,
                                taskId: taskId,
                                message: message,
                                liveActivity: message.status == .running ? liveActivity : nil,
                                progressStep: message.status == .running ? progressStep : nil,
                                compact: compact,
                                failedTurn: turn,
                                onSelectScreenshot: onSelectScreenshot,
                                onRetryFailed: turn == nil ? nil : onRetryFailed,
                                onEditFailedDraft: turn == nil ? nil : onEditFailedDraft
                            )
                            .id(message.id)
                        }
                        Color.clear
                            .frame(height: compact ? 4 : 14)
                            .id(Self.bottomAnchorId)
                    }
                    .frame(maxWidth: maxContentWidth ?? .infinity, alignment: .leading)
                    .padding(.top, compact ? 4 : 14)
                    .padding(.horizontal, compact ? 2 : 20)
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
                    let scrolledUp = current.visibleMinY < previous.visibleMinY - 0.1
                    if isFollowing && (isUserScrolling || scrolledUp) {
                        isFollowing = false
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
                        scrollToBottom(proxy: proxy, animated: false)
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

                if showsJumpToBottom {
                    Button {
                        jumpToBottom(proxy: proxy, animated: !reduceMotion)
                    } label: {
                        HStack(alignment: .center, spacing: 5) {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 10, weight: .bold))
                            Text(String(localized: "Jump to bottom"))
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(
                            Capsule()
                                .fill(.regularMaterial)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                        )
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 8, x: 0, y: 3)
                    }
                    .buttonStyle(K9PressableStyle(pressedScale: 0.96))
                    .padding(.bottom, compact ? 8 : 12)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsJumpToBottom)
        }
    }

    private func jumpToBottom(proxy: ScrollViewProxy, animated: Bool) {
        isUserScrolling = false
        isFollowing = true
        isAtBottom = true
        scrollToBottom(proxy: proxy, animated: animated)
        Task {
            try? await Task.sleep(for: .milliseconds(animated ? 220 : 50))
            bottomSettleRequest &+= 1
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.18)) {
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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        K9HarnessIcon(name: engine, size: size * 0.56, fallbackSymbol: "sparkles")
            .symbolEffect(.pulse, options: .repeating, isActive: isActive && !reduceMotion)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(K9Surface.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

private struct FollowupScrollMetrics: Equatable {
    let visibleMinY: CGFloat
    let distanceFromBottom: CGFloat
    let isAtBottom: Bool
    let isOverflowing: Bool
}

private enum FollowupAuthor {
    case k9Agent
    case automation

    init?(source: String?) {
        switch source {
        case "k9_agent": self = .k9Agent
        case "autonomy", "system": self = .automation
        default: return nil
        }
    }
}

private struct FollowupAuthorLabel: View {
    let author: FollowupAuthor

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            switch author {
            case .k9Agent:
                WorkbenchAgentGlyph(size: 16)
                Text(String(localized: "K9 Agent"))
            case .automation:
                Image(systemName: "gearshape.2.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(K9Hue.blue.symbolColor)
                    .frame(width: 16, height: 16)
                    .background(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(K9Hue.blue.softFillColor)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(K9Hue.blue.symbolColor.opacity(colorScheme == .dark ? 0.32 : 0.22), lineWidth: 0.5)
                    )
                    .accessibilityHidden(true)
                Text(String(localized: "K9 Automation"))
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(K9TextColor.secondary)
        .lineLimit(1)
    }
}

struct FollowupRunKindLabel: View {
    let kind: String

    @Environment(\.colorScheme) private var colorScheme

    static func title(for kind: String) -> String {
        switch kind {
        case "adhoc": return String(localized: "Ad-hoc Task")
        case "default": return String(localized: "Task Run")
        case "implement": return String(localized: "Implementation")
        case "fix_ci": return String(localized: "CI Fix")
        case "resolve_conflicts": return String(localized: "Conflict Resolution")
        case "verify": return String(localized: "Independent Verification")
        case "interrogate": return String(localized: "Adversarial review")
        case "threads": return String(localized: "Review Threads")
        case "eval_test": return String(localized: "Evaluation Test")
        case "followup": return String(localized: "Follow-up")
        default: return kind
        }
    }

    static func symbolName(for kind: String) -> String {
        switch kind {
        case "adhoc": return "bolt.fill"
        case "default": return "play.fill"
        case "implement": return "hammer.fill"
        case "fix_ci": return "wrench.and.screwdriver.fill"
        case "resolve_conflicts": return "arrow.triangle.branch"
        case "verify": return "checkmark.seal.fill"
        case "interrogate": return "person.fill.questionmark"
        case "threads": return "text.bubble.fill"
        case "eval_test": return "flask.fill"
        case "followup": return "ellipsis.bubble.fill"
        default: return "circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Image(systemName: Self.symbolName(for: kind))
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(K9TextColor.tertiary)
                .accessibilityHidden(true)
            Text(Self.title(for: kind))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 6.5)
        .frame(height: 18)
        .background(
            Capsule()
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .fixedSize()
    }
}

struct FollowupMessageBubbleView: View {
    let store: K9Store
    let taskId: String
    let message: FollowupMessage
    let liveActivity: String?
    let progressStep: String?
    let compact: Bool
    var failedTurn: FollowupFailedTurn? = nil
    var onSelectScreenshot: ((String) -> Void)?
    var onRetryFailed: ((FollowupFailedTurn) -> Void)? = nil
    var onEditFailedDraft: ((FollowupFailedTurn) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false
    @State private var fullTextHeight: CGFloat = 0
    @State private var collapsedTextHeight: CGFloat = 0
    @State private var isHovered = false
    @State private var copiedFeedback = false
    @State private var lightboxItem: K9ImageLightboxItem?

    private static let collapsedLineLimit = 12

    private var isUser: Bool {
        message.role == .user
    }

    private var runKind: String? {
        guard message.runId != nil, let kind = message.runKind, !kind.isEmpty, kind != "followup" else { return nil }
        return kind
    }

    private var isLongContent: Bool {
        fullTextHeight > collapsedTextHeight + 1
    }

    private func userBodyText(lineLimit: Int?) -> some View {
        Text(message.content)
            .font(.system(size: compact ? 12 : 13))
            .lineSpacing(compact ? 2.5 : 3)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var hasCopyableContent: Bool {
        !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var showsCopyAction: Bool {
        (isHovered || copiedFeedback) && hasCopyableContent
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if isUser {
                Spacer(minLength: compact ? 48 : 96)
                K9MaxWidthContainer(maxWidth: compact ? 456 : 560, alignment: .trailing) {
                    userColumn
                }
            } else {
                assistantBubble
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        isHovered = hovering
                    }
                    .task(id: FollowupRunActivityView.loadKey(for: message)) {
                        await FollowupRunActivityView.load(store: store, taskId: taskId, message: message)
                    }
                Spacer(minLength: compact ? 12 : 28)
            }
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
                HStack(alignment: .center, spacing: 6) {
                    if let author {
                        FollowupAuthorLabel(author: author)
                    }
                    if let runKind {
                        FollowupRunKindLabel(kind: runKind)
                    }
                }
                .padding(.trailing, 4)
                .padding(.bottom, 1)
            }
            if !message.attachments.isEmpty {
                attachmentImageGrid(
                    filenames: message.attachments,
                    symbolName: "photo",
                    tint: Color.accentColor,
                    alignment: .trailing
                )
                .padding(.bottom, !message.content.isEmpty ? 4 : 0)
            }
            if !message.content.isEmpty {
                userBubble
            }
            userFooterRow
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
    }

    @ViewBuilder
    private var userStatusBadge: some View {
        switch message.status {
        case .queued:
            Label(String(localized: "Queued"), systemImage: "clock.fill")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(K9Hue.blue.textColor)
                .labelStyle(.titleAndIcon)
        case .running:
            Label(String(localized: "Sending"), systemImage: "arrow.up.circle")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .labelStyle(.titleAndIcon)
        case .failed:
            Label(String(localized: "Failed"), systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(K9Hue.red.textColor)
                .labelStyle(.titleAndIcon)
        case .cancelled:
            Label(String(localized: "Cancelled"), systemImage: "xmark.circle")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .labelStyle(.titleAndIcon)
        case .done, .none:
            EmptyView()
        }
    }

    private var userFooterRow: some View {
        let showsFooter = isHovered || copiedFeedback
        return HStack(alignment: .center, spacing: 8) {
            userStatusBadge
            HStack(alignment: .center, spacing: 8) {
                Text(K9Formatter.formatShortTime(message.createdAt))
                    .font(.system(size: compact ? 10.5 : 11))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                if hasCopyableContent {
                    K9MessageCopyButton(
                        text: message.content,
                        compact: compact,
                        helpText: String(localized: "Copy message"),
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
        .frame(height: compact ? 22 : 24)
    }

    private var userBubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            userBodyText(lineLimit: isExpanded ? nil : Self.collapsedLineLimit)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .background(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        userBodyText(lineLimit: nil)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { height in
                                fullTextHeight = height
                            }
                        userBodyText(lineLimit: Self.collapsedLineLimit)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { height in
                                collapsedTextHeight = height
                            }
                    }
                    .hidden()
                    .accessibilityHidden(true)
                }

            if isLongContent {
                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(alignment: .center, spacing: 4) {
                        Text(isExpanded ? String(localized: "Show less") : String(localized: "Show more"))
                        Image(systemName: "chevron.down")
                            .font(.system(size: compact ? 8.5 : 9, weight: .semibold))
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, compact ? 8 : 10)
        .background(
            RoundedRectangle(cornerRadius: compact ? 16 : 18, style: .continuous)
                .fill(K9Surface.userMessageBubbleFill(colorScheme))
        )
    }

    private var assistantBubble: some View {
        let isQueued = message.status == .queued
        let isRunning = message.status == .running
        let isFailed = message.status == .failed
        let runningFallback = (liveActivity?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? liveActivity : nil)
            ?? (progressStep?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? progressStep : nil)
            ?? String(localized: "Agent is inspecting and working in Rex...")
        let glyphSize: CGFloat = compact ? 20 : 26
        let engineTitle = message.engine.flatMap { $0.isEmpty ? nil : K9HarnessMark.displayTitle(for: $0) }
            ?? String(localized: "Agent")

        return HStack(alignment: .top, spacing: compact ? 8 : 11) {
            FollowupEngineGlyph(engine: message.engine, size: glyphSize, isActive: isRunning)
            VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text(engineTitle)
                        .font(.system(size: compact ? 11.5 : 12, weight: .semibold))
                    Text(K9Formatter.formatShortTime(message.createdAt))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                    if let runKind {
                        FollowupRunKindLabel(kind: runKind)
                    }
                    if isQueued {
                        Label(String(localized: "Queued"), systemImage: "clock.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(K9Hue.blue.textColor)
                            .labelStyle(.titleAndIcon)
                    }
                    if isFailed {
                        Label(String(localized: "Failed"), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(K9Hue.red.textColor)
                            .labelStyle(.titleAndIcon)
                    }
                    if message.status == .cancelled {
                        Label(String(localized: "Cancelled"), systemImage: "xmark.circle")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(K9TextColor.tertiary)
                            .labelStyle(.titleAndIcon)
                    }
                    if let sha = message.shortCommitSha {
                        Label(sha, systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(K9TextColor.tertiary)
                            .labelStyle(.titleAndIcon)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 4)
                }
                .frame(height: glyphSize)
                .padding(.bottom, compact ? -4 : -6)

                if isQueued {
                    Text(String(localized: "Queued. Will start automatically when the current run finishes."))
                        .font(.system(size: compact ? 11.5 : 12))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    FollowupRunActivityView(
                        store: store,
                        taskId: taskId,
                        message: message,
                        compact: compact,
                        runningFallback: runningFallback
                    )
                }

                if !isRunning && !isQueued || !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if message.status == .done {
                            Text(String(localized: "Finished. See the transcript."))
                                .font(.system(size: compact ? 11.5 : 12))
                                .foregroundStyle(K9TextColor.secondary)
                        }
                    } else if isFailed {
                        Text(message.content)
                            .font(.system(size: compact ? 11.5 : 12))
                            .lineSpacing(2.5)
                            .foregroundStyle(K9Hue.red.textColor)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        K9MarkdownBody(markdown: message.content)
                    }
                }

                if isFailed, let failedTurn, (onRetryFailed != nil || onEditFailedDraft != nil) {
                    HStack(alignment: .center, spacing: 6) {
                        if let onRetryFailed {
                            Button {
                                onRetryFailed(failedTurn)
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "Retry"),
                                    symbolName: "arrow.clockwise",
                                    iconSize: 10,
                                    fontSize: 11,
                                    weight: .semibold
                                )
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(store.sendingFollowupTaskId == taskId || !store.connectionState.isConnected)
                        }

                        if let onEditFailedDraft {
                            Button {
                                onEditFailedDraft(failedTurn)
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "Edit Draft"),
                                    symbolName: "pencil.line",
                                    iconSize: 10,
                                    fontSize: 11,
                                    weight: .medium
                                )
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.top, 2)
                }

                if !message.newScreenshots.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "New Screenshots"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                        attachmentImageGrid(
                            filenames: message.newScreenshots,
                            symbolName: "photo.badge.checkmark",
                            tint: K9Hue.green.symbolColor
                        )
                    }
                    .padding(.top, 2)
                }

                if hasCopyableContent && !isRunning && !isQueued {
                    HStack(alignment: .center, spacing: 6) {
                        K9MessageCopyButton(
                            text: message.content,
                            compact: compact,
                            helpText: String(localized: "Copy response"),
                            isCopied: $copiedFeedback
                        )
                        Spacer(minLength: 0)
                    }
                    .frame(height: compact ? 22 : 24)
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
        tint: Color,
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
                    height: compact ? 110 : 168,
                    maxWidth: compact ? 220 : 360
                ) { _ in
                    handleImageSelection(filename: single.filename, allURLs: allURLs, index: 0)
                }
            } else if resolved.count > 1 {
                let columns = [
                    GridItem(.adaptive(minimum: compact ? 110 : 156, maximum: compact ? 160 : 210), spacing: 8)
                ]
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(Array(resolved.enumerated()), id: \.offset) { idx, item in
                        let displayName = URL(fileURLWithPath: item.filename).lastPathComponent
                        K9LocalImageThumbnail(
                            url: item.url,
                            title: displayName,
                            height: compact ? 92 : 132,
                            maxWidth: compact ? 160 : 210
                        ) { _ in
                            handleImageSelection(filename: item.filename, allURLs: allURLs, index: idx)
                        }
                    }
                }
            }

            if !unresolved.isEmpty {
                screenshotPillStrip(filenames: unresolved, symbolName: symbolName, tint: tint)
            }
        }
    }

    private func handleImageSelection(filename: String, allURLs: [URL], index: Int) {
        if compact,
           !filename.hasPrefix("attachments/"),
           let onSelectScreenshot,
           store.artifacts(for: taskId).screenshots.index(matchingReference: filename) != nil
        {
            onSelectScreenshot(filename)
            return
        }
        lightboxItem = K9ImageLightboxItem(
            urls: allURLs,
            initialIndex: index,
            title: URL(fileURLWithPath: filename).lastPathComponent
        )
    }

    private func screenshotPillStrip(filenames: [String], symbolName: String, tint: Color) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(filenames, id: \.self) { filename in
                    let displayName = URL(fileURLWithPath: filename).lastPathComponent
                    Button {
                        onSelectScreenshot?(filename)
                    } label: {
                        HStack(alignment: .center, spacing: 4) {
                            Image(systemName: symbolName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(tint)
                            Text(displayName)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(K9Surface.cardFill(colorScheme))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(onSelectScreenshot == nil || filename.hasPrefix("attachments/"))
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
            K9ActionButtonLabel(
                title: String(localized: "Ask K9 Agent"),
                symbolName: "sparkles",
                iconSize: 11,
                fontSize: 11.5,
                weight: .semibold
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
        .help(String(localized: "Open a new K9 Agent conversation with this task attached"))
    }
}

struct FollowupConversationPane: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    var workbenchSessionId: String? = nil
    var maxContentWidth: CGFloat? = nil
    var onOpenScreenshotFilename: ((String) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var composerController = K9RichComposerController()
    @State private var scrollToBottomTrigger = 0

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
        let configured = store.snapshot?.availableEngines ?? []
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

    var body: some View {
        let messages = self.messages
        VStack(spacing: 0) {
            if !messages.isEmpty {
                FollowupThreadListView(
                    store: store,
                    taskId: task.id,
                    messages: messages,
                    liveActivity: task.liveActivity,
                    progressStep: task.progressStep,
                    compact: false,
                    maxContentWidth: maxContentWidth,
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
            } else if store.taskConversationByTaskId[task.id] == nil && store.connectionState.isConnected {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyState
            }

            if needsPermissionOrInput {
                permissionCalloutBanner
                    .frame(maxWidth: maxContentWidth ?? .infinity)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity)
            } else if task.isRunningInRex || task.canOpenInRex || (task.isFeatureEval && task.status != .archived) {
                quickStatusActionBar
                    .frame(maxWidth: maxContentWidth ?? .infinity)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity)
            }

            if task.runNeedsApproval {
                runApprovalNotice
                    .frame(maxWidth: maxContentWidth ?? .infinity)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
            } else if task.status != .archived {
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
                K9RichChatComposer(
                    text: draftTextBinding,
                    attachments: draftAttachmentsBinding,
                    isRunning: task.isRunningInRex,
                    isSending: isSending,
                    isDisabled: !store.connectionState.isConnected,
                    selectedEngine: engineBinding,
                    availableEngines: availableEngines,
                    defaultEngine: store.snapshot?.activeEngine,
                    openInRex: openInRexBinding,
                    controller: composerController,
                    onSubmit: {
                        sendFromInspector()
                    },
                    onStop: {
                        Task { await store.killTask(task.id) }
                    }
                )
                .frame(maxWidth: maxContentWidth ?? .infinity)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
        }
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

    private var emptyState: some View {
        let isEvalDiscussion = task.isFeatureEval && task.evalStageEnum != .implementing
        return VStack(spacing: 8) {
            Image(systemName: isEvalDiscussion ? "lightbulb.max" : "ellipsis.bubble")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(K9TextColor.tertiary)
            Text(isEvalDiscussion ? String(localized: "Discuss this Requirement") : String(localized: "No follow-up yet"))
                .font(K9Type.sectionTitle)
                .foregroundStyle(.primary)
            if !task.runNeedsApproval {
                Text(
                    isEvalDiscussion
                        ? String(localized: "Discuss scope, trade-offs, or questions with the Agent to refine this evaluation before approving or rejecting.")
                        : String(localized: "Ask the Agent a question or request a change. It keeps working in this task's worktree.")
                )
                .font(.system(size: 12))
                .foregroundStyle(K9TextColor.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var runApprovalNotice: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "Follow-ups start after you approve this PR"))
                    .font(K9Type.captionSemibold)
                    .foregroundStyle(.primary)
                Text(String(localized: "Coding agents don't run on this commit until you accept it. The K9 Agent can read the PR and answer questions now."))
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            AskK9AgentButton(store: store, task: task)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private var permissionCalloutBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(K9Hue.amber.symbolColor)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 5) {
                Text(String(localized: "Permission or Input Required"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.primary)
                Text(
                    trimmedLiveActivity
                        ?? String(localized: "The active Rex session is paused waiting for interactive permission or confirmation.")
                )
                .font(.system(size: 11.5))
                .foregroundStyle(K9TextColor.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .center, spacing: 7) {
                    if task.canOpenInRex {
                        Button {
                            store.openInRex(for: task)
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Open in Rex"),
                                symbolName: "arrow.up.right.square",
                                iconSize: 10.5,
                                fontSize: 11,
                                weight: .semibold
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(K9Hue.amber.solidFillColor)
                        .controlSize(.small)

                        Button {
                            if workbenchSessionId == nil {
                                store.inspectorTab = .liveRex
                            } else {
                                Task { await store.openTaskInLiveRex(task) }
                            }
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Live Rex"),
                                symbolName: "terminal",
                                iconSize: 10.5,
                                fontSize: 11,
                                weight: .medium
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button(role: .destructive) {
                        Task { await store.killTask(task.id) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Stop"),
                            symbolName: "stop.fill",
                            iconSize: 10,
                            fontSize: 11,
                            weight: .semibold
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 4)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(colorScheme == .dark ? 0.16 : 0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.35), lineWidth: 0.75)
        )
    }

    private var quickStatusActionBar: some View {
        let isActiveRun = task.isRunningInRex || task.status == .queued || task.status == .triaging
        return HStack(alignment: .center, spacing: 8) {
            if isActiveRun {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 12, height: 12)
                Text(
                    trimmedLiveActivity
                        ?? trimmedProgressStep
                        ?? (task.status == .queued ? String(localized: "Queued...") : String(localized: "Running in Rex..."))
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            } else if task.canOpenInRex {
                Image(systemName: "terminal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
                    .frame(width: 12, height: 12)
                Text(task.rexDisplayTabLabel)
                    .font(K9Type.microMono)
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else if task.isFeatureEval {
                Image(systemName: "lightbulb.max")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
                    .frame(width: 12, height: 12)
                Text(String(localized: "Lightweight read-only evaluation mode"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            if task.canOpenInRex {
                Button {
                    store.openInRex(for: task)
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Open in Rex"),
                        symbolName: "arrow.up.right.square",
                        iconSize: 10,
                        fontSize: 11,
                        weight: .medium
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            if task.isRunningInRex {
                Button(role: .destructive) {
                    Task { await store.killTask(task.id) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Stop"),
                        symbolName: "stop.fill",
                        iconSize: 9.5,
                        fontSize: 11,
                        weight: .semibold
                    )
                }
                .buttonStyle(.bordered)
                .tint(K9Hue.red.solidFillColor)
                .controlSize(.mini)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .animation(nil, value: task.status)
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

        Task {
            let ok = await store.followupTask(
                task,
                message: message,
                screenshots: screenshotReferences,
                attachments: readyPaths,
                openInRex: shouldOpenRex,
                engine: selectedEngine,
                workbenchSessionId: workbenchSessionId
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
