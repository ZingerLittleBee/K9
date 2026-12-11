import SwiftUI

struct WorkbenchAgentGlyph: View {
    let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(K9Hue.purple.symbolColor)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(K9Hue.purple.softFillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(K9Hue.purple.symbolColor.opacity(colorScheme == .dark ? 0.32 : 0.22), lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

struct WorkbenchAgentView: View {
    @Bindable var store: K9Store

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = ""
    @FocusState private var isComposerFocused: Bool

    private static let bottomAnchor = "workbench-bottom"
    private static let actionTools: Set<String> = [
        "enqueue_pr", "enqueue_issue", "start_task", "implement_issue", "rerun_task", "send_followup",
        "run_verify", "run_interrogate", "scan_comments", "stop_task", "hold_task", "unhold_task",
        "archive_task", "set_polling", "sync_now"
    ]

    private var state: WorkbenchState {
        store.workbench
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSend: Bool {
        !trimmedDraft.isEmpty
            && !state.busy
            && !store.isSendingWorkbenchMessage
            && store.connectionState.isConnected
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            conversation
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            composer
        }
        .background(K9Surface.canvasBackground(colorScheme))
        .onAppear {
            isComposerFocused = true
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            WorkbenchAgentGlyph(size: 22)
            Text(String(localized: "K9 Agent"))
                .font(.system(size: 13, weight: .semibold))
            if let provider = state.provider {
                K9MetaTag(text: provider, symbolName: "cpu", monospaced: true)
                    .help(String(localized: "Runs on the API channel's Anthropic provider"))
            } else {
                K9StatusBadge(
                    text: String(localized: "No Anthropic provider"),
                    tone: .amber,
                    symbolName: "exclamationmark.triangle.fill"
                )
            }
            Spacer(minLength: 8)
            if state.busy {
                Button {
                    Task { await store.stopWorkbench() }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Stop"), symbolName: "stop.fill", iconSize: 10, fontSize: 11.5)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button {
                Task { await store.resetWorkbench() }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "New Conversation"),
                    symbolName: "square.and.pencil",
                    iconSize: 10.5,
                    fontSize: 11.5
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(state.busy || state.messages.isEmpty || !store.connectionState.isConnected)
            .help(String(localized: "Clear this conversation and start over"))
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if state.messages.isEmpty {
                        introView
                    }
                    ForEach(state.messages) { message in
                        messageView(message)
                    }
                    if state.busy {
                        workingRow
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomAnchor)
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .onAppear {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
            .onChange(of: state.messages.count) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            }
            .onChange(of: state.busy) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            }
        }
    }

    private var introView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                WorkbenchAgentGlyph(size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "K9 Agent"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(String(localized: "Ask about any task, run or log, or tell it what to start. It works on local state only: merging, closing, publishing and pushing stay with you."))
                        .font(.system(size: 12))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                suggestionButton(String(localized: "How is K9 doing right now?"))
                suggestionButton(String(localized: "Which tasks are stuck or failed, and why?"))
                suggestionButton(String(localized: "What is waiting on my decision?"))
            }
            .padding(.leading, 44)
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func suggestionButton(_ text: String) -> some View {
        Button {
            draft = text
            isComposerFocused = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 10.5, weight: .medium))
                Text(text)
                    .font(.system(size: 12))
            }
            .foregroundStyle(K9TextColor.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(K9Surface.subtleFill(colorScheme))
            )
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.97))
        .help(String(localized: "Put this question in the message box"))
    }

    @ViewBuilder
    private func messageView(_ message: WorkbenchMessage) -> some View {
        switch message.role {
        case "user":
            userBubble(message)
        case "tool":
            toolRow(message)
        case "error":
            noticeRow(message)
        default:
            assistantBlock(message)
        }
    }

    private func userBubble(_ message: WorkbenchMessage) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: 80)
            Text(message.text)
                .font(.system(size: 12.5))
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 11)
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
    }

    private func assistantBlock(_ message: WorkbenchMessage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            WorkbenchAgentGlyph(size: 22)
            K9MarkdownBody(markdown: message.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func toolRow(_ message: WorkbenchMessage) -> some View {
        let ok = message.toolOk != false
        let name = message.toolName ?? ""
        let isAction = Self.actionTools.contains(name)
        let linkedTask = message.taskId.flatMap { store.task(for: $0) }

        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: ok ? (isAction ? "bolt.fill" : "magnifyingglass") : "exclamationmark.triangle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ok ? (isAction ? K9Hue.purple.symbolColor : K9TextColor.tertiary) : K9Hue.red.symbolColor)
                .frame(width: 14)
            Text(toolTitle(name))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ok ? K9TextColor.secondary : K9Hue.red.textColor)
                .fixedSize()
            if !message.text.isEmpty {
                Text(message.text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(ok ? K9TextColor.tertiary : K9Hue.red.textColor)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
            }
            if let linkedTask {
                Button(String(localized: "Open")) {
                    open(linkedTask)
                }
                .buttonStyle(.link)
                .font(.system(size: 11, weight: .medium))
                .help(String(localized: "Show \(linkedTask.id)"))
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 32)
    }

    private func noticeRow(_ message: WorkbenchMessage) -> some View {
        let isFailure = message.code == "failed"
        let text: String = {
            switch message.code {
            case "stopped":
                return String(localized: "Stopped.")
            case "step_limit":
                return String(localized: "Paused after 12 tool steps. Send a message to let it continue.")
            case "truncated":
                return String(localized: "The reply was cut off at the output limit.")
            default:
                return String(localized: "The agent hit an error: \(message.text)")
            }
        }()

        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: isFailure ? "exclamationmark.triangle.fill" : "info.circle")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isFailure ? K9Hue.red.symbolColor : K9TextColor.tertiary)
                .frame(width: 14)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(isFailure ? K9Hue.red.textColor : K9TextColor.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.leading, 32)
    }

    private var workingRow: some View {
        HStack(alignment: .center, spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(String(localized: "Working..."))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
        }
        .padding(.leading, 32)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(
                String(localized: "Ask K9 Agent, or tell it what to start..."),
                text: $draft,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .lineLimit(1...6)
            .focused($isComposerFocused)
            .onSubmit(send)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(K9Surface.inputFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isComposerFocused ? Color.accentColor.opacity(0.65) : K9Surface.hairlineBorder(colorScheme),
                        lineWidth: isComposerFocused ? 1 : 0.5
                    )
            )
            .disabled(!store.connectionState.isConnected)

            Button(action: send) {
                K9ActionButtonLabel(
                    title: String(localized: "Send"),
                    symbolName: "paperplane.fill",
                    iconSize: 10.5,
                    fontSize: 11.5,
                    weight: .semibold,
                    isLoading: store.isSendingWorkbenchMessage
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .fixedSize()
            .disabled(!canSend)
        }
        .frame(maxWidth: 760)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard canSend else { return }
        let message = trimmedDraft
        draft = ""
        Task {
            let ok = await store.sendWorkbenchMessage(message)
            if !ok && draft.isEmpty {
                draft = message
            }
        }
    }

    private func open(_ task: TaskRecord) {
        if store.inProgressTasks.contains(where: { $0.id == task.id }) {
            store.selectTab(.inProgress)
            store.selectTask(task.id)
        } else {
            store.jumpToTaskDetail(task)
        }
    }

    private func toolTitle(_ name: String) -> String {
        switch name {
        case "get_overview": return String(localized: "Checked the overview")
        case "list_tasks": return String(localized: "Listed tasks")
        case "get_task": return String(localized: "Read a task")
        case "read_logs": return String(localized: "Read the server log")
        case "enqueue_pr": return String(localized: "Enqueued a PR")
        case "enqueue_issue": return String(localized: "Enqueued an issue")
        case "start_task": return String(localized: "Started a task")
        case "implement_issue": return String(localized: "Started an implementation")
        case "rerun_task": return String(localized: "Reran a task")
        case "send_followup": return String(localized: "Sent a follow-up")
        case "run_verify": return String(localized: "Queued verification")
        case "run_interrogate": return String(localized: "Queued an adversarial review")
        case "scan_comments": return String(localized: "Rescanned comments")
        case "stop_task": return String(localized: "Stopped a task")
        case "hold_task": return String(localized: "Put a task on hold")
        case "unhold_task": return String(localized: "Took a task off hold")
        case "archive_task": return String(localized: "Archived a task")
        case "set_polling": return String(localized: "Changed polling")
        case "sync_now": return String(localized: "Synced now")
        default: return name
        }
    }
}
