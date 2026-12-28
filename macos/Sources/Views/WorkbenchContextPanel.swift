import SwiftUI

struct WorkbenchContextPanel: View {
    @Bindable var store: K9Store

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.workbench.progressExpanded") private var showsProgress = true
    @K9StoredExpansion("k9.workbench.outputsExpanded") private var showsOutputs = true
    @K9StoredExpansion("k9.workbench.mentionedExpanded") private var showsMentioned = true
    @State private var showsAllMentioned = false

    private static let collapsedMentionedCount = 5

    private var session: WorkbenchSessionSummary? {
        store.selectedWorkbenchSession
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            seam
            Group {
                if let session {
                    conversationContent(session)
                } else {
                    nowContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let session {
                seam
                footer(session)
            }
        }
        .background(K9Surface.listBackground(colorScheme))
    }

    private var seam: some View {
        Rectangle()
            .fill(K9Surface.columnSeam(colorScheme))
            .frame(height: 0.5)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(session == nil ? String(localized: "K9 Now") : String(localized: "This Conversation"))
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            WorkbenchPanelToggle(store: store, isPanelVisible: true)
        }
        .padding(.horizontal, 12)
        .frame(height: WorkbenchPanelToggle.headerHeight)
    }

    private func conversationContent(_ session: WorkbenchSessionSummary) -> some View {
        let overview = store.workbenchThreadOverview(for: session)
        return Group {
            if store.workbenchMessagesBySessionId[session.id] == nil && session.messageCount > 0 {
                missingMessages(session)
            } else if overview.steps.isEmpty && overview.mentioned.isEmpty {
                K9EmptyState(
                    symbolName: "checklist",
                    title: String(localized: "No Tasks Yet"),
                    message: String(localized: "Tasks K9 Agent reads or starts in this conversation show up here.")
                )
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        conversationSections(overview)
                    }
                    .padding(.bottom, 20)
                }
            }
        }
        .onChange(of: session.id) {
            showsAllMentioned = false
        }
        .task(id: overview.trackedTaskIds) {
            store.loadWorkbenchArtifacts(for: overview.trackedTaskIds)
        }
    }

    @ViewBuilder
    private func missingMessages(_ session: WorkbenchSessionSummary) -> some View {
        if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "server.rack",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "Tasks load once the K9 server is running.")
            )
        } else if store.connectionState.isConnected, store.workbenchSessionLoadErrors[session.id] != nil {
            K9EmptyState(
                symbolName: "checklist",
                title: String(localized: "Tasks Not Loaded"),
                message: String(localized: "Tasks show up here once the conversation loads.")
            )
        } else {
            K9Spinner(size: .area)
        }
    }

    @ViewBuilder
    private func conversationSections(_ overview: WorkbenchThreadOverview) -> some View {
        if !overview.steps.isEmpty {
            collapsibleSection(String(localized: "Progress"), isExpanded: showsProgress) {
                showsProgress.toggle()
            } content: {
                ForEach(overview.steps) { step in
                    WorkbenchProgressStepRow(step: step) {
                        if let task = step.task {
                            store.openWorkbenchTask(task.id)
                        }
                    }
                    .contextMenu {
                        if let task = step.task {
                            WorkbenchTaskMenuItems(store: store, task: task)
                        }
                    }
                }
            }
        }
        if !overview.outputs.isEmpty {
            if !overview.steps.isEmpty {
                divider
            }
            collapsibleSection(String(localized: "Outputs"), isExpanded: showsOutputs) {
                showsOutputs.toggle()
            } content: {
                outputs(overview.outputs)
            }
        }
        if !overview.mentioned.isEmpty {
            if !overview.steps.isEmpty || !overview.outputs.isEmpty {
                divider
            }
            collapsibleSection(String(localized: "Mentioned Tasks"), isExpanded: showsMentioned) {
                showsMentioned.toggle()
            } content: {
                mentionedTasks(overview.mentioned)
            }
        }
    }

    @ViewBuilder
    private func outputs(_ outputs: [WorkbenchOutput]) -> some View {
        let firstShots = outputs.first { output in
            if case .screenshots = output { return true }
            return false
        }
        ForEach(outputs) { output in
            WorkbenchOutputRow(output: output, showsThumbnails: output.id == firstShots?.id) {
                if case .screenshots = output {
                    store.openWorkbenchTask(output.task.id, view: .screenshots)
                } else {
                    store.openWorkbenchTask(output.task.id)
                }
            }
            .contextMenu {
                WorkbenchTaskMenuItems(store: store, task: output.task)
            }
        }
    }

    private func footer(_ session: WorkbenchSessionSummary) -> some View {
        HStack(alignment: .center, spacing: 0) {
            Text(String(localized: "\(session.messageCount) messages, started \(K9Formatter.formatStamp(session.createdAt))"))
                .monospacedDigit()
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let usage = session.usage, usage.calls > 0, !usage.isFullySubscription {
                Text(verbatim: usage.costLabel)
                    .monospacedDigit()
                    .fixedSize()
                    .help(usage.breakdownText)
            }
        }
        .font(.k9(.meta))
        .foregroundStyle(K9TextColor.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .help(footerHelp(session))
    }

    private func footerHelp(_ session: WorkbenchSessionSummary) -> String {
        [
            store.workbench.provider.map(K9HarnessMark.modelTitle(for:)) ?? store.agentModelMissingText,
            session.usage.flatMap { $0.calls > 0 ? $0.costLabel : nil },
            projectName(session.projectId) ?? String(localized: "Not bound to a project")
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    @ViewBuilder
    private func mentionedTasks(_ items: [WorkbenchInvolvedTask]) -> some View {
        ForEach(showsAllMentioned ? items : Array(items.prefix(Self.collapsedMentionedCount))) { item in
            involvedTaskRow(item)
        }
        if items.count > Self.collapsedMentionedCount {
            K9TextButton(
                title: showsAllMentioned
                    ? String(localized: "Show Less")
                    : String(localized: "Show All (\(String(items.count)))")
            ) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    showsAllMentioned.toggle()
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
    }

    private func involvedTaskRow(_ item: WorkbenchInvolvedTask) -> some View {
        WorkbenchInvolvedTaskRowView(
            item: item,
            colorScheme: colorScheme
        ) {
            store.openWorkbenchTask(item.task.id)
        }
        .contextMenu {
            WorkbenchTaskMenuItems(store: store, task: item.task)
        }
    }

    @ViewBuilder
    private var nowContent: some View {
        if store.snapshot != nil {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    waitingSection
                    divider
                    runningSection
                }
                .padding(.bottom, 20)
            }
        } else if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "server.rack",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "What K9 works on shows up here once the K9 server is running.")
            )
        } else {
            K9Spinner(size: .area)
        }
    }

    private var waitingSection: some View {
        let waiting = store.waitingOnYouCount
        return section(String(localized: "Your Turn")) {
            if waiting > 0 {
                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "\(waiting) tasks need you"))
                        .font(.k9(.body, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(K9Hue.amber.textColor)
                    Button {
                        store.selectTab(.overview)
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Open Overview"), symbolName: "arrow.right.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 6)
            } else {
                K9EmptyRow(String(localized: "Nothing needs you right now."))
                    .padding(.horizontal, 12 - K9Layout.cardInset)
            }
        }
    }

    private var runningSection: some View {
        let running = store.tasks.filter { $0.status == .running || $0.status == .awaitingInput }
        let queued = store.tasks.filter { $0.status == .queued || $0.status == .triaging }.count
        let failed = store.tasks.filter { $0.status == .failed || $0.status == .stalled }.count
        return section(String(localized: "Running"), count: running.count) {
            if running.isEmpty {
                K9EmptyRow(String(localized: "Nothing is running."))
                    .padding(.horizontal, 12 - K9Layout.cardInset)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(running.prefix(8)) { task in
                        involvedTaskRow(WorkbenchInvolvedTask(task: task, pendingAction: nil, isWatched: false))
                    }
                }
                .padding(.horizontal, 4)
            }
            K9FlowLayout(spacing: 14, lineSpacing: 4) {
                countLabel(String(localized: "Queued"), value: String(queued))
                countLabel(String(localized: "Failed"), value: String(failed))
                if store.scopeHasIOSRepo, !store.simulators.isEmpty {
                    countLabel(
                        String(localized: "Simulators"),
                        value: "\(String(store.busySimulatorCount))/\(String(store.simulatorLimit ?? store.simulators.count))"
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        }
    }

    private func countLabel(_ title: String, value: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(title)
                .foregroundStyle(K9TextColor.secondary)
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(K9TextColor.primary)
        }
        .font(.k9(.meta))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func section<Content: View>(
        _ title: String,
        count: Int = 0,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .font(.k9(.meta, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                if count > 0 {
                    K9CountBadge(count: count)
                }
            }
            .padding(.horizontal, 12)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.top, 14)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func collapsibleSection<Content: View>(
        _ title: String,
        isExpanded: Bool,
        onToggle: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            WorkbenchPanelSectionHeader(title: title, isExpanded: isExpanded) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    onToggle()
                }
            }
            if isExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    content()
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var divider: some View {
        Rectangle()
            .fill(K9Surface.hairlineBorder(colorScheme))
            .frame(height: 0.5)
            .padding(.top, 10)
    }

    private func projectName(_ id: String?) -> String? {
        id.flatMap { id in store.projects.first(where: { $0.id == id })?.name }
    }
}

private struct WorkbenchPanelSectionHeader: View {
    let title: String
    let isExpanded: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 6) {
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHovered)
                Text(title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: K9TextScale.shared.scaled(26))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
    }
}

private struct WorkbenchPanelRow<Content: View>: View {
    var isEnabled: Bool = true
    let help: String
    let action: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        if isEnabled {
            Button(action: action) {
                row
                    .background(
                        K9RowBackground(kind: .place, isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isHovered = hovering
            }
            .help(help)
        } else {
            row
                .help(help)
        }
    }

    private var row: some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WorkbenchProgressStepRow: View {
    let step: WorkbenchProgressStep
    let onSelect: () -> Void

    var body: some View {
        WorkbenchPanelRow(
            isEnabled: step.task != nil,
            help: step.task.map { "\($0.workbenchReferenceLabel) · \($0.title)" } ?? step.title,
            action: onSelect
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                indicator
                    .k9IconSlot(14)
                    .help(stateText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(step.state == .next ? K9TextColor.secondary : K9TextColor.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = step.detail {
                        Text(detail)
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 6)
                if let trailing = step.trailing {
                    Text(trailing)
                        .font(.k9(.meta, weight: step.state == .waiting ? .semibold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(step.state == .waiting ? K9Hue.amber.textColor : K9TextColor.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(stateText)
    }

    private var stateText: String {
        switch step.state {
        case .done: return String(localized: "Done")
        case .waiting: return String(localized: "Waiting for You")
        case .running: return String(localized: "Running")
        case .current: return String(localized: "Current Step")
        case .next: return String(localized: "Not Started")
        }
    }

    @ViewBuilder
    private var indicator: some View {
        switch step.state {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                .foregroundStyle(K9Hue.green.symbolColor)
        case .waiting:
            dot(K9Hue.amber.symbolColor)
        case .running:
            dot(K9Hue.blue.symbolColor)
        case .current:
            dot(step.task?.workbenchStatusTone.symbolColor ?? K9TextColor.secondary)
        case .next:
            Circle()
                .strokeBorder(K9TextColor.secondary, lineWidth: 1)
                .frame(width: 7, height: 7)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
    }
}

private struct WorkbenchOutputRow: View {
    let output: WorkbenchOutput
    let showsThumbnails: Bool
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let task = output.task
        WorkbenchPanelRow(help: "\(task.workbenchReferenceLabel) · \(task.title)", action: onSelect) {
            switch output {
            case .screenshots(_, let shots, let pairs) where showsThumbnails:
                HStack(alignment: .center, spacing: 10) {
                    HStack(spacing: 4) {
                        ForEach(shots.suffix(3)) { shot in
                            thumbnail(shot)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Screenshots of \(task.workbenchReferenceLabel)"))
                            .font(.k9(.caption, weight: .medium))
                        if pairs > 0 {
                            Text(String(localized: "\(pairs) before and after"))
                                .font(.k9(.meta))
                                .foregroundStyle(K9TextColor.secondary)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    K9CountBadge(count: shots.count)
                        .fixedSize()
                    chevron
                }
            case .screenshots(_, let shots, _):
                row(title: String(localized: "Screenshots of \(task.workbenchReferenceLabel)")) {
                    Image(systemName: "photo")
                        .font(.k9Icon(K9IconSize.standard, weight: .medium))
                } trailing: {
                    K9CountBadge(count: shots.count)
                }
            case .pullRequest(let task):
                row(title: task.workbenchReferenceLabel) {
                    K9Octicon(name: task.kind.octiconName, size: 13)
                } trailing: {
                    K9MiniTag(
                        text: task.workbenchStatusText,
                        symbolName: task.workbenchStatusSymbolName,
                        hue: task.workbenchStatusTone.hue,
                        inverted: false,
                        colorScheme: colorScheme
                    )
                }
            }
        }
    }

    private func row<Icon: View, Trailing: View>(
        title: String,
        @ViewBuilder icon: () -> Icon,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            icon()
                .foregroundStyle(K9TextColor.secondary)
                .k9IconSlot(14)
            Text(title)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            trailing()
                .fixedSize()
            chevron
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.k9Icon(K9IconSize.mini, weight: .semibold))
            .foregroundStyle(K9TextColor.tertiary)
    }

    private func thumbnail(_ shot: TaskScreenshot) -> some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.mark, style: .continuous)
        return K9AsyncThumbnailImage(url: shot.url, contentMode: .fill, maxPixelSize: 160, cacheVersion: output.task.updatedAt)
            .frame(width: 34, height: 48)
            .clipShape(shape)
            .overlay(shape.strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

private struct WorkbenchInvolvedTaskRowView: View {
    let item: WorkbenchInvolvedTask
    let colorScheme: ColorScheme
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        let task = item.task
        let isRunning = task.status == .running

        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    WorkbenchTaskKindTile(kind: task.kind)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .center, spacing: 6) {
                            Text(task.workbenchReferenceLabel)
                                .font(.k9(.meta, weight: .semibold))
                                .foregroundStyle(K9TextColor.secondary)
                                .lineLimit(1)
                            if let engine = task.engine, isRunning {
                                K9HarnessMetaTag(name: engine)
                            }
                        }
                        Text(task.title)
                            .font(.k9(.caption, weight: .medium))
                            .foregroundStyle(K9TextColor.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        statusLine
                        if isRunning, task.clampedProgress > 0 {
                            K9ProgressBar(percent: task.clampedProgress)
                                .padding(.top, 4)
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.right")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                K9RowBackground(kind: .place, isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(String(localized: "Show \(task.workbenchReferenceLabel)"))
    }

    @ViewBuilder
    private var statusLine: some View {
        let task = item.task
        if let action = item.pendingAction {
            HStack(alignment: .center, spacing: 6) {
                Circle()
                    .fill(K9Hue.amber.symbolColor)
                    .frame(width: 6, height: 6)
                Text(String(localized: "Confirm \(WorkbenchFormat.toolTitle(action.tool)) · expires \(K9Formatter.formatStamp(action.expiresAt))"))
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9Hue.amber.textColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            let step = task.status == .running ? task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: task.workbenchStatusSymbolName)
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(task.workbenchStatusTone.symbolColor)
                Text(
                    [
                        task.workbenchStatusText,
                        item.isWatched ? String(localized: "Monitoring") : nil,
                        step.flatMap { $0.isEmpty ? nil : $0 }
                    ]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                )
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            }
        }
    }
}

struct WorkbenchTaskKindTile: View {
    let kind: TaskKind
    var size: CGFloat = 26

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        K9Octicon(name: kind.octiconName, size: size * 0.56)
            .foregroundStyle(K9TextColor.secondary)
            .frame(width: side, height: side)
            .background(
                RoundedRectangle(cornerRadius: (side * 0.28).rounded(), style: .continuous)
                    .fill(K9Surface.subtleFill(colorScheme))
            )
            .accessibilityHidden(true)
    }
}

struct WorkbenchPanelToggle: View {
    @Bindable var store: K9Store
    let isPanelVisible: Bool

    static var headerHeight: CGFloat {
        K9TextScale.shared.scaled(54)
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        K9IconButton(
            symbolName: "sidebar.right",
            label: isPanelVisible ? String(localized: "Hide Task Panel") : String(localized: "Show Task Panel"),
            shortcut: "⌘B"
        ) {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                if isPanelVisible {
                    store.hideWorkbenchSidePane()
                } else {
                    store.isWorkbenchPanelCollapsed = false
                }
            }
        }
    }
}
