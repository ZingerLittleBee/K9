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
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if let session {
                        conversationContent(session)
                    } else {
                        nowContent
                    }
                }
                .padding(.bottom, 16)
            }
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
                .lineLimit(1)
            Spacer(minLength: 4)
            WorkbenchPanelToggle(store: store, isPanelVisible: true)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: WorkbenchPanelToggle.headerHeight)
    }

    @ViewBuilder
    private func conversationContent(_ session: WorkbenchSessionSummary) -> some View {
        let overview = store.workbenchThreadOverview(for: session)
        Group {
            if overview.steps.isEmpty && overview.mentioned.isEmpty {
                Text(String(localized: "Tasks the agent reads or starts in this conversation show up here."))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
            }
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
                collapsibleSection(String(localized: "Mentioned tasks"), isExpanded: showsMentioned) {
                    showsMentioned.toggle()
                } content: {
                    mentionedTasks(overview.mentioned)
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
        }
    }

    private func footer(_ session: WorkbenchSessionSummary) -> some View {
        HStack(alignment: .center, spacing: 0) {
            Text(String(localized: "\(session.messageCount) messages, started \(WorkbenchFormat.clock(session.createdAt))"))
                .monospacedDigit()
                .lineLimit(1)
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
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .help(footerHelp(session))
    }

    private func footerHelp(_ session: WorkbenchSessionSummary) -> String {
        [
            store.workbench.provider ?? store.agentModelMissingText,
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
            Button(
                showsAllMentioned
                    ? String(localized: "Show Less")
                    : String(localized: "Show All (\(String(items.count)))")
            ) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    showsAllMentioned.toggle()
                }
            }
            .buttonStyle(.plain)
            .font(.k9(.caption, weight: .medium))
            .foregroundStyle(K9Hue.blue.textColor)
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
    }

    @ViewBuilder
    private var nowContent: some View {
        let tasks = store.tasks
        let running = tasks.filter { $0.status == .running || $0.status == .awaitingInput }
        let queued = tasks.filter { $0.status == .queued || $0.status == .triaging }.count
        let failed = tasks.filter { $0.status == .failed || $0.status == .stalled }.count
        let waiting = store.waitingOnYouCount

        section(String(localized: "Waiting on You"), count: nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(waiting))
                        .font(.k9(.display, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(waiting > 0 ? K9Hue.amber.textColor : K9TextColor.tertiary)
                    Text(waiting == 1 ? String(localized: "task needs you") : String(localized: "tasks need you"))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                }
                if waiting > 0 {
                    Button {
                        store.selectTab(.overview)
                    } label: {
                        HStack(spacing: 4) {
                            Text(String(localized: "Open Overview"))
                            Image(systemName: "chevron.right")
                                .font(.k9Icon(9, weight: .semibold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 4)
        }
        divider
        section(String(localized: "Running"), count: running.count) {
            VStack(alignment: .leading, spacing: 2) {
                if running.isEmpty {
                    Text(String(localized: "Nothing is running."))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.tertiary)
                        .padding(.horizontal, 4)
                } else {
                    ForEach(running.prefix(8)) { task in
                        involvedTaskRow(WorkbenchInvolvedTask(task: task, pendingAction: nil, isWatched: false))
                    }
                }
                HStack(spacing: 14) {
                    countLabel(String(localized: "Queued"), value: String(queued))
                    countLabel(String(localized: "Failed"), value: String(failed))
                    if store.scopeHasIOSRepo, !store.simulators.isEmpty {
                        countLabel(
                            String(localized: "Simulators"),
                            value: "\(String(store.busySimulatorCount))/\(String(store.simulatorLimit ?? store.simulators.count))"
                        )
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 8)
            }
        }
    }

    private func countLabel(_ title: String, value: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .foregroundStyle(K9TextColor.tertiary)
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
        }
        .font(.k9(.meta))
    }

    private func section<Content: View>(_ title: String, count: Int?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(title)
                if let count {
                    Text(verbatim: "· \(String(count))")
                        .monospacedDigit()
                }
            }
            .font(.k9(.meta, weight: .semibold))
            .foregroundStyle(K9TextColor.tertiary)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.horizontal, 12)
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
            Button {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    onToggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.k9Icon(9.5, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12)
                    Text(title)
                        .font(.k9(.caption, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(K9TextColor.secondary)
                .padding(.horizontal, 6)
                .frame(height: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
            if isExpanded {
                VStack(alignment: .leading, spacing: 1) {
                    content()
                }
            }
        }
        .padding(.horizontal, 10)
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
        guard let id else { return nil }
        return store.projects.first(where: { $0.id == id })?.name ?? id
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
        Button(action: action) {
            content
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(isHovered && isEnabled ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(isEnabled)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(help)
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
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title)
                        .font(.k9(.caption, weight: isEmphasized ? .semibold : .regular))
                        .foregroundStyle(step.state == .next ? K9TextColor.secondary : Color.primary)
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

    private var isEmphasized: Bool {
        step.state == .waiting || step.state == .running
    }

    private var stateText: String {
        switch step.state {
        case .done: return String(localized: "Done")
        case .waiting: return String(localized: "Waiting for you")
        case .running: return String(localized: "Running")
        case .current: return String(localized: "Current step")
        case .next: return String(localized: "Not started")
        }
    }

    @ViewBuilder
    private var indicator: some View {
        switch step.state {
        case .done:
            Image(systemName: "checkmark")
                .font(.k9Icon(10.5, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
        case .waiting:
            symbol("circle.fill", K9Hue.amber.symbolColor)
        case .running:
            symbol("circle.fill", Color.accentColor)
        case .current:
            symbol("circle.fill", K9TextColor.secondary)
        case .next:
            symbol("circle", K9TextColor.secondary)
        }
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.k9Icon(7.5, weight: .bold))
            .foregroundStyle(color)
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
                    HStack(spacing: 3) {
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
                    Text(verbatim: String(shots.count))
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize()
                    chevron
                }
            case .screenshots(_, let shots, _):
                row(
                    icon: Image(systemName: "photo"),
                    title: String(localized: "Screenshots of \(task.workbenchReferenceLabel)"),
                    trailing: String(shots.count)
                )
            case .pullRequest(let task):
                row(icon: Image(task.kind.octiconName), title: task.workbenchReferenceLabel, trailing: task.workbenchStatusText, isOcticon: true)
            }
        }
    }

    private func row(icon: Image, title: String, trailing: String, isOcticon: Bool = false) -> some View {
        let glyph = K9TextScale.shared.scaled(13)
        return HStack(alignment: .center, spacing: 8) {
            Group {
                if isOcticon {
                    icon
                        .renderingMode(.template)
                        .resizable()
                        .frame(width: glyph, height: glyph)
                } else {
                    icon
                        .font(.k9Icon(12))
                }
            }
            .foregroundStyle(K9TextColor.secondary)
            .frame(width: 14)
            Text(title)
                .font(.k9(.caption))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            Text(trailing)
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .fixedSize()
            chevron
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.k9Icon(9, weight: .semibold))
            .foregroundStyle(K9TextColor.tertiary)
    }

    private func thumbnail(_ shot: TaskScreenshot) -> some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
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
        let isHighlighted = item.pendingAction != nil
        let isRunning = task.status == .running && task.clampedProgress > 0

        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                WorkbenchTaskKindTile(kind: task.kind)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(task.workbenchReferenceLabel)
                            .font(.k9(.meta, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                        if let engine = task.engine, isRunning || task.status == .running {
                            Text(engine)
                                .font(.k9(.meta))
                                .foregroundStyle(K9TextColor.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Text(task.title)
                        .font(.k9(.caption))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    statusLine
                    if isRunning {
                        ProgressView(value: Double(task.clampedProgress), total: 100)
                            .progressViewStyle(.linear)
                            .controlSize(.mini)
                            .tint(Color.accentColor)
                            .padding(.top, 2)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .fill(isHighlighted ? K9Surface.cardFill(colorScheme) : (isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .strokeBorder(isHighlighted ? K9Surface.hairlineBorder(colorScheme) : Color.clear, lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(String(localized: "Show \(task.id)"))
    }

    @ViewBuilder
    private var statusLine: some View {
        let task = item.task
        if let action = item.pendingAction {
            HStack(alignment: .center, spacing: 5) {
                Circle()
                    .fill(K9Hue.amber.symbolColor)
                    .frame(width: 6, height: 6)
                Text(String(localized: "Confirm \(WorkbenchFormat.toolTitle(action.tool)) · expires \(WorkbenchFormat.clock(action.expiresAt))"))
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9Hue.amber.textColor)
                    .lineLimit(1)
            }
        } else {
            let step = task.status == .running ? task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: item.isWatched ? "eye" : task.status.symbolName)
                    .font(.k9Icon(9.5, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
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
        let glyph = K9TextScale.shared.scaled(size * 0.56)
        Image(kind.octiconName)
            .renderingMode(.template)
            .resizable()
            .frame(width: glyph, height: glyph)
            .foregroundStyle(K9TextColor.secondary)
            .frame(width: side, height: side)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(K9Surface.subtleFill(colorScheme))
            )
            .accessibilityHidden(true)
    }
}

struct WorkbenchPanelToggle: View {
    @Bindable var store: K9Store
    let isPanelVisible: Bool

    static let headerHeight: CGFloat = 54

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let help = isPanelVisible ? String(localized: "Hide Task Panel (⌘B)") : String(localized: "Show Task Panel (⌘B)")
        Button {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                if isPanelVisible {
                    store.hideWorkbenchSidePane()
                } else {
                    store.isWorkbenchPanelCollapsed = false
                }
            }
        } label: {
            Image(systemName: "sidebar.right")
                .font(.k9Icon(13, weight: .regular))
                .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(help)
        .accessibilityLabel(isPanelVisible ? String(localized: "Hide Task Panel") : String(localized: "Show Task Panel"))
    }
}
