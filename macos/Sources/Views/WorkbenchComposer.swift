import AppKit
import SwiftUI

enum WorkbenchComposerTriggerKind: Equatable {
    case mention
    case command
}

struct WorkbenchComposerTrigger: Equatable {
    let kind: WorkbenchComposerTriggerKind
    let query: String
    let range: NSRange
}

enum WorkbenchEditorKey {
    case up
    case down
    case tab
    case enter
    case escape
}

final class WorkbenchEditorController {
    weak var textView: NSTextView?

    func focus() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    func replace(_ range: NSRange, with string: String) {
        guard let textView else { return }
        let length = (textView.string as NSString).length
        guard NSMaxRange(range) <= length else { return }
        if textView.shouldChangeText(in: range, replacementString: string) {
            textView.replaceCharacters(in: range, with: string)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: range.location + (string as NSString).length, length: 0))
        }
        focus()
    }

    func insertAtCaret(_ string: String) {
        guard let textView else { return }
        replace(textView.selectedRange(), with: string)
    }
}

final class WorkbenchTextView: NSTextView {
    var onPasteText: ((String) -> Bool)?
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            let callback = onFocusChange
            DispatchQueue.main.async { callback?(true) }
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted {
            let callback = onFocusChange
            DispatchQueue.main.async { callback?(false) }
        }
        return accepted
    }

    override func paste(_ sender: Any?) {
        if let text = NSPasteboard.general.string(forType: .string), onPasteText?(text) == true {
            return
        }
        pasteAsPlainText(sender)
    }
}

struct WorkbenchTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let controller: WorkbenchEditorController
    let accessibilityLabel: String
    let isEditable: Bool
    let onTrigger: (WorkbenchComposerTrigger?) -> Void
    let onKey: (WorkbenchEditorKey) -> Bool
    let onSubmit: () -> Void
    let onPasteText: (String) -> Bool
    let onFocusChange: (Bool) -> Void

    static let font = NSFont.systemFont(ofSize: 13)
    static let minHeight: CGFloat = 22
    static let maxHeight: CGFloat = 220

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = WorkbenchTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = Self.font
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.textContainerInset = NSSize(width: 0, height: 3)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.delegate = context.coordinator
        textView.string = text
        textView.setAccessibilityLabel(accessibilityLabel)

        scrollView.documentView = textView
        controller.textView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? WorkbenchTextView else { return }
        let coordinator = context.coordinator
        textView.onPasteText = { coordinator.parent.onPasteText($0) }
        textView.onFocusChange = { coordinator.parent.onFocusChange($0) }
        textView.isEditable = isEditable
        textView.setAccessibilityLabel(accessibilityLabel)
        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            DispatchQueue.main.async {
                coordinator.updateTrigger()
            }
        }
        coordinator.recalculateHeight()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: WorkbenchTextEditor
        weak var textView: NSTextView?

        init(parent: WorkbenchTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            recalculateHeight()
            updateTrigger()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            updateTrigger()
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertText("\n", replacementRange: textView.selectedRange())
                    return true
                }
                if parent.onKey(.enter) {
                    return true
                }
                parent.onSubmit()
                return true
            case #selector(NSResponder.moveUp(_:)):
                return parent.onKey(.up)
            case #selector(NSResponder.moveDown(_:)):
                return parent.onKey(.down)
            case #selector(NSResponder.insertTab(_:)):
                return parent.onKey(.tab)
            case #selector(NSResponder.cancelOperation(_:)):
                return parent.onKey(.escape)
            default:
                return false
            }
        }

        func recalculateHeight() {
            guard let textView, let container = textView.textContainer, let layoutManager = textView.layoutManager else { return }
            layoutManager.ensureLayout(for: container)
            let used = layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2
            let next = min(max(ceil(used), WorkbenchTextEditor.minHeight), WorkbenchTextEditor.maxHeight)
            if abs(next - parent.height) > 0.5 {
                DispatchQueue.main.async {
                    self.parent.height = next
                }
            }
        }

        func updateTrigger() {
            guard let textView else { return }
            guard !textView.hasMarkedText() else {
                parent.onTrigger(nil)
                return
            }
            let string = textView.string as NSString
            let selection = textView.selectedRange()
            guard selection.length == 0, selection.location <= string.length else {
                parent.onTrigger(nil)
                return
            }
            var start = selection.location
            while start > 0 {
                let character = string.character(at: start - 1)
                if let scalar = UnicodeScalar(character), CharacterSet.whitespacesAndNewlines.contains(scalar) {
                    break
                }
                start -= 1
            }
            let range = NSRange(location: start, length: selection.location - start)
            let token = string.substring(with: range)
            if token.hasPrefix("@") || token.hasPrefix("＠") {
                parent.onTrigger(WorkbenchComposerTrigger(kind: .mention, query: String(token.dropFirst()), range: range))
            } else if start == 0, token.hasPrefix("/") || token.hasPrefix("／") {
                parent.onTrigger(WorkbenchComposerTrigger(kind: .command, query: String(token.dropFirst()), range: range))
            } else {
                parent.onTrigger(nil)
            }
        }
    }
}

struct WorkbenchCommand: Identifiable {
    enum Action {
        case send(String)
        case fill(String)
        case newConversation
        case rename
        case archive
    }

    let id: String
    let title: String
    let symbolName: String
    let hue: K9Hue
    let action: Action
}

private enum WorkbenchComposerSuggestion: Identifiable {
    case task(TaskRecord)
    case command(WorkbenchCommand)

    var id: String {
        switch self {
        case .task(let task): return "task-\(task.id)"
        case .command(let command): return "command-\(command.id)"
        }
    }
}

struct WorkbenchComposer: View {
    @Bindable var store: K9Store
    let sessionId: String?
    let isBusy: Bool
    let history: [String]
    let focusRequest: Int

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("workbench.composer.mode") private var modeRaw = WorkbenchMode.act.rawValue
    @State private var editorHeight: CGFloat = WorkbenchTextEditor.minHeight
    @State private var isFocused = false
    @State private var trigger: WorkbenchComposerTrigger?
    @State private var dismissedTrigger: WorkbenchComposerTrigger?
    @State private var highlighted = 0
    @State private var historyIndex: Int?
    @State private var previewAttachmentId: UUID?
    @State private var controller = WorkbenchEditorController()

    private static let attachmentThreshold = 1200
    private static let attachmentLineThreshold = 15

    private var mode: WorkbenchMode {
        WorkbenchMode(rawValue: modeRaw) ?? .act
    }

    private var draftKey: String {
        store.workbenchDraftKey(sessionId)
    }

    private var draft: WorkbenchDraft {
        store.workbenchDrafts[draftKey] ?? WorkbenchDraft()
    }

    private var queued: WorkbenchOutgoing? {
        sessionId.flatMap { store.queuedWorkbenchMessages[$0] }
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { draft.text },
            set: { value in
                if let index = historyIndex, index < history.count, history[index] != value {
                    historyIndex = nil
                }
                updateDraft { $0.text = value }
            }
        )
    }

    private var attachedTasks: [TaskRecord] {
        draft.taskIds.compactMap { store.task(for: $0) }
    }

    private var canSubmit: Bool {
        !draft.isEmpty
            && store.connectionState.isConnected
            && !store.isSendingWorkbenchMessage
            && !(isBusy && queued != nil)
    }

    private var suggestions: [WorkbenchComposerSuggestion] {
        guard let trigger, trigger != dismissedTrigger else { return [] }
        switch trigger.kind {
        case .mention:
            return mentionCandidates(trigger.query).map { .task($0) }
        case .command:
            return commandCandidates(trigger.query).map { .command($0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 0)
                .overlay(alignment: .bottom) {
                    if !suggestions.isEmpty {
                        suggestionPopup
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 8)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .zIndex(1)
            card
        }
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: suggestions.map(\.id))
        .onChange(of: focusRequest) {
            controller.focus()
        }
        .onChange(of: trigger) {
            highlighted = 0
        }
        .onChange(of: sessionId) {
            historyIndex = nil
            trigger = nil
            dismissedTrigger = nil
            DispatchQueue.main.async {
                controller.focus()
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                controller.focus()
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if queued != nil || !attachedTasks.isEmpty || !draft.attachments.isEmpty {
                contextBar
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .transition(.opacity)
            }
            editor
                .padding(.horizontal, 14)
                .padding(.top, 11)
                .padding(.bottom, 6)
            toolbar
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(K9Surface.inputFill(colorScheme))
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.07), radius: 12, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(borderColor, lineWidth: isFocused ? 1 : 0.5)
        )
        .animation(K9Motion.hoverEase, value: isFocused)
    }

    private var borderColor: Color {
        if mode == .ask {
            return isFocused ? K9Hue.blue.symbolColor.opacity(0.7) : K9Hue.blue.borderColor
        }
        return isFocused ? Color.accentColor.opacity(0.55) : K9Surface.hairlineBorder(colorScheme)
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if draft.text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 13))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.top, 3)
                    .allowsHitTesting(false)
                    .lineLimit(1)
            }
            WorkbenchTextEditor(
                text: textBinding,
                height: $editorHeight,
                controller: controller,
                accessibilityLabel: String(localized: "Message to K9 Agent"),
                isEditable: store.connectionState.isConnected,
                onTrigger: { next in
                    if trigger != next {
                        trigger = next
                    }
                },
                onKey: handleKey,
                onSubmit: submit,
                onPasteText: handlePaste,
                onFocusChange: { focused in
                    if isFocused != focused {
                        isFocused = focused
                    }
                }
            )
            .frame(height: editorHeight)
        }
    }

    private var placeholder: String {
        if isBusy {
            return String(localized: "The agent is replying. Write the next message and it will be queued...")
        }
        if mode == .ask {
            return String(localized: "Read-only: ask or inspect, nothing will be changed...")
        }
        return String(localized: "Ask K9 Agent, or tell it what to start...")
    }

    private var contextBar: some View {
        WorkbenchFlowLayout(spacing: 6, lineSpacing: 6) {
            if let queued, let sessionId {
                contextChip(
                    symbolName: "clock.arrow.circlepath",
                    hue: .purple,
                    title: String(localized: "Queued"),
                    detail: firstLine(queued.text),
                    removeHelp: String(localized: "Cancel the queued message")
                ) {
                    cancelQueued(sessionId)
                }
            }
            ForEach(attachedTasks) { task in
                contextChip(
                    symbolName: task.status.symbolName,
                    hue: task.status.tone.hue,
                    title: task.displayBadgeTag,
                    detail: task.status.shortLabel,
                    monospacedTitle: true,
                    removeHelp: String(localized: "Remove this task")
                ) {
                    updateDraft { $0.taskIds.removeAll { $0 == task.id } }
                }
                .help(task.title)
            }
            ForEach(draft.attachments) { attachment in
                contextChip(
                    symbolName: "doc.plaintext",
                    hue: nil,
                    title: String(localized: "Pasted text"),
                    detail: String(localized: "\(attachment.lineCount) lines"),
                    removeHelp: String(localized: "Remove this attachment")
                ) {
                    updateDraft { $0.attachments.removeAll { $0.id == attachment.id } }
                }
                .onTapGesture {
                    previewAttachmentId = attachment.id
                }
                .popover(
                    isPresented: Binding(
                        get: { previewAttachmentId == attachment.id },
                        set: { if !$0 { previewAttachmentId = nil } }
                    ),
                    arrowEdge: .top
                ) {
                    ScrollView {
                        Text(attachment.text)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(width: 520, height: 320)
                }
                .help(String(localized: "Click to preview"))
            }
        }
    }

    private func contextChip(
        symbolName: String,
        hue: K9Hue?,
        title: String,
        detail: String,
        monospacedTitle: Bool = false,
        removeHelp: String,
        onRemove: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 5) {
            Image(systemName: symbolName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(hue?.symbolColor ?? K9TextColor.secondary)
            Text(title)
                .font(monospacedTitle ? .system(size: 11, weight: .medium, design: .monospaced) : .system(size: 11, weight: .medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(hue?.textColor ?? K9TextColor.tertiary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 180, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(K9TextColor.tertiary)
                    .frame(width: 14, height: 14)
                    .background(Circle().fill(K9Surface.hoverFill(colorScheme)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(removeHelp)
            .accessibilityLabel(removeHelp)
        }
        .padding(.leading, 7)
        .padding(.trailing, 4)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(hue?.softFillColor ?? K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(hue?.borderColor.opacity(0.6) ?? K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private var toolbar: some View {
        HStack(alignment: .center, spacing: 6) {
            modePicker
            toolbarButton(symbolName: "at", help: String(localized: "Mention a task (@)")) {
                startTrigger("@")
            }
            toolbarButton(symbolName: "slash.circle", help: String(localized: "Commands (/)")) {
                startTrigger("/")
            }
            Spacer(minLength: 8)
            Text(hint)
                .font(.system(size: 10.5))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .truncationMode(.head)
            if isBusy {
                Button {
                    Task { await store.stopWorkbench() }
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(K9Hue.red.solidFillColor))
                }
                .buttonStyle(K9PressableStyle(pressedScale: 0.92))
                .help(String(localized: "Stop the agent (⌘.)"))
                .accessibilityLabel(String(localized: "Stop"))
            }
            if !isBusy || !draft.isEmpty {
                submitButton
            }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            modeOption(.ask, title: String(localized: "Read-only"), symbolName: "eye", hue: .blue,
                       help: String(localized: "The agent only inspects and answers. Action tools are refused."))
            modeOption(.act, title: String(localized: "Act"), symbolName: "bolt.fill", hue: .purple,
                       help: String(localized: "The agent may start, stop and rerun tasks when you ask."))
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
    }

    private func modeOption(_ option: WorkbenchMode, title: String, symbolName: String, hue: K9Hue, help: String) -> some View {
        let isActive = mode == option
        return Button {
            withAnimation(K9Motion.hoverEase) {
                modeRaw = option.rawValue
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbolName)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isActive ? .semibold : .medium))
            }
            .foregroundStyle(isActive ? hue.textColor : K9TextColor.secondary)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? hue.softFillColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func toolbarButton(symbolName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(K9Surface.subtleFill(colorScheme))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!store.connectionState.isConnected)
        .help(help)
        .accessibilityLabel(help)
    }

    private var submitButton: some View {
        let queues = isBusy
        return Button(action: submit) {
            Group {
                if store.isSendingWorkbenchMessage {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                } else {
                    Image(systemName: queues ? "text.append" : "arrow.up")
                        .font(.system(size: queues ? 11 : 12, weight: .bold))
                        .foregroundStyle(canSubmit ? Color.white : K9TextColor.tertiary)
                }
            }
            .frame(width: 28, height: 28)
            .background(Circle().fill(canSubmit ? (queues ? K9Hue.purple.solidFillColor : Color.accentColor) : K9Surface.subtleFill(colorScheme)))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.92))
        .disabled(!canSubmit)
        .help(queues ? String(localized: "Queue this message (⏎)") : String(localized: "Send (⏎)"))
        .accessibilityLabel(queues ? String(localized: "Queue") : String(localized: "Send"))
    }

    private var hint: String {
        if !suggestions.isEmpty {
            return String(localized: "↑↓ to choose · ⏎ to pick · esc to close")
        }
        if isBusy {
            return queued == nil
                ? String(localized: "⏎ queues it for after this reply")
                : String(localized: "One message is already queued")
        }
        return String(localized: "⏎ to send · ⇧⏎ for a new line · ↑ for history")
    }

    private var suggestionPopup: some View {
        let items = suggestions
        let isMention = trigger?.kind == .mention
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: isMention ? "at" : "slash.circle")
                    .font(.system(size: 10, weight: .semibold))
                Text(isMention ? String(localized: "Mention a task") : String(localized: "Commands"))
                    .font(K9Type.captionSemibold)
                Spacer(minLength: 8)
                if isMention, let query = trigger?.query, !query.isEmpty {
                    Text(verbatim: "“\(query)”")
                        .font(.system(size: 10.5))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(K9TextColor.tertiary)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 5)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                suggestionRow(item, isHighlighted: index == highlighted)
                    .onHover { hovering in
                        if hovering {
                            highlighted = index
                        }
                    }
                    .onTapGesture {
                        pick(item)
                    }
            }
        }
        .padding(.bottom, 5)
        .frame(maxWidth: 520, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(K9Surface.canvasBackground(colorScheme))
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.14), radius: 18, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private func suggestionRow(_ item: WorkbenchComposerSuggestion, isHighlighted: Bool) -> some View {
        HStack(alignment: .center, spacing: 9) {
            switch item {
            case .task(let task):
                Image(systemName: task.status.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(task.status.tone.symbolColor)
                    .frame(width: 22, height: 22)
                Text(task.displayBadgeTag)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.primary)
                    .fixedSize()
                Text(task.title)
                    .font(.system(size: 12))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Text(task.status.shortLabel)
                    .font(K9Type.captionSemibold)
                    .foregroundStyle(task.status.tone.textColor)
                    .fixedSize()
            case .command(let command):
                Image(systemName: command.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(command.hue.symbolColor)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(command.hue.softFillColor)
                    )
                Text(verbatim: "/\(command.id)")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.primary)
                    .frame(width: 88, alignment: .leading)
                Text(command.title)
                    .font(.system(size: 12))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(commandKindLabel(command))
                    .font(.system(size: 10.5))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHighlighted ? Color.accentColor.opacity(colorScheme == .dark ? 0.26 : 0.14) : Color.clear)
        )
        .contentShape(Rectangle())
        .padding(.horizontal, 5)
    }

    private func commandKindLabel(_ command: WorkbenchCommand) -> String {
        switch command.action {
        case .send: return String(localized: "Asks now")
        case .fill: return String(localized: "Fills the box")
        case .newConversation, .rename, .archive: return String(localized: "Conversation")
        }
    }

    private var commands: [WorkbenchCommand] {
        var list: [WorkbenchCommand] = [
            WorkbenchCommand(id: "status", title: String(localized: "How is K9 doing right now?"), symbolName: "gauge.with.dots.needle.33percent", hue: .blue, action: .send(String(localized: "How is K9 doing right now?"))),
            WorkbenchCommand(id: "stuck", title: String(localized: "Which tasks are stuck or failed, and why?"), symbolName: "exclamationmark.triangle", hue: .red, action: .send(String(localized: "Which tasks are stuck or failed, and why?"))),
            WorkbenchCommand(id: "decisions", title: String(localized: "What is waiting on my decision?"), symbolName: "tray.full", hue: .amber, action: .send(String(localized: "What is waiting on my decision?"))),
            WorkbenchCommand(id: "logs", title: String(localized: "Anything unusual in the recent server log?"), symbolName: "text.magnifyingglass", hue: .cyan, action: .send(String(localized: "Anything unusual in the recent server log?"))),
            WorkbenchCommand(id: "implement", title: String(localized: "Implement Issue #"), symbolName: "hammer", hue: .purple, action: .fill(String(localized: "Implement Issue #"))),
            WorkbenchCommand(id: "verify", title: String(localized: "Verify PR # again"), symbolName: "checkmark.seal", hue: .green, action: .fill(String(localized: "Verify PR # again"))),
            WorkbenchCommand(id: "pause", title: String(localized: "Pause GitHub polling"), symbolName: "pause.circle", hue: .indigo, action: .fill(String(localized: "Pause GitHub polling"))),
            WorkbenchCommand(id: "resume", title: String(localized: "Resume GitHub polling"), symbolName: "play.circle", hue: .indigo, action: .fill(String(localized: "Resume GitHub polling"))),
            WorkbenchCommand(id: "sync", title: String(localized: "Sync with GitHub now"), symbolName: "arrow.triangle.2.circlepath", hue: .blue, action: .fill(String(localized: "Sync with GitHub now"))),
            WorkbenchCommand(id: "new", title: String(localized: "New Conversation"), symbolName: "square.and.pencil", hue: .purple, action: .newConversation)
        ]
        if sessionId != nil {
            list.append(WorkbenchCommand(id: "rename", title: String(localized: "Rename this conversation"), symbolName: "pencil", hue: .blue, action: .rename))
            if !isBusy {
                list.append(WorkbenchCommand(id: "archive", title: String(localized: "Archive this conversation"), symbolName: "archivebox", hue: .amber, action: .archive))
            }
        }
        return list
    }

    private func commandCandidates(_ query: String) -> [WorkbenchCommand] {
        let needle = query.lowercased()
        guard !needle.isEmpty else { return commands }
        return commands.filter { $0.id.hasPrefix(needle) || $0.title.lowercased().contains(needle) }
    }

    private func mentionCandidates(_ query: String) -> [TaskRecord] {
        let needle = query.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let attached = Set(draft.taskIds)
        let inProgress = Set(store.inProgressTasks.map(\.id))
        let matches = store.tasks.filter { task in
            guard task.status != .archived, !attached.contains(task.id) else { return false }
            guard !needle.isEmpty else { return true }
            return String(task.number).hasPrefix(needle)
                || task.id.lowercased().contains(needle)
                || task.title.lowercased().contains(needle)
                || task.displayBadgeTag.lowercased().contains(needle)
        }
        return Array(
            matches
                .sorted { lhs, rhs in
                    let lhsActive = inProgress.contains(lhs.id)
                    let rhsActive = inProgress.contains(rhs.id)
                    if lhsActive != rhsActive {
                        return lhsActive
                    }
                    return lhs.updatedAt > rhs.updatedAt
                }
                .prefix(8)
        )
    }

    private func handleKey(_ key: WorkbenchEditorKey) -> Bool {
        let items = suggestions
        if !items.isEmpty {
            switch key {
            case .up:
                highlighted = (highlighted - 1 + items.count) % items.count
                return true
            case .down:
                highlighted = (highlighted + 1) % items.count
                return true
            case .tab, .enter:
                pick(items[min(highlighted, items.count - 1)])
                return true
            case .escape:
                dismissedTrigger = trigger
                return true
            }
        }
        switch key {
        case .up:
            return recallHistory(older: true)
        case .down:
            return recallHistory(older: false)
        default:
            return false
        }
    }

    private func recallHistory(older: Bool) -> Bool {
        guard !history.isEmpty else { return false }
        if older {
            guard historyIndex != nil || draft.text.isEmpty else { return false }
            let next = min((historyIndex ?? -1) + 1, history.count - 1)
            historyIndex = next
            updateDraft { $0.text = history[next] }
            return true
        }
        guard let index = historyIndex else { return false }
        if index == 0 {
            historyIndex = nil
            updateDraft { $0.text = "" }
        } else {
            historyIndex = index - 1
            updateDraft { $0.text = history[index - 1] }
        }
        return true
    }

    private func handlePaste(_ text: String) -> Bool {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
        guard text.count > Self.attachmentThreshold || lines > Self.attachmentLineThreshold else { return false }
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            updateDraft { $0.attachments.append(WorkbenchAttachment(text: text)) }
        }
        return true
    }

    private func startTrigger(_ character: String) {
        controller.focus()
        if character == "/" {
            if draft.text.isEmpty {
                controller.insertAtCaret("/")
            } else {
                updateDraft { $0.text = "/" }
            }
        } else {
            let text = draft.text
            let needsSpace = !(text.isEmpty || text.hasSuffix(" ") || text.hasSuffix("\n"))
            controller.insertAtCaret(needsSpace ? " @" : "@")
        }
        controller.focus()
    }

    private func pick(_ item: WorkbenchComposerSuggestion) {
        guard let trigger else { return }
        switch item {
        case .task(let task):
            let reference = task.isLocal ? task.id : task.displayBadgeTag
            controller.replace(trigger.range, with: "\(reference) ")
            updateDraft { draft in
                if !draft.taskIds.contains(task.id) {
                    draft.taskIds.append(task.id)
                }
            }
        case .command(let command):
            controller.replace(trigger.range, with: "")
            run(command)
        }
        self.trigger = nil
    }

    private func run(_ command: WorkbenchCommand) {
        switch command.action {
        case .send(let text):
            send(WorkbenchOutgoing(text: text, taskIds: draft.taskIds, mode: .ask), clearing: true)
        case .fill(let text):
            modeRaw = WorkbenchMode.act.rawValue
            updateDraft { $0.text = text }
            controller.focus()
        case .newConversation:
            store.startWorkbenchConversation()
        case .rename:
            store.renamingWorkbenchSessionId = sessionId
        case .archive:
            if let sessionId {
                Task { await store.setWorkbenchSessionArchived(sessionId, archived: true) }
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        send(WorkbenchOutgoing(text: draft.composedText, taskIds: draft.taskIds, mode: mode), clearing: true)
    }

    private func send(_ outgoing: WorkbenchOutgoing, clearing: Bool) {
        guard store.connectionState.isConnected, !store.isSendingWorkbenchMessage else { return }
        let key = draftKey
        let previous = draft
        historyIndex = nil
        if clearing {
            store.workbenchDrafts[key] = WorkbenchDraft()
        }
        if isBusy, let sessionId {
            guard store.queuedWorkbenchMessages[sessionId] == nil else {
                store.workbenchDrafts[key] = previous
                return
            }
            store.queueWorkbenchMessage(outgoing, for: sessionId)
            return
        }
        let target = sessionId
        Task {
            let ok = await store.sendWorkbenchMessage(outgoing, to: target)
            if !ok, clearing, store.workbenchDrafts[key]?.isEmpty ?? true {
                store.workbenchDrafts[key] = previous
            }
        }
    }

    private func cancelQueued(_ sessionId: String) {
        guard let outgoing = store.cancelQueuedWorkbenchMessage(for: sessionId) else { return }
        if draft.isEmpty {
            updateDraft { draft in
                draft.text = outgoing.text
                draft.taskIds = outgoing.taskIds
            }
        }
    }

    private func updateDraft(_ change: (inout WorkbenchDraft) -> Void) {
        var next = store.workbenchDrafts[draftKey] ?? WorkbenchDraft()
        change(&next)
        store.workbenchDrafts[draftKey] = next
    }

    private func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.count > 60 ? "\(line.prefix(60))…" : line
    }
}

struct WorkbenchFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
