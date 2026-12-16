import AppKit
import SwiftUI

struct WorkbenchSubConversationView: View {
    @Bindable var store: K9Store
    let taskId: String
    let sessionId: String?
    let sessionTitle: String
    var onOpenLightbox: ((ScreenshotLightboxContext) -> Void)?
    var hidesSecondaryToggle: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var headerWidth: CGFloat = 0
    @State private var hoveredControl: String?

    static let columnWidth: CGFloat = 780

    private var backHelp: String {
        String(localized: "Back to \(sessionTitle)")
    }

    var body: some View {
        if let task = store.task(for: taskId) {
            VStack(spacing: 0) {
                header(task)
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
                FollowupConversationPane(
                    store: store,
                    task: task,
                    workbenchSessionId: sessionId,
                    maxContentWidth: Self.columnWidth,
                    onOpenScreenshotFilename: onOpenLightbox == nil ? nil : { filename in
                        openScreenshot(filename)
                    }
                )
                .id(task.id)
            }
            .background(K9Surface.canvasBackground(colorScheme))
        }
    }

    private func header(_ task: TaskRecord) -> some View {
        let isCompact = headerWidth > 0 && headerWidth < 640
        return HStack(alignment: .center, spacing: 10) {
            backButton
            VStack(alignment: .leading, spacing: 3) {
                breadcrumb(task)
                HStack(alignment: .center, spacing: 8) {
                    Text(task.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(task.title)
                    WorkbenchTaskStatusChip(task: task)
                }
            }
            Spacer(minLength: 8)
            actions(task, iconOnly: isCompact)
            if !hidesSecondaryToggle {
                K9FocusExpandButton(
                    isCollapsed: store.isSecondarySidebarCollapsed,
                    expandHelp: String(localized: "Expand Conversation (⌘B)"),
                    restoreHelp: String(localized: "Show Sessions (⌘B)"),
                    expandAccessibilityLabel: String(localized: "Expand Conversation"),
                    restoreAccessibilityLabel: String(localized: "Show Sessions")
                ) {
                    store.toggleSecondarySidebar()
                }
            }
        }
        .padding(.horizontal, isCompact ? 12 : 16)
        .frame(height: 54)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            headerWidth = width
        }
    }

    private var backButton: some View {
        let isHovered = hoveredControl == "back"
        return Button {
            store.closeWorkbenchSubConversation()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.94))
        .onHover { hovering in
            setHovered("back", hovering)
        }
        .help(backHelp)
        .accessibilityLabel(backHelp)
    }

    private func breadcrumb(_ task: TaskRecord) -> some View {
        let isParentHovered = hoveredControl == "parent"
        let parentMaxWidth = headerWidth > 0 ? min(280, max(90, headerWidth * 0.3)) : 280
        return HStack(alignment: .center, spacing: 5) {
            Button {
                store.closeWorkbenchSubConversation()
            } label: {
                Text(sessionTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isParentHovered ? Color.primary : K9TextColor.secondary)
                    .underline(isParentHovered, color: K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: parentMaxWidth, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                setHovered("parent", hovering)
            }
            .help(backHelp)
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(K9TextColor.tertiary.opacity(0.8))
                .accessibilityHidden(true)
            Text(task.displayBadgeTag)
                .font(K9Type.code)
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(task.id)
        }
    }

    private func actions(_ task: TaskRecord, iconOnly: Bool) -> some View {
        HStack(alignment: .center, spacing: 6) {
            if task.isRunningInRex {
                Button(role: .destructive) {
                    Task { await store.killTask(task.id) }
                } label: {
                    actionLabel(String(localized: "Stop"), symbolName: "stop.fill", iconOnly: iconOnly)
                }
                .buttonStyle(.bordered)
                .tint(K9Hue.red.solidFillColor)
                .controlSize(.small)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                .help(String(localized: "Stop the agent"))

                Button {
                    Task { await store.openTaskInLiveRex(task) }
                } label: {
                    actionLabel(String(localized: "Live Rex"), symbolName: "terminal", iconOnly: iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(String(localized: "Open Live Rex Terminal"))
            }
            if task.canOpenInRex {
                Button {
                    store.openInRex(for: task)
                } label: {
                    actionLabel(String(localized: "Open in Rex"), symbolName: "arrow.up.right.square", iconOnly: iconOnly)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(String(localized: "Open in Rex"))
            }
            Button {
                openTaskDetails(task)
            } label: {
                actionLabel(String(localized: "Task Details"), symbolName: "arrow.up.forward.square", iconOnly: iconOnly)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(String(localized: "View Task Details"))
        }
        .fixedSize()
    }

    @ViewBuilder
    private func actionLabel(_ title: String, symbolName: String, iconOnly: Bool) -> some View {
        if iconOnly {
            Image(systemName: symbolName)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 14, height: 14)
                .accessibilityLabel(title)
        } else {
            K9ActionButtonLabel(title: title, symbolName: symbolName, iconSize: 10, fontSize: 11.5)
        }
    }

    private func openTaskDetails(_ task: TaskRecord) {
        if store.inProgressTasks.contains(where: { $0.id == task.id }) {
            store.selectTab(.inProgress)
            store.selectTask(task.id)
        } else {
            store.jumpToTaskDetail(task)
        }
    }

    private func openScreenshot(_ filename: String) {
        guard let onOpenLightbox, let task = store.task(for: taskId) else { return }
        let artifacts = store.artifacts(for: task.id)
        let simulatorName = store.simulator(for: task.simulatorUdid ?? artifacts.runResult?.simulatorUdid)?.name
        if let context = ScreenshotLightboxContext(
            reference: filename,
            task: task,
            artifacts: artifacts,
            simulatorName: simulatorName,
            workbenchSessionId: sessionId
        ) {
            onOpenLightbox(context)
        }
    }

    private func setHovered(_ id: String, _ hovering: Bool) {
        withAnimation(K9Motion.hoverEase) {
            if hovering {
                hoveredControl = id
            } else if hoveredControl == id {
                hoveredControl = nil
            }
        }
    }
}

struct WorkbenchTaskStatusChip: View {
    let task: TaskRecord

    @Environment(\.colorScheme) private var colorScheme

    private var isActive: Bool {
        [TaskStatus.queued, .triaging, .running].contains(task.status)
    }

    private var label: String {
        task.status == .running && task.clampedProgress > 0
            ? "\(task.status.shortLabel) \(task.clampedProgress)%"
            : task.status.shortLabel
    }

    private var step: String? {
        guard isActive, let step = task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines), !step.isEmpty else {
            return nil
        }
        return step
    }

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Group {
                if isActive {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: task.status.symbolName)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(task.status.tone.symbolColor)
                }
            }
            .frame(width: 12, height: 12)
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(task.status.tone.textColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(
            Capsule()
                .fill(task.status.tone.hue == nil ? K9Surface.subtleFill(colorScheme) : task.status.tone.softBackgroundColor)
        )
        .fixedSize()
        .help(step ?? label)
    }
}

struct WorkbenchSubConversationsButton: View {
    let tasks: [TaskRecord]
    let onSelect: (TaskRecord) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isPresented = false
    @State private var isHovered = false
    @State private var hoveredTaskId: String?

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 11.5, weight: .medium))
                Text(String(tasks.count))
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(isHovered || isPresented ? Color.primary : K9TextColor.secondary)
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered || isPresented ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(String(localized: "Sub-conversations"))
        .accessibilityLabel(String(localized: "Sub-conversations"))
        .accessibilityValue(String(tasks.count))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            list
                .focusEffectDisabled()
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "Sub-conversations"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .padding(.horizontal, 6)
                .padding(.top, 2)
            if tasks.count > 8 {
                ScrollView(.vertical) {
                    rows
                }
                .frame(height: 360)
            } else {
                rows
            }
        }
        .padding(8)
        .frame(minWidth: 280, idealWidth: 360, maxWidth: 400)
    }

    private var rows: some View {
        VStack(spacing: 2) {
            ForEach(tasks) { task in
                row(task)
            }
        }
    }

    private func row(_ task: TaskRecord) -> some View {
        let isActive = [TaskStatus.queued, .triaging, .running].contains(task.status)
        let isHovered = hoveredTaskId == task.id
        return Button {
            isPresented = false
            onSelect(task)
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Group {
                    if isActive {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: task.status.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(task.status.tone.symbolColor)
                    }
                }
                .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(task.displayBadgeTag)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Text(task.status.shortLabel)
                    .font(K9Type.captionSemibold)
                    .monospacedDigit()
                    .foregroundStyle(task.status.tone.textColor)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredTaskId = hovering ? task.id : (hoveredTaskId == task.id ? nil : hoveredTaskId)
        }
        .help(String(localized: "Show \(task.id)"))
    }
}
