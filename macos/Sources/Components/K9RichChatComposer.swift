import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum K9ComposerPathFormatter {
    static func format(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        if path.contains(where: \.isWhitespace) {
            let escaped = path.replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return path
    }

    static func spacedInsertion(for paths: [String], in text: String, range: NSRange) -> String {
        let joined = paths.joined(separator: " ")
        guard !joined.isEmpty else { return "" }
        let nsString = text as NSString
        var prefix = ""
        if range.location > 0, range.location <= nsString.length {
            let prev = nsString.character(at: range.location - 1)
            if let scalar = UnicodeScalar(prev), !CharacterSet.whitespacesAndNewlines.contains(scalar) {
                prefix = " "
            }
        }
        var suffix = ""
        let end = NSMaxRange(range)
        if end < nsString.length {
            let next = nsString.character(at: end)
            if let scalar = UnicodeScalar(next), !CharacterSet.whitespacesAndNewlines.contains(scalar) {
                suffix = " "
            }
        }
        return prefix + joined + suffix
    }

    static func appendPaths(_ paths: [String], to existing: String) -> String {
        let joined = paths.joined(separator: " ")
        guard !joined.isEmpty else { return existing }
        guard !existing.isEmpty else { return joined }
        let needsSpace = existing.unicodeScalars.last.map { !CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
        return needsSpace ? "\(existing) \(joined)" : "\(existing)\(joined)"
    }
}

public final class K9RichComposerController {
    weak var textView: NSTextView?

    public init() {}

    public func focus() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    public func insertAtCaret(_ string: String) {
        guard let textView else { return }
        insert(string, in: textView.selectedRange())
    }

    public func insertAfterSelection(_ string: String) {
        guard let textView else { return }
        insert(string, in: NSRange(location: NSMaxRange(textView.selectedRange()), length: 0))
    }

    @discardableResult
    public func insertPaths(_ paths: [String], atCaret: Bool = false) -> Bool {
        guard let textView, !paths.isEmpty else { return false }
        let range = atCaret
            ? textView.selectedRange()
            : NSRange(location: NSMaxRange(textView.selectedRange()), length: 0)
        let formatted = K9ComposerPathFormatter.spacedInsertion(for: paths, in: textView.string, range: range)
        guard !formatted.isEmpty else { return false }
        insert(formatted, in: range)
        return true
    }

    private func insert(_ string: String, in range: NSRange) {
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
}

enum K9ComposerPasteboardExtractor {
    private static let encodedImageTypes: [(NSPasteboard.PasteboardType, String)] = [
        (.png, "pasted-image.png"),
        (NSPasteboard.PasteboardType("public.jpeg"), "pasted-image.jpg"),
        (NSPasteboard.PasteboardType("public.heic"), "pasted-image.heic"),
        (NSPasteboard.PasteboardType("public.heif"), "pasted-image.heif"),
        (NSPasteboard.PasteboardType("com.compuserve.gif"), "pasted-image.gif"),
        (NSPasteboard.PasteboardType("org.webmproject.webp"), "pasted-image.webp")
    ]

    static func hasPasteableImage(in pasteboard: NSPasteboard = .general) -> Bool {
        if !imageFileURLs(in: pasteboard).isEmpty {
            return true
        }
        guard textAllowsImage(in: pasteboard) else {
            return false
        }
        if hasEncodedImage(in: pasteboard) || pasteboard.availableType(from: [.rtfd]) != nil {
            return true
        }
        return pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    static func extractImages(from pasteboard: NSPasteboard = .general) -> [K9ChatImagePreparer.ImageInput] {
        let fileURLs = imageFileURLs(in: pasteboard)
        if !fileURLs.isEmpty {
            return fileURLs.map { .fileURL($0) }
        }

        guard textAllowsImage(in: pasteboard) else {
            return []
        }

        for (type, suggestedName) in encodedImageTypes {
            if let data = pasteboard.data(forType: type), !data.isEmpty {
                return [.data(data, suggestedName: suggestedName)]
            }
        }

        if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty {
            return [.data(tiff, suggestedName: "pasted-image.tiff")]
        }

        let attachments = rtfdImages(in: pasteboard)
        if !attachments.isEmpty {
            return attachments
        }

        if let image = NSImage(pasteboard: pasteboard),
           let data = K9ChatImagePreparer.extractImageData(from: image),
           !data.isEmpty {
            return [.data(data, suggestedName: "pasted-image.png")]
        }

        return []
    }

    private static func hasEncodedImage(in pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: encodedImageTypes.map(\.0) + [.tiff]) != nil
    }

    private static func textAllowsImage(in pasteboard: NSPasteboard) -> Bool {
        let ignored = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FFFC}"))
        let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: ignored) ?? ""
        if text.isEmpty {
            return true
        }
        guard hasEncodedImage(in: pasteboard) else {
            return false
        }
        if let link = pasteboard.string(forType: .URL)?.trimmingCharacters(in: .whitespacesAndNewlines), link == text {
            return true
        }
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text), let scheme = url.scheme?.lowercased() else {
            return false
        }
        return scheme == "http" || scheme == "https"
    }

    private static func rtfdImages(in pasteboard: NSPasteboard) -> [K9ChatImagePreparer.ImageInput] {
        guard let data = pasteboard.data(forType: .rtfd),
              let text = NSAttributedString(rtfd: data, documentAttributes: nil) else {
            return []
        }
        var images: [K9ChatImagePreparer.ImageInput] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let wrapper = (value as? NSTextAttachment)?.fileWrapper,
                  wrapper.isRegularFile,
                  let contents = wrapper.regularFileContents,
                  !contents.isEmpty else {
                return
            }
            let name = wrapper.preferredFilename ?? wrapper.filename ?? "pasted-image.png"
            guard K9ChatImagePreparer.isSupportedImageURL(URL(fileURLWithPath: name)) else {
                return
            }
            images.append(.data(contents, suggestedName: name))
        }
        return images
    }

    private static func imageFileURLs(in pasteboard: NSPasteboard) -> [URL] {
        guard let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return objects.filter { K9ChatImagePreparer.isSupportedImageURL($0) }
    }
}

private final class K9ComposerTextView: NSTextView {
    var onReceivePasteboard: ((NSPasteboard, Bool) -> Bool)?
    var onWidthChange: (() -> Void)?
    var onDropTargetChange: ((Bool) -> Void)?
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

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            syncMarkedTextState(deferred: isUpdatingFromSwiftUI)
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

    private func takesDrop(from sender: NSDraggingInfo) -> Bool {
        guard isEditable, onReceivePasteboard != nil else { return false }
        let pasteboard = sender.draggingPasteboard
        return pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || K9ComposerPasteboardExtractor.hasPasteableImage(in: pasteboard)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard takesDrop(from: sender) else {
            return super.draggingEntered(sender)
        }
        onDropTargetChange?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard takesDrop(from: sender) else {
            return super.draggingUpdated(sender)
        }
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargetChange?(false)
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        takesDrop(from: sender) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTargetChange?(false)
        guard takesDrop(from: sender), let onReceivePasteboard else {
            return super.performDragOperation(sender)
        }
        return onReceivePasteboard(sender.draggingPasteboard, false)
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), event.keyCode == 36 || event.keyCode == 76 {
            let modifiers = event.modifierFlags.intersection([.shift, .option, .control, .command])
            if modifiers.contains(.control), !modifiers.contains(.command) {
                insertText("\n", replacementRange: selectedRange())
                return
            }
        }
        super.keyDown(with: event)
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
        guard isEditable else { return }
        if onReceivePasteboard?(NSPasteboard.general, true) == true {
            return
        }
        pasteAsPlainText(sender)
    }
}

private struct K9ComposerTextEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let controller: K9RichComposerController
    let accessibilityLabel: String
    let isEditable: Bool
    let fontSize: CGFloat
    let onSubmit: () -> Void
    let onReceivePasteboard: (NSPasteboard, Bool) -> Bool
    let onDropTargetChange: (Bool) -> Void
    let onMarkedTextChange: (Bool) -> Void

    static let verticalInset: CGFloat = 5
    static let minHeight: CGFloat = 28
    static let maxHeight: CGFloat = 180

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

        let textView = K9ComposerTextView()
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
        textView.isAutomaticDataDetectionEnabled = false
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
        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.singleLineHeight = Self.singleLineHeight(fontSize: fontSize)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? K9ComposerTextView else { return }
        textView.isUpdatingFromSwiftUI = true
        defer { textView.isUpdatingFromSwiftUI = false }
        let coordinator = context.coordinator
        textView.onReceivePasteboard = { coordinator.parent.onReceivePasteboard($0, $1) }
        textView.onDropTargetChange = { coordinator.parent.onDropTargetChange($0) }
        textView.onWidthChange = { coordinator.recalculateHeight() }
        textView.onMarkedTextChange = { coordinator.parent.onMarkedTextChange($0) }
        textView.onMarkedTextLayoutChange = { coordinator.recalculateHeight() }
        if textView.isEditable != isEditable {
            textView.isEditable = isEditable
        }
        if textView.accessibilityLabel() != accessibilityLabel {
            textView.setAccessibilityLabel(accessibilityLabel)
        }
        var needsHeightRecalc = !coordinator.hasMeasuredInitially
        if textView.font?.pointSize != fontSize {
            textView.font = .systemFont(ofSize: fontSize)
            coordinator.singleLineHeight = Self.singleLineHeight(fontSize: fontSize)
            needsHeightRecalc = true
        }
        if textView.string != text && !textView.hasMarkedText() {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            needsHeightRecalc = true
        }
        textView.syncMarkedTextState(deferred: true)
        if needsHeightRecalc {
            coordinator.recalculateHeight()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: K9ComposerTextEditor
        weak var scrollView: NSScrollView?
        weak var textView: NSTextView?
        var singleLineHeight: CGFloat = 0
        var hasMeasuredInitially: Bool = false

        init(parent: K9ComposerTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
            (textView as? K9ComposerTextView)?.syncMarkedTextState()
            recalculateHeight()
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
                if modifiers.contains(.command) {
                    return false
                }
                parent.onSubmit()
                return true
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
                 #selector(NSResponder.insertLineBreak(_:)):
                textView.insertText("\n", replacementRange: textView.selectedRange())
                return true
            default:
                return false
            }
        }

        func recalculateHeight() {
            guard let textView, let container = textView.textContainer, let layoutManager = textView.layoutManager else {
                return
            }
            hasMeasuredInitially = true
            layoutManager.ensureLayout(for: container)
            let usedRect = layoutManager.usedRect(for: container)
            let rawHeight = ceil(usedRect.height + textView.textContainerInset.height * 2)
            let measured = max(rawHeight, singleLineHeight)
            let clamped = min(max(measured, K9ComposerTextEditor.minHeight), K9ComposerTextEditor.maxHeight)
            let shouldScroll = measured > K9ComposerTextEditor.maxHeight + 1
            if let scrollView, scrollView.hasVerticalScroller != shouldScroll {
                scrollView.hasVerticalScroller = shouldScroll
            }
            if abs(clamped - parent.height) > 0.5 {
                DispatchQueue.main.async {
                    self.parent.height = clamped
                }
            }
        }
    }
}

private enum K9ComposerDropTransfer: Transferable, Sendable {
    case imageData(Data, suggestedName: String?)
    case imageFileURL(URL)
    case filePath(String)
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
            return .imageData(data, suggestedName: url.lastPathComponent)
        }
        DataRepresentation(importedContentType: .image) { data in
            .imageData(data, suggestedName: nil)
        }
        ProxyRepresentation(importing: { (url: URL) in
            if K9ChatImagePreparer.isSupportedImageURL(url) {
                return .imageFileURL(url)
            }
            return url.isFileURL ? .filePath(K9ComposerPathFormatter.format(url)) : .text(url.absoluteString)
        })
        ProxyRepresentation(importing: { (text: String) in
            K9ComposerDropTransfer.text(text)
        })
    }
}

public struct K9RichChatComposer: View {
    @Binding public var text: String
    @Binding public var attachments: [K9ComposerAttachment]
    public var placeholder: String?
    public var isRunning: Bool
    public var isSending: Bool
    public var isDisabled: Bool
    public var disabledReason: String?
    public var selectedEngine: Binding<String?>?
    public var availableEngines: [String]
    public var defaultEngine: String?
    public var openInRex: Binding<Bool>?
    public var controller: K9RichComposerController?
    public var onSubmit: () -> Void
    public var onStop: (() -> Void)?
    public var onPasteImages: (([K9ChatImagePreparer.ImageInput]) -> Void)?
    public var onPreviewAttachment: ((K9ComposerAttachment) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editorHeight: CGFloat = K9ComposerTextEditor.minHeight
    @State private var isDropTargeted: Bool = false
    @State private var hasMarkedText: Bool = false
    @State private var fallbackController = K9RichComposerController()
    @State private var preparationTasks: [UUID: Task<Void, Never>] = [:]

    public init(
        text: Binding<String>,
        attachments: Binding<[K9ComposerAttachment]>,
        placeholder: String? = nil,
        isRunning: Bool = false,
        isSending: Bool = false,
        isDisabled: Bool = false,
        disabledReason: String? = nil,
        selectedEngine: Binding<String?>? = nil,
        availableEngines: [String] = [],
        defaultEngine: String? = nil,
        openInRex: Binding<Bool>? = nil,
        controller: K9RichComposerController? = nil,
        onSubmit: @escaping () -> Void,
        onStop: (() -> Void)? = nil,
        onPasteImages: (([K9ChatImagePreparer.ImageInput]) -> Void)? = nil,
        onPreviewAttachment: ((K9ComposerAttachment) -> Void)? = nil
    ) {
        _text = text
        _attachments = attachments
        self.placeholder = placeholder
        self.isRunning = isRunning
        self.isSending = isSending
        self.isDisabled = isDisabled || disabledReason != nil
        self.disabledReason = disabledReason
        self.selectedEngine = selectedEngine
        self.availableEngines = availableEngines
        self.defaultEngine = defaultEngine
        self.openInRex = openInRex
        self.controller = controller
        self.onSubmit = onSubmit
        self.onStop = onStop
        self.onPasteImages = onPasteImages
        self.onPreviewAttachment = onPreviewAttachment
    }

    private var resolvedPlaceholder: String {
        if let placeholder, !placeholder.isEmpty {
            return placeholder
        }
        if isRunning {
            return String(localized: "Write a follow-up to queue it")
        }
        return String(localized: "Ask the agent a question, or request a change")
    }

    private var activeController: K9RichComposerController {
        controller ?? fallbackController
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasReadyAttachments: Bool {
        attachments.contains(where: \.isReady)
    }

    private var hasPreparingAttachments: Bool {
        attachments.contains(where: \.isPreparing)
    }

    private var showsStopAction: Bool {
        isRunning && trimmedText.isEmpty && attachments.isEmpty && onStop != nil
    }

    private var canSubmit: Bool {
        !isDisabled
            && !isSending
            && !hasPreparingAttachments
            && (!trimmedText.isEmpty || hasReadyAttachments)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !attachments.isEmpty {
                K9ComposerImageStrip(
                    attachments: attachments,
                    onRemove: removeAttachment,
                    onPreview: onPreviewAttachment
                )
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .transition(.opacity)
            }

            editorSection
                .padding(.horizontal, K9Layout.raisedInset)
                .padding(.top, attachments.isEmpty ? 8 : 6)
                .padding(.bottom, 6)

            toolbarSection
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        }
        .k9ComposerSurface(isDropTargeted: isDropTargeted)
        .padding(.horizontal, -K9Layout.raisedInset)
        .dropDestination(for: K9ComposerDropTransfer.self) { items, _ in
            guard !isDisabled else { return false }
            var inputs: [K9ChatImagePreparer.ImageInput] = []
            var paths: [String] = []
            var texts: [String] = []
            for item in items {
                switch item {
                case .imageData(let data, let suggestedName):
                    inputs.append(.data(data, suggestedName: suggestedName))
                case .imageFileURL(let url):
                    inputs.append(.fileURL(url))
                case .filePath(let path):
                    paths.append(path)
                case .text(let text):
                    texts.append(text)
                }
            }
            if !inputs.isEmpty {
                receiveImages(inputs)
            }
            if !paths.isEmpty {
                insertPaths(paths, atCaret: false)
            }
            let text = texts.joined(separator: "\n")
            if !text.isEmpty {
                activeController.insertAfterSelection(text)
            }
            return !inputs.isEmpty || !paths.isEmpty || !text.isEmpty
        } isTargeted: { targeted in
            isDropTargeted = !isDisabled && targeted
        }
        .animation(K9Motion.hoverEase, value: isDropTargeted)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: attachments.map(\.id))
    }

    private var editorSection: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty && !hasMarkedText {
                Text(resolvedPlaceholder)
                    .font(.k9(.body))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.top, K9ComposerTextEditor.verticalInset)
                    .allowsHitTesting(false)
                    .lineLimit(1)
            }
            K9ComposerTextEditor(
                text: $text,
                height: $editorHeight,
                controller: activeController,
                accessibilityLabel: resolvedPlaceholder,
                isEditable: !isDisabled,
                fontSize: K9TextStyle.body.pointSize,
                onSubmit: {
                    if canSubmit {
                        onSubmit()
                    }
                },
                onReceivePasteboard: receivePasteboard,
                onDropTargetChange: { targeted in
                    isDropTargeted = !isDisabled && targeted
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

    private var metaOpticalYOffset: CGFloat {
        let font = NSFont.systemFont(ofSize: K9TextStyle.meta.pointSize)
        return -((font.ascender + font.descender) / 2 - font.xHeight / 2)
    }

    private var toolbarSection: some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(includesRexToggle: true)
            VStack(alignment: .leading, spacing: 6) {
                if let openInRex {
                    openInRexToggle(binding: openInRex)
                        .padding(.leading, K9Layout.raisedInset - 8)
                }
                toolbarRow(includesRexToggle: false)
            }
        }
    }

    private func toolbarRow(includesRexToggle: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            attachImageButton

            if let selectedEngine, !availableEngines.isEmpty {
                enginePicker(selection: selectedEngine)
            }

            if includesRexToggle, let openInRex {
                openInRexToggle(binding: openInRex)
            }

            ViewThatFits(in: .horizontal) {
                keyHint(String(localized: "⏎ to send · ⇧⏎ for a new line · ⌘V to paste an image"))
                keyHint(String(localized: "⏎ to send · ⇧⏎ for a new line"))
                Color.clear.frame(width: 0, height: 28)
            }
            .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .trailing)
            .layoutPriority(-1)

            primaryActionButton
        }
    }

    private func keyHint(_ text: String) -> some View {
        Text(text)
            .font(.k9(.meta))
            .foregroundStyle(K9TextColor.tertiary)
            .lineLimit(1)
            .offset(y: metaOpticalYOffset)
            .frame(minHeight: 28, alignment: .center)
    }

    private var attachImageButton: some View {
        K9IconButton(
            symbolName: "paperclip",
            label: String(localized: "Attach Images…"),
            size: .large,
            disabledReason: disabledReason,
            action: presentImagePicker
        )
        .disabled(isDisabled)
    }

    private func enginePicker(selection: Binding<String?>) -> some View {
        let trimmed = selection.wrappedValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let current = trimmed.isEmpty ? nil : trimmed
        let engines = current.map { availableEngines.contains($0) ? availableEngines : availableEngines + [$0] } ?? availableEngines
        let defaultTitle = defaultEngine.flatMap { engine in
            engine.isEmpty ? nil : String(localized: "Default (\(K9HarnessMark.displayTitle(for: engine)))")
        } ?? String(localized: "Default")

        return Menu {
            Picker(
                String(localized: "Engine"),
                selection: Binding<String?>(
                    get: { current },
                    set: { selection.wrappedValue = $0 }
                )
            ) {
                engineLabel(defaultTitle, engine: defaultEngine)
                    .tag(String?.none)
                Divider()
                ForEach(engines, id: \.self) { engine in
                    engineLabel(K9HarnessMark.displayTitle(for: engine), engine: engine)
                        .tag(String?.some(engine))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(alignment: .center, spacing: 5) {
                Text(current.map { K9HarnessMark.displayTitle(for: $0) } ?? defaultTitle)
                    .font(.k9(.caption))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(K9IconSize.mini, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .menuStyle(.button)
        .buttonStyle(K9QuietButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(String(localized: "Engine"))
        .accessibilityValue(current.map { K9HarnessMark.displayTitle(for: $0) } ?? defaultTitle)
        .k9Disabled(disabledReason, when: isDisabled, help: String(localized: "Choose the engine for this follow-up."))
    }

    @ViewBuilder
    private func engineLabel(_ title: String, engine: String?) -> some View {
        if let image = K9HarnessMark.menuNSImage(for: engine, pointSize: 14) {
            Label {
                Text(title)
            } icon: {
                Image(nsImage: image)
            }
        } else {
            Text(title)
        }
    }

    private func openInRexToggle(binding: Binding<Bool>) -> some View {
        K9CheckboxRow(title: String(localized: "Open in Rex.app"), isOn: binding)
            .fixedSize()
            .k9Disabled(disabledReason, when: isDisabled, help: String(localized: "Opens Rex.app after you send."))
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        if showsStopAction {
            K9ComposerActionButton(
                role: .stop,
                symbolName: "stop.fill",
                label: String(localized: "Stop Run"),
                disabledReason: disabledReason
            ) {
                onStop?()
            }
            .disabled(isDisabled)
        } else {
            K9ComposerActionButton(
                role: .submit,
                symbolName: isRunning ? "text.append" : "arrow.up",
                label: isRunning ? String(localized: "Queue") : String(localized: "Send"),
                shortcut: "⏎",
                isLoading: isSending || hasPreparingAttachments,
                disabledReason: disabledReason,
                action: onSubmit
            )
            .disabled(!canSubmit)
        }
    }

    private func presentImagePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = K9ChatImagePreparer.supportedContentTypes
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = String(localized: "Attach")
        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            let inputs = panel.urls.map { K9ChatImagePreparer.ImageInput.fileURL($0) }
            receiveImages(inputs)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: handleResponse)
        } else {
            panel.begin(completionHandler: handleResponse)
        }
    }

    private func receivePasteboard(_ pasteboard: NSPasteboard, atCaret: Bool) -> Bool {
        guard !isDisabled else { return false }
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty {
            var inputs: [K9ChatImagePreparer.ImageInput] = []
            var paths: [String] = []
            for url in urls {
                if K9ChatImagePreparer.isSupportedImageURL(url) {
                    inputs.append(.fileURL(url))
                } else {
                    paths.append(K9ComposerPathFormatter.format(url))
                }
            }
            if !inputs.isEmpty {
                receiveImages(inputs)
            }
            if !paths.isEmpty {
                insertPaths(paths, atCaret: atCaret)
            }
            return !inputs.isEmpty || !paths.isEmpty
        }
        let images = K9ComposerPasteboardExtractor.extractImages(from: pasteboard)
        guard !images.isEmpty else { return false }
        receiveImages(images)
        return true
    }

    private func insertPaths(_ paths: [String], atCaret: Bool) {
        if !activeController.insertPaths(paths, atCaret: atCaret) {
            text = K9ComposerPathFormatter.appendPaths(paths, to: text)
            activeController.focus()
        }
    }

    private func receiveImages(_ inputs: [K9ChatImagePreparer.ImageInput]) {
        guard !inputs.isEmpty else { return }
        if let onPasteImages {
            onPasteImages(inputs)
            return
        }
        enqueuePreparation(for: inputs)
    }

    private func enqueuePreparation(for inputs: [K9ChatImagePreparer.ImageInput]) {
        for input in inputs {
            let id = UUID()
            let placeholderURL: URL
            let placeholderName: String
            switch input {
            case .fileURL(let url):
                placeholderURL = url
                placeholderName = url.lastPathComponent
            case .data(_, let suggestedName):
                placeholderURL = K9ChatImagePreparer.defaultDirectory.appendingPathComponent("\(id.uuidString).tmp")
                placeholderName = suggestedName ?? "image.png"
            }

            let placeholder = K9ComposerAttachment(
                id: id,
                url: placeholderURL,
                filename: placeholderName,
                state: .preparing
            )
            attachments.append(placeholder)

            let task = Task {
                do {
                    let prepared = try await K9ChatImagePreparer.shared.prepare(input: input)
                    let thumb = await Task.detached(priority: .userInitiated) {
                        K9ChatImagePreparer.decodeThumbnail(from: prepared.url, maxPixelSize: 96)
                    }.value
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        preparationTasks.removeValue(forKey: id)
                        guard let idx = attachments.firstIndex(where: { $0.id == id }) else { return }
                        attachments[idx].url = prepared.url
                        attachments[idx].filename = prepared.filename
                        attachments[idx].pixelWidth = prepared.pixelWidth
                        attachments[idx].pixelHeight = prepared.pixelHeight
                        attachments[idx].byteSize = prepared.byteSize
                        attachments[idx].thumbnail = thumb
                        attachments[idx].state = .ready
                    }
                } catch is CancellationError {
                    await MainActor.run {
                        preparationTasks.removeValue(forKey: id)
                    }
                } catch {
                    await MainActor.run {
                        preparationTasks.removeValue(forKey: id)
                        guard let idx = attachments.firstIndex(where: { $0.id == id }) else { return }
                        attachments[idx].state = .failed(error.localizedDescription)
                    }
                }
            }
            preparationTasks[id] = task
        }
    }

    private func removeAttachment(_ id: UUID) {
        preparationTasks.removeValue(forKey: id)?.cancel()
        attachments.removeAll { $0.id == id }
    }
}
