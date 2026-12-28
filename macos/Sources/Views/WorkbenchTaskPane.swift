import SwiftUI

struct WorkbenchTaskPane: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    let siblings: [TaskRecord]
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var paneWidth: CGFloat = 420

    private var artifacts: TaskArtifacts {
        store.artifacts(for: task.id)
    }

    private var gutter: CGFloat {
        K9Layout.pageGutter(for: paneWidth)
    }

    private var availableViews: [WorkbenchTaskView] {
        WorkbenchTaskView.allCases.filter { view in
            view != .screenshots || !artifacts.screenshots.isEmpty || store.workbenchTaskView == .screenshots
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            tabs
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(K9Surface.listBackground(colorScheme))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width.rounded()
        } action: { width in
            paneWidth = width
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            K9IconButton(symbolName: "chevron.left", label: String(localized: "Back to Conversation"), size: .large) {
                store.closeWorkbenchTask()
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 6) {
                    Text(task.workbenchReferenceLabel)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    K9StatusBadge(
                        text: task.workbenchStatusText,
                        tone: task.workbenchStatusTone,
                        symbolName: task.workbenchStatusSymbolName,
                        style: .subtleDot
                    )
                    .fixedSize()
                }
                titleControl
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            primaryAction
            K9IconMenu(label: String(localized: "Task Actions")) {
                WorkbenchTaskMenuItems(store: store, task: task)
            }
            WorkbenchPanelToggle(store: store, isPanelVisible: true)
        }
        .padding(.horizontal, 12)
        .frame(height: WorkbenchPanelToggle.headerHeight)
    }

    @ViewBuilder
    private var titleControl: some View {
        let others = siblings.filter { $0.id != task.id }
        if others.isEmpty {
            titleText
        } else {
            Menu {
                ForEach(others) { other in
                    Button {
                        store.openWorkbenchTask(other.id)
                    } label: {
                        Text(verbatim: "\(other.workbenchReferenceLabel) · \(other.title)")
                    }
                }
            } label: {
                HStack(alignment: .center, spacing: 6) {
                    titleText
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(String(localized: "Switch to another task in this conversation."))
        }
    }

    private var titleText: some View {
        Text(task.title)
            .font(.k9(.body, weight: .semibold))
            .foregroundStyle(K9TextColor.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(task.title)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var primaryAction: some View {
        if store.workbenchTaskView == .chat || paneWidth < K9TextScale.shared.scaled(360) {
            EmptyView()
        } else if task.canOpenInRex, task.status != .archived {
            let isLive = task.isRunningInRex
            Button {
                store.openWorkbenchTaskTerminal(task)
            } label: {
                K9ActionButtonLabel(
                    title: isLive ? String(localized: "Open in Live Rex") : String(localized: "Open in Rex.app"),
                    symbolName: isLive ? "terminal" : "arrow.up.forward.app"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .k9Disabled(isLive ? nil : store.offlineReason)
        } else if let url = task.workbenchGitHubURL {
            Button {
                store.openURL(url)
            } label: {
                K9ActionButtonLabel(title: String(localized: "Open on GitHub"), symbolName: "arrow.up.right.square")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
    }

    private var tabs: some View {
        ViewThatFits(in: .horizontal) {
            K9SegmentedControl(
                options: availableViews.map(segment),
                selection: store.workbenchTaskView.rawValue
            ) { id in
                if let view = WorkbenchTaskView(rawValue: id) {
                    store.workbenchTaskView = view
                }
            }
            Picker(String(localized: "Task View"), selection: $store.workbenchTaskView) {
                ForEach(availableViews, id: \.self) { view in
                    Text(title(of: view)).tag(view)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, gutter)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func segment(_ view: WorkbenchTaskView) -> K9SegmentOption {
        let shots = artifacts.screenshots.count
        return K9SegmentOption(
            id: view.rawValue,
            title: title(of: view),
            help: view == .chat ? conversationHelp : nil,
            accessory: view == .screenshots && shots > 0 ? .count(shots) : nil
        )
    }

    private var conversationHelp: String? {
        task.engine.map { String(localized: "Conversation with \(K9HarnessMark.displayTitle(for: $0))") }
    }

    private func title(of view: WorkbenchTaskView) -> String {
        switch view {
        case .result: return String(localized: "Result")
        case .screenshots: return String(localized: "Screenshots")
        case .changes: return String(localized: "Changes")
        case .chat: return String(localized: "Conversation")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.workbenchTaskView {
        case .result:
            WorkbenchTaskResultView(
                task: task,
                artifacts: artifacts,
                isLoaded: store.hasLoadedArtifacts(for: task.id),
                gutter: gutter
            ) {
                store.workbenchTaskView = .chat
            }
            .id(task.id)
        case .screenshots:
            WorkbenchTaskScreenshotsView(
                store: store,
                task: task,
                artifacts: artifacts,
                gutter: gutter,
                onOpenLightbox: openScreenshot
            )
            .id(task.id)
        case .changes:
            WorkbenchTaskChangesView(
                isLoading: !store.hasLoadedArtifacts(for: task.id) || store.isLoadingDiff(for: task.id),
                gutter: gutter,
                files: artifacts.diffSummary?.files ?? artifacts.decisionCard?.filesChanged ?? [],
                diff: artifacts.diffSummary,
                scope: artifacts.decisionCard?.scopeSummary ?? "",
                onOpenDiff: task.isPR ? task.workbenchGitHubURL.map { url in { store.openURL("\(url)/files") } } : nil
            )
            .id(task.id)
        case .chat:
            FollowupConversationPane(
                store: store,
                task: task,
                workbenchSessionId: store.selectedWorkbenchSessionId,
                onOpenScreenshotFilename: openScreenshot
            )
        }
    }

    private func openScreenshot(_ reference: String) {
        let simulatorName = store.simulator(for: task.simulatorUdid ?? artifacts.runResult?.simulatorUdid)?.name
        if let context = ScreenshotLightboxContext(
            reference: reference,
            task: task,
            artifacts: artifacts,
            simulatorName: simulatorName,
            workbenchSessionId: store.selectedWorkbenchSessionId
        ) {
            onOpenLightbox(context)
        }
    }
}

struct WorkbenchTaskMenuItems: View {
    let store: K9Store
    let task: TaskRecord

    var body: some View {
        let isLive = task.isRunningInRex
        Button {
            store.openWorkbenchTaskPage(task)
        } label: {
            Label(String(localized: "Open Task"), systemImage: "arrow.right.circle")
        }
        if task.canOpenInRex {
            Button {
                store.openWorkbenchTaskTerminal(task)
            } label: {
                Label(
                    isLive ? String(localized: "Open in Live Rex") : String(localized: "Open in Rex.app"),
                    systemImage: isLive ? "terminal" : "arrow.up.forward.app"
                )
            }
            .k9Disabled(isLive ? nil : store.offlineReason)
        }
        if let url = task.workbenchGitHubURL {
            Button {
                store.openURL(url)
            } label: {
                Label(String(localized: "Open on GitHub"), systemImage: "arrow.up.right.square")
            }
        }
    }
}

private extension TaskRecord {
    var workbenchGitHubURL: String? {
        !isLocal && url.hasPrefix("https://") ? url : nil
    }
}

private extension K9Store {
    func openWorkbenchTaskTerminal(_ task: TaskRecord) {
        if task.isRunningInRex {
            Task { await openTaskInLiveRex(task) }
        } else {
            openInRex(for: task)
        }
    }

    func openWorkbenchTaskPage(_ task: TaskRecord) {
        if turnGroup(for: task) != nil {
            selectTab(.overview)
            selectTask(task.id)
        } else {
            jumpToTaskDetail(task)
        }
    }
}

private struct WorkbenchTaskResultView: View {
    let task: TaskRecord
    let artifacts: TaskArtifacts
    let isLoaded: Bool
    let gutter: CGFloat
    let onOpenConversation: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var checksExpansion: Bool?

    private var summary: String {
        trimmed(artifacts.runResult?.summary)
    }

    private var details: String {
        let text = trimmed(artifacts.runResult?.detailsMarkdown)
        return text.isEmpty ? trimmed(artifacts.runResult?.reply) : text
    }

    var body: some View {
        if !isLoaded {
            K9Spinner(size: .area)
        } else if summary.isEmpty && details.isEmpty && artifacts.decisionCard == nil {
            emptyState
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !summary.isEmpty {
                        K9MarkdownBody(markdown: summary)
                            .textSelection(.enabled)
                    }
                    if let card = artifacts.decisionCard {
                        riskLine(card)
                        points(String(localized: "Blind Spots"), symbolName: "eye.slash", card.unverifiedGaps)
                        points(String(localized: "Review Caveats"), symbolName: "info.circle", card.reviewCaveats)
                    }
                    if !details.isEmpty, details != summary {
                        K9SectionCard(title: String(localized: "Full Report"), symbolName: "doc.text.magnifyingglass") {
                            EmptyView()
                        } content: {
                            K9MarkdownBody(markdown: details)
                                .textSelection(.enabled)
                                .padding(K9Layout.cardInset)
                        }
                    }
                    if let checks = artifacts.runResult?.checks, !checks.isEmpty {
                        checksSection(checks)
                    }
                }
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                .padding(.horizontal, gutter)
                .padding(.top, 12)
                .padding(.bottom, K9Layout.pageBottomInset)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var emptyState: some View {
        let isRunning = task.status.isRunningLike
        return K9EmptyState(
            symbolName: "doc.text.magnifyingglass",
            title: isRunning ? String(localized: "No Result Yet") : String(localized: "No Report"),
            message: isRunning
                ? String(localized: "The report shows up here when the run ends. Until then you can follow the conversation.")
                : String(localized: "K9 found no report for this task.")
        ) {
            Button(action: onOpenConversation) {
                K9ActionButtonLabel(title: String(localized: "Open Conversation"))
            }
        }
    }

    private func riskLine(_ card: DecisionCard) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            K9StatusBadge(text: card.riskLevel.displayLabel, tone: card.riskLevel.tone, style: .subtleDot)
                .fixedSize()
            Text(card.riskReason.isEmpty ? String(localized: "The report gives no reason.") : card.riskReason)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func points(_ title: String, symbolName: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            K9SectionCard(title: title, symbolName: symbolName) {
                K9CountBadge(count: lines.count)
            } content: {
                K9MarkdownBody(markdown: lines.map { "- \($0)" }.joined(separator: "\n"))
                    .textSelection(.enabled)
                    .padding(K9Layout.cardInset)
            }
        }
    }

    private func checksSection(_ checks: [RunCheckItem]) -> some View {
        let failed = checks.filter { !$0.passed }
        let isExpanded = checksExpansion ?? !failed.isEmpty
        return K9CollapsibleSectionCard(
            title: String(localized: "Verification Checks"),
            symbolName: "checkmark.seal",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { checksExpansion = !isExpanded }
        ) {
            K9CountBadge(count: checks.count)
            K9StatusBadge(
                text: failed.isEmpty ? String(localized: "All Passed") : String(localized: "\(failed.count) failed"),
                tone: failed.isEmpty ? .green : .red,
                symbolName: failed.isEmpty ? "checkmark.circle.fill" : "xmark.circle.fill"
            )
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(failed + checks.filter(\.passed)) { check in
                    checkRow(check)
                }
            }
            .padding(K9Layout.cardInset)
        }
    }

    private func checkRow(_ check: RunCheckItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: check.symbolName)
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(check.tone.symbolColor)
                .k9IconSlot(18)
                .help(check.displayLabel)
                .accessibilityLabel(check.displayLabel)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.name)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                if let notes = check.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineSpacing(2)
                }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func trimmed(_ text: String?) -> String {
        text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

private struct WorkbenchTaskChangesView: View {
    let isLoading: Bool
    let gutter: CGFloat
    let files: [String]
    let diff: WorktreeDiffSummary?
    let scope: String
    let onOpenDiff: (() -> Void)?

    var body: some View {
        if files.isEmpty && diff?.aheadCommits.isEmpty != false {
            if isLoading {
                K9Spinner(size: .area)
            } else {
                K9EmptyState(
                    symbolName: "plus.forwardslash.minus",
                    title: String(localized: "No Changed Files"),
                    message: String(localized: "This task has not changed any code, or its worktree is gone.")
                ) {
                    diffButton
                }
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    K9AdaptiveRow(horizontalSpacing: 10, verticalSpacing: 8) {
                        Text(String(localized: "\(diff?.fileCount ?? files.count) files"))
                            .font(.k9(.body, weight: .semibold))
                            .foregroundStyle(K9TextColor.primary)
                            .monospacedDigit()
                            .fixedSize()
                            .accessibilityAddTraits(.isHeader)
                        if let diff {
                            K9DiffStat(additions: diff.insertions, deletions: diff.deletions)
                        }
                    } trailing: {
                        diffButton
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    if !scope.isEmpty, scope != diff?.statLabel {
                        Text(K9MarkdownBlock.inline(scope))
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineSpacing(2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let commits = diff?.aheadCommits, !commits.isEmpty {
                        K9SectionCard(title: String(localized: "Commits"), symbolName: "arrow.triangle.branch") {
                            K9CountBadge(count: commits.count)
                        } content: {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(commits.enumerated()), id: \.offset) { _, commit in
                                    commitRow(commit)
                                }
                            }
                            .padding(K9Layout.cardInset)
                        }
                    }
                    if !files.isEmpty {
                        K9SectionCard(title: String(localized: "Files"), symbolName: "doc.text") {
                            K9CountBadge(count: files.count)
                        } content: {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(files, id: \.self) { file in
                                    fileRow(file)
                                }
                            }
                            .padding(K9Layout.cardInset)
                        }
                    }
                }
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                .padding(.horizontal, gutter)
                .padding(.top, 12)
                .padding(.bottom, K9Layout.pageBottomInset)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var diffButton: some View {
        if let onOpenDiff {
            Button(action: onOpenDiff) {
                K9ActionButtonLabel(title: String(localized: "Open Diff on GitHub"), symbolName: "arrow.up.right.square")
            }
        }
    }

    private func commitRow(_ commit: String) -> some View {
        let parts = commit.split(separator: " ", maxSplits: 1).map(String.init)
        let sha = parts.count == 2 && parts[0].count >= 7 && parts[0].allSatisfy(\.isHexDigit) ? parts[0] : nil
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let sha {
                Text(sha)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize()
            }
            Text(sha == nil ? commit : parts[1])
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textSelection(.enabled)
    }

    private func fileRow(_ path: String) -> some View {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let folder = String(path.dropLast(name.count))
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name)
                .font(.k9(.meta, design: .monospaced))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Text(folder)
                .font(.k9(.meta, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .textSelection(.enabled)
        .help(path)
    }
}
