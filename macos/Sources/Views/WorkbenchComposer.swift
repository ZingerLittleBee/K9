import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
    var holdsFocus = true

    func focus() {
        guard let textView, textView.isSelectable else { return }
        textView.window?.makeFirstResponder(textView)
    }

    func resignFocus() {
        guard let textView, let window = textView.window, window.firstResponder === textView else { return }
        window.makeFirstResponder(nil)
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

    func insertAfterSelection(_ string: String) {
        guard let textView else { return }
        replace(NSRange(location: NSMaxRange(textView.selectedRange()), length: 0), with: string)
    }

    @discardableResult
    func insertPaths(_ paths: [String], atCaret: Bool = false) -> Bool {
        guard let textView, !paths.isEmpty else { return false }
        let range = atCaret
            ? textView.selectedRange()
            : NSRange(location: NSMaxRange(textView.selectedRange()), length: 0)
        let formatted = K9ComposerPathFormatter.spacedInsertion(for: paths, in: textView.string, range: range)
        guard !formatted.isEmpty else { return false }
        replace(range, with: formatted)
        return true
    }
}

final class WorkbenchTextView: NSTextView {
    var onPasteText: ((String) -> Bool)?
    var onPasteFiles: ((NSPasteboard) -> Bool)?
    var onDropFiles: ((NSPasteboard) -> Bool)?
    var onWidthChange: (() -> Void)?
    var onDropTargetChange: ((Bool) -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    var onMarkedTextChange: ((Bool) -> Void)?
    var onMarkedTextLayoutChange: (() -> Void)?
    var onSubmitNow: (() -> Void)?
    var isUpdatingFromSwiftUI = false
    weak var controller: WorkbenchEditorController?
    private var lastMeasuredWidth: CGFloat = 0
    private var lastReportedHasMarkedText = false

    func syncMarkedTextState(deferred: Bool = false) {
        let marked = hasMarkedText()
        guard marked != lastReportedHasMarkedText else { return }
        lastReportedHasMarkedText = marked
        if deferred {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onMarkedTextChange?(self.hasMarkedText())
            }
        } else {
            onMarkedTextChange?(marked)
        }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        syncMarkedTextState()
        onMarkedTextLayoutChange?()
    }

    override func unmarkText() {
        super.unmarkText()
        syncMarkedTextState()
        onMarkedTextLayoutChange?()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        syncMarkedTextState()
    }

    override func doCommand(by selector: Selector) {
        super.doCommand(by: selector)
        syncMarkedTextState()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.shift, .option, .control, .command])
        guard modifiers == .command, event.keyCode == 36 || event.keyCode == 76,
              window?.firstResponder === self, isEditable, !hasMarkedText(), let onSubmitNow
        else {
            return super.performKeyEquivalent(with: event)
        }
        onSubmitNow()
        return true
    }

    override var acceptsFirstResponder: Bool {
        controller?.holdsFocus != false && super.acceptsFirstResponder
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            syncMarkedTextState(deferred: isUpdatingFromSwiftUI)
            if isUpdatingFromSwiftUI {
                DispatchQueue.main.async { [weak self] in
                    self?.onFocusChange?(false)
                }
            } else {
                onFocusChange?(false)
            }
        }
        return resigned
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if abs(newSize.width - lastMeasuredWidth) > 0.5 {
            lastMeasuredWidth = newSize.width
            onWidthChange?()
        }
    }

    private func takesFiles(from sender: NSDraggingInfo) -> Bool {
        guard isEditable, onDropFiles != nil else { return false }
        let pasteboard = sender.draggingPasteboard
        return pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || K9ComposerPasteboardExtractor.hasPasteableImage(in: pasteboard)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard takesFiles(from: sender) else {
            return super.draggingEntered(sender)
        }
        onDropTargetChange?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard takesFiles(from: sender) else {
            return super.draggingUpdated(sender)
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargetChange?(false)
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        takesFiles(from: sender) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTargetChange?(false)
        guard takesFiles(from: sender) else {
            return super.performDragOperation(sender)
        }
        return onDropFiles?(sender.draggingPasteboard) ?? false
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), isEditable {
            let pasteboard = NSPasteboard.general
            if pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                || K9ComposerPasteboardExtractor.hasPasteableImage(in: pasteboard) {
                return true
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    override func paste(_ sender: Any?) {
        let pasteboard = NSPasteboard.general
        if isEditable, onPasteFiles?(pasteboard) == true {
            return
        }
        if let text = pasteboard.string(forType: .string), onPasteText?(text) == true {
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
    let fontSize: CGFloat
    var maxHeight: CGFloat = WorkbenchTextEditor.maxHeight
    let onTrigger: (WorkbenchComposerTrigger?) -> Void
    let onKey: (WorkbenchEditorKey) -> Bool
    let onSubmit: () -> Void
    let onSubmitNow: () -> Void
    let onPasteText: (String) -> Bool
    let onPasteFiles: (NSPasteboard) -> Bool
    let onDropFiles: (NSPasteboard) -> Bool
    let onDropTargetChange: (Bool) -> Void
    var onFocusChange: ((Bool) -> Void)? = nil
    var onMarkedTextChange: ((Bool) -> Void)? = nil

    static let verticalInset: CGFloat = 3
    static let minHeight: CGFloat = 22
    static let maxHeight: CGFloat = 220

    static func singleLineHeight(fontSize: CGFloat) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize)]
        let latin = NSAttributedString(string: "Ag", attributes: attributes).size().height
        let cjk = NSAttributedString(string: "中", attributes: attributes).size().height
        return max(minHeight, ceil(max(latin, cjk) + verticalInset * 2))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = WorkbenchTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: fontSize)
        textView.textColor = K9TextColor.primaryNSColor
        textView.insertionPointColor = .controlAccentColor
        textView.textContainerInset = NSSize(width: 0, height: Self.verticalInset)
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
        var draggedTypes = textView.registeredDraggedTypes
        for type in [NSPasteboard.PasteboardType.fileURL, .URL, .string] where !draggedTypes.contains(type) {
            draggedTypes.append(type)
        }
        textView.registerForDraggedTypes(draggedTypes)

        scrollView.documentView = textView
        controller.textView = textView
        textView.controller = controller
        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.singleLineHeight = Self.singleLineHeight(fontSize: fontSize)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? WorkbenchTextView else { return }
        textView.isUpdatingFromSwiftUI = true
        defer { textView.isUpdatingFromSwiftUI = false }
        let coordinator = context.coordinator
        textView.onSubmitNow = { coordinator.parent.onSubmitNow() }
        textView.onPasteText = { coordinator.parent.onPasteText($0) }
        textView.onPasteFiles = { coordinator.parent.onPasteFiles($0) }
        textView.onDropFiles = { coordinator.parent.onDropFiles($0) }
        textView.onWidthChange = { coordinator.recalculateHeight() }
        textView.onDropTargetChange = { coordinator.parent.onDropTargetChange($0) }
        textView.onFocusChange = { coordinator.parent.onFocusChange?($0) }
        textView.onMarkedTextChange = { coordinator.parent.onMarkedTextChange?($0) }
        textView.onMarkedTextLayoutChange = { coordinator.recalculateHeight() }
        let enabled = context.environment.isEnabled
        textView.isEditable = isEditable && enabled
        textView.isSelectable = enabled
        if !enabled, textView.window?.firstResponder === textView {
            textView.window?.makeFirstResponder(nil)
        }
        if textView.accessibilityLabel() != accessibilityLabel {
            textView.setAccessibilityLabel(accessibilityLabel)
        }
        var needsHeightRecalc = !coordinator.hasMeasuredInitialHeight
        if textView.font?.pointSize != fontSize {
            textView.font = .systemFont(ofSize: fontSize)
            coordinator.singleLineHeight = Self.singleLineHeight(fontSize: fontSize)
            needsHeightRecalc = true
        }
        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            needsHeightRecalc = true
            DispatchQueue.main.async {
                coordinator.updateTrigger()
            }
        }
        textView.syncMarkedTextState(deferred: true)
        if abs(textView.bounds.width - coordinator.lastMeasuredWidth) > 0.5 {
            needsHeightRecalc = true
        }
        if needsHeightRecalc {
            coordinator.recalculateHeight()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: WorkbenchTextEditor
        weak var scrollView: NSScrollView?
        weak var textView: NSTextView?
        var singleLineHeight: CGFloat = 0
        var hasMeasuredInitialHeight = false
        var lastMeasuredWidth: CGFloat = 0

        init(parent: WorkbenchTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            (textView as? WorkbenchTextView)?.syncMarkedTextState()
            recalculateHeight()
            updateTrigger()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            updateTrigger()
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if textView.hasMarkedText() {
                return false
            }
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                let modifiers = NSApp.currentEvent?.modifierFlags.intersection([.shift, .option, .control, .command]) ?? []
                if modifiers.contains(.shift) || modifiers.contains(.option) || modifiers.contains(.control) {
                    textView.insertText("\n", replacementRange: textView.selectedRange())
                    return true
                }
                if parent.onKey(.enter) {
                    return true
                }
                parent.onSubmit()
                return true
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
                 #selector(NSResponder.insertLineBreak(_:)):
                textView.insertText("\n", replacementRange: textView.selectedRange())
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
            hasMeasuredInitialHeight = true
            lastMeasuredWidth = textView.bounds.width
            layoutManager.ensureLayout(for: container)
            let used = ceil(layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2)
            let measured = max(used, singleLineHeight)
            let cap = parent.maxHeight
            let next = min(max(measured, WorkbenchTextEditor.minHeight), cap)
            let shouldScroll = measured > cap + 1
            if let scrollView, scrollView.hasVerticalScroller != shouldScroll {
                scrollView.hasVerticalScroller = shouldScroll
            }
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
        case compact(String?)
        case archive
    }

    let id: String
    let title: String
    let action: Action
}

enum WorkbenchDropItem: Transferable, Sendable {
    case image(Data, suggestedName: String?)
    case file(URL)
    case text(String)

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let url = received.file
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let data = try Data(contentsOf: url)
            return .image(data, suggestedName: url.lastPathComponent)
        }
        DataRepresentation(importedContentType: .image) { data in
            .image(data, suggestedName: nil)
        }
        ProxyRepresentation(importing: { (url: URL) in
            url.isFileURL ? WorkbenchDropItem.file(url) : WorkbenchDropItem.text(url.absoluteString)
        })
        ProxyRepresentation(importing: { (text: String) in
            WorkbenchDropItem.text(text)
        })
    }
}

struct WorkbenchDropBatch: Identifiable {
    let id = UUID()
    let items: [WorkbenchDropItem]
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
    var autoFocus: Bool = true
    var holdsFocus: Bool = true
    var compact: Bool = false
    var externalDrop: WorkbenchDropBatch? = nil
    var onConsumeExternalDrop: (() -> Void)? = nil
    var onNewConversation: (() -> Void)? = nil
    var onCompact: ((String?) -> Void)? = nil
    var onFocusChange: ((Bool) -> Void)? = nil
    var onUserInteraction: (() -> Void)? = nil
    var onEscapeWhenIdle: (() -> Void)? = nil
    var contextPrefix: String? = nil
    var contextTaskId: String? = nil
    var onDidSend: (() -> Void)? = nil
    var viewing: WorkbenchViewing? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editorHeight: CGFloat = WorkbenchTextEditor.singleLineHeight(fontSize: K9TextStyle.body.pointSize)
    @State private var trigger: WorkbenchComposerTrigger?
    @State private var dismissedTrigger: WorkbenchComposerTrigger?
    @State private var highlighted = 0
    @State private var historyIndex: Int?
    @State private var previewAttachmentId: UUID?
    @State private var controller = WorkbenchEditorController()
    @State private var isDropTargeted = false
    @State private var hasMarkedText = false
    @State private var imageTasks: [UUID: Task<Void, Never>] = [:]
    @State private var composerWidth: CGFloat = 680
    @State private var spaceAbove: CGFloat = 480
    @State private var highlightStep = 0

    nonisolated static let popupSpace = "k9.workbench.composer.popup"
    private static let suggestionRowHeight: CGFloat = 32
    private static let attachmentThreshold = 1200
    private static let attachmentLineThreshold = 15
    private static let maxTextFileBytes = 256 * 1024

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
                onUserInteraction?()
            }
        )
    }

    private var attachedTasks: [TaskRecord] {
        draft.taskIds.compactMap { store.task(for: $0) }
    }

    private var isCompacting: Bool {
        sessionId.map { store.compactingWorkbenchSessionIds.contains($0) } ?? false
    }

    private var canSubmit: Bool {
        canSend && !(isBusy && queued != nil)
    }

    private var canSend: Bool {
        draft.canSend
            && store.connectionState.isConnected
            && !store.isSendingWorkbenchMessage
            && !isCompacting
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
        let _ = controller.holdsFocus = holdsFocus
        VStack(spacing: 0) {
            Color.clear
                .frame(height: 0)
                .overlay(alignment: .bottom) {
                    if !suggestions.isEmpty {
                        suggestionPopup
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 8)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.frame(in: .named(Self.popupSpace)).minY.rounded()
                } action: { space in
                    spaceAbove = space
                }
                .zIndex(1)
            card
        }
        .padding(.horizontal, -K9Layout.raisedInset)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: suggestions.map(\.id))
        .onChange(of: focusRequest) {
            if focusRequest > 0 {
                controller.focus()
            }
        }
        .onChange(of: holdsFocus) {
            if !holdsFocus {
                controller.resignFocus()
            }
        }
        .onChange(of: trigger) {
            highlighted = 0
            highlightStep += 1
        }
        .onChange(of: sessionId) {
            historyIndex = nil
            trigger = nil
            dismissedTrigger = nil
            if autoFocus {
                DispatchQueue.main.async {
                    controller.focus()
                }
            }
        }
        .onAppear {
            if autoFocus {
                DispatchQueue.main.async {
                    controller.focus()
                }
            }
        }
        .onChange(of: externalDrop?.id, initial: true) {
            guard let batch = externalDrop else { return }
            _ = handleDrop(batch.items)
            onConsumeExternalDrop?()
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let queued, let sessionId {
                queuedRow(queued, sessionId: sessionId)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
            if !draft.images.isEmpty {
                K9ComposerImageStrip(attachments: draft.images, onRemove: removeImage)
                    .padding(.horizontal, 10)
                    .padding(.top, 10)
                    .transition(.opacity)
            }
            if viewing != nil || !attachedTasks.isEmpty || !draft.attachments.isEmpty {
                contextBar
                    .padding(.horizontal, 10)
                    .padding(.top, draft.images.isEmpty ? 10 : 6)
                    .transition(.opacity)
            }
            editor
                .padding(.horizontal, K9Layout.raisedInset)
                .padding(.top, compact ? 8 : 12)
                .padding(.bottom, compact ? 4 : 6)
            toolbar
                .padding(.horizontal, compact ? 6 : 8)
                .padding(.bottom, compact ? 6 : 8)
        }
        .k9ComposerSurface(isDropTargeted: isDropTargeted)
        .dropDestination(for: WorkbenchDropItem.self) { items, _ in
            handleDrop(items)
        } isTargeted: { targeted in
            isDropTargeted = targeted && store.connectionState.isConnected
        }
        .animation(K9Motion.hoverEase, value: isDropTargeted)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: draft.images.map(\.id))
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: queued != nil)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - composerWidth) >= 1 {
                composerWidth = width
            }
        }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if draft.text.isEmpty && !hasMarkedText {
                Text(placeholder)
                    .font(.k9(compact ? .caption : .body))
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
                fontSize: (compact ? K9TextStyle.caption : K9TextStyle.body).pointSize,
                maxHeight: compact ? 116 : WorkbenchTextEditor.maxHeight,
                onTrigger: { next in
                    if trigger != next {
                        trigger = next
                    }
                },
                onKey: handleKey,
                onSubmit: { submit() },
                onSubmitNow: submitNow,
                onPasteText: handlePaste,
                onPasteFiles: { receivePasteboard($0, atCaret: true) },
                onDropFiles: { receivePasteboard($0, atCaret: false) },
                onDropTargetChange: { targeted in
                    isDropTargeted = targeted && store.connectionState.isConnected
                },
                onFocusChange: { focused in
                    onFocusChange?(focused)
                },
                onMarkedTextChange: { marked in
                    if hasMarkedText != marked {
                        hasMarkedText = marked
                    }
                }
            )
            .frame(height: editorHeight)
        }
    }

    private var placeholder: String {
        if isCompacting {
            return String(localized: "Summarizing earlier messages…")
        }
        if isBusy {
            return String(localized: "Write the next message to queue it")
        }
        return String(localized: "Ask K9 Agent, or tell it what to start")
    }

    private var contextBar: some View {
        K9FlowLayout(spacing: 6, lineSpacing: 6) {
            if let viewing, let task = store.task(for: viewing.taskId) {
                K9ContextChip(
                    symbolName: "eye",
                    title: String(localized: "Looking at \(task.workbenchReferenceLabel)"),
                    detail: viewing.item ?? Self.viewTitle(viewing.view),
                    removeLabel: String(localized: "Stop Sharing This View"),
                    onRemove: { store.isWorkbenchViewingShared = false }
                )
                .help(String(localized: "K9 knows which task and screen you mean by “this”."))
            }
            ForEach(attachedTasks) { task in
                K9ContextChip(
                    symbolName: task.status.symbolName,
                    symbolColor: task.status.tone.symbolColor,
                    title: task.displayTag,
                    detail: task.status.displayLabel,
                    removeLabel: String(localized: "Remove Task"),
                    onRemove: {
                        updateDraft { $0.taskIds.removeAll { $0 == task.id } }
                    }
                )
                .help(task.title)
            }
            ForEach(draft.attachments) { attachment in
                K9ContextChip(
                    symbolName: attachment.filename == nil ? "doc.plaintext" : "doc.text",
                    title: attachment.filename ?? String(localized: "Pasted Text"),
                    detail: String(localized: "\(attachment.lineCount) lines"),
                    removeLabel: String(localized: "Remove Attachment"),
                    onOpen: { previewAttachmentId = attachment.id },
                    onRemove: {
                        updateDraft { $0.attachments.removeAll { $0.id == attachment.id } }
                    }
                )
                .popover(
                    isPresented: Binding(
                        get: { previewAttachmentId == attachment.id },
                        set: { if !$0 { previewAttachmentId = nil } }
                    ),
                    arrowEdge: .top
                ) {
                    ScrollView {
                        Text(attachment.text)
                            .font(.k9(.meta, design: .monospaced))
                            .foregroundStyle(K9TextColor.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .frame(minWidth: 280, idealWidth: 440, maxWidth: 520, minHeight: 220, idealHeight: 320)
                    .focusEffectDisabled()
                }
                .help(String(localized: "Click to preview."))
            }
        }
    }

    private func queuedRow(_ queued: WorkbenchOutgoing, sessionId: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "clock")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .accessibilityHidden(true)
                Text(String(localized: "Queued"))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize()
                Text(queuedDetail(queued))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(queued.text)
                K9TextButton(title: String(localized: "Send Now"), disabledReason: store.offlineReason) {
                    store.sendQueuedWorkbenchMessage(for: sessionId, now: true)
                }
                .fixedSize()
                .disabled(store.isSendingWorkbenchMessage)
                .help(sendNowHelp)
                K9RowHoverButton(symbolName: "xmark", help: String(localized: "Cancel Queued Message")) {
                    cancelQueued(sessionId)
                }
            }
            .padding(.leading, K9Layout.raisedInset)
            .padding(.trailing, compact ? 6 : 8)
            .padding(.vertical, 4)
            Rectangle()
                .fill(K9Surface.hairlineBorder(colorScheme))
                .frame(height: 0.5)
        }
    }

    private var sendNowHelp: String {
        String(localized: "K9 stops writing and reads this message next. If a step is running, K9 finishes that step first. (⌘⏎)")
    }

    private static func viewTitle(_ view: WorkbenchTaskView) -> String {
        switch view {
        case .result: return String(localized: "Result")
        case .screenshots: return String(localized: "Screenshots")
        case .changes: return String(localized: "Changes")
        case .chat: return String(localized: "Conversation")
        }
    }

    private var contextUsage: WorkbenchContextUsage? {
        guard let usage = store.workbenchContextUsage(for: sessionId), usage.triggerTokens > 0 else {
            return nil
        }
        return usage
    }

    private var toolbar: some View {
        let usage = contextUsage
        let extraWidth: CGFloat = usage == nil ? 0 : K9TextScale.shared.scaled(56)
        let minimumContextWidth = max(220, K9TextScale.shared.scaled(200))
        return HStack(alignment: .center, spacing: 4) {
            toolbarButton(symbolName: "paperclip", label: String(localized: "Attach Files or Folders…")) {
                presentAttachPanel()
            }
            toolbarButton(symbolName: "at", label: String(localized: "Mention a Task"), shortcut: "@") {
                startTrigger("@")
            }
            toolbarButton(symbolName: "slash.circle", label: String(localized: "Commands"), shortcut: "/") {
                startTrigger("/")
            }
            Spacer(minLength: 8)
            if let hint, composerWidth >= 420 + extraWidth {
                Text(hint)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(minHeight: 28, alignment: .center)
                    .padding(.trailing, 6)
            } else if let provider = store.workbench.provider, composerWidth >= 360 + extraWidth {
                Text(verbatim: K9HarnessMark.modelTitle(for: provider))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.trailing, 6)
                    .help(String(localized: "Runs on the first ready Anthropic, Gemini or ChatGPT provider."))
            }
            if let usage, composerWidth >= minimumContextWidth {
                contextIndicator(usage)
            }
            if isBusy {
                K9ComposerActionButton(
                    role: .stop,
                    symbolName: "stop.fill",
                    label: String(localized: "Stop K9 Agent"),
                    shortcut: "⌘.",
                    disabledReason: store.offlineReason
                ) {
                    Task { await store.stopWorkbench(sessionId: sessionId) }
                }
            }
            if !isBusy || !draft.isEmpty {
                submitButton
            }
        }
    }

    private func contextIndicator(_ usage: WorkbenchContextUsage) -> some View {
        let ringSize = K9TextScale.shared.scaled(12)
        let textColor = usage.tone == .gray ? K9TextColor.tertiary : usage.tone.textColor
        return HStack(alignment: .center, spacing: 4) {
            ZStack {
                Circle()
                    .stroke(K9Surface.hairlineBorder(colorScheme), lineWidth: 1.5)
                if usage.fraction > 0 {
                    Circle()
                        .trim(from: 0, to: CGFloat(usage.fraction))
                        .stroke(
                            usage.tone.symbolColor,
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }
            }
            .padding(0.75)
            .frame(width: ringSize, height: ringSize)
            .accessibilityHidden(true)
            Text(verbatim: "\(usage.percent)%")
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(textColor)
        }
        .fixedSize()
        .frame(minHeight: 28, alignment: .center)
        .padding(.trailing, 6)
        .contentShape(Rectangle())
        .help(contextHelp(usage))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(contextAccessibilityLabel(usage))
    }

    private func contextHelp(_ usage: WorkbenchContextUsage) -> String {
        [
            String(localized: "Context: \(usage.formattedTokens) / \(usage.formattedTriggerTokens) (\(usage.percent)%)"),
            String(localized: "Earlier messages are summarized automatically near \(usage.formattedTriggerTokens).")
        ].joined(separator: "\n")
    }

    private func contextAccessibilityLabel(_ usage: WorkbenchContextUsage) -> String {
        String(localized: "Context \(usage.percent)%, \(usage.formattedTokens) of \(usage.formattedTriggerTokens)")
    }

    private func toolbarButton(
        symbolName: String,
        label: String,
        shortcut: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        K9IconButton(
            symbolName: symbolName,
            label: label,
            shortcut: shortcut,
            size: .large,
            disabledReason: store.offlineReason,
            action: action
        )
        .disabled(store.offlineReason != nil)
    }

    private var submitButton: some View {
        let sendsNow = isBusy && !isCompacting && queued != nil
        let queues = isBusy && !isCompacting && !sendsNow
        return K9ComposerActionButton(
            role: .submit,
            symbolName: queues ? "text.append" : "arrow.up",
            label: sendsNow ? String(localized: "Send Now") : (queues ? String(localized: "Queue") : String(localized: "Send")),
            shortcut: "⏎",
            help: submitHelp,
            isLoading: store.isSendingWorkbenchMessage,
            disabledReason: store.offlineReason ?? (isCompacting ? String(localized: "Summarizing earlier messages…") : nil)
        ) {
            submit(now: sendsNow)
        }
        .disabled(!canSend)
    }

    private var submitHelp: String? {
        guard isBusy && !isCompacting else { return nil }
        return queued == nil ? String(localized: "Queue this message (⏎), or send it now (⌘⏎).") : sendNowHelp
    }

    private var hint: String? {
        if !suggestions.isEmpty {
            return String(localized: "↑↓ to choose · ⏎ to pick · Esc to close")
        }
        if isCompacting {
            return nil
        }
        if isBusy {
            return queued == nil
                ? String(localized: "⏎ to queue · ⌘⏎ to send now")
                : String(localized: "⌘⏎ to send now")
        }
        return nil
    }

    private var suggestionPopup: some View {
        let items = suggestions
        let isMention = trigger?.kind == .mention
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(isMention ? String(localized: "Mention a Task") : String(localized: "Commands"))
                    .font(.k9(.meta, weight: .semibold))
                Spacer(minLength: 8)
                if isMention, let query = trigger?.query, !query.isEmpty {
                    Text(verbatim: "“\(query)”")
                        .font(.k9(.meta))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(K9TextColor.secondary)
            .padding(.horizontal, K9Layout.raisedInset)
            .padding(.top, 10)
            .padding(.bottom, 4)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            Button {
                                pick(item)
                            } label: {
                                suggestionRow(item, isHighlighted: index == highlighted)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(index == highlighted ? .isSelected : [])
                            .onHover { hovering in
                                if hovering {
                                    highlighted = index
                                }
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: suggestionListHeight(items.count))
                .onChange(of: highlightStep) {
                    if items.indices.contains(highlighted) {
                        proxy.scrollTo(items[highlighted].id)
                    }
                }
            }
        }
        .padding(.bottom, 6)
        .frame(maxWidth: 520, alignment: .leading)
        .k9FloatingSurface(RoundedRectangle(cornerRadius: K9Radius.panel, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func suggestionListHeight(_ count: Int) -> CGFloat {
        let room = spaceAbove - K9TextScale.shared.scaled(48)
        return min(CGFloat(count) * Self.suggestionRowHeight, max(Self.suggestionRowHeight * 3, room))
    }

    @ViewBuilder
    private func suggestionRow(_ item: WorkbenchComposerSuggestion, isHighlighted: Bool) -> some View {
        HStack(alignment: .center, spacing: K9Layout.rowIconGap) {
            switch item {
            case .task(let task):
                Image(systemName: task.status.symbolName)
                    .font(.k9Icon(K9IconSize.standard, weight: .medium))
                    .foregroundStyle(task.status.tone.symbolColor)
                    .k9IconSlot(18)
                    .accessibilityHidden(true)
                Text(task.displayTag)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .fixedSize()
                Text(task.title)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                Text(task.status.displayLabel)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize()
            case .command(let command):
                Text(verbatim: "/\(command.id)")
                    .font(.k9(.caption, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.primary)
                    .frame(width: K9TextScale.shared.scaled(88), alignment: .leading)
                Text(command.title)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if composerWidth >= 420 {
                    Text(commandKindLabel(command))
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, K9Layout.raisedInset - 6)
        .frame(height: Self.suggestionRowHeight)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
                .fill(isHighlighted ? K9Surface.hoverFill(colorScheme) : .clear)
        )
        .contentShape(Rectangle())
        .padding(.horizontal, 6)
    }

    private func commandKindLabel(_ command: WorkbenchCommand) -> String {
        switch command.action {
        case .send: return String(localized: "Asks now")
        case .fill: return String(localized: "Fills the box")
        case .newConversation, .rename, .compact, .archive: return String(localized: "Conversation")
        }
    }

    private var commands: [WorkbenchCommand] {
        var list: [WorkbenchCommand] = [
            WorkbenchCommand(id: "status", title: String(localized: "How is K9 doing right now?"), action: .send(String(localized: "How is K9 doing right now?"))),
            WorkbenchCommand(id: "stuck", title: String(localized: "Which tasks are stuck or failed, and why?"), action: .send(String(localized: "Which tasks are stuck or failed, and why?"))),
            WorkbenchCommand(id: "decisions", title: String(localized: "What is waiting on my decision?"), action: .send(String(localized: "What is waiting on my decision?"))),
            WorkbenchCommand(id: "logs", title: String(localized: "Anything unusual in the recent server log?"), action: .send(String(localized: "Anything unusual in the recent server log?"))),
            WorkbenchCommand(id: "task", title: String(localized: "Start a new task: "), action: .fill(String(localized: "Start a new task: ")))
        ]
        if store.scopeHasGitHubRepo {
            list.append(contentsOf: [
                WorkbenchCommand(id: "implement", title: String(localized: "Implement Issue #"), action: .fill(String(localized: "Implement Issue #"))),
                WorkbenchCommand(id: "verify", title: String(localized: "Verify PR # again"), action: .fill(String(localized: "Verify PR # again"))),
                WorkbenchCommand(id: "pause", title: String(localized: "Pause GitHub polling"), action: .fill(String(localized: "Pause GitHub polling"))),
                WorkbenchCommand(id: "resume", title: String(localized: "Resume GitHub polling"), action: .fill(String(localized: "Resume GitHub polling"))),
                WorkbenchCommand(id: "sync", title: String(localized: "Sync with GitHub now"), action: .fill(String(localized: "Sync with GitHub now")))
            ])
        } else {
            list.append(contentsOf: [
                WorkbenchCommand(id: "eval", title: String(localized: "Evaluate a feature: "), action: .fill(String(localized: "Evaluate a feature: "))),
                WorkbenchCommand(id: "local", title: String(localized: "Review local branch "), action: .fill(String(localized: "Review local branch "))),
                WorkbenchCommand(id: "merge", title: String(localized: "Merge task "), action: .fill(String(localized: "Merge task ")))
            ])
        }
        list.append(WorkbenchCommand(id: "new", title: String(localized: "New Conversation"), action: .newConversation))
        if sessionId != nil {
            list.append(WorkbenchCommand(id: "rename", title: String(localized: "Rename Conversation"), action: .rename))
            if !isBusy {
                list.append(WorkbenchCommand(
                    id: "compact",
                    title: String(localized: "Summarize Earlier Messages"),
                    action: .compact(nil)
                ))
                list.append(WorkbenchCommand(id: "archive", title: String(localized: "Archive Conversation"), action: .archive))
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
        let inProgress = Set(store.tasks.filter { K9FilterMode.running.matches($0) }.map(\.id))
        let sessionProjectId = sessionId.flatMap { id in
            store.workbench.sessions.first(where: { $0.id == id })?.projectId
        } ?? store.selectedWorkbenchSession?.projectId
        let matches = store.tasks.filter { task in
            guard task.status != .archived, !attached.contains(task.id) else { return false }
            guard !needle.isEmpty else { return true }
            return String(task.number).hasPrefix(needle)
                || task.id.lowercased().contains(needle)
                || task.title.lowercased().contains(needle)
                || task.displayBadgeTag.lowercased().contains(needle)
                || task.displayTag.lowercased().contains(needle)
        }
        return Array(
            matches
                .sorted { lhs, rhs in
                    if let sessionProjectId {
                        let lhsBound = lhs.projectId == sessionProjectId
                        let rhsBound = rhs.projectId == sessionProjectId
                        if lhsBound != rhsBound {
                            return lhsBound
                        }
                    }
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
                highlightStep += 1
                return true
            case .down:
                highlighted = (highlighted + 1) % items.count
                highlightStep += 1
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
        case .escape:
            if let onEscapeWhenIdle {
                onEscapeWhenIdle()
                return true
            }
            return false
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
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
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
            let reference = (task.isLocal || (task.isFeatureEval && task.number <= 0)) ? task.id : task.displayBadgeTag
            controller.replace(trigger.range, with: "\(reference) ")
            updateDraft { draft in
                if !draft.taskIds.contains(task.id) {
                    draft.taskIds.append(task.id)
                }
            }
        case .command(let command):
            if case .compact(let presetFocus) = command.action {
                let nsText = draft.text as NSString
                let end = NSMaxRange(trigger.range)
                let trailing = end < nsText.length
                    ? nsText.substring(from: end).trimmingCharacters(in: .whitespacesAndNewlines)
                    : ""
                let focus = trailing.isEmpty ? presetFocus : trailing
                updateDraft { $0.text = "" }
                self.trigger = nil
                dismissedTrigger = nil
                executeCompact(focus: focus)
                return
            }
            controller.replace(trigger.range, with: "")
            run(command)
        }
        self.trigger = nil
    }

    private func run(_ command: WorkbenchCommand) {
        switch command.action {
        case .send(let text):
            send(WorkbenchOutgoing(text: text, taskIds: draft.taskIds), clearing: false)
            updateDraft { $0.taskIds = [] }
        case .fill(let text):
            updateDraft { $0.text = text }
            controller.focus()
        case .newConversation:
            if let onNewConversation {
                onNewConversation()
            } else {
                store.startWorkbenchConversation()
            }
        case .rename:
            store.renamingWorkbenchSessionId = sessionId
        case .compact(let focus):
            executeCompact(focus: focus)
        case .archive:
            if let sessionId {
                Task { await store.setWorkbenchSessionArchived(sessionId, archived: true) }
            }
        }
    }

    private func executeCompact(focus: String?) {
        historyIndex = nil
        onUserInteraction?()
        if let onCompact {
            onCompact(focus)
        } else if let sessionId {
            Task { await store.compactWorkbenchSession(sessionId: sessionId, focus: focus) }
        }
    }

    private struct ParsedCompactCommand {
        let focus: String?
    }

    private static func parseCompactCommand(_ text: String) -> ParsedCompactCommand? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") || trimmed.hasPrefix("／") else { return nil }
        let body = trimmed.dropFirst()
        guard body.count >= 7, body.prefix(7).lowercased() == "compact" else { return nil }
        let afterCommand = body.dropFirst(7)
        guard afterCommand.isEmpty || afterCommand.first?.isWhitespace == true else { return nil }
        let focus = afterCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedCompactCommand(focus: focus.isEmpty ? nil : focus)
    }

    private func submitNow() {
        if handleKey(.enter) {
            return
        }
        if isBusy, draft.isEmpty, let sessionId, queued != nil {
            store.sendQueuedWorkbenchMessage(for: sessionId, now: true)
            return
        }
        submit(now: isBusy)
    }

    private func submit(now: Bool = false) {
        if draft.images.isEmpty && draft.attachments.isEmpty,
           let parsed = Self.parseCompactCommand(draft.text) {
            guard store.connectionState.isConnected, !store.isSendingWorkbenchMessage, !isCompacting else { return }
            if isBusy {
                store.noticeMessage = String(localized: "K9 Agent is still working.")
                return
            }
            updateDraft { $0.text = "" }
            trigger = nil
            dismissedTrigger = nil
            guard sessionId != nil else {
                store.noticeMessage = String(localized: "Nothing earlier to summarize yet.")
                return
            }
            executeCompact(focus: parsed.focus)
            return
        }
        guard now ? canSend : canSubmit else { return }
        let missing = Set(draft.images.filter { $0.isReady && !FileManager.default.fileExists(atPath: $0.url.path) }.map(\.id))
        if !missing.isEmpty {
            updateDraft { draft in
                for index in draft.images.indices where missing.contains(draft.images[index].id) {
                    draft.images[index].state = .failed(String(localized: "Couldn't read the image file."))
                }
            }
            return
        }
        send(
            WorkbenchOutgoing(
                text: draft.composedText,
                taskIds: draft.taskIds,
                images: draft.readyImages,
                viewing: viewing,
                contextPrefix: contextPrefix,
                contextTaskId: contextTaskId
            ),
            clearing: true,
            now: now
        )
    }

    private func send(_ outgoing: WorkbenchOutgoing, clearing: Bool, now: Bool = false) {
        guard store.connectionState.isConnected, !store.isSendingWorkbenchMessage else { return }
        let key = draftKey
        let previous = draft
        historyIndex = nil
        if clearing {
            store.workbenchDrafts[key] = WorkbenchDraft()
        }
        onUserInteraction?()
        onDidSend?()
        if isBusy, !now, let sessionId {
            guard store.queuedWorkbenchMessages[sessionId] == nil else {
                store.workbenchDrafts[key] = previous
                return
            }
            store.queueWorkbenchMessage(outgoing, for: sessionId)
            return
        }
        let target = sessionId
        Task {
            let ok = await store.sendWorkbenchMessage(outgoing, to: target, now: now)
            if !ok, clearing, store.workbenchDrafts[key]?.isEmpty ?? true {
                store.workbenchDrafts[key] = previous
            }
        }
    }

    private func cancelQueued(_ sessionId: String) {
        guard let outgoing = store.cancelQueuedWorkbenchMessage(for: sessionId) else { return }
        guard draft.isEmpty else { return }
        updateDraft { draft in
            draft.text = outgoing.text
            draft.taskIds = outgoing.taskIds
        }
        guard !outgoing.images.isEmpty else { return }
        let key = draftKey
        Task {
            var restored: [K9ComposerAttachment] = []
            for image in outgoing.images {
                restored.append(await K9ComposerAttachment.fromExistingFile(url: image.url, filename: image.name))
            }
            updateDraft(key) { $0.images.append(contentsOf: restored) }
        }
    }

    private func queuedDetail(_ outgoing: WorkbenchOutgoing) -> String {
        let text = firstLine(outgoing.text)
        guard !outgoing.images.isEmpty else { return text }
        let images = String(localized: "\(outgoing.images.count) images")
        return text.isEmpty ? images : "\(images) · \(text)"
    }

    private func receivePasteboard(_ pasteboard: NSPasteboard, atCaret: Bool) -> Bool {
        guard store.connectionState.isConnected else { return false }
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty {
            return receiveFiles(urls, atCaret: atCaret)
        }
        let images = K9ComposerPasteboardExtractor.extractImages(from: pasteboard)
        guard !images.isEmpty else { return false }
        receiveImages(images)
        return true
    }

    private func handleDrop(_ items: [WorkbenchDropItem]) -> Bool {
        guard store.connectionState.isConnected else { return false }
        var images: [K9ChatImagePreparer.ImageInput] = []
        var files: [URL] = []
        var texts: [String] = []
        for item in items {
            switch item {
            case .image(let data, let suggestedName):
                images.append(.data(data, suggestedName: suggestedName))
            case .file(let url):
                files.append(url)
            case .text(let text):
                texts.append(text)
            }
        }
        var handled = false
        if !images.isEmpty {
            receiveImages(images)
            handled = true
        }
        if !files.isEmpty, receiveFiles(files, atCaret: false) {
            handled = true
        }
        let text = texts.joined(separator: "\n")
        if !text.isEmpty {
            if !handlePaste(text) {
                controller.insertAfterSelection(text)
            }
            handled = true
        }
        return handled
    }

    private func presentAttachPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = String(localized: "Attach")
        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            _ = receiveFiles(panel.urls, atCaret: true)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            panel.begin(completionHandler: handleResponse)
        }
    }

    private func receiveFiles(_ urls: [URL], atCaret: Bool) -> Bool {
        var images: [K9ChatImagePreparer.ImageInput] = []
        var texts: [WorkbenchAttachment] = []
        var paths: [String] = []
        for url in urls {
            if K9ChatImagePreparer.isSupportedImageURL(url) {
                images.append(.fileURL(url))
                continue
            }
            if !Self.isDirectoryOrPackage(url), let text = Self.readSmallTextFile(url) {
                texts.append(WorkbenchAttachment(text: text, filename: url.lastPathComponent))
                continue
            }
            paths.append(K9ComposerPathFormatter.format(url))
        }
        if !texts.isEmpty {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                updateDraft { $0.attachments.append(contentsOf: texts) }
            }
        }
        if !images.isEmpty {
            receiveImages(images)
        }
        if !paths.isEmpty {
            insertPaths(paths, atCaret: atCaret)
        }
        return !images.isEmpty || !texts.isEmpty || !paths.isEmpty
    }

    private func insertPaths(_ paths: [String], atCaret: Bool) {
        if !controller.insertPaths(paths, atCaret: atCaret) {
            updateDraft { draft in
                draft.text = K9ComposerPathFormatter.appendPaths(paths, to: draft.text)
            }
            controller.focus()
        }
    }

    private static func isDirectoryOrPackage(_ url: URL) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
           values.isDirectory == true || values.isPackage == true {
            return true
        }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func readSmallTextFile(_ url: URL) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              (values.fileSize ?? 0) <= maxTextFileBytes,
              let data = try? Data(contentsOf: url),
              !data.contains(0),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    private func receiveImages(_ inputs: [K9ChatImagePreparer.ImageInput]) {
        let key = draftKey
        let room = WorkbenchDraft.maxImages - (store.workbenchDrafts[key]?.images.count ?? 0)
        if inputs.count > room {
            store.errorMessage = String(localized: "Couldn't attach all images. A message holds up to \(WorkbenchDraft.maxImages).")
        }
        for input in inputs.prefix(max(0, room)) {
            let id = UUID()
            let placeholder: K9ComposerAttachment
            switch input {
            case .fileURL(let url):
                placeholder = K9ComposerAttachment(id: id, url: url, filename: url.lastPathComponent, state: .preparing)
            case .data(_, let suggestedName):
                placeholder = K9ComposerAttachment(
                    id: id,
                    url: K9ChatImagePreparer.defaultDirectory.appendingPathComponent("\(id.uuidString).tmp"),
                    filename: suggestedName ?? "image.png",
                    state: .preparing
                )
            }
            updateDraft(key) { $0.images.append(placeholder) }
            imageTasks[id] = Task {
                let next: K9ComposerAttachment.State
                var prepared: K9ChatImagePreparer.PreparedResult?
                var thumbnail: NSImage?
                do {
                    let result = try await K9ChatImagePreparer.shared.prepare(input: input)
                    thumbnail = await Task.detached(priority: .userInitiated) {
                        K9ChatImagePreparer.decodeThumbnail(from: result.url, maxPixelSize: 96)
                    }.value
                    prepared = result
                    next = .ready
                } catch is CancellationError {
                    imageTasks.removeValue(forKey: id)
                    return
                } catch {
                    next = .failed(error.localizedDescription)
                }
                guard !Task.isCancelled else { return }
                imageTasks.removeValue(forKey: id)
                updateDraft(key) { draft in
                    guard let index = draft.images.firstIndex(where: { $0.id == id }) else { return }
                    if let prepared {
                        draft.images[index].url = prepared.url
                        draft.images[index].filename = prepared.filename
                        draft.images[index].pixelWidth = prepared.pixelWidth
                        draft.images[index].pixelHeight = prepared.pixelHeight
                        draft.images[index].byteSize = prepared.byteSize
                        draft.images[index].thumbnail = thumbnail
                    }
                    draft.images[index].state = next
                }
            }
        }
    }

    private func removeImage(_ id: UUID) {
        imageTasks.removeValue(forKey: id)?.cancel()
        updateDraft { $0.images.removeAll { $0.id == id } }
    }

    private func updateDraft(_ change: (inout WorkbenchDraft) -> Void) {
        updateDraft(draftKey, change)
    }

    private func updateDraft(_ key: String, _ change: (inout WorkbenchDraft) -> Void) {
        var next = store.workbenchDrafts[key] ?? WorkbenchDraft()
        change(&next)
        store.workbenchDrafts[key] = next
    }

    private func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.count > 60 ? "\(line.prefix(60))…" : line
    }
}
