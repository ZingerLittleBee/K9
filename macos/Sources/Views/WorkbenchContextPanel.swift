import SwiftUI

struct WorkbenchContextPanel: View {
    @Bindable var store: K9Store

    @Environment(\.colorScheme) private var colorScheme

    private var session: WorkbenchSessionSummary? {
        store.selectedWorkbenchSession
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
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
        }
        .background(K9Surface.listBackground(colorScheme))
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
        let involved = store.workbenchInvolvedTasks(
            messages: store.selectedWorkbenchMessages ?? [],
            session: session
        )
        section(String(localized: "Tasks in This Conversation"), count: involved.count) {
            if involved.isEmpty {
                Text(String(localized: "Tasks the agent reads or starts in this conversation show up here."))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(involved) { item in
                        involvedTaskRow(item)
                    }
                }
            }
        }
        divider
        section(String(localized: "Conversation"), count: nil) {
            sessionFacts(session)
        }
    }

    private func involvedTaskRow(_ item: WorkbenchInvolvedTask) -> some View {
        WorkbenchInvolvedTaskRowView(
            item: item,
            isOpen: store.selectedWorkbenchTaskId == item.task.id,
            colorScheme: colorScheme
        ) {
            store.openWorkbenchSubConversation(item.task.id)
        }
    }

    private func sessionFacts(_ session: WorkbenchSessionSummary) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            factRow(String(localized: "Model")) {
                if let provider = store.workbench.provider {
                    Text(provider)
                        .help(String(localized: "Runs on the first ready Anthropic, Gemini or ChatGPT channel"))
                } else {
                    Text(store.agentModelMissingText)
                        .foregroundStyle(K9Hue.amber.textColor)
                        .help(store.agentModelMissingHelp)
                }
            }
            factRow(String(localized: "Messages")) {
                Text(String(session.messageCount))
                    .monospacedDigit()
            }
            if let usage = session.usage, usage.calls > 0 {
                factRow(String(localized: "Cost")) {
                    Text(verbatim: usage.costLabel)
                        .monospacedDigit()
                        .help(usage.breakdownText)
                }
            }
            factRow(String(localized: "Started")) {
                Text(WorkbenchFormat.clock(session.createdAt))
                    .monospacedDigit()
            }
            factRow(String(localized: "Project")) {
                Text(projectName(session.projectId) ?? String(localized: "Not bound to a project"))
            }
        }
        .font(.k9(.caption))
        .padding(.horizontal, 4)
    }

    private func factRow<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title)
                .foregroundStyle(K9TextColor.tertiary)
                .gridColumnAlignment(.leading)
            value()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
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

private struct WorkbenchInvolvedTaskRowView: View {
    let item: WorkbenchInvolvedTask
    let isOpen: Bool
    let colorScheme: ColorScheme
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        let task = item.task
        let isHighlighted = item.pendingAction != nil || isOpen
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
                        task.status.shortLabel,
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
                store.isWorkbenchPanelCollapsed = isPanelVisible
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
