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
                    Text(String(localized: "Existing Fix Detected on Main"))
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
            HStack(alignment: .center, spacing: 6) {
                if let pos = task.stackPositionLabel {
                    K9StatusBadge(text: pos, tone: .purple, symbolName: "square.stack.3d.up")
                }
                if let base = task.baseBranch, !base.isEmpty {
                    K9MetaTag(text: base, symbolName: "arrow.branch", monospaced: true)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "Base branch: \(task.baseBranch ?? "main")"))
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

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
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
            HStack(alignment: .center, spacing: 6) {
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
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: tier.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(tier.tone.symbolColor)
                        Text(tier.displayLabel)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        if let reviewDecision = task.reviewDecision, !reviewDecision.isEmpty {
                            K9MetaTag(text: reviewDecision, monospaced: true)
                        }
                        if task.rebaseAttempts > 0 {
                            K9MetaTag(
                                text: String(localized: "Rebases: \(String(task.rebaseAttempts))"),
                                monospaced: true
                            )
                        }
                        Spacer(minLength: 4)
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
            HStack(alignment: .center, spacing: 6) {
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
                Spacer(minLength: 4)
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

            HStack(alignment: .center, spacing: 6) {
                TextField(String(localized: "Reply to thread..."), text: replyBinding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .padding(.horizontal, 8)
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
        if slop?.passed == true && verifierPassed {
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
                commentHygieneRow
                Divider().padding(.leading, 38)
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
            HStack(alignment: .center, spacing: 8) {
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

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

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
            HStack(alignment: .center, spacing: 8) {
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

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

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
            HStack(alignment: .center, spacing: 8) {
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

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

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

struct FollowupThreadListView: View {
    let store: K9Store
    let taskId: String
    let messages: [FollowupMessage]
    let liveActivity: String?
    let progressStep: String?
    let compact: Bool
    var onSelectScreenshot: ((String) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isNearBottom = true

    private var lastTranscriptRowCount: Int {
        guard let lastId = messages.last?.id else { return 0 }
        return store.followupTranscriptsByMessageId[lastId]?.rows.count ?? 0
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: compact ? 8 : 10) {
                    ForEach(messages) { message in
                        FollowupMessageBubbleView(
                            store: store,
                            taskId: taskId,
                            message: message,
                            liveActivity: message.status == .running ? liveActivity : nil,
                            progressStep: message.status == .running ? progressStep : nil,
                            compact: compact,
                            onSelectScreenshot: onSelectScreenshot
                        )
                        .id(message.id)
                    }
                }
                .padding(.vertical, compact ? 4 : 14)
                .padding(.horizontal, compact ? 2 : 20)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollGeometryChange(for: FollowupScrollPosition.self) { geometry in
                FollowupScrollPosition(
                    offset: geometry.contentOffset.y,
                    isNearBottom: geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 48
                )
            } action: { previous, current in
                if previous.offset != current.offset {
                    isNearBottom = current.isNearBottom
                }
            }
            .onChange(of: lastTranscriptRowCount) { _, _ in
                if isNearBottom, let lastId = messages.last?.id {
                    proxy.scrollTo(lastId, anchor: .bottom)
                }
            }
            .onAppear {
                if let lastId = messages.last?.id {
                    proxy.scrollTo(lastId, anchor: .bottom)
                }
            }
            .onChange(of: messages.last?.id) { _, newId in
                if let newId {
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo(newId, anchor: .bottom)
                    }
                }
            }
            .onChange(of: messages.last?.status) { _, _ in
                if let lastId = messages.last?.id {
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
            }
            .onChange(of: messages.last?.content) { _, _ in
                if let lastId = messages.last?.id {
                    proxy.scrollTo(lastId, anchor: .bottom)
                }
            }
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

private struct FollowupScrollPosition: Equatable {
    let offset: CGFloat
    let isNearBottom: Bool
}

struct FollowupMessageBubbleView: View {
    let store: K9Store
    let taskId: String
    let message: FollowupMessage
    let liveActivity: String?
    let progressStep: String?
    let compact: Bool
    var onSelectScreenshot: ((String) -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    private var isUser: Bool {
        message.role == .user
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if isUser {
                Spacer(minLength: compact ? 22 : 44)
                userBubble
                    .frame(maxWidth: compact ? nil : 640, alignment: .trailing)
            } else {
                assistantBubble
                    .task(id: FollowupRunActivityView.loadKey(for: message)) {
                        await FollowupRunActivityView.load(store: store, taskId: taskId, message: message)
                    }
                Spacer(minLength: compact ? 12 : 28)
            }
        }
    }

    private var userBubble: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !message.attachments.isEmpty {
                screenshotPillStrip(filenames: message.attachments, symbolName: "photo", tint: Color.accentColor)
            }

            if !message.content.isEmpty {
                Text(message.content)
                    .font(.system(size: compact ? 11.5 : 12))
                    .lineSpacing(2)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                Spacer(minLength: 0)
                Text(K9Formatter.formatShortTime(message.createdAt))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(colorScheme == .dark ? 0.36 : 0.24), lineWidth: 0.5)
        )
    }

    private var assistantBubble: some View {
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
                    if isFailed {
                        Label(String(localized: "Failed"), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(K9Hue.red.textColor)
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

                FollowupRunActivityView(
                    store: store,
                    taskId: taskId,
                    message: message,
                    compact: compact,
                    runningFallback: runningFallback
                )

                if !isRunning || !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if isFailed {
                        Text(message.content)
                            .font(.system(size: compact ? 11.5 : 12))
                            .lineSpacing(2.5)
                            .foregroundStyle(K9Hue.red.textColor)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !message.content.isEmpty {
                        K9MarkdownBody(markdown: message.content)
                    }
                }

                if !message.newScreenshots.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "New Screenshots"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                        screenshotPillStrip(
                            filenames: message.newScreenshots,
                            symbolName: "photo.badge.checkmark",
                            tint: K9Hue.green.symbolColor
                        )
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func screenshotPillStrip(filenames: [String], symbolName: String, tint: Color) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(filenames, id: \.self) { filename in
                    Button {
                        onSelectScreenshot?(filename)
                    } label: {
                        HStack(alignment: .center, spacing: 4) {
                            Image(systemName: symbolName)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(tint)
                            Text(filename)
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
                    .disabled(onSelectScreenshot == nil)
                }
            }
        }
    }
}

struct FollowupConversationPane: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    var onOpenScreenshotFilename: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var draftMessage: String = ""
    @State private var openInRex: Bool = false

    private var messages: [FollowupMessage] {
        store.followupMessages(for: task)
    }

    private var isSending: Bool {
        store.sendingFollowupTaskId == task.id
    }

    private var trimmedDraft: String {
        draftMessage.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSend: Bool {
        !trimmedDraft.isEmpty && !isSending && store.connectionState.isConnected && !task.isRunningInRex
    }

    var body: some View {
        VStack(spacing: 0) {
            if messages.isEmpty {
                emptyState
            } else {
                FollowupThreadListView(
                    store: store,
                    taskId: task.id,
                    messages: messages,
                    liveActivity: task.liveActivity,
                    progressStep: task.progressStep,
                    compact: false,
                    onSelectScreenshot: { filename in
                        onOpenScreenshotFilename(filename)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if task.status != .archived {
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
                composer
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
        }
        .task(id: task.id) {
            if store.followupHistoryByTaskId[task.id] == nil && store.connectionState.isConnected {
                await store.fetchFollowupHistory(for: task.id)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "ellipsis.bubble")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(K9TextColor.tertiary)
            Text(String(localized: "No follow-up yet"))
                .font(K9Type.sectionTitle)
                .foregroundStyle(.primary)
            Text(String(localized: "Ask the Agent a question or request a change. It keeps working in this task's worktree."))
                .font(.system(size: 12))
                .foregroundStyle(K9TextColor.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                TextField(
                    String(localized: "Ask the Agent a question or request a follow-up change..."),
                    text: $draftMessage
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(K9Surface.inputFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                )
                .disabled(isSending || task.isRunningInRex || !store.connectionState.isConnected)
                .onSubmit {
                    sendFromInspector()
                }

                Button {
                    sendFromInspector()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Send"),
                        symbolName: "paperplane.fill",
                        iconSize: 10.5,
                        fontSize: 11.5,
                        weight: .semibold,
                        isLoading: isSending
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!canSend)
            }

            if task.isRunningInRex {
                Text(String(localized: "Task is currently running in Rex. Wait for it to finish before sending a follow-up."))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(K9Hue.amber.textColor)
            }
        }
    }

    private func sendFromInspector() {
        guard canSend else { return }
        let message = trimmedDraft
        Task {
            let ok = await store.followupTask(
                task,
                message: message,
                screenshots: [],
                openInRex: openInRex
            )
            if ok {
                draftMessage = ""
            }
        }
    }
}
