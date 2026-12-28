import AppKit
import SwiftUI

extension TaskRecord {
    var acceptsGitHubComments: Bool {
        hasGitHubItem && repoGitHubSync && status != .archived
    }
}

struct K9GitHubCommentComposer: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @State private var focusedField: Field?
    @State private var stacksComposeButton = false

    private enum Field: Hashable {
        case notes
        case body
    }

    private var draft: K9GitHubCommentDraft {
        store.githubCommentDraft(for: task.id)
    }

    private var languageTitle: String {
        K9GitHubLanguage.title(for: draft.bodyLanguage ?? store.githubLanguageCode)
    }

    private var isConnected: Bool {
        store.connectionState.isConnected
    }

    private var isBusy: Bool {
        draft.isComposing || draft.isPosting
    }

    private var notesBinding: Binding<String> {
        Binding(
            get: { store.githubCommentDraft(for: task.id).notes },
            set: { newValue in
                store.updateGitHubCommentDraft(task.id) { $0.notes = newValue }
            }
        )
    }

    private var bodyBinding: Binding<String> {
        Binding(
            get: { store.githubCommentDraft(for: task.id).body ?? "" },
            set: { newValue in
                store.updateGitHubCommentDraft(task.id) { $0.body = newValue }
            }
        )
    }

    private var trimmedNotes: String {
        draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedBody: String {
        (draft.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if draft.body != nil {
                reviewHeader
                reviewStage
            } else {
                writingStage
            }
            if let error = draft.error {
                K9InlineError(message: error)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: draft.body != nil) { _, hasBody in
            if hasBody {
                focusedField = .body
            }
        }
        .task {
            if store.settings == nil {
                await store.loadSettings()
            }
        }
    }

    private var reviewHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(String(localized: "Comment in \(languageTitle)"))
                .font(.k9(.body, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "Edit it before posting if you like."))
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
        }
    }

    private var writingStage: some View {
        let layout = stacksComposeButton
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 8))
        return layout {
            K9GrowingTextEditor(
                text: notesBinding,
                placeholder: String(localized: "Write a GitHub comment in any language. K9 translates it into \(languageTitle) for you to check before posting."),
                accessibilityLabel: String(localized: "Comment on GitHub"),
                minHeight: K9TextScale.shared.scaled(40),
                maxHeight: 200,
                isDisabled: isBusy || !isConnected,
                isFocused: focusedField == .notes,
                showsSurface: false,
                onFocusChange: { focused in
                    if focused {
                        focusedField = .notes
                    } else if focusedField == .notes {
                        focusedField = nil
                    }
                }
            )
            composeButton
                .fixedSize()
                .keyboardShortcut(focusedField == .notes ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .k9Disabled(
                    store.offlineReason,
                    when: trimmedNotes.isEmpty || isBusy,
                    help: trimmedNotes.isEmpty ? String(localized: "Write something first.") : String(localized: "Translate (⌘⏎)")
                )
                .padding(.trailing, 6)
                .frame(minHeight: K9TextScale.shared.scaled(40))
        }
        .k9InputSurface(radius: K9Radius.card)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width < K9TextScale.shared.scaled(480)
        } action: { isNarrow in
            stacksComposeButton = isNarrow
        }
        .padding(.horizontal, -K9Layout.raisedInset)
    }

    private var composeButton: some View {
        Button {
            Task { await store.composeGitHubComment(taskId: task.id) }
        } label: {
            K9ActionButtonLabel(
                title: String(localized: "Translate to \(languageTitle)"),
                isLoading: draft.isComposing
            )
        }
        .buttonStyle(.k9Primary)
    }

    private var reviewStage: some View {
        VStack(alignment: .leading, spacing: 8) {
            K9GrowingTextEditor(
                text: bodyBinding,
                placeholder: "",
                accessibilityLabel: String(localized: "Comment in \(languageTitle)"),
                minHeight: 64,
                maxHeight: 260,
                isDisabled: isBusy || !isConnected,
                isFocused: focusedField == .body,
                onFocusChange: { focused in
                    if focused {
                        focusedField = .body
                    } else if focusedField == .body {
                        focusedField = nil
                    }
                }
            )
            .padding(.horizontal, -K9Layout.raisedInset)

            if !trimmedNotes.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(localized: "Your Notes"))
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize()
                    Text(verbatim: trimmedNotes)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .help(trimmedNotes)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Button {
                    store.updateGitHubCommentDraft(task.id) { draft in
                        draft.body = nil
                        draft.bodyLanguage = nil
                        draft.error = nil
                    }
                    focusedField = .notes
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Edit Notes"),
                        symbolName: "pencil"
                    )
                }
                .buttonStyle(.k9Filled)
                .fixedSize()
                .disabled(isBusy)

                if !trimmedNotes.isEmpty {
                    Button {
                        Task { await store.composeGitHubComment(taskId: task.id) }
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Translate Again"),
                            symbolName: "translate",
                            isLoading: draft.isComposing
                        )
                    }
                    .buttonStyle(.k9Filled)
                    .fixedSize()
                    .k9Disabled(
                        store.offlineReason,
                        when: isBusy,
                        help: String(localized: "Translates your notes again and replaces the text above.")
                    )
                }

                Spacer(minLength: 0)

                Button {
                    Task { await store.postGitHubComment(task: task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Post to GitHub"),
                        symbolName: "paperplane.fill",
                        weight: .semibold,
                        isLoading: draft.isPosting
                    )
                }
                .buttonStyle(.k9Primary)
                .fixedSize()
                .keyboardShortcut(focusedField == .body ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .k9Disabled(
                    store.offlineReason,
                    when: trimmedBody.isEmpty || isBusy,
                    help: trimmedBody.isEmpty
                        ? String(localized: "Write something first.")
                        : String(localized: "Posts publicly on GitHub as you (⌘⏎). K9 can't undo it.")
                )
            }
        }
    }
}

private final class K9GrowingPlainTextView: NSTextView {
    var onWidthChange: (() -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    var onMarkedTextChange: ((Bool) -> Void)?
    var onMarkedTextLayoutChange: (() -> Void)?
    var isUpdatingFromSwiftUI = false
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

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if abs(newSize.width - lastMeasuredWidth) > 0.5 {
            lastMeasuredWidth = newSize.width
            onWidthChange?()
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

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            if isUpdatingFromSwiftUI {
                DispatchQueue.main.async { [weak self] in
                    self?.onFocusChange?(true)
                }
            } else {
                onFocusChange?(true)
            }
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
}

private struct K9GrowingTextViewRepresentable: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let accessibilityLabel: String
    let minHeight: CGFloat
    let maxHeight: CGFloat
    let isEditable: Bool
    let fontSize: CGFloat
    let isFocused: Bool
    let onFocusChange: (Bool) -> Void
    let onMarkedTextChange: (Bool) -> Void

    static let horizontalInset = K9Layout.raisedInset
    static var verticalInset: CGFloat {
        K9TextScale.shared.scaled(11.5)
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

        let textView = K9GrowingPlainTextView()
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: fontSize)
        textView.textColor = K9TextColor.primaryNSColor
        textView.insertionPointColor = .controlAccentColor
        textView.textContainerInset = NSSize(width: Self.horizontalInset, height: Self.verticalInset)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.delegate = context.coordinator
        textView.string = text
        textView.setAccessibilityLabel(accessibilityLabel)

        scrollView.documentView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? K9GrowingPlainTextView else { return }
        textView.isUpdatingFromSwiftUI = true
        defer { textView.isUpdatingFromSwiftUI = false }
        let coordinator = context.coordinator
        textView.onWidthChange = { coordinator.recalculateHeight() }
        textView.onFocusChange = { coordinator.parent.onFocusChange($0) }
        textView.onMarkedTextChange = { coordinator.parent.onMarkedTextChange($0) }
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
        var needsHeightRecalc = !coordinator.hasMeasuredInitially
        if textView.font?.pointSize != fontSize {
            textView.font = .systemFont(ofSize: fontSize)
            textView.textContainerInset = NSSize(width: Self.horizontalInset, height: Self.verticalInset)
            needsHeightRecalc = true
        }
        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            needsHeightRecalc = true
        }
        textView.syncMarkedTextState(deferred: true)
        if isFocused && !coordinator.lastRequestedFocus && textView.isEditable {
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }
        coordinator.lastRequestedFocus = isFocused
        if needsHeightRecalc {
            coordinator.recalculateHeight()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: K9GrowingTextViewRepresentable
        weak var scrollView: NSScrollView?
        weak var textView: NSTextView?
        var hasMeasuredInitially = false
        var lastRequestedFocus = false

        init(parent: K9GrowingTextViewRepresentable) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            (textView as? K9GrowingPlainTextView)?.syncMarkedTextState()
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let textView, let container = textView.textContainer, let layoutManager = textView.layoutManager else {
                return
            }
            hasMeasuredInitially = true
            layoutManager.ensureLayout(for: container)
            let used = ceil(layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2)
            let next = min(max(used, parent.minHeight), parent.maxHeight)
            let shouldScroll = used > parent.maxHeight + 1
            if let scrollView, scrollView.hasVerticalScroller != shouldScroll {
                scrollView.hasVerticalScroller = shouldScroll
            }
            if abs(next - parent.height) > 0.5 {
                DispatchQueue.main.async {
                    self.parent.height = next
                }
            }
        }
    }
}

struct K9GrowingTextEditor: View {
    @Binding var text: String
    let placeholder: String
    var accessibilityLabel: String = ""
    let minHeight: CGFloat
    let maxHeight: CGFloat
    var isDisabled = false
    var isFocused = false
    var showsSurface = true
    var onFocusChange: (Bool) -> Void = { _ in }

    @State private var measuredHeight: CGFloat = 0
    @State private var hasMarkedText = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty && !hasMarkedText && !placeholder.isEmpty {
                Text(placeholder)
                    .font(.k9(.body))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.horizontal, K9GrowingTextViewRepresentable.horizontalInset)
                    .padding(.vertical, K9GrowingTextViewRepresentable.verticalInset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            K9GrowingTextViewRepresentable(
                text: $text,
                height: $measuredHeight,
                accessibilityLabel: accessibilityLabel.isEmpty ? placeholder : accessibilityLabel,
                minHeight: minHeight,
                maxHeight: maxHeight,
                isEditable: !isDisabled,
                fontSize: K9TextStyle.body.pointSize,
                isFocused: isFocused,
                onFocusChange: onFocusChange,
                onMarkedTextChange: { marked in
                    if hasMarkedText != marked {
                        hasMarkedText = marked
                    }
                }
            )
            .frame(height: min(max(measuredHeight, minHeight), maxHeight))
        }
        .modifier(K9GrowingTextEditorSurface(isShown: showsSurface))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.7 : 1)
    }
}

private struct K9GrowingTextEditorSurface: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        if isShown {
            content.k9InputSurface(radius: K9Radius.card)
        } else {
            content
        }
    }
}
