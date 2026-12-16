import AppKit
import ImageIO
import SwiftUI

enum K9Type {
    static let pageTitle: Font = .system(size: 18, weight: .bold)
    static let heroTitle: Font = .system(size: 16, weight: .semibold)
    static let sectionTitle: Font = .system(size: 13, weight: .semibold)
    static let body: Font = .system(size: 13, weight: .regular)
    static let bodyMedium: Font = .system(size: 13, weight: .medium)
    static let subhead: Font = .system(size: 12, weight: .medium)
    static let caption: Font = .system(size: 11, weight: .medium)
    static let captionSemibold: Font = .system(size: 11, weight: .semibold)
    static let micro: Font = .system(size: 10, weight: .semibold)
    static let microMono: Font = .system(size: 10, weight: .medium, design: .monospaced)
    static let code: Font = .system(size: 11, weight: .medium, design: .monospaced)
}

enum K9Radius {
    static let control: CGFloat = 6
    static let card: CGFloat = 10
    static let sheet: CGFloat = 12
}

enum K9IconSize {
    static let compact: CGFloat = 11
    static let standard: CGFloat = 13
    static let prominent: CGFloat = 15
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

    static func hairlineBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.075)
            : Color.black.opacity(0.08)
    }

    static func strongBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.15)
            : Color.black.opacity(0.14)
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
        compact ? 11 : 12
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
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(
                    isCopied
                        ? K9Hue.green.symbolColor
                        : (isButtonHovered ? Color.primary : K9TextColor.tertiary)
                )
                .frame(width: buttonSize, height: buttonSize)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isButtonHovered && !isCopied ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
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
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                .frame(width: 24, height: 24, alignment: .center)
                .background(
                    Circle()
                        .fill(
                            isHovered
                                ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                                : (colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
                        )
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
    var iconSize: CGFloat = 9.5
    var iconWeight: Font.Weight = .bold
    var isOnAccent: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: iconSize, weight: iconWeight))
                .foregroundStyle(iconColor)
                .frame(width: 20, height: 20)
                .background(Circle().fill(fillColor))
                .contentShape(Circle())
                .opacity(isEnabled ? 1 : 0.45)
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
        if isOnAccent {
            return .white
        }
        return isHighlighted ? .primary : K9TextColor.secondary
    }

    private var fillColor: Color {
        if isOnAccent {
            return Color.white.opacity(isHighlighted ? 0.3 : 0.18)
        }
        if colorScheme == .dark {
            return Color.white.opacity(isHighlighted ? 0.14 : 0.07)
        }
        return Color.black.opacity(isHighlighted ? 0.10 : 0.05)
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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var symbolName: String {
        isCollapsed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
    }

    private var fillColor: Color {
        if isHovered {
            return K9Surface.hoverFill(colorScheme)
        }
        return isCollapsed ? K9Surface.subtleFill(colorScheme) : Color.clear
    }

    private var borderColor: Color {
        isCollapsed ? K9Surface.hairlineBorder(colorScheme) : Color.clear
    }

    var body: some View {
        Button {
            withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                action()
            }
        } label: {
            Image(systemName: symbolName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovered || isCollapsed ? Color.primary : K9TextColor.secondary)
                .frame(width: 26, height: 24, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(fillColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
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
    var iconSize: CGFloat = 13
    var boxWidth: CGFloat = 16
    var lineHeight: CGFloat = 16
    var weight: Font.Weight = .semibold

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: iconSize, weight: weight))
            .foregroundStyle(color)
            .frame(width: boxWidth, height: lineHeight, alignment: .center)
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
    let color: Color
    let title: String
    let onClose: () -> Void
    @ViewBuilder let subtitle: () -> Subtitle

    var body: some View {
        HStack(alignment: .k9SheetTitleCenter, spacing: 12) {
            K9SheetHeaderIcon(symbolName: symbolName, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(K9Type.heroTitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .alignmentGuide(.k9SheetTitleCenter) { dimensions in
                        dimensions[VerticalAlignment.center]
                    }
                subtitle()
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
        ZStack {
            RoundedRectangle(cornerRadius: (size * 0.28).rounded(), style: .continuous)
                .fill(color.opacity(0.14))
            Image(systemName: symbolName)
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
    }
}

struct K9ActionButtonLabel: View {
    let title: String
    let symbolName: String
    var iconSize: CGFloat = 11.5
    var fontSize: CGFloat = 12
    var weight: Font.Weight = .medium
    var isLoading: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            ZStack {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.68)
                } else {
                    Image(systemName: symbolName)
                        .font(.system(size: iconSize, weight: .semibold))
                }
            }
            .frame(width: 14, height: 14, alignment: .center)

            Text(title)
                .font(.system(size: fontSize, weight: weight))
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

private extension NSColor {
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
    static let secondary = Color(nsColor: .k9Dynamic(dark: .k9Ink(1, alpha: 0.66), light: .k9Ink(0, alpha: 0.66)))
    static let tertiary = Color(nsColor: .k9Dynamic(dark: .k9Ink(1, alpha: 0.55), light: .k9Ink(0, alpha: 0.58)))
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
    var solidFillColor: Color { roles.solidFill }
    var softFillColor: Color { roles.base.opacity(0.14) }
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
    let solidFill: Color

    init(base: NSColor, symbol: (dark: UInt32, light: UInt32), text: (dark: UInt32, light: UInt32), solidFill: (dark: UInt32, light: UInt32)) {
        self.base = Color(nsColor: base)
        self.symbol = Color(nsColor: .k9Dynamic(dark: .k9RGB(symbol.dark), light: .k9RGB(symbol.light)))
        self.text = Color(nsColor: .k9Dynamic(dark: .k9RGB(text.dark), light: .k9RGB(text.light)))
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
        case .cyan: return .cyan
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
                    .font(.system(size: K9IconSize.compact, weight: .semibold))
                    .frame(width: 12, height: 14, alignment: .center)
            } else {
                Circle()
                    .fill(inverted ? Color.white : tone.symbolColor)
                    .frame(width: 6, height: 6)
                    .frame(width: 6, height: 14, alignment: .center)
            }
            Text(text)
                .font(style == .subtleDot ? K9Type.caption : K9Type.captionSemibold)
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 4.5) {
            if let symbolName {
                Image(systemName: symbolName)
                    .font(.system(size: K9IconSize.compact, weight: .medium))
                    .frame(height: 14, alignment: .center)
            }
            Text(text)
                .font(monospaced ? K9Type.code : K9Type.caption)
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

struct K9AdaptiveRow<Leading: View, Trailing: View>: View {
    var alignment: VerticalAlignment = .center
    var horizontalSpacing: CGFloat = 10
    var verticalSpacing: CGFloat = 8
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: alignment, spacing: horizontalSpacing) {
                leading()
                Spacer(minLength: horizontalSpacing)
                trailing()
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: verticalSpacing) {
                leading()
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(K9Type.captionSemibold)
                    .lineLimit(1)
            }
            .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
            .padding(.horizontal, 8)
            .frame(height: 26)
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
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 8) {
                            titleGroup(fixed: true)
                            Spacer(minLength: 8)
                            headerTrailing()
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            titleGroup(fixed: false)
                            headerTrailing()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    HStack(alignment: .center, spacing: 8) {
                        titleGroup(fixed: false)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 14)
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
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func titleGroup(fixed: Bool) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: symbolName)
                .font(.system(size: K9IconSize.standard, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .frame(width: 15, height: 15, alignment: .center)
            Text(title)
                .font(K9Type.sectionTitle)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: fixed, vertical: false)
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
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 8) {
                            headerToggleButton(fixedTitle: true)
                            headerTrailing()
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.trailing, 14)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            headerToggleButton(fixedTitle: false, verticalPadding: 8)
                            headerTrailing()
                                .padding(.leading, 32)
                                .padding(.trailing, 14)
                                .padding(.bottom, 10)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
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
        .background(K9Surface.cardFill(colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func headerToggleButton(fixedTitle: Bool, verticalPadding: CGFloat = 10) -> some View {
        Button {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                onToggle()
            }
        } label: {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHeaderHovered ? Color.primary : K9TextColor.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12, height: 15, alignment: .center)
                Image(systemName: symbolName)
                    .font(.system(size: K9IconSize.standard, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(width: 15, height: 15, alignment: .center)
                Text(title)
                    .font(K9Type.sectionTitle)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: fixedTitle, vertical: false)
                Spacer(minLength: 8)
            }
            .padding(.leading, 14)
            .padding(.trailing, hasTrailing ? 0 : 14)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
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

    static func cacheKey(for url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let size = values?.fileSize ?? 0
        return "\(url.path)|\(mtime)|\(size)"
    }

    func image(forKey key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: NSImage, forKey key: String) {
        cache.setObject(image, forKey: key as NSString)
    }

    func image(for url: URL) -> NSImage? {
        image(forKey: Self.cacheKey(for: url))
    }

    func store(_ image: NSImage, for url: URL) {
        store(image, forKey: Self.cacheKey(for: url))
    }

    func pixelSize(for url: URL) -> CGSize? {
        let key = Self.cacheKey(for: url)
        if let cached = sizeCache.object(forKey: key as NSString) {
            return cached.sizeValue
        }
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           var width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           var height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           width > 0, height > 0 {
            if let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
               (5...8).contains(orientation) {
                swap(&width, &height)
            }
            let size = CGSize(width: width, height: height)
            sizeCache.setObject(NSValue(size: size), forKey: key as NSString)
            return size
        }
        if let cachedImage = image(forKey: key),
           cachedImage.size.width > 0, cachedImage.size.height > 0 {
            sizeCache.setObject(NSValue(size: cachedImage.size), forKey: key as NSString)
            return cachedImage.size
        }
        return nil
    }
}

struct K9AsyncThumbnailImage: View {
    let url: URL
    var contentMode: ContentMode = .fill
    @State private var loadedImage: NSImage?
    @State private var loadedCacheKey: String?

    init(url: URL, contentMode: ContentMode = .fill) {
        self.url = url
        self.contentMode = contentMode
        let key = K9ImageCache.cacheKey(for: url)
        let cached = K9ImageCache.shared.image(forKey: key)
        self._loadedImage = State(initialValue: cached)
        self._loadedCacheKey = State(initialValue: cached == nil ? nil : key)
    }

    var body: some View {
        let currentKey = K9ImageCache.cacheKey(for: url)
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
                    Color.primary.opacity(0.06)
                    ProgressView()
                        .controlSize(.small)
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
            let image = await Task.detached(priority: .userInitiated) {
                NSImage(contentsOf: targetURL)
            }.value
            if let image {
                K9ImageCache.shared.store(image, forKey: targetKey)
            }
            await MainActor.run {
                loadedImage = image
                loadedCacheKey = image == nil ? nil : targetKey
            }
        }
    }
}

struct K9ColumnResizeDivider: View {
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
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !shouldShow && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isDragging ? Color.accentColor.opacity(0.75) : (isHovered ? Color.primary.opacity(0.24) : seamColor))
                .frame(width: isDragging || isHovered ? 1.5 : 0.5)
        }
        .frame(width: 7)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .padding(.horizontal, -3)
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
                    onDragChanged(value.translation.width)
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

struct K9Checkbox: View {
    @Binding var isOn: Bool
    var boxWidth: CGFloat = 16
    var lineHeight: CGFloat = 17
    var isDisabled: Bool = false
    var accessibilityTitle: String = ""

    var body: some View {
        Button {
            guard !isDisabled else { return }
            isOn.toggle()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(isOn ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                    .frame(width: 15, height: 15)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(
                        isOn
                            ? Color.white.opacity(0.18)
                            : Color(nsColor: .separatorColor).opacity(0.95),
                        lineWidth: isOn ? 0.5 : 1
                    )
                    .frame(width: 15, height: 15)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .opacity(isDisabled ? 0.45 : 1.0)
            .frame(width: boxWidth, height: lineHeight, alignment: .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(Text(accessibilityTitle))
        .accessibilityValue(Text(isOn ? "On" : "Off"))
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
            .shadow(color: Color.black.opacity(0.18), radius: 2, y: 1)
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
        let resolvedSize = imageSize ?? url.flatMap { K9ImageCache.shared.pixelSize(for: $0) }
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

    var symbolName: String {
        switch frame {
        case .browser:
            return "globe"
        case .tablet:
            return isLandscape ? "ipad.landscape" : "ipad"
        case .phone:
            return isLandscape ? "iphone.landscape" : "iphone"
        }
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

    private func fittedSize(maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        let ratio = max(0.25, min(4.0, aspectRatio))
        let width: CGFloat
        let height: CGFloat
        if maxWidth / maxHeight > ratio {
            height = maxHeight
            width = round(height * ratio)
        } else {
            width = maxWidth
            height = round(width / ratio)
        }
        return CGSize(width: max(1, width), height: max(1, height))
    }

    var compareImageSize: CGSize {
        switch frame {
        case .browser:
            return CGSize(width: 220, height: 138)
        case .phone:
            if isLandscape {
                return fittedSize(maxWidth: 260, maxHeight: 168)
            }
            return fittedSize(maxWidth: 168, maxHeight: 288)
        case .tablet:
            if isLandscape {
                return fittedSize(maxWidth: 272, maxHeight: 204)
            }
            return fittedSize(maxWidth: 224, maxHeight: 286)
        }
    }

    var thumbnailImageSize: CGSize {
        switch frame {
        case .browser:
            return CGSize(width: 288, height: 180)
        case .phone:
            if isLandscape {
                return fittedSize(maxWidth: 288, maxHeight: 180)
            }
            return fittedSize(maxWidth: 184, maxHeight: 318)
        case .tablet:
            if isLandscape {
                return fittedSize(maxWidth: 296, maxHeight: 222)
            }
            return fittedSize(maxWidth: 244, maxHeight: 316)
        }
    }

    var railThumbnailSize: CGSize {
        switch frame {
        case .browser:
            return CGSize(width: 64, height: 40)
        case .phone:
            if isLandscape {
                return fittedSize(maxWidth: 64, maxHeight: 44)
            }
            return fittedSize(maxWidth: 54, maxHeight: 112)
        case .tablet:
            if isLandscape {
                return fittedSize(maxWidth: 64, maxHeight: 52)
            }
            return fittedSize(maxWidth: 64, maxHeight: 86)
        }
    }

    var railCornerRadius: CGFloat {
        switch frame {
        case .browser: return 6
        case .tablet: return 6
        case .phone: return isLandscape ? 6 : 8
        }
    }

    var cardBezelPadding: CGFloat {
        switch frame {
        case .browser: return 4
        case .phone: return 4
        case .tablet: return 5
        }
    }

    var cardInnerRadius: CGFloat {
        switch frame {
        case .browser: return 6
        case .phone: return isLandscape ? 14 : 18
        case .tablet: return 9
        }
    }

    var cardOuterRadius: CGFloat {
        switch frame {
        case .browser: return 9
        case .phone: return cardInnerRadius + cardBezelPadding
        case .tablet: return cardInnerRadius + cardBezelPadding
        }
    }

    var compareBoxHeight: CGFloat {
        compareImageSize.height + cardBezelPadding * 2
    }

    var thumbnailBoxHeight: CGFloat {
        thumbnailImageSize.height + cardBezelPadding * 2
    }

    var thumbnailContentMode: ContentMode {
        frame == .browser ? .fill : .fit
    }

    func lightboxMetrics(
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> (imageSize: CGSize, bezelPadding: CGFloat, innerRadius: CGFloat, outerRadius: CGFloat) {
        let initialBezel: CGFloat
        switch frame {
        case .browser: initialBezel = 5
        case .phone: initialBezel = 7
        case .tablet: initialBezel = 9
        }
        let availW = max(40, maxWidth - initialBezel * 2)
        let availH = max(40, maxHeight - initialBezel * 2)
        let fitted = fittedSize(maxWidth: availW, maxHeight: availH)
        let shortEdge = min(fitted.width, fitted.height)

        let bezelPadding: CGFloat
        let innerRadius: CGFloat
        let outerRadius: CGFloat
        switch frame {
        case .browser:
            bezelPadding = 5
            innerRadius = 8
            outerRadius = 12
        case .phone:
            bezelPadding = 7
            innerRadius = min(max(round(shortEdge * 0.12), 14), 24)
            outerRadius = innerRadius + bezelPadding
        case .tablet:
            bezelPadding = min(max(round(shortEdge * 0.026), 7), 12)
            innerRadius = min(max(round(shortEdge * 0.044), 8), 16)
            outerRadius = innerRadius + bezelPadding
        }

        let finalAvailW = max(40, maxWidth - bezelPadding * 2)
        let finalAvailH = max(40, maxHeight - bezelPadding * 2)
        let finalSize = fittedSize(maxWidth: finalAvailW, maxHeight: finalAvailH)
        return (finalSize, bezelPadding, innerRadius, outerRadius)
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
    let initialCompareLeftIndex: Int?
    let initialCompareRightIndex: Int?
    let pairs: [TaskScreenshotPair]
    let workbenchSessionId: String?

    init(
        task: TaskRecord,
        screenshots: [TaskScreenshot],
        checks: [RunCheckItem],
        simulatorName: String?,
        initialIndex: Int,
        initialCompareMode: Bool = false,
        initialCompareLeftIndex: Int? = nil,
        initialCompareRightIndex: Int? = nil,
        pairs: [TaskScreenshotPair] = [],
        workbenchSessionId: String? = nil
    ) {
        self.task = task
        self.screenshots = screenshots
        self.checks = checks
        self.simulatorName = simulatorName
        self.initialIndex = initialIndex
        self.initialCompareMode = initialCompareMode
        self.initialCompareLeftIndex = initialCompareLeftIndex
        self.initialCompareRightIndex = initialCompareRightIndex
        self.pairs = pairs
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
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for (subview, size) in zip(subviews, cache.sizes) {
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
