import AppKit
import ImageIO
import SwiftUI

enum K9TextStyle: CaseIterable {
    case micro
    case meta
    case caption
    case body
    case headline
    case title
    case largeTitle
    case display

    var baseSize: CGFloat {
        switch self {
        case .micro: return 11
        case .meta: return 12
        case .caption: return 13
        case .body: return 14
        case .headline: return 15
        case .title: return 17
        case .largeTitle: return 20
        case .display: return 24
        }
    }

    var pointSize: CGFloat {
        K9TextScale.shared.scaled(baseSize)
    }
}

@Observable
final class K9TextScale {
    static let shared = K9TextScale()
    static let percentRange = 80 ... 150
    static let defaultPercent = 100
    static let step = 10
    private static let defaultsKey = "K9TextScalePercent"

    private(set) var percent: Int

    private init() {
        let stored = UserDefaults.standard.integer(forKey: Self.defaultsKey)
        percent = stored == 0 ? Self.defaultPercent : Self.clamp(stored)
    }

    var canEnlarge: Bool { percent < Self.percentRange.upperBound }
    var canShrink: Bool { percent > Self.percentRange.lowerBound }
    var isDefault: Bool { percent == Self.defaultPercent }

    func enlarge() {
        set((percent / Self.step + 1) * Self.step)
    }

    func shrink() {
        set(((percent + Self.step - 1) / Self.step - 1) * Self.step)
    }

    func reset() {
        set(Self.defaultPercent)
    }

    func set(_ newPercent: Int) {
        let clamped = Self.clamp(newPercent)
        guard clamped != percent else { return }
        percent = clamped
        if clamped == Self.defaultPercent {
            UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
        } else {
            UserDefaults.standard.set(clamped, forKey: Self.defaultsKey)
        }
    }

    func scaled(_ size: CGFloat) -> CGFloat {
        (size * CGFloat(percent) / 50).rounded() / 2
    }

    private static func clamp(_ value: Int) -> Int {
        min(percentRange.upperBound, max(percentRange.lowerBound, value))
    }
}

extension Font {
    static func k9(_ style: K9TextStyle, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font {
        .system(size: style.pointSize, weight: weight, design: design)
    }

    static func k9Icon(_ size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font {
        .system(size: K9TextScale.shared.scaled(size), weight: weight, design: design)
    }
}

enum K9Radius {
    static let mark: CGFloat = 4
    static let control: CGFloat = 6
    static let block: CGFloat = 8
    static let card: CGFloat = 10
    static let panel: CGFloat = 12
    static let bubble: CGFloat = 16
}

enum K9IconSize {
    static let mini: CGFloat = 9.5
    static let compact: CGFloat = 11
    static let standard: CGFloat = 13
    static let empty: CGFloat = 26
}

enum K9Surface {
    static let topChromeHeight: CGFloat = 36

    static func sidebarBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 27 / 255, green: 28 / 255, blue: 29 / 255)
            : Color(red: 244 / 255, green: 244 / 255, blue: 246 / 255)
    }

    static func listBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 24 / 255, green: 25 / 255, blue: 26 / 255)
            : Color(red: 250 / 255, green: 250 / 255, blue: 251 / 255)
    }

    static func canvasBackground(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 23 / 255, green: 23 / 255, blue: 24 / 255)
            : Color.white
    }

    static func columnSeam(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 42 / 255, green: 42 / 255, blue: 43 / 255)
            : Color.black.opacity(0.08)
    }

    static func sidebarSelectedFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.07)
    }

    static func sidebarHoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.05)
            : Color.black.opacity(0.04)
    }

    static func cardFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.038)
            : Color(red: 248 / 255, green: 248 / 255, blue: 250 / 255)
    }

    static func cardHeaderFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.028)
            : Color.black.opacity(0.022)
    }

    static func subtleFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.042)
    }

    static func hoverFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.055)
    }

    static func activeFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.10)
    }

    static let selectedContentFill = Color(nsColor: .selectedContentBackgroundColor)
    static let toggledFill = Color.accentColor.opacity(0.14)

    static func scrim(_ scheme: ColorScheme) -> Color {
        Color.black.opacity(scheme == .dark ? 0.42 : 0.20)
    }

    static func hairlineBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.075)
            : Color.black.opacity(0.08)
    }

    static func strongBorderNSColor(_ scheme: ColorScheme) -> NSColor {
        scheme == .dark ? .k9Ink(1, alpha: 0.15) : .k9Ink(0, alpha: 0.14)
    }

    static func strongBorder(_ scheme: ColorScheme) -> Color {
        Color(nsColor: strongBorderNSColor(scheme))
    }

    static func inputFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.045)
            : Color.black.opacity(0.035)
    }

    static func userMessageBubbleFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.065)
            : Color.black.opacity(0.05)
    }
}

struct K9MaxWidthContainer: Layout {
    let maxWidth: CGFloat
    var alignment: HorizontalAlignment = .trailing

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let cappedWidth = proposal.width.map { min($0, maxWidth) } ?? maxWidth
        return subview.sizeThatFits(ProposedViewSize(width: cappedWidth, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let anchor: UnitPoint = alignment == .trailing ? .topTrailing : .topLeading
        let x = alignment == .trailing ? bounds.maxX : bounds.minX
        subview.place(
            at: CGPoint(x: x, y: bounds.minY),
            anchor: anchor,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

struct K9MessageCopyButton: View {
    let text: String
    var compact: Bool = false
    var helpText: String = String(localized: "Copy")
    @Binding var isCopied: Bool
    var onCopy: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isButtonHovered = false

    private var buttonSize: CGFloat {
        compact ? 22 : 24
    }

    private var iconSize: CGFloat {
        compact ? K9IconSize.compact : K9IconSize.standard
    }

    var body: some View {
        Button {
            guard !isCopied else { return }
            if let onCopy {
                onCopy()
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                isCopied = true
                Task {
                    try? await Task.sleep(for: .milliseconds(1500))
                    isCopied = false
                }
            }
        } label: {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .font(.k9Icon(iconSize, weight: .medium))
                .foregroundStyle(
                    isCopied
                        ? K9Hue.green.symbolColor
                        : (isButtonHovered ? Color.primary : K9TextColor.tertiary)
                )
                .frame(width: buttonSize, height: buttonSize)
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(isButtonHovered && !isCopied ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isCopied)
        .onHover { hovering in
            isButtonHovered = hovering
        }
        .animation(reduceMotion ? nil : K9Motion.hoverEase, value: isButtonHovered)
        .animation(reduceMotion ? nil : K9Motion.hoverEase, value: isCopied)
        .help(isCopied ? String(localized: "Copied") : helpText)
        .accessibilityLabel(Text(isCopied ? String(localized: "Copied") : helpText))
    }
}

struct K9FramelessWindowConfigurator: NSViewRepresentable {
    static weak var window: NSWindow?

    var colorScheme: ColorScheme

    func makeNSView(context: Context) -> NSView {
        let view = TrackingView()
        view.colorScheme = colorScheme
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? TrackingView else { return }
        view.update(colorScheme: colorScheme)
    }

    private final class TrackingView: NSView {
        var colorScheme: ColorScheme = .dark
        private var appliedColorScheme: ColorScheme?
        private weak var appliedWindow: NSWindow?
        private var observedButtons: [NSButton] = []
        private var observedWindow: NSWindow?
        private var isAlignmentScheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                appliedWindow = nil
            }
            applyStyle()
            observeWindow()
            observeTrafficLights()
        }

        func update(colorScheme: ColorScheme) {
            let schemeChanged = self.colorScheme != colorScheme || appliedColorScheme != colorScheme
            let windowChanged = appliedWindow !== window
            self.colorScheme = colorScheme
            guard schemeChanged || windowChanged else { return }
            applyStyle()
        }

        func applyStyle() {
            guard let window else { return }
            appliedWindow = window
            K9FramelessWindowConfigurator.window = window
            appliedColorScheme = colorScheme
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.toolbar = nil
            window.isMovableByWindowBackground = false
            window.backgroundColor = colorScheme == .dark
                ? NSColor(srgbRed: 23 / 255, green: 23 / 255, blue: 24 / 255, alpha: 1)
                : NSColor.white
            alignTrafficLights()
        }

        private var trafficLights: [NSButton] {
            guard let window else { return [] }
            return [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
        }

        private static let windowLayoutNotifications: [Notification.Name] = [
            NSWindow.didResizeNotification,
            NSWindow.didEndLiveResizeNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didExitFullScreenNotification
        ]

        private func observeWindow() {
            guard observedWindow !== window else { return }
            if let observedWindow {
                for name in Self.windowLayoutNotifications {
                    NotificationCenter.default.removeObserver(self, name: name, object: observedWindow)
                }
            }
            observedWindow = window
            guard let window else { return }
            for name in Self.windowLayoutNotifications {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(trafficLightLayoutDidChange),
                    name: name,
                    object: window
                )
            }
        }

        private func observeTrafficLights() {
            let buttons = trafficLights
            guard buttons.map(ObjectIdentifier.init) != observedButtons.map(ObjectIdentifier.init) else { return }
            for button in observedButtons {
                NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: button)
            }
            observedButtons = buttons
            for button in buttons {
                button.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(trafficLightLayoutDidChange),
                    name: NSView.frameDidChangeNotification,
                    object: button
                )
            }
            alignTrafficLights()
        }

        @objc private func trafficLightLayoutDidChange(_ notification: Notification) {
            alignTrafficLights()
            guard !isAlignmentScheduled else { return }
            isAlignmentScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isAlignmentScheduled = false
                self.observeTrafficLights()
                self.alignTrafficLights()
            }
        }

        private func alignTrafficLights() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            let centerFromTop = K9Surface.topChromeHeight / 2
            for button in trafficLights {
                guard let container = button.superview else { continue }
                let height = button.frame.height
                let y = container.isFlipped
                    ? centerFromTop - height / 2
                    : container.bounds.height - centerFromTop - height / 2
                if abs(button.frame.origin.y - y) > 0.25 {
                    button.setFrameOrigin(NSPoint(x: button.frame.origin.x, y: y))
                }
            }
        }
    }
}

struct K9WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DragView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        private var click1RestFrame: NSRect?
        private var click1Timestamp: TimeInterval = 0
        private var doubleClickBaselineFrame: NSRect?
        private var doubleClickWasMiniaturized = false
        private var doubleClickWindowChanged = false
        private var doubleClickToken: UInt64 = 0
        private weak var observedWindow: NSWindow?

        private static let doubleClickNotifications: [Notification.Name] = [
            NSWindow.didResizeNotification,
            NSWindow.didMoveNotification,
            NSWindow.willMiniaturizeNotification,
            NSWindow.didMiniaturizeNotification
        ]

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow !== observedWindow {
                resetDoubleClickTracking()
            }
        }

        deinit {
            stopObservingWindow()
        }

        override func mouseDown(with event: NSEvent) {
            doubleClickToken &+= 1
            if event.clickCount == 2 {
                beginDoubleClickTracking(for: event)
                return
            }
            resetDoubleClickTracking()
            guard event.clickCount == 1 else {
                super.mouseDown(with: event)
                return
            }
            window?.performDrag(with: event)
            click1RestFrame = window?.frame
            click1Timestamp = event.timestamp
        }

        override func mouseUp(with event: NSEvent) {
            guard event.clickCount == 2 else {
                super.mouseUp(with: event)
                return
            }
            guard let window, !window.styleMask.contains(.fullScreen) else {
                resetDoubleClickTracking()
                return
            }
            let baselineFrame = doubleClickBaselineFrame ?? window.frame
            let wasMiniaturized = doubleClickWasMiniaturized
            let alreadyChanged = doubleClickWindowChanged
                || window.frame != baselineFrame
                || window.isMiniaturized != wasMiniaturized
            guard !alreadyChanged else {
                resetDoubleClickTracking()
                return
            }
            let location = convert(event.locationInWindow, from: nil)
            guard bounds.contains(location) else {
                resetDoubleClickTracking()
                return
            }
            let token = doubleClickToken
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, self.doubleClickToken == token else { return }
                let handledBySystem = self.doubleClickWindowChanged
                    || window.map {
                        $0.frame != baselineFrame
                            || $0.isMiniaturized != wasMiniaturized
                            || $0.styleMask.contains(.fullScreen)
                    } ?? true
                self.resetDoubleClickTracking()
                guard !handledBySystem, let window else { return }
                self.performTitlebarDoubleClick(on: window)
            }
        }

        private func beginDoubleClickTracking(for event: NSEvent) {
            stopObservingWindow()
            guard let window else {
                doubleClickBaselineFrame = nil
                doubleClickWasMiniaturized = false
                doubleClickWindowChanged = false
                return
            }
            let maxDoubleClickWindow = max(NSEvent.doubleClickInterval * 1.5, 0.75)
            let baselineFrame: NSRect
            if let restFrame = click1RestFrame,
               event.timestamp >= click1Timestamp,
               event.timestamp - click1Timestamp <= maxDoubleClickWindow {
                baselineFrame = restFrame
            } else {
                baselineFrame = window.frame
            }
            doubleClickBaselineFrame = baselineFrame
            doubleClickWasMiniaturized = window.isMiniaturized
            doubleClickWindowChanged = window.frame != baselineFrame
            guard !doubleClickWindowChanged else { return }
            observedWindow = window
            for name in Self.doubleClickNotifications {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(windowDidChangeDuringDoubleClick),
                    name: name,
                    object: window
                )
            }
        }

        @objc private func windowDidChangeDuringDoubleClick(_ notification: Notification) {
            doubleClickWindowChanged = true
            stopObservingWindow()
        }

        private func stopObservingWindow() {
            guard let observedWindow else { return }
            for name in Self.doubleClickNotifications {
                NotificationCenter.default.removeObserver(self, name: name, object: observedWindow)
            }
            self.observedWindow = nil
        }

        private func resetDoubleClickTracking() {
            stopObservingWindow()
            doubleClickBaselineFrame = nil
            doubleClickWasMiniaturized = false
            doubleClickWindowChanged = false
        }

        private func performTitlebarDoubleClick(on window: NSWindow) {
            if let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                switch action {
                case "None":
                    return
                case "Minimize":
                    window.performMiniaturize(nil)
                default:
                    window.performZoom(nil)
                }
                return
            }
            if UserDefaults.standard.bool(forKey: "AppleMiniaturizeOnDoubleClick") {
                window.performMiniaturize(nil)
            } else {
                window.performZoom(nil)
            }
        }
    }
}

struct K9SheetCloseButton: View {
    let action: () -> Void
    var accessibilityLabelText: String = String(localized: "Close")
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                .frame(width: 24, height: 24, alignment: .center)
                .background(
                    Circle()
                        .fill(isHovered ? K9Surface.activeFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(Text(accessibilityLabelText))
        .help(String(localized: "Close (Esc)"))
    }
}

struct K9RowHoverButton: View {
    let symbolName: String
    let help: String
    var iconSize: CGFloat = K9IconSize.mini
    var isOnAccent: Bool = false
    var isOnImage: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.k9Icon(iconSize, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 20, height: 20)
                .background(Circle().fill(fillColor))
                .overlay(Circle().strokeBorder(isOnImage ? Color.white.opacity(0.28) : Color.clear, lineWidth: 0.5))
                .contentShape(Circle())
                .opacity(isEnabled ? 1 : K9Layout.disabledOpacity)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(help)
        .accessibilityLabel(Text(help))
    }

    private var isHighlighted: Bool {
        isHovered && isEnabled
    }

    private var iconColor: Color {
        if isOnAccent || isOnImage {
            return .white
        }
        return isHighlighted ? .primary : K9TextColor.secondary
    }

    private var fillColor: Color {
        if isOnImage {
            return Color(white: isHighlighted ? 0.34 : 0.16)
        }
        if isOnAccent {
            return Color.white.opacity(isHighlighted ? 0.3 : 0.18)
        }
        return isHighlighted ? K9Surface.activeFill(colorScheme) : K9Surface.subtleFill(colorScheme)
    }
}

struct K9TrailingFadeMask: View {
    let isActive: Bool
    var fadeWidth: CGFloat = 22
    var clearWidth: CGFloat = 16

    var body: some View {
        HStack(spacing: 0) {
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: isActive ? fadeWidth : 0)
            Color.clear
                .frame(width: isActive ? clearWidth : 0)
        }
    }
}

enum K9Motion {
    static func sidebarSpring(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.28, dampingFraction: 0.88)
    }

    static func selectionSpring(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 0.86)
    }

    static func revealSpring(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.26, dampingFraction: 0.90)
    }

    static let hoverEase: Animation = .easeOut(duration: 0.12)
}

struct K9PressableStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.975
    var pressedOpacity: Double = 0.92

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

struct K9FocusExpandButton: View {
    let isCollapsed: Bool
    let expandHelp: String
    let restoreHelp: String
    let expandAccessibilityLabel: String
    let restoreAccessibilityLabel: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var symbolName: String {
        isCollapsed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
    }

    var body: some View {
        Button {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                action()
            }
        } label: {
            K9IconButtonLabel(symbolName: symbolName, isHighlighted: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(isCollapsed ? restoreAccessibilityLabel : expandAccessibilityLabel)
        .help(isCollapsed ? restoreHelp : expandHelp)
    }
}

struct K9LineAlignedIcon: View {
    let symbolName: String
    let color: Color
    var iconSize: CGFloat = K9IconSize.standard
    var boxWidth: CGFloat = 16
    var lineHeight: CGFloat = 16
    var weight: Font.Weight = .semibold

    var body: some View {
        Image(systemName: symbolName)
            .font(.k9Icon(iconSize, weight: weight))
            .foregroundStyle(color)
            .k9IconSlot(boxWidth, height: lineHeight)
    }
}

extension VerticalAlignment {
    private enum K9SheetTitleCenter: AlignmentID {
        static func defaultValue(in dimensions: ViewDimensions) -> CGFloat {
            dimensions[VerticalAlignment.center]
        }
    }

    static let k9SheetTitleCenter = VerticalAlignment(K9SheetTitleCenter.self)
}

struct K9SheetHeader<Subtitle: View>: View {
    let symbolName: String
    var isDestructive: Bool = false
    let title: String
    let onClose: () -> Void
    @ViewBuilder let subtitle: () -> Subtitle

    var body: some View {
        HStack(alignment: .k9SheetTitleCenter, spacing: 12) {
            K9SheetHeaderIcon(
                symbolName: symbolName,
                color: isDestructive ? K9Hue.red.symbolColor : K9TextColor.secondary
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.k9(.title, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .alignmentGuide(.k9SheetTitleCenter) { dimensions in
                        dimensions[VerticalAlignment.center]
                    }
                subtitle()
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
            }
            Spacer(minLength: 8)
            K9SheetCloseButton(action: onClose)
        }
    }
}

@propertyWrapper
struct K9StoredExpansion: DynamicProperty {
    private let key: String
    @State private var value: Bool

    init(wrappedValue: Bool, _ key: String) {
        self.key = key
        _value = State(initialValue: UserDefaults.standard.object(forKey: key) as? Bool ?? wrappedValue)
    }

    var wrappedValue: Bool {
        get { value }
        nonmutating set {
            value = newValue
            UserDefaults.standard.set(newValue, forKey: key)
        }
    }
}

struct K9SheetHeaderIcon: View {
    let symbolName: String
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        ZStack {
            RoundedRectangle(cornerRadius: (side * 0.28).rounded(), style: .continuous)
                .fill(color.opacity(0.14))
            Image(systemName: symbolName)
                .font(.k9Icon(size * 0.48, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: side, height: side)
    }
}

struct K9ActionButtonLabel: View {
    let title: String
    var symbolName: String? = nil
    var iconSize: CGFloat = K9IconSize.compact
    var textStyle: K9TextStyle = .caption
    var weight: Font.Weight = .medium
    var isLoading: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            if symbolName != nil || isLoading {
                ZStack {
                    if isLoading {
                        K9Spinner()
                    } else if let symbolName {
                        Image(systemName: symbolName)
                            .font(.k9Icon(iconSize, weight: .semibold))
                    }
                }
                .k9IconSlot(14, height: 14)
            }

            Text(title)
                .font(.k9(textStyle, weight: weight))
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

extension NSColor {
    static func k9Dynamic(dark: NSColor, light: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static func k9RGB(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    static func k9Ink(_ white: CGFloat, alpha: CGFloat) -> NSColor {
        NSColor(srgbRed: white, green: white, blue: white, alpha: alpha)
    }
}

enum K9TextColor {
    static let secondaryNSColor: NSColor = .k9Dynamic(dark: .k9Ink(1, alpha: 0.66), light: .k9Ink(0, alpha: 0.66))
    static let secondary = Color(nsColor: secondaryNSColor)
    static let tertiary = Color(nsColor: .k9Dynamic(dark: .k9Ink(1, alpha: 0.6), light: .k9Ink(0, alpha: 0.62)))
    static let onSelection = Color.white.opacity(0.9)
}

enum K9Hue {
    case green
    case blue
    case purple
    case amber
    case red
    case indigo
    case cyan
    case yellow

    var baseColor: Color { roles.base }
    var symbolColor: Color { roles.symbol }
    var textColor: Color { roles.text }
    var textNSColor: NSColor { roles.textNSColor }
    var solidFillColor: Color { roles.solidFill }
    var softFillColor: Color { roles.base.opacity(0.14) }
    var calloutFillColor: Color { roles.base.opacity(0.11) }
    var borderColor: Color { roles.base.opacity(0.32) }

    private var roles: K9HueRoles {
        switch self {
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        case .amber: return .amber
        case .red: return .red
        case .indigo: return .indigo
        case .cyan: return .cyan
        case .yellow: return .yellow
        }
    }
}

private struct K9HueRoles {
    let base: Color
    let symbol: Color
    let text: Color
    let textNSColor: NSColor
    let solidFill: Color

    init(base: NSColor, symbol: (dark: UInt32, light: UInt32), text: (dark: UInt32, light: UInt32), solidFill: (dark: UInt32, light: UInt32)) {
        self.base = Color(nsColor: base)
        self.symbol = Color(nsColor: .k9Dynamic(dark: .k9RGB(symbol.dark), light: .k9RGB(symbol.light)))
        let textNSColor = NSColor.k9Dynamic(dark: .k9RGB(text.dark), light: .k9RGB(text.light))
        self.textNSColor = textNSColor
        self.text = Color(nsColor: textNSColor)
        self.solidFill = Color(nsColor: .k9Dynamic(dark: .k9RGB(solidFill.dark), light: .k9RGB(solidFill.light)))
    }

    static let green = K9HueRoles(base: .systemGreen, symbol: (0x30D158, 0x008D34), text: (0x41DC63, 0x037028), solidFill: (0x02842E, 0x028430))
    static let blue = K9HueRoles(base: .systemBlue, symbol: (0x0A93FF, 0x0072D8), text: (0x8DC3FE, 0x025AAC), solidFill: (0x0173CC, 0x0171D5))
    static let purple = K9HueRoles(base: .systemPurple, symbol: (0xE03BF7, 0xBD1AD2), text: (0xF39FFF, 0x9602A8), solidFill: (0xC203D9, 0xBF1DD4))
    static let amber = K9HueRoles(base: .systemOrange, symbol: (0xFF9230, 0xBB6101), text: (0xFFB075, 0x954C01), solidFill: (0xAE5C02, 0xB15B01))
    static let red = K9HueRoles(base: .systemRed, symbol: (0xFF4245, 0xE30623), text: (0xFEA79F, 0xB30319), solidFill: (0xE0182A, 0xE30623))
    static let indigo = K9HueRoles(base: .systemIndigo, symbol: (0x7485FE, 0x6155F5), text: (0xAFBDFF, 0x4F3ADA), solidFill: (0x5862E3, 0x6155F5))
    static let cyan = K9HueRoles(base: .systemCyan, symbol: (0x3CD3FE, 0x0684A0), text: (0x3CD3FE, 0x076980), solidFill: (0x057B98, 0x037C96))
    static let yellow = K9HueRoles(base: .systemYellow, symbol: (0xFFD600, 0x9A7B03), text: (0xFED60F, 0x7B6101), solidFill: (0x867004, 0x8A6E05))
}

extension K9StatusTone {
    var hue: K9Hue? {
        switch self {
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        case .amber: return .amber
        case .red: return .red
        case .gray: return nil
        }
    }

    var baseColor: Color {
        hue?.baseColor ?? Color(nsColor: .secondaryLabelColor)
    }

    var symbolColor: Color {
        hue?.symbolColor ?? K9TextColor.secondary
    }

    var textColor: Color {
        hue?.textColor ?? K9TextColor.secondary
    }

    var softBackgroundColor: Color {
        baseColor.opacity(0.14)
    }

    var borderColor: Color {
        baseColor.opacity(0.32)
    }
}

struct K9StatusBadge: View {
    enum VisualStyle {
        case pill
        case subtleDot
    }

    let text: String
    let tone: K9StatusTone
    var symbolName: String? = nil
    var inverted: Bool = false
    var style: VisualStyle = .pill
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 4.5) {
            if style == .subtleDot {
                Circle()
                    .fill(inverted ? Color.white : tone.symbolColor)
                    .frame(width: 6, height: 6)
                    .frame(width: 6, height: 14, alignment: .center)
            } else if let symbolName {
                Image(systemName: symbolName)
                    .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                    .k9IconSlot(12, height: 14)
            } else {
                Circle()
                    .fill(inverted ? Color.white : tone.symbolColor)
                    .frame(width: 6, height: 6)
                    .frame(width: 6, height: 14, alignment: .center)
            }
            Text(text)
                .font(.k9(.meta, weight: style == .subtleDot ? .medium : .semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .frame(minHeight: 14)
        .foregroundStyle(
            inverted
                ? Color.white
                : (style == .subtleDot ? K9TextColor.secondary : tone.textColor)
        )
        .padding(.horizontal, style == .subtleDot ? 7.5 : 8)
        .padding(.vertical, 3)
        .background(
            Group {
                if style == .subtleDot {
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(inverted ? Color.black.opacity(0.22) : K9Surface.subtleFill(colorScheme))
                } else {
                    Capsule()
                        .fill(inverted ? Color.black.opacity(0.22) : tone.softBackgroundColor)
                }
            }
        )
    }
}

struct K9MetaTag: View {
    let text: String
    var symbolName: String? = nil
    var monospaced: Bool = false
    var hue: K9Hue? = nil
    var avatarLogin: String? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 4.5) {
            if let avatarLogin {
                K9AvatarView(login: avatarLogin, size: 15)
            } else if let symbolName {
                Image(systemName: symbolName)
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .frame(height: K9TextScale.shared.scaled(14), alignment: .center)
            }
            Text(text)
                .font(.k9(.meta, weight: .medium, design: monospaced ? .monospaced : .default))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(hue?.textColor ?? K9TextColor.secondary)
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(hue?.softFillColor ?? K9Surface.subtleFill(colorScheme))
        )
    }
}

struct K9DiffStat: View {
    let additions: Int
    let deletions: Int
    var changedFiles: Int? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(verbatim: "+" + additions.formatted())
                .foregroundStyle(K9Hue.green.textColor)
            Text(verbatim: "\u{2212}" + deletions.formatted())
                .foregroundStyle(K9Hue.red.textColor)
            HStack(spacing: 2) {
                ForEach(Array(blockColors.enumerated()), id: \.offset) { _, color in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(color)
                        .frame(width: 8, height: 8)
                }
            }
        }
        .font(.k9(.meta, weight: .semibold))
        .monospacedDigit()
        .lineLimit(1)
        .frame(minHeight: 14)
        .padding(.horizontal, 2)
        .padding(.vertical, 3)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .help(summary)
    }

    private var blockColors: [Color] {
        let total = additions + deletions
        let added = total < 5 ? additions : additions * 5 / total
        let removed = total < 5 ? deletions : deletions * 5 / total
        return Array(repeating: K9Hue.green.symbolColor, count: added)
            + Array(repeating: K9Hue.red.symbolColor, count: removed)
            + Array(repeating: K9Surface.strongBorder(colorScheme), count: 5 - added - removed)
    }

    private var summary: String {
        let added = additions.formatted()
        let removed = deletions.formatted()
        if let changedFiles {
            return String(localized: "Files changed: \(changedFiles.formatted()) · Lines added: \(added) · Lines removed: \(removed)")
        }
        return String(localized: "Lines added: \(added) · Lines removed: \(removed)")
    }
}

enum K9LayoutMode: Equatable {
    case compact
    case medium
    case regular

    var isCompact: Bool {
        self == .compact
    }

    var isNarrow: Bool {
        self != .regular
    }

    static func forWidth(_ width: CGFloat) -> K9LayoutMode {
        if width < 680 {
            return .compact
        }
        if width < 1020 {
            return .medium
        }
        return .regular
    }
}

private struct K9LayoutModeKey: EnvironmentKey {
    static let defaultValue: K9LayoutMode = .regular
}

extension EnvironmentValues {
    var k9LayoutMode: K9LayoutMode {
        get { self[K9LayoutModeKey.self] }
        set { self[K9LayoutModeKey.self] = newValue }
    }
}

private struct K9AdaptiveTwoColumnLayout: Layout {
    var alignment: VerticalAlignment
    var horizontalSpacing: CGFloat
    var verticalSpacing: CGFloat
    var prefersUnwrappedLeading: Bool
    var stackedTrailingLeadingInset: CGFloat = 0
    var trailingTrailingInset: CGFloat = 0
    var stackedTrailingBottomInset: CGFloat = 0

    struct Cache {
        var trailingIdeal: CGSize = .zero
        var leadingIdeal: CGSize = .zero
    }

    func makeCache(subviews: Subviews) -> Cache {
        guard subviews.count == 2 else { return Cache() }
        return Cache(
            trailingIdeal: subviews[1].sizeThatFits(.unspecified),
            leadingIdeal: subviews[0].sizeThatFits(.unspecified)
        )
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        guard subviews.count == 2 else { return }
        cache.trailingIdeal = subviews[1].sizeThatFits(.unspecified)
        cache.leadingIdeal = subviews[0].sizeThatFits(.unspecified)
    }

    private func hasVisibleTrailing(_ cache: Cache) -> Bool {
        cache.trailingIdeal.width > 0.5 || cache.trailingIdeal.height > 0.5
    }

    private func fitsSideBySide(
        availableWidth: CGFloat,
        proposalHeight: CGFloat?,
        leading: LayoutSubview,
        cache: Cache
    ) -> (fits: Bool, leadingSize: CGSize) {
        guard availableWidth.isFinite else {
            return (true, cache.leadingIdeal)
        }
        let trailingWidth = cache.trailingIdeal.width
        let remaining = availableWidth - trailingWidth - trailingTrailingInset - horizontalSpacing
        guard remaining > 0 else {
            return (false, .zero)
        }
        if cache.leadingIdeal.width <= remaining + 0.5 {
            return (true, cache.leadingIdeal)
        }
        if prefersUnwrappedLeading {
            return (false, .zero)
        }
        let minSideBySideLeading = min(cache.leadingIdeal.width, 160)
        guard remaining >= minSideBySideLeading else {
            return (false, .zero)
        }
        let leadingSize = leading.sizeThatFits(ProposedViewSize(width: remaining, height: proposalHeight))
        if leadingSize.width <= remaining + 0.5 {
            return (true, leadingSize)
        }
        return (false, .zero)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let first = subviews.first else { return .zero }
        guard subviews.count == 2, hasVisibleTrailing(cache) else {
            let leadingSize = first.sizeThatFits(proposal)
            return CGSize(width: proposal.width ?? leadingSize.width, height: leadingSize.height)
        }
        let trailing = subviews[1]
        let availableWidth = proposal.width ?? .infinity
        let decision = fitsSideBySide(
            availableWidth: availableWidth,
            proposalHeight: proposal.height,
            leading: first,
            cache: cache
        )
        if decision.fits {
            let width = proposal.width ?? (decision.leadingSize.width + horizontalSpacing + cache.trailingIdeal.width + trailingTrailingInset)
            let height = max(decision.leadingSize.height, cache.trailingIdeal.height)
            return CGSize(width: width, height: height)
        }
        let stackedLeading = first.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let stackedTrailingWidth = proposal.width.map { max(0, $0 - stackedTrailingLeadingInset - trailingTrailingInset) }
        let stackedTrailing = trailing.sizeThatFits(ProposedViewSize(width: stackedTrailingWidth, height: nil))
        let width = proposal.width ?? max(stackedLeading.width, stackedTrailing.width + stackedTrailingLeadingInset + trailingTrailingInset)
        let height = stackedLeading.height + verticalSpacing + stackedTrailing.height + stackedTrailingBottomInset
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard let first = subviews.first else { return }
        guard subviews.count == 2, hasVisibleTrailing(cache) else {
            let leadingSize = first.sizeThatFits(ProposedViewSize(width: bounds.width, height: bounds.height))
            first.place(
                at: bounds.origin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: leadingSize.height)
            )
            return
        }
        let trailing = subviews[1]
        let decision = fitsSideBySide(
            availableWidth: bounds.width,
            proposalHeight: bounds.height,
            leading: first,
            cache: cache
        )
        if decision.fits {
            let trailingSize = cache.trailingIdeal
            let leadingMaxWidth = max(0, bounds.width - trailingSize.width - trailingTrailingInset - horizontalSpacing)
            let leadingSize = decision.leadingSize
            let rowHeight = max(leadingSize.height, trailingSize.height)
            let leadingY = alignedY(containerY: bounds.minY, containerHeight: rowHeight, itemHeight: leadingSize.height)
            let trailingY = alignedY(containerY: bounds.minY, containerHeight: rowHeight, itemHeight: trailingSize.height)
            first.place(
                at: CGPoint(x: bounds.minX, y: leadingY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: leadingMaxWidth, height: leadingSize.height)
            )
            trailing.place(
                at: CGPoint(x: bounds.maxX - trailingTrailingInset, y: trailingY),
                anchor: .topTrailing,
                proposal: ProposedViewSize(width: trailingSize.width, height: trailingSize.height)
            )
            return
        }
        let stackedLeading = first.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        let stackedTrailingWidth = max(0, bounds.width - stackedTrailingLeadingInset - trailingTrailingInset)
        let stackedTrailing = trailing.sizeThatFits(ProposedViewSize(width: stackedTrailingWidth, height: nil))
        first.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: stackedLeading.height)
        )
        trailing.place(
            at: CGPoint(x: bounds.minX + stackedTrailingLeadingInset, y: bounds.minY + stackedLeading.height + verticalSpacing),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: stackedTrailingWidth, height: stackedTrailing.height)
        )
    }

    private func alignedY(containerY: CGFloat, containerHeight: CGFloat, itemHeight: CGFloat) -> CGFloat {
        switch alignment {
        case .top:
            return containerY
        case .bottom:
            return containerY + max(0, containerHeight - itemHeight)
        default:
            return containerY + max(0, (containerHeight - itemHeight) / 2)
        }
    }
}

struct K9AdaptiveRow<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .center
    var horizontalSpacing: CGFloat = 10
    var verticalSpacing: CGFloat = 8
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        K9AdaptiveTwoColumnLayout(
            alignment: alignment,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing,
            prefersUnwrappedLeading: false
        ) {
            HStack(alignment: alignment, spacing: horizontalSpacing) {
                leading()
            }
            HStack(alignment: alignment, spacing: horizontalSpacing) {
                trailing()
            }
        }
    }
}

struct K9CompactBackButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                Text(title)
                    .font(.k9(.caption, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.96))
        .fixedSize(horizontal: true, vertical: false)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(title)
    }
}

struct K9SectionCard<HeaderTrailing: View, Content: View>: View {
    let title: String
    let symbolName: String
    var expandVertically: Bool = false
    @ViewBuilder let headerTrailing: () -> HeaderTrailing
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    private var hasTrailing: Bool {
        HeaderTrailing.self != EmptyView.self
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if hasTrailing {
                    K9AdaptiveTwoColumnLayout(
                        alignment: .center,
                        horizontalSpacing: 8,
                        verticalSpacing: 8,
                        prefersUnwrappedLeading: true
                    ) {
                        titleGroup(fixed: false)
                        HStack(alignment: .center, spacing: 6) {
                            headerTrailing()
                        }
                    }
                } else {
                    HStack(alignment: .center, spacing: 8) {
                        titleGroup(fixed: false)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, K9Layout.cardInset)
            .padding(.vertical, 10)
            .background(
                UnevenRoundedRectangle(
                    topLeadingRadius: K9Radius.card,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: K9Radius.card,
                    style: .continuous
                )
                .fill(K9Surface.cardHeaderFill(colorScheme))
            )

            Divider()
                .opacity(colorScheme == .dark ? 0.55 : 0.75)

            content()

            if expandVertically {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: expandVertically ? .infinity : nil, alignment: .topLeading)
        .k9CardSurface()
    }

    private func titleGroup(fixed: Bool) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .k9IconSlot(18, height: 15)
            Text(title)
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: fixed, vertical: false)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

struct K9CollapsibleSectionCard<HeaderTrailing: View, Content: View>: View {
    let title: String
    let symbolName: String
    let isExpanded: Bool
    var reduceMotion: Bool = false
    let onToggle: () -> Void
    @ViewBuilder let headerTrailing: () -> HeaderTrailing
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHeaderHovered: Bool = false

    private var hasTrailing: Bool {
        HeaderTrailing.self != EmptyView.self
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if hasTrailing {
                    K9AdaptiveTwoColumnLayout(
                        alignment: .center,
                        horizontalSpacing: 8,
                        verticalSpacing: 2,
                        prefersUnwrappedLeading: true,
                        stackedTrailingLeadingInset: K9Layout.cardInset + K9TextScale.shared.scaled(12) + 6,
                        trailingTrailingInset: K9Layout.cardInset,
                        stackedTrailingBottomInset: 10
                    ) {
                        headerToggleButton(fixedTitle: false)
                        HStack(alignment: .center, spacing: 6) {
                            headerTrailing()
                        }
                    }
                } else {
                    headerToggleButton(fixedTitle: false)
                }
            }
            .background(isHeaderHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.cardHeaderFill(colorScheme))
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHeaderHovered = hovering
                }
            }

            if isExpanded {
                Divider()
                    .opacity(colorScheme == .dark ? 0.55 : 0.75)
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
        .k9CardSurface()
    }

    private func headerToggleButton(fixedTitle: Bool, verticalPadding: CGFloat = 10) -> some View {
        Button {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                onToggle()
            }
        } label: {
            HStack(alignment: .center, spacing: 6) {
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHeaderHovered)
                Image(systemName: symbolName)
                    .font(.k9Icon(K9IconSize.standard, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .k9IconSlot(18, height: 15)
                Text(title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: fixedTitle, vertical: false)
                Spacer(minLength: 8)
            }
            .padding(.leading, K9Layout.cardInset)
            .padding(.trailing, hasTrailing ? 0 : K9Layout.cardInset)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .accessibilityAddTraits(.isHeader)
    }
}

final class K9ImageCache: @unchecked Sendable {
    static let shared = K9ImageCache()
    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 128
        return c
    }()
    private let sizeCache: NSCache<NSString, NSValue> = {
        let c = NSCache<NSString, NSValue>()
        c.countLimit = 512
        return c
    }()
    private let lock = NSLock()
    private var keysByPath: [String: Set<String>] = [:]
    private var versionByPath: [String: Int] = [:]

    static func cacheKey(for url: URL) -> String {
        url.path
    }

    static func thumbnailCacheKey(for url: URL, maxPixelSize: CGFloat, cacheVersion: String? = nil) -> String {
        let ver = shared.version(for: url)
        if let cacheVersion, !cacheVersion.isEmpty {
            return "\(url.path)|\(Int(ceil(maxPixelSize)))|\(ver)|\(cacheVersion)"
        }
        return "\(url.path)|\(Int(ceil(maxPixelSize)))|\(ver)"
    }

    func version(for url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return versionByPath[url.path] ?? 0
    }

    func invalidate(urls: [URL]) {
        guard !urls.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        for url in urls {
            let path = url.path
            cache.removeObject(forKey: path as NSString)
            if let keys = keysByPath.removeValue(forKey: path) {
                for key in keys {
                    cache.removeObject(forKey: key as NSString)
                }
            }
            sizeCache.removeObject(forKey: path as NSString)
            versionByPath[path, default: 0] &+= 1
        }
    }

    func image(forKey key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: NSImage, forKey key: String, path: String? = nil) {
        cache.setObject(image, forKey: key as NSString)
        if let path {
            lock.lock()
            keysByPath[path, default: []].insert(key)
            lock.unlock()
        }
    }

    func image(for url: URL) -> NSImage? {
        image(forKey: Self.cacheKey(for: url))
    }

    func store(_ image: NSImage, for url: URL) {
        store(image, forKey: Self.cacheKey(for: url))
    }

    func cachedPixelSize(for url: URL) -> CGSize? {
        sizeCache.object(forKey: url.path as NSString)?.sizeValue
    }

    func storePixelSize(_ size: CGSize, for url: URL) {
        guard size.width > 0, size.height > 0 else { return }
        sizeCache.setObject(NSValue(size: size), forKey: url.path as NSString)
    }

    func loadPixelSize(for url: URL) async -> CGSize? {
        if let cached = cachedPixelSize(for: url) {
            return cached
        }
        return await Task.detached(priority: .userInitiated) { [self] in
            self.pixelSize(for: url)
        }.value
    }

    func pixelSize(for url: URL) -> CGSize? {
        let key = url.path as NSString
        if let cached = sizeCache.object(forKey: key) {
            return cached.sizeValue
        }
        if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any],
           var width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           var height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           width > 0, height > 0 {
            if let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
               (5...8).contains(orientation) {
                swap(&width, &height)
            }
            let size = CGSize(width: width, height: height)
            sizeCache.setObject(NSValue(size: size), forKey: key)
            return size
        }
        if let cachedImage = image(forKey: url.path),
           cachedImage.size.width > 0, cachedImage.size.height > 0 {
            sizeCache.setObject(NSValue(size: cachedImage.size), forKey: key)
            return cachedImage.size
        }
        return nil
    }

    static func decodeDownsampledImage(from url: URL, maxPixelSize: CGFloat) -> (image: NSImage, pixelSize: CGSize?)? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        var detectedSize: CGSize?
        var targetMax = max(32, Int(ceil(maxPixelSize)))
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOptions) as? [CFString: Any],
           var width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           var height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           width > 0, height > 0 {
            if let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
               (5...8).contains(orientation) {
                swap(&width, &height)
            }
            detectedSize = CGSize(width: width, height: height)
            targetMax = min(targetMax, max(32, Int(ceil(max(width, height)))))
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMax
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        return (image, detectedSize)
    }
}

struct K9AsyncThumbnailImage: View {
    let url: URL
    var contentMode: ContentMode = .fill
    var maxPixelSize: CGFloat = 1600
    var cacheVersion: String? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var loadedImage: NSImage?
    @State private var loadedCacheKey: String?
    @State private var failedCacheKey: String?

    init(url: URL, contentMode: ContentMode = .fill, maxPixelSize: CGFloat = 1600, cacheVersion: String? = nil) {
        self.url = url
        self.contentMode = contentMode
        self.maxPixelSize = maxPixelSize
        self.cacheVersion = cacheVersion
        let key = K9ImageCache.thumbnailCacheKey(for: url, maxPixelSize: maxPixelSize, cacheVersion: cacheVersion)
        let cached = K9ImageCache.shared.image(forKey: key)
        self._loadedImage = State(initialValue: cached)
        self._loadedCacheKey = State(initialValue: cached == nil ? nil : key)
    }

    var body: some View {
        let currentKey = K9ImageCache.thumbnailCacheKey(for: url, maxPixelSize: maxPixelSize, cacheVersion: cacheVersion)
        let displayImage: NSImage? = {
            if loadedCacheKey == currentKey, let loadedImage {
                return loadedImage
            }
            return K9ImageCache.shared.image(forKey: currentKey) ?? loadedImage
        }()

        Group {
            if let displayImage {
                Image(nsImage: displayImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                ZStack {
                    K9Surface.subtleFill(colorScheme)
                    if failedCacheKey == currentKey {
                        Image(systemName: "photo")
                            .font(.k9Icon(K9IconSize.standard, weight: .medium))
                            .foregroundStyle(K9TextColor.tertiary)
                            .help(String(localized: "Couldn't load the image."))
                            .accessibilityLabel(String(localized: "Couldn't load the image."))
                    } else {
                        K9Spinner(size: .area)
                    }
                }
            }
        }
        .task(id: currentKey) {
            if let cached = K9ImageCache.shared.image(forKey: currentKey) {
                loadedImage = cached
                loadedCacheKey = currentKey
                return
            }
            let targetURL = url
            let targetKey = currentKey
            let targetMax = maxPixelSize
            let decoded = await Task.detached(priority: .userInitiated) {
                K9ImageCache.decodeDownsampledImage(from: targetURL, maxPixelSize: targetMax)
            }.value
            guard !Task.isCancelled else { return }
            if let decoded {
                K9ImageCache.shared.store(decoded.image, forKey: targetKey, path: targetURL.path)
                if let pixelSize = decoded.pixelSize {
                    K9ImageCache.shared.storePixelSize(pixelSize, for: targetURL)
                }
            }
            loadedImage = decoded?.image
            loadedCacheKey = decoded == nil ? nil : targetKey
            failedCacheKey = decoded == nil ? targetKey : nil
        }
    }
}

struct K9ColumnResizeDivider: View {
    var axis: Axis = .horizontal
    let seamColor: Color
    let onDragBegan: () -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onReset: () -> Void

    @State private var isHovered = false
    @State private var isDragging = false
    @State private var cursorPushed = false

    private func syncCursor() {
        let shouldShow = isHovered || isDragging
        if shouldShow && !cursorPushed {
            (axis == .horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
            cursorPushed = true
        } else if !shouldShow && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    var body: some View {
        let isHorizontal = axis == .horizontal
        let thickness: CGFloat = isDragging || isHovered ? 1.5 : 0.5
        ZStack {
            Rectangle()
                .fill(isDragging ? Color.accentColor.opacity(0.75) : (isHovered ? Color.primary.opacity(0.24) : seamColor))
                .frame(width: isHorizontal ? thickness : nil, height: isHorizontal ? nil : thickness)
        }
        .frame(width: isHorizontal ? 7 : nil, height: isHorizontal ? nil : 7)
        .frame(maxWidth: isHorizontal ? nil : .infinity, maxHeight: isHorizontal ? .infinity : nil)
        .contentShape(Rectangle())
        .padding(isHorizontal ? .horizontal : .vertical, -3)
        .zIndex(10)
        .onHover { hovering in
            isHovered = hovering
            syncCursor()
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    if !isDragging {
                        isDragging = true
                        syncCursor()
                        onDragBegan()
                    }
                    onDragChanged(isHorizontal ? value.translation.width : value.translation.height)
                }
                .onEnded { _ in
                    if isDragging {
                        isDragging = false
                        syncCursor()
                        onDragEnded()
                    }
                }
        )
        .onTapGesture(count: 2) {
            onReset()
        }
        .onDisappear {
            isHovered = false
            isDragging = false
            syncCursor()
        }
    }
}

private final class K9InitialFocusBlockerNSView: NSView {
    private var handledWindowNumber: Int?
    private var keyObserver: NSObjectProtocol?
    private var userInteracted = false
    private var mouseMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        cleanupObservers()
        guard let window else { return }
        if handledWindowNumber == window.windowNumber {
            return
        }
        window.initialFirstResponder = nil
        userInteracted = false

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self, weak window] event in
            if event.window === window {
                self?.userInteracted = true
            }
            return event
        }

        if window.isKeyWindow {
            scheduleClearFocus(for: window)
        } else {
            keyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                guard let self, let window else { return }
                self.scheduleClearFocus(for: window)
            }
        }
    }

    private func scheduleClearFocus(for window: NSWindow) {
        guard handledWindowNumber != window.windowNumber else { return }
        handledWindowNumber = window.windowNumber
        if let keyObserver {
            NotificationCenter.default.removeObserver(keyObserver)
            self.keyObserver = nil
        }

        clearIfUninteracted(window)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            self.clearIfUninteracted(window)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self, weak window] in
            guard let self, let window else { return }
            self.clearIfUninteracted(window)
            self.removeMouseMonitor()
        }
    }

    private func clearIfUninteracted(_ window: NSWindow) {
        guard !userInteracted else { return }
        if let responder = window.firstResponder, responder !== window {
            window.makeFirstResponder(nil)
        }
    }

    private func removeMouseMonitor() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
    }

    private func cleanupObservers() {
        if let keyObserver {
            NotificationCenter.default.removeObserver(keyObserver)
            self.keyObserver = nil
        }
        removeMouseMonitor()
    }

    deinit {
        cleanupObservers()
    }
}

private struct K9PreventInitialAutoFocusRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> K9InitialFocusBlockerNSView {
        K9InitialFocusBlockerNSView(frame: .zero)
    }

    func updateNSView(_ nsView: K9InitialFocusBlockerNSView, context: Context) {}
}

extension View {
    func k9PreventInitialAutoFocus() -> some View {
        background(
            K9PreventInitialAutoFocusRepresentable()
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
    }
}

struct K9CheckboxMark: View {
    static let defaultWidth: CGFloat = 16

    let isOn: Bool
    var isDisabled: Bool = false
    var isHighlighted: Bool = false
    var boxWidth: CGFloat = K9CheckboxMark.defaultWidth
    var lineHeight: CGFloat = 17
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.mark, style: .continuous)
        ZStack {
            shape
                .fill(isOn ? Color.accentColor : K9Surface.inputFill(colorScheme))
            shape
                .strokeBorder(border, lineWidth: isOn ? 0.5 : 1)
            if isOn {
                Image(systemName: "checkmark")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .k9IconSlot(15, height: 15)
        .opacity(isDisabled ? K9Layout.disabledOpacity : 1)
        .k9IconSlot(boxWidth, height: lineHeight)
    }

    private var border: Color {
        if isOn {
            return Color.white.opacity(0.18)
        }
        return isHighlighted ? K9TextColor.secondary : K9Surface.strongBorder(colorScheme)
    }
}

struct K9Checkbox: View {
    @Binding var isOn: Bool
    var boxWidth: CGFloat = K9CheckboxMark.defaultWidth
    var lineHeight: CGFloat = 17
    var isDisabled: Bool = false
    var accessibilityTitle: String = ""

    var body: some View {
        Button {
            guard !isDisabled else { return }
            isOn.toggle()
        } label: {
            K9CheckboxMark(isOn: isOn, isDisabled: isDisabled, boxWidth: boxWidth, lineHeight: lineHeight)
                .contentShape(Rectangle().inset(by: -3))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(Text(accessibilityTitle))
        .accessibilityValue(isOn ? String(localized: "On") : String(localized: "Off"))
        .accessibilityAddTraits(.isButton)
    }
}

struct K9BrandGlyph: View {
    var size: CGFloat = 24

    var body: some View {
        Image("K9BrandIcon")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
    }
}

enum K9ScreenshotFrame: Hashable {
    case phone
    case tablet
    case browser

    init(task: TaskRecord, simulatorName: String? = nil, imageSize: CGSize? = nil) {
        if task.isWebRepo {
            self = .browser
            return
        }
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            let shortEdge = min(imageSize.width, imageSize.height)
            let longEdge = max(imageSize.width, imageSize.height)
            let shortRatio = shortEdge / longEdge
            if shortRatio >= 0.62 {
                self = .tablet
                return
            }
            if shortRatio <= 0.58 {
                self = .phone
                return
            }
        }
        if let simulatorName, simulatorName.localizedCaseInsensitiveContains("ipad") {
            self = .tablet
            return
        }
        self = .phone
    }

    var symbolName: String {
        switch self {
        case .browser: return "globe"
        case .tablet: return "ipad"
        case .phone: return "iphone"
        }
    }

    static func symbolName(forSimulatorName name: String?) -> String {
        if let name, name.localizedCaseInsensitiveContains("ipad") {
            return "ipad"
        }
        return "iphone"
    }
}

struct K9ScreenshotLayout: Hashable {
    let frame: K9ScreenshotFrame
    let imageSize: CGSize?

    init(task: TaskRecord, simulatorName: String? = nil, url: URL? = nil, imageSize: CGSize? = nil) {
        let resolvedSize = imageSize ?? url.flatMap { K9ImageCache.shared.cachedPixelSize(for: $0) }
        self.imageSize = resolvedSize
        self.frame = K9ScreenshotFrame(task: task, simulatorName: simulatorName, imageSize: resolvedSize)
    }

    var aspectRatio: CGFloat {
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            return imageSize.width / imageSize.height
        }
        switch frame {
        case .browser: return 220.0 / 138.0
        case .tablet: return 3.0 / 4.0
        case .phone: return 134.0 / 288.0
        }
    }

    var isLandscape: Bool {
        aspectRatio > 1.02
    }

    static func collectionSymbolName(
        task: TaskRecord,
        simulatorName: String?,
        layouts: [K9ScreenshotLayout]
    ) -> String {
        if task.isWebRepo {
            return "globe"
        }
        let frames = Set(layouts.map(\.frame))
        if frames.contains(.tablet) && frames.contains(.phone) {
            return "ipad.and.iphone"
        }
        if frames.contains(.tablet) {
            return !layouts.isEmpty && layouts.allSatisfy(\.isLandscape) ? "ipad.landscape" : "ipad"
        }
        if frames.contains(.phone) {
            return !layouts.isEmpty && layouts.allSatisfy(\.isLandscape) ? "iphone.landscape" : "iphone"
        }
        return K9ScreenshotFrame.symbolName(forSimulatorName: simulatorName)
    }
}

struct ScreenshotLightboxContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
    let screenshots: [TaskScreenshot]
    let checks: [RunCheckItem]
    let simulatorName: String?
    let initialIndex: Int
    let initialCompareMode: Bool
    let pairs: [TaskScreenshotPair]
    let allowsChat: Bool
    let workbenchSessionId: String?

    init(
        task: TaskRecord,
        screenshots: [TaskScreenshot],
        checks: [RunCheckItem],
        simulatorName: String?,
        initialIndex: Int,
        initialCompareMode: Bool = false,
        pairs: [TaskScreenshotPair] = [],
        allowsChat: Bool = true,
        workbenchSessionId: String? = nil
    ) {
        self.task = task
        self.screenshots = screenshots
        self.checks = checks
        self.simulatorName = simulatorName
        self.initialIndex = initialIndex
        self.initialCompareMode = initialCompareMode
        self.pairs = pairs
        self.allowsChat = allowsChat
        self.workbenchSessionId = workbenchSessionId
    }

    init?(
        reference: String,
        task: TaskRecord,
        artifacts: TaskArtifacts,
        simulatorName: String?,
        workbenchSessionId: String? = nil
    ) {
        let shots = artifacts.screenshots
        guard !shots.isEmpty else { return nil }
        let runResult = artifacts.runResult
        self.init(
            task: task,
            screenshots: shots,
            checks: artifacts.screenshotChecks.isEmpty ? (runResult?.checks ?? []) : artifacts.screenshotChecks,
            simulatorName: simulatorName,
            initialIndex: shots.index(matchingReference: reference) ?? 0,
            pairs: artifacts.screenshotPairs,
            workbenchSessionId: workbenchSessionId
        )
    }
}

struct MergePRContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
    let decisionCard: DecisionCard?
    let diffSummary: WorktreeDiffSummary?
    let pushFixes: Bool
    let defaultWaitForCI: Bool?

    init(
        task: TaskRecord,
        decisionCard: DecisionCard?,
        diffSummary: WorktreeDiffSummary?,
        pushFixes: Bool,
        defaultWaitForCI: Bool? = nil
    ) {
        self.task = task
        self.decisionCard = decisionCard
        self.diffSummary = diffSummary
        self.pushFixes = pushFixes
        self.defaultWaitForCI = defaultWaitForCI
    }
}

struct CloseTaskContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
    let defaultComment: String
}

struct RejectEvaluationContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
    let defaultReason: String

    init(task: TaskRecord, defaultReason: String = "") {
        self.task = task
        self.defaultReason = defaultReason
    }
}

struct ForceApproveEvaluationContext: Identifiable {
    let id = UUID()
    let task: TaskRecord
    let guidance: String?
    let onApproved: (() -> Void)?

    init(task: TaskRecord, guidance: String? = nil, onApproved: (() -> Void)? = nil) {
        self.task = task
        self.guidance = guidance
        self.onApproved = onApproved
    }
}

struct CreatePRContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
    let decisionCard: DecisionCard?
    let diffSummary: WorktreeDiffSummary?
    let defaultTitle: String
    let defaultBody: String
    let branchName: String
}

struct MergeLocalContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
    let decisionCard: DecisionCard?
    let diffSummary: WorktreeDiffSummary?
    let defaultMessage: String
    let branchName: String
}

struct K9FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6
    var centersLines = false

    struct Cache {
        var sizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        if cache.sizes.count != subviews.count {
            cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        }
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for size in cache.sizes {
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

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        if cache.sizes.count != subviews.count {
            cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        }
        var lines: [[Int]] = [[]]
        var x = bounds.minX
        for (index, size) in cache.sizes.enumerated() {
            if x > bounds.minX, x + size.width > bounds.maxX {
                lines.append([])
                x = bounds.minX
            }
            lines[lines.count - 1].append(index)
            x += size.width + spacing
        }
        var y = bounds.minY
        for line in lines {
            let lineHeight = line.map { cache.sizes[$0].height }.max() ?? 0
            let lineWidth = line.map { cache.sizes[$0].width }.reduce(0, +) + spacing * CGFloat(max(0, line.count - 1))
            x = centersLines ? bounds.minX + max(0, (bounds.width - lineWidth) / 2) : bounds.minX
            for index in line {
                let size = cache.sizes[index]
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (lineHeight - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += lineHeight + lineSpacing
        }
    }
}
