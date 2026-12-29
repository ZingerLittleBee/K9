import AppKit
import SwiftUI

private extension NSAttributedString.Key {
    static let k9QuoteBlockId = NSAttributedString.Key("K9MarkdownQuoteBlockId")
    static let k9CodeLink = NSAttributedString.Key("K9MarkdownCodeLink")
}

struct K9MarkdownProseView: NSViewRepresentable {
    let blocks: [K9MarkdownBlock]
    let textScalePercent: Int
    let colorScheme: ColorScheme
    let openURL: OpenURLAction
    var linkContext: K9MarkdownLinkContext = K9MarkdownLinkContext()

    func makeCoordinator() -> Coordinator {
        Coordinator(openURL: openURL)
    }

    func makeNSView(context: Context) -> K9MarkdownProseTextView {
        let textView = K9MarkdownProseTextView(usingTextLayoutManager: false)
        textView.delegate = context.coordinator
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.allowsUndo = false
        textView.isRichText = true
        textView.importsGraphics = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.focusRingType = .none
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.layoutManager?.allowsNonContiguousLayout = false
        textView.layoutManager?.delegate = textView
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = false
        textView.usesFindPanel = false
        textView.linkTextAttributes = Self.linkAttributes
        textView.unregisterDraggedTypes()
        applyContext(to: textView)
        applyContent(to: textView, coordinator: context.coordinator)
        return textView
    }

    func updateNSView(_ nsView: K9MarkdownProseTextView, context: Context) {
        context.coordinator.openURL = openURL
        applyContext(to: nsView)
        applyContent(to: nsView, coordinator: context.coordinator)
    }

    private func applyContext(to textView: K9MarkdownProseTextView) {
        textView.baseRoots = linkContext.baseRoots
        textView.onOpenURL = { url in
            openURL(url)
        }
        textView.onOpenFileInK9 = linkContext.onOpenFileInK9
        textView.onNotice = linkContext.onNotice
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: K9MarkdownProseTextView,
        context: Context
    ) -> CGSize? {
        nsView.measureSize(for: proposal.width)
    }

    private func applyContent(to textView: K9MarkdownProseTextView, coordinator: Coordinator) {
        let key = RenderKey(
            blocks: blocks,
            textScalePercent: textScalePercent,
            colorScheme: colorScheme
        )
        guard coordinator.lastRenderKey != key else { return }
        coordinator.lastRenderKey = key

        textView.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        textView.quoteBarColor = K9Surface.strongBorderNSColor(colorScheme)
        textView.codeLinkFillColor = K9Hue.blue.textNSColor.withAlphaComponent(colorScheme == .dark ? 0.14 : 0.10)
        textView.linkTextAttributes = Self.linkAttributes

        let attributed = K9MarkdownProseBuilder.build(
            blocks: blocks,
            textScalePercent: textScalePercent,
            colorScheme: colorScheme,
            layoutManager: textView.layoutManager
        )

        let previousString = textView.string as NSString
        let previousSelection = textView.selectedRange()
        let selectedSnippet: String?
        if previousSelection.length > 0,
           NSMaxRange(previousSelection) <= previousString.length
        {
            selectedSnippet = previousString.substring(with: previousSelection)
        } else {
            selectedSnippet = nil
        }

        textView.textStorage?.setAttributedString(attributed)

        if let selectedSnippet,
           NSMaxRange(previousSelection) <= attributed.length
        {
            let nextSnippet = (attributed.string as NSString).substring(with: previousSelection)
            if nextSnippet == selectedSnippet {
                textView.setSelectedRange(previousSelection)
            }
        }

        textView.invalidateIntrinsicContentSize()
        textView.needsDisplay = true
    }

    private static var linkAttributes: [NSAttributedString.Key: Any] {
        [
            .foregroundColor: K9Hue.blue.textNSColor,
            .underlineStyle: 0,
            .cursor: NSCursor.pointingHand
        ]
    }

    fileprivate struct RenderKey: Hashable {
        let blocks: [K9MarkdownBlock]
        let textScalePercent: Int
        let colorScheme: ColorScheme
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var openURL: OpenURLAction
        fileprivate var lastRenderKey: RenderKey?

        init(openURL: OpenURLAction) {
            self.openURL = openURL
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = K9MarkdownProseTextView.extractURL(from: link) else { return false }
            openURL(url)
            return true
        }
    }
}

private final class K9ProseMenuActionTarget: NSObject {
    @objc func performAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? () -> Void else { return }
        action()
    }
}

final class K9MarkdownProseTextView: NSTextView, NSLayoutManagerDelegate {
    var quoteBarColor: NSColor = K9Surface.strongBorderNSColor(.dark)
    var codeLinkFillColor: NSColor = K9Hue.blue.textNSColor.withAlphaComponent(0.12)
    var baseRoots: [URL] = []
    var onOpenURL: ((URL) -> Void)?
    var onOpenFileInK9: ((K9FilePreviewTarget) -> Void)?
    var onNotice: ((String) -> Void)?
    private var menuActionTarget = K9ProseMenuActionTarget()
    private var outsideClickMonitor: Any?
    private var isMeasuring = false

    static func extractURL(from link: Any) -> URL? {
        if let resolved = link as? URL {
            return resolved
        }
        if let raw = link as? String {
            return URL(string: raw)
                ?? raw.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
        }
        return nil
    }

    deinit {
        removeOutsideClickMonitor()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateOutsideClickMonitor()
    }

    override func setSelectedRanges(
        _ ranges: [NSValue],
        affinity: NSSelectionAffinity,
        stillSelecting stillSelectingFlag: Bool
    ) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        updateOutsideClickMonitor()
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result, selectedRange().length > 0 {
            setSelectedRange(NSRange(location: 0, length: 0))
        }
        return result
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncTextContainerWidth(newSize.width)
    }

    override func layout() {
        syncTextContainerWidth(bounds.width)
        super.layout()
    }

    override func viewWillDraw() {
        syncTextContainerWidth(bounds.width)
        super.viewWillDraw()
    }

    func measureSize(for proposalWidth: CGFloat?) -> CGSize {
        guard let layoutManager, let textContainer, let textStorage else {
            return .zero
        }
        if textStorage.length == 0 {
            let width = (proposalWidth.flatMap { $0.isFinite ? max(0, $0) : nil }) ?? 0
            return CGSize(width: width, height: 0)
        }
        if let proposalWidth, proposalWidth == 0 {
            return .zero
        }

        isMeasuring = true
        defer { isMeasuring = false }

        let isConstrained = proposalWidth.map { $0.isFinite && $0 > 0 } ?? false
        let targetWidth = isConstrained ? proposalWidth! : CGFloat.greatestFiniteMagnitude
        let previousSize = textContainer.containerSize

        if textContainer.containerSize.width != targetWidth
            || textContainer.containerSize.height != .greatestFiniteMagnitude
        {
            textContainer.containerSize = NSSize(
                width: targetWidth,
                height: .greatestFiniteMagnitude
            )
        }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)

        if !isConstrained, bounds.width > 0 {
            let restoredWidth = max(1, bounds.width - textContainerInset.width * 2)
            if abs(previousSize.width - restoredWidth) <= 0.5 {
                textContainer.containerSize = previousSize
            } else {
                textContainer.containerSize = NSSize(
                    width: restoredWidth,
                    height: .greatestFiniteMagnitude
                )
            }
            layoutManager.ensureLayout(for: textContainer)
        }

        let measuredWidth = isConstrained ? proposalWidth! : ceil(used.width)
        let measuredHeight = ceil(used.height + textContainerInset.height * 2)
        return CGSize(width: measuredWidth, height: max(measuredHeight, 1))
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else {
            return
        }
        let fullRange = NSRange(location: 0, length: textStorage.length)
        let origin = textContainerOrigin
        codeLinkFillColor.setFill()
        textStorage.enumerateAttribute(.k9CodeLink, in: fullRange, options: []) { value, range, _ in
            guard value != nil else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            layoutManager.enumerateEnclosingRects(
                forGlyphRange: glyphRange,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: textContainer
            ) { enclosingRect, _ in
                let pillRect = NSRect(
                    x: origin.x + enclosingRect.minX - 2,
                    y: origin.y + enclosingRect.minY + 1,
                    width: enclosingRect.width + 4,
                    height: max(1, enclosingRect.height - 2)
                )
                guard pillRect.intersects(rect) else { return }
                NSBezierPath(roundedRect: pillRect, xRadius: K9Radius.mark, yRadius: K9Radius.mark).fill()
            }
        }
        quoteBarColor.setFill()
        textStorage.enumerateAttribute(.k9QuoteBlockId, in: fullRange, options: []) { value, range, _ in
            guard value != nil else { return }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            var minY = CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
                minY = min(minY, usedRect.minY)
                maxY = max(maxY, usedRect.maxY)
            }
            guard minY < maxY else { return }
            let barRect = NSRect(
                x: origin.x,
                y: origin.y + minY,
                width: 2.5,
                height: maxY - minY
            )
            guard barRect.intersects(rect) else { return }
            NSBezierPath(roundedRect: barRect, xRadius: 1, yRadius: 1).fill()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let baseMenu = super.menu(for: event)
        guard let url = linkURL(at: event),
              let resolved = K9AgentLinkResolver.resolveURL(url, baseRoots: baseRoots)
        else {
            return baseMenu
        }

        let menu = baseMenu ?? NSMenu()
        var prependItems: [NSMenuItem] = []

        switch resolved {
        case .file(let target):
            prependItems.append(makeMenuItem(title: String(localized: "Open in K9")) { [weak self] in
                if let onOpenFileInK9 = self?.onOpenFileInK9 {
                    onOpenFileInK9(target)
                } else {
                    self?.onOpenURL?(url)
                }
            })
            prependItems.append(makeMenuItem(title: String(localized: "Open Externally")) {
                K9ExternalOpener.openExternally(target.url)
            })
            let apps = K9ExternalOpener.installedApps(for: target.url)
            if !apps.isEmpty {
                let openWithItem = NSMenuItem(title: String(localized: "Open With"), action: nil, keyEquivalent: "")
                let submenu = NSMenu(title: String(localized: "Open With"))
                for app in apps {
                    let appItem = makeMenuItem(title: app.name) {
                        K9ExternalOpener.open(target.url, withApplication: app.url)
                    }
                    let rawIcon = NSWorkspace.shared.icon(forFile: app.url.path)
                    let icon = (rawIcon.copy() as? NSImage) ?? rawIcon
                    icon.size = NSSize(width: 16, height: 16)
                    appItem.image = icon
                    submenu.addItem(appItem)
                }
                openWithItem.submenu = submenu
                prependItems.append(openWithItem)
            }
            prependItems.append(makeMenuItem(title: String(localized: "Reveal in Finder")) {
                K9ExternalOpener.revealInFinder(target.url)
            })
            prependItems.append(makeMenuItem(title: String(localized: "Copy Path")) { [weak self] in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(target.url.path, forType: .string)
                self?.onNotice?(String(localized: "Copied path"))
            })
        case .externalURL(let externalURL):
            let scheme = externalURL.scheme?.lowercased() ?? ""
            let isWeb = scheme == "http" || scheme == "https"
            let openTitle = isWeb ? String(localized: "Open in Browser") : String(localized: "Open Link")
            prependItems.append(makeMenuItem(title: openTitle) {
                K9ExternalOpener.openExternalURL(externalURL)
            })
            prependItems.append(makeMenuItem(title: String(localized: "Copy Link")) { [weak self] in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(externalURL.absoluteString, forType: .string)
                self?.onNotice?(String(localized: "Copied link"))
            })
        case .task, .view:
            return baseMenu
        }

        guard !prependItems.isEmpty else { return baseMenu }
        Self.removeDefaultLinkItems(from: menu)
        if !menu.items.isEmpty {
            prependItems.append(.separator())
        }
        for (offset, item) in prependItems.enumerated() {
            menu.insertItem(item, at: offset)
        }
        return menu
    }

    private static func removeDefaultLinkItems(from menu: NSMenu) {
        for item in menu.items.reversed() where isDefaultLinkMenuItem(item) {
            menu.removeItem(item)
        }
        while let first = menu.items.first, first.isSeparatorItem {
            menu.removeItem(first)
        }
        while let last = menu.items.last, last.isSeparatorItem {
            menu.removeItem(last)
        }
        var previousWasSeparator = false
        for item in menu.items {
            if item.isSeparatorItem {
                if previousWasSeparator {
                    menu.removeItem(item)
                } else {
                    previousWasSeparator = true
                }
            } else {
                previousWasSeparator = false
            }
        }
    }

    private static func isDefaultLinkMenuItem(_ item: NSMenuItem) -> Bool {
        if let action = item.action {
            let selectorName = NSStringFromSelector(action).lowercased()
            if selectorName.contains("link")
                || selectorName.contains("openwith")
                || selectorName.contains("openurl")
                || selectorName.contains("readinglist")
            {
                return true
            }
        }
        if let identifier = item.identifier?.rawValue.lowercased(),
           identifier.contains("link")
            || identifier.contains("openwith")
            || identifier.contains("readinglist")
        {
            return true
        }
        if let submenu = item.submenu {
            if let submenuId = submenu.identifier?.rawValue.lowercased(),
               submenuId.contains("openwith") || submenuId.contains("link")
            {
                return true
            }
            if submenu.items.contains(where: isDefaultLinkMenuItem) {
                return true
            }
        }
        return false
    }

    private func makeMenuItem(title: String, action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(
            title: title,
            action: #selector(K9ProseMenuActionTarget.performAction(_:)),
            keyEquivalent: ""
        )
        item.target = menuActionTarget
        item.representedObject = action
        return item
    }

    private func linkURL(at event: NSEvent) -> URL? {
        guard let layoutManager, let textContainer, let textStorage, textStorage.length > 0 else {
            return nil
        }
        let point = convert(event.locationInWindow, from: nil)
        let containerPoint = NSPoint(
            x: point.x - textContainerOrigin.x,
            y: point.y - textContainerOrigin.y
        )
        var fraction: CGFloat = 0
        let glyphIndex = layoutManager.glyphIndex(
            for: containerPoint,
            in: textContainer,
            fractionOfDistanceThroughGlyph: &fraction
        )
        guard glyphIndex < layoutManager.numberOfGlyphs else {
            return nil
        }
        let glyphRect = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyphIndex, length: 1),
            in: textContainer
        )
        guard glyphRect.insetBy(dx: -4, dy: -2).contains(containerPoint) else {
            return nil
        }
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < textStorage.length,
              let rawLink = textStorage.attribute(.link, at: charIndex, effectiveRange: nil)
        else {
            return nil
        }
        return Self.extractURL(from: rawLink)
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard let textStorage = layoutManager.textStorage, glyphRange.length > 0 else {
            return false
        }
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let clampedRange = NSIntersectionRange(charRange, NSRange(location: 0, length: textStorage.length))
        guard clampedRange.length > 0 else { return false }

        var dominantFont: NSFont?
        textStorage.enumerateAttribute(.font, in: clampedRange, options: []) { value, _, _ in
            guard let font = value as? NSFont else { return }
            if dominantFont == nil || font.pointSize > dominantFont!.pointSize {
                dominantFont = font
            }
        }
        guard let font = dominantFont else { return false }

        let usedTopOffset = lineFragmentUsedRect.pointee.minY - lineFragmentRect.pointee.minY
        let usedHeight = lineFragmentUsedRect.pointee.height
        let minInUsed = font.ascender
        let maxInUsed = usedHeight + font.descender
        guard minInUsed <= maxInUsed else { return false }

        let centeredInUsed = (usedHeight + font.capHeight) * 0.5
        let clampedInUsed = min(max(centeredInUsed, minInUsed), maxInUsed)
        let targetBaseline = usedTopOffset + (clampedInUsed * 2).rounded() / 2
        guard abs(targetBaseline - baselineOffset.pointee) > 0.01 else {
            return false
        }
        baselineOffset.pointee = targetBaseline
        return true
    }

    private func updateOutsideClickMonitor() {
        guard window != nil, selectedRange().length > 0 else {
            removeOutsideClickMonitor()
            return
        }
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self,
                  let window = self.window,
                  event.window === window,
                  self.selectedRange().length > 0
            else {
                return event
            }
            let point = self.convert(event.locationInWindow, from: nil)
            if !self.bounds.contains(point) || !self.visibleRect.contains(point) {
                self.setSelectedRange(NSRange(location: 0, length: 0))
                if window.firstResponder === self {
                    window.makeFirstResponder(nil)
                }
            }
            return event
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    private func syncTextContainerWidth(_ width: CGFloat) {
        guard !isMeasuring, width.isFinite, width > 0, let textContainer else { return }
        let targetWidth = max(1, width - textContainerInset.width * 2)
        if abs(textContainer.containerSize.width - targetWidth) > 0.25
            || textContainer.containerSize.height != .greatestFiniteMagnitude
        {
            textContainer.containerSize = NSSize(
                width: targetWidth,
                height: .greatestFiniteMagnitude
            )
            layoutManager?.ensureLayout(for: textContainer)
        }
    }
}

private enum K9MarkdownProseBuilder {
    private static let blockSpacing: CGFloat = 8
    private static let bodyLineSpacing: CGFloat = 3
    private static let headingTopSpacing: CGFloat = 4
    private static let listIndentStep: CGFloat = 16
    private static let listMarkerMinWidth: CGFloat = 14
    private static let listMarkerGap: CGFloat = 6
    private static let quoteBarWidth: CGFloat = 2.5
    private static let quoteBarGap: CGFloat = 9

    private final class CacheKey: NSObject {
        let blocks: [K9MarkdownBlock]
        let textScalePercent: Int
        let colorScheme: ColorScheme

        init(blocks: [K9MarkdownBlock], textScalePercent: Int, colorScheme: ColorScheme) {
            self.blocks = blocks
            self.textScalePercent = textScalePercent
            self.colorScheme = colorScheme
        }

        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(blocks)
            hasher.combine(textScalePercent)
            hasher.combine(colorScheme == .dark)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? CacheKey else { return false }
            return textScalePercent == other.textScalePercent
                && colorScheme == other.colorScheme
                && blocks == other.blocks
        }
    }

    private static let cache: NSCache<CacheKey, NSAttributedString> = {
        let cache = NSCache<CacheKey, NSAttributedString>()
        cache.countLimit = 256
        return cache
    }()

    static func build(
        blocks: [K9MarkdownBlock],
        textScalePercent: Int,
        colorScheme: ColorScheme,
        layoutManager: NSLayoutManager?
    ) -> NSAttributedString {
        let key = CacheKey(
            blocks: blocks,
            textScalePercent: textScalePercent,
            colorScheme: colorScheme
        )
        if let cached = cache.object(forKey: key) {
            return cached
        }

        let result = NSMutableAttributedString()
        let bodySize = K9TextStyle.body.pointSize
        let bodyFont = NSFont.systemFont(ofSize: bodySize, weight: .regular)
        let defaultBodyLineHeight = layoutManager?.defaultLineHeight(for: bodyFont)
            ?? ceil(bodyFont.ascender - bodyFont.descender + bodyFont.leading)
        let bodyLineHeight = defaultBodyLineHeight + bodyLineSpacing
        let primaryColor = K9TextColor.primaryNSColor
        let secondaryColor = K9TextColor.secondaryNSColor

        for (index, block) in blocks.enumerated() {
            let isFirstBlock = index == 0
            let isLastBlock = index == blocks.count - 1
            let trailingSpacing: CGFloat = isLastBlock ? 0 : blockSpacing

            let blockAttributed: NSMutableAttributedString
            let separatorFont: NSFont
            let separatorStyle: NSParagraphStyle

            switch block {
            case .heading(let level, let text):
                let style: K9TextStyle = level <= 1 ? .title : (level == 2 ? .headline : .body)
                let size = style.pointSize
                separatorFont = NSFont.systemFont(ofSize: size, weight: .semibold)
                blockAttributed = convertInline(
                    K9MarkdownBlock.inline(text),
                    baseSize: size,
                    baseWeight: .semibold,
                    baseColor: primaryColor
                )
                let makeStyle: (Bool, Bool) -> NSParagraphStyle = { isFirstParagraph, isLastParagraph in
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.lineBreakMode = .byWordWrapping
                    paragraph.paragraphSpacingBefore = (!isFirstBlock && isFirstParagraph) ? headingTopSpacing : 0
                    paragraph.paragraphSpacing = isLastParagraph ? trailingSpacing : 0
                    return paragraph
                }
                applyParagraphStyles(to: blockAttributed, makeStyle: makeStyle)
                separatorStyle = makeStyle(blockAttributed.string.contains("\n") == false, true)

            case .paragraph(let text):
                separatorFont = bodyFont
                blockAttributed = convertInline(
                    K9MarkdownBlock.inline(text),
                    baseSize: bodySize,
                    baseWeight: .regular,
                    baseColor: primaryColor
                )
                let makeStyle: (Bool, Bool) -> NSParagraphStyle = { _, isLastParagraph in
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.lineBreakMode = .byWordWrapping
                    paragraph.minimumLineHeight = bodyLineHeight
                    paragraph.paragraphSpacing = isLastParagraph ? trailingSpacing : 0
                    return paragraph
                }
                applyParagraphStyles(to: blockAttributed, makeStyle: makeStyle)
                separatorStyle = makeStyle(false, true)

            case .listItem(let marker, let indent, let text):
                separatorFont = bodyFont
                let markerFont = NSFont.monospacedDigitSystemFont(ofSize: bodySize, weight: .medium)
                let measuredMarkerWidth = ceil((marker as NSString).size(withAttributes: [.font: markerFont]).width)
                let markerSlotWidth = max(listMarkerMinWidth, measuredMarkerWidth)
                let baseIndent = CGFloat(indent) * listIndentStep
                let markerStart = baseIndent + max(0, markerSlotWidth - measuredMarkerWidth)
                let textIndent = baseIndent + markerSlotWidth + listMarkerGap

                blockAttributed = NSMutableAttributedString(
                    string: "\(marker)\t",
                    attributes: [
                        .font: markerFont,
                        .foregroundColor: secondaryColor
                    ]
                )
                blockAttributed.append(
                    convertInline(
                        K9MarkdownBlock.inline(text),
                        baseSize: bodySize,
                        baseWeight: .regular,
                        baseColor: primaryColor
                    )
                )
                let makeStyle: (Bool, Bool) -> NSParagraphStyle = { isFirstParagraph, isLastParagraph in
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.lineBreakMode = .byWordWrapping
                    paragraph.minimumLineHeight = bodyLineHeight
                    paragraph.firstLineHeadIndent = isFirstParagraph ? markerStart : textIndent
                    paragraph.headIndent = textIndent
                    paragraph.tabStops = [NSTextTab(textAlignment: .left, location: textIndent)]
                    paragraph.paragraphSpacing = isLastParagraph ? trailingSpacing : 0
                    return paragraph
                }
                applyParagraphStyles(to: blockAttributed, makeStyle: makeStyle)
                separatorStyle = makeStyle(blockAttributed.string.contains("\n") == false, true)

            case .quote(let text):
                separatorFont = bodyFont
                let quoteIndent = quoteBarWidth + quoteBarGap
                blockAttributed = convertInline(
                    K9MarkdownBlock.inline(text),
                    baseSize: bodySize,
                    baseWeight: .regular,
                    baseColor: secondaryColor
                )
                let makeStyle: (Bool, Bool) -> NSParagraphStyle = { _, isLastParagraph in
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.lineBreakMode = .byWordWrapping
                    paragraph.minimumLineHeight = bodyLineHeight
                    paragraph.firstLineHeadIndent = quoteIndent
                    paragraph.headIndent = quoteIndent
                    paragraph.paragraphSpacing = isLastParagraph ? trailingSpacing : 0
                    return paragraph
                }
                applyParagraphStyles(to: blockAttributed, makeStyle: makeStyle)
                if blockAttributed.length > 0 {
                    blockAttributed.addAttribute(
                        .k9QuoteBlockId,
                        value: index,
                        range: NSRange(location: 0, length: blockAttributed.length)
                    )
                }
                separatorStyle = makeStyle(false, true)

            case .code, .table, .rule:
                continue
            }

            result.append(blockAttributed)
            if !isLastBlock {
                result.append(
                    NSAttributedString(
                        string: "\n",
                        attributes: [
                            .font: separatorFont,
                            .paragraphStyle: separatorStyle
                        ]
                    )
                )
            }
        }

        let immutable = NSAttributedString(attributedString: result)
        cache.setObject(immutable, forKey: key)
        return immutable
    }

    private static func convertInline(
        _ attributed: AttributedString,
        baseSize: CGFloat,
        baseWeight: NSFont.Weight,
        baseColor: NSColor
    ) -> NSMutableAttributedString {
        let output = NSMutableAttributedString()
        for run in attributed.runs {
            let chunk = String(attributed[run.range].characters)
            guard !chunk.isEmpty else { continue }
            let intent = run.inlinePresentationIntent ?? []
            let font = inlineFont(baseSize: baseSize, baseWeight: baseWeight, intent: intent)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: baseColor
            ]
            if intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = run.link {
                attributes[.link] = link
                if intent.contains(.code) {
                    attributes[.k9CodeLink] = true
                }
            }
            output.append(NSAttributedString(string: chunk, attributes: attributes))
        }
        return output
    }

    private static func inlineFont(
        baseSize: CGFloat,
        baseWeight: NSFont.Weight,
        intent: InlinePresentationIntent
    ) -> NSFont {
        let isBold = intent.contains(.stronglyEmphasized)
        let isItalic = intent.contains(.emphasized)
        let isCode = intent.contains(.code)
        let weight: NSFont.Weight = isBold ? .semibold : baseWeight
        var font: NSFont = isCode
            ? NSFont.monospacedSystemFont(ofSize: max(K9TextStyle.meta.pointSize, baseSize * 0.93), weight: weight)
            : NSFont.systemFont(ofSize: baseSize, weight: weight)
        if isItalic {
            let traits = font.fontDescriptor.symbolicTraits.union(.italic)
            let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
            font = NSFont(descriptor: descriptor, size: baseSize)
                ?? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        return font
    }

    private static func applyParagraphStyles(
        to attributed: NSMutableAttributedString,
        makeStyle: (_ isFirstParagraph: Bool, _ isLastParagraph: Bool) -> NSParagraphStyle
    ) {
        let string = attributed.string as NSString
        let totalLength = string.length
        guard totalLength > 0 else { return }
        var ranges: [NSRange] = []
        var cursor = 0
        while cursor < totalLength {
            let range = string.paragraphRange(for: NSRange(location: cursor, length: 0))
            ranges.append(range)
            let next = NSMaxRange(range)
            if next <= cursor { break }
            cursor = next
        }
        for (index, range) in ranges.enumerated() {
            let style = makeStyle(index == 0, index == ranges.count - 1)
            attributed.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }
}
