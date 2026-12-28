import SwiftUI

struct WorkbenchTaskPane: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    let siblings: [TaskRecord]
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var artifacts: TaskArtifacts {
        store.artifacts(for: task.id)
    }

    private var engineName: String {
        task.engine ?? String(localized: "the agent")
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
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            WorkbenchPaneIconButton(symbolName: "chevron.left", help: String(localized: "Close this task")) {
                store.closeWorkbenchTask()
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 5) {
                    Text(task.workbenchReferenceLabel)
                        .foregroundStyle(K9TextColor.secondary)
                    Text(verbatim: "·")
                        .foregroundStyle(K9TextColor.tertiary)
                    Text(task.workbenchStatusText)
                        .foregroundStyle(task.status == .failed || task.status == .stalled ? task.status.tone.textColor : K9TextColor.secondary)
                }
                .font(.k9(.caption))
                .lineLimit(1)
                titleControl
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            primaryAction
            moreMenu
            WorkbenchPanelToggle(store: store, isPanelVisible: true)
        }
        .padding(.horizontal, 10)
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
                    Button("\(other.workbenchReferenceLabel)  \(other.title)") {
                        store.openWorkbenchTask(other.id)
                    }
                }
            } label: {
                HStack(alignment: .center, spacing: 5) {
                    titleText
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.k9Icon(9, weight: .semibold))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(String(localized: "Switch to another task in this conversation"))
        }
    }

    private var titleText: some View {
        Text(task.title)
            .font(.k9(.body, weight: .semibold))
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            .help(task.title)
    }

    @ViewBuilder
    private var primaryAction: some View {
        if store.workbenchTaskView == .chat {
            EmptyView()
        } else if task.canOpenInRex, task.status != .archived {
            Button {
                openInRex()
            } label: {
                K9ActionButtonLabel(title: String(localized: "Open in Rex"), symbolName: "terminal", iconSize: 10.5)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .fixedSize()
        } else if let url = githubURL {
            Button {
                store.openURL(url)
            } label: {
                K9ActionButtonLabel(title: String(localized: "Open on GitHub"), symbolName: "arrow.up.right", iconSize: 10.5)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .fixedSize()
        }
    }

    private var moreMenu: some View {
        Menu {
            Button(String(localized: "View Task Details")) {
                openTaskDetails()
            }
            if task.canOpenInRex {
                Button(String(localized: "Open in Rex")) {
                    openInRex()
                }
            }
            if let url = githubURL {
                Button(String(localized: "Open on GitHub")) {
                    store.openURL(url)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.k9Icon(13, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "Task actions"))
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            K9SegmentedControl(
                options: availableViews.map { K9SegmentOption(id: $0.rawValue, title: title(of: $0)) },
                selection: store.workbenchTaskView.rawValue,
                height: 26
            ) { id in
                if let view = WorkbenchTaskView(rawValue: id) {
                    store.workbenchTaskView = view
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private func title(of view: WorkbenchTaskView) -> String {
        switch view {
        case .result: return String(localized: "Result")
        case .screenshots: return String(localized: "Screenshots \(String(artifacts.screenshots.count))")
        case .changes: return String(localized: "Changes")
        case .chat: return String(localized: "Chat with \(engineName)")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.workbenchTaskView {
        case .result:
            WorkbenchTaskResultView(task: task, artifacts: artifacts) {
                store.workbenchTaskView = .chat
            }
            .id(task.id)
        case .screenshots:
            WorkbenchTaskScreenshotsView(
                store: store,
                task: task,
                artifacts: artifacts,
                onOpenLightbox: openScreenshot
            )
            .id(task.id)
        case .changes:
            WorkbenchTaskChangesView(
                task: task,
                files: artifacts.diffSummary?.files ?? artifacts.decisionCard?.filesChanged ?? [],
                diff: artifacts.diffSummary,
                scope: artifacts.decisionCard?.scopeSummary ?? "",
                onOpenDiff: task.isPR ? githubURL.map { url in { store.openURL("\(url)/files") } } : nil
            )
            .id(task.id)
        case .chat:
            FollowupConversationPane(
                store: store,
                task: task,
                workbenchSessionId: store.selectedWorkbenchSessionId,
                maxContentWidth: 780,
                onOpenScreenshotFilename: openScreenshot
            )
        }
    }

    private var githubURL: String? {
        guard !task.isLocal, task.url.hasPrefix("https://") else { return nil }
        return task.url
    }

    private func openInRex() {
        if task.isRunningInRex {
            Task { await store.openTaskInLiveRex(task) }
        } else {
            store.openInRex(for: task)
        }
    }

    private func openTaskDetails() {
        if store.turnGroup(for: task) != nil {
            store.selectTab(.overview)
            store.selectTask(task.id)
        } else {
            store.jumpToTaskDetail(task)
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

extension TaskRecord {
    var workbenchStatusText: String {
        if status == .archived, archiveReason?.contains("merged") == true {
            return String(localized: "Merged")
        }
        if status == .running, clampedProgress > 0 {
            return "\(status.displayLabel) \(clampedProgress)%"
        }
        return status.displayLabel
    }
}

struct WorkbenchPaneIconButton: View {
    let symbolName: String
    let help: String
    var isEnabled: Bool = true
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.k9Icon(12, weight: .semibold))
                .foregroundStyle(isHovered && isEnabled ? Color.primary : K9TextColor.secondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(isHovered && isEnabled ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct WorkbenchPaneEmptyState: View {
    let title: String
    let detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.k9(.body, weight: .semibold))
            Text(detail)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct WorkbenchPaneSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.k9(.caption, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WorkbenchTaskResultView: View {
    let task: TaskRecord
    let artifacts: TaskArtifacts
    let onOpenChat: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsChecks = false

    private var summary: String {
        trimmed(artifacts.runResult?.summary)
    }

    private var details: String {
        let text = trimmed(artifacts.runResult?.detailsMarkdown)
        return text.isEmpty ? trimmed(artifacts.runResult?.reply) : text
    }

    var body: some View {
        if summary.isEmpty && details.isEmpty && artifacts.decisionCard == nil {
            WorkbenchPaneEmptyState(
                title: task.status.isRunningLike ? String(localized: "No result yet") : String(localized: "This task has no report"),
                detail: task.status.isRunningLike
                    ? String(localized: "The report shows up here when the run ends. Until then you can follow the chat.")
                    : String(localized: "K9 found no result file for this task."),
                actionTitle: String(localized: "Open the chat"),
                action: onOpenChat
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !summary.isEmpty {
                        K9MarkdownBody(markdown: summary)
                            .textSelection(.enabled)
                    }
                    if let card = artifacts.decisionCard {
                        riskLine(card)
                        points(String(localized: "Not verified"), card.unverifiedGaps)
                        points(String(localized: "Worth knowing"), card.reviewCaveats)
                    }
                    if !details.isEmpty, details != summary {
                        WorkbenchPaneSection(title: String(localized: "Full report")) {
                            K9MarkdownBody(markdown: details)
                                .textSelection(.enabled)
                        }
                    }
                    if let checks = artifacts.runResult?.checks, !checks.isEmpty {
                        checksSection(checks)
                    }
                }
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func riskLine(_ card: DecisionCard) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(card.riskLevel.displayLabel)
                .font(.k9(.caption, weight: .semibold))
                .foregroundStyle(card.riskLevel == .low ? K9TextColor.secondary : card.riskLevel.tone.textColor)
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
    private func points(_ title: String, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            WorkbenchPaneSection(title: title) {
                K9MarkdownBody(markdown: lines.map { "- \($0)" }.joined(separator: "\n"))
                    .textSelection(.enabled)
            }
        }
    }

    private func checksSection(_ checks: [RunCheckItem]) -> some View {
        let failed = checks.filter { !$0.passed }
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    showsChecks.toggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.k9Icon(9.5, weight: .semibold))
                        .rotationEffect(.degrees(showsChecks ? 90 : 0))
                        .frame(width: 12)
                    Text(
                        failed.isEmpty
                            ? String(localized: "All \(String(checks.count)) checks passed")
                            : String(localized: "\(String(failed.count)) of \(String(checks.count)) checks failed")
                    )
                    .font(.k9(.caption, weight: .semibold))
                }
                .foregroundStyle(failed.isEmpty ? K9TextColor.secondary : K9Hue.red.textColor)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ForEach(showsChecks ? checks : failed) { check in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: check.passed ? "checkmark" : "xmark")
                        .font(.k9Icon(10, weight: .semibold))
                        .foregroundStyle(check.passed ? K9TextColor.tertiary : K9Hue.red.symbolColor)
                        .frame(width: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(check.name)
                            .font(.k9(.caption, weight: .medium))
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
        }
    }

    private func trimmed(_ text: String?) -> String {
        text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

private struct WorkbenchTaskChangesView: View {
    let task: TaskRecord
    let files: [String]
    let diff: WorktreeDiffSummary?
    let scope: String
    let onOpenDiff: (() -> Void)?

    var body: some View {
        if files.isEmpty && diff?.aheadCommits.isEmpty != false {
            WorkbenchPaneEmptyState(
                title: String(localized: "No changed files"),
                detail: String(localized: "This task has not changed any code, or its worktree is gone."),
                actionTitle: onOpenDiff == nil ? nil : String(localized: "Open the diff on GitHub"),
                action: onOpenDiff
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(diff?.statLabel ?? String(localized: "\(String(files.count)) files"))
                            .font(.k9(.body, weight: .semibold))
                            .monospacedDigit()
                        Spacer(minLength: 8)
                        if let onOpenDiff {
                            Button(String(localized: "Open the diff on GitHub"), action: onOpenDiff)
                                .buttonStyle(.link)
                                .font(.k9(.caption, weight: .medium))
                        }
                    }
                    if !scope.isEmpty, scope != diff?.statLabel {
                        Text(scope)
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineSpacing(2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let commits = diff?.aheadCommits, !commits.isEmpty {
                        WorkbenchPaneSection(title: String(localized: "Commits")) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(commits.enumerated()), id: \.offset) { _, commit in
                                    Text(commit)
                                        .font(.k9(.caption))
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    if !files.isEmpty {
                        WorkbenchPaneSection(title: String(localized: "Files")) {
                            LazyVStack(alignment: .leading, spacing: 5) {
                                ForEach(files, id: \.self) { file in
                                    fileRow(file)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func fileRow(_ path: String) -> some View {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let folder = String(path.dropLast(name.count))
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name)
                .font(.k9(.caption))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .layoutPriority(1)
            Text(folder)
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .truncationMode(.head)
        }
        .textSelection(.enabled)
        .help(path)
    }
}
