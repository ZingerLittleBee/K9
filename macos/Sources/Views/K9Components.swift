import SwiftUI

enum K9Layout {
    static let panelMargin: CGFloat = 8
    static let sidebarWidth: CGFloat = 248
    static let floatingInset: CGFloat = 20
    static let actionBarHeight: CGFloat = 48
    static let raisedInset: CGFloat = 16
    static let cardInset: CGFloat = 14
    static let sectionGap: CGFloat = 20
    static let factGap: CGFloat = 14
    static let listGutter: CGFloat = 20
    static let listInset: CGFloat = 10
    static let rowIconGap: CGFloat = 10
    static let wellInset: CGFloat = 10
    static let sheetPadding: CGFloat = 20
    static let pageBottomInset: CGFloat = 64
    static var topFadeHeight: CGFloat { K9TextScale.shared.scaled(32) }
    static var bottomFadeHeight: CGFloat { K9TextScale.shared.scaled(48) }
    static var actionBarFadeHeight: CGFloat { K9TextScale.shared.scaled(40) }
    static let readingWidth: CGFloat = 760
    static let formWidth: CGFloat = 760
    static let disabledOpacity: Double = 0.6
    static let labelGap: CGFloat = 16

    static var labelWidth: CGFloat {
        K9TextScale.shared.scaled(92)
    }

    static var rowIconSlot: CGFloat {
        K9TextScale.shared.scaled(18)
    }

    static var rowTextInset: CGFloat {
        cardInset + rowIconSlot + rowIconGap
    }

    static func pageGutter(for width: CGFloat) -> CGFloat {
        if width < 520 {
            return 24
        }
        return width < 760 ? 28 : 36
    }

    static func pageColumnInset(for width: CGFloat) -> CGFloat {
        max(pageGutter(for: width), (width - readingWidth) / 2)
    }
}

enum K9SheetWidth: CGFloat {
    case compact = 460
    case standard = 580
    case wide = 720
}

enum K9Elevation {
    case floating
    case drawer

    var radius: CGFloat {
        switch self {
        case .floating: return 12
        case .drawer: return 20
        }
    }

    var offset: CGSize {
        switch self {
        case .floating: return CGSize(width: 0, height: 4)
        case .drawer: return CGSize(width: 4, height: 0)
        }
    }

    func opacity(_ scheme: ColorScheme) -> Double {
        switch self {
        case .floating: return scheme == .dark ? 0.30 : 0.12
        case .drawer: return scheme == .dark ? 0.45 : 0.16
        }
    }
}

private struct K9ElevationModifier: ViewModifier {
    let elevation: K9Elevation?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.shadow(
            color: .black.opacity(elevation?.opacity(colorScheme) ?? 0),
            radius: elevation?.radius ?? 0,
            x: elevation?.offset.width ?? 0,
            y: elevation?.offset.height ?? 0
        )
    }
}

private struct K9FloatingSurfaceModifier<SurfaceShape: InsettableShape>: ViewModifier {
    let shape: SurfaceShape
    let border: Color?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(shape.fill(K9Surface.floatingFill(colorScheme)).k9Elevation(.floating))
            .overlay(K9SurfaceEdge(shape: shape, color: border ?? K9Surface.hairlineBorder(colorScheme)))
    }
}

struct K9SurfaceEdge<SurfaceShape: InsettableShape>: View {
    let shape: SurfaceShape
    var color: Color = .clear
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        shape
            .strokeBorder(
                contrast == .increased ? K9TextColor.tertiary : color,
                lineWidth: contrast == .increased ? 1 : 0.5
            )
            .allowsHitTesting(false)
    }
}

private struct K9SurfaceModifier: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(K9Surface.inputFill(colorScheme)))
            .overlay(K9SurfaceEdge(shape: shape, color: K9Surface.hairlineBorder(colorScheme)))
    }
}

struct K9RaisedBackground<SurfaceShape: InsettableShape>: View {
    enum Level {
        case panel
        case card
        case row
        case floating
    }

    let shape: SurfaceShape
    var level: Level = .row
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        shape
            .fill(level == .panel ? K9Surface.panelBackground(colorScheme) : K9Surface.raisedFill(colorScheme))
            .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: shadowOffset)
            .overlay(K9SurfaceEdge(shape: shape, color: K9Surface.raisedEdge(colorScheme)))
    }

    private var shadowOpacity: Double {
        switch level {
        case .panel: return colorScheme == .dark ? 0.30 : 0.08
        case .card: return colorScheme == .dark ? 0.22 : 0.07
        case .row: return colorScheme == .dark ? 0.30 : 0.10
        case .floating: return K9Elevation.floating.opacity(colorScheme)
        }
    }

    private var shadowRadius: CGFloat {
        switch level {
        case .panel: return 6
        case .card: return 6
        case .row: return 1.5
        case .floating: return K9Elevation.floating.radius
        }
    }

    private var shadowOffset: CGFloat {
        switch level {
        case .panel, .row: return 1
        case .card: return 2
        case .floating: return K9Elevation.floating.offset.height
        }
    }
}

private struct K9RaisedPanelModifier: ViewModifier {
    let isLeading: Bool
    let topInset: CGFloat
    @Environment(\.k9LeadingPanelMargin) private var leadingPanelMargin
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
        content
            .clipShape(shape)
            .overlay(K9SurfaceEdge(shape: shape, color: K9Surface.raisedEdge(colorScheme)))
            .background(K9RaisedBackground(shape: shape, level: .panel))
            .padding(.leading, isLeading ? leadingPanelMargin : 0)
            .padding(.top, topInset)
            .padding([.trailing, .bottom], K9Layout.panelMargin)
    }
}

extension EnvironmentValues {
    @Entry var k9LeadingPanelMargin: CGFloat = 0
}

private struct K9QuoteSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(K9Surface.strongBorder(colorScheme))
                    .frame(width: 2)
            }
    }
}

private struct K9SheetSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.presentationBackground(K9Surface.panelBackground(colorScheme))
    }
}

struct K9FieldStyle: TextFieldStyle {
    func _body(configuration: TextField<_Label>) -> some View {
        K9FieldBody(field: configuration)
    }
}

private struct K9FieldBody<Label: View>: View {
    let field: TextField<Label>

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        field
            .textFieldStyle(.plain)
            .foregroundStyle(isEnabled ? K9TextColor.primary : K9TextColor.disabled)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(minHeight: K9TextScale.shared.scaled(26))
            .k9InputSurface()
    }
}

extension View {
    func k9IconSlot(_ width: CGFloat, height: CGFloat? = nil) -> some View {
        frame(
            width: K9TextScale.shared.scaled(width),
            height: height.map { K9TextScale.shared.scaled($0) }
        )
    }

    func k9Elevation(_ elevation: K9Elevation?) -> some View {
        modifier(K9ElevationModifier(elevation: elevation))
    }

    func k9FloatingSurface(_ shape: some InsettableShape, border: Color? = nil) -> some View {
        modifier(K9FloatingSurfaceModifier(shape: shape, border: border))
    }

    @ViewBuilder
    func k9Help(_ text: String?) -> some View {
        if let text {
            help(text)
        } else {
            self
        }
    }

    func k9Disabled(_ reason: String?, when isDisabled: Bool = false, help: String? = nil) -> some View {
        disabled(reason != nil || isDisabled)
            .help(reason ?? help ?? "")
    }

    func k9RaisedPanel(isLeading: Bool = false, topInset: CGFloat = 1) -> some View {
        modifier(K9RaisedPanelModifier(isLeading: isLeading, topInset: topInset))
    }

    func k9ScrollEdgeFade(_ color: Color, top: CGFloat = K9Layout.topFadeHeight, bottom: CGFloat = K9Layout.bottomFadeHeight) -> some View {
        modifier(K9ScrollEdgeFadeModifier(color: color, topHeight: top, bottomHeight: bottom))
    }

    func k9CardSurface() -> some View {
        background(K9RaisedBackground(
            shape: RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous),
            level: .card
        ))
    }

    func k9WellSurface() -> some View {
        modifier(K9SurfaceModifier(radius: K9Radius.block))
    }

    func k9InputSurface(radius: CGFloat = K9Radius.control) -> some View {
        modifier(K9SurfaceModifier(radius: radius))
    }

    func k9ComposerSurface(isDropTargeted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.panel, style: .continuous)
        return background(K9RaisedBackground(shape: shape, level: .card))
            .overlay(shape.strokeBorder(isDropTargeted ? Color.accentColor : .clear, lineWidth: 2))
    }

    func k9QuoteSurface() -> some View {
        modifier(K9QuoteSurfaceModifier())
    }

    func k9PageColumn(width: CGFloat) -> some View {
        frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
            .padding(.horizontal, K9Layout.pageGutter(for: width))
            .frame(maxWidth: .infinity)
    }

    func k9SheetFrame(_ width: K9SheetWidth) -> some View {
        padding(K9Layout.sheetPadding)
            .frame(width: width.rawValue)
            .modifier(K9SheetSurfaceModifier())
    }
}

struct K9Card<Content: View>: View {
    var padding: CGFloat = K9Layout.cardInset
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .k9CardSurface()
    }
}

struct K9LabeledRow<Content: View>: View {
    let title: String
    var color: Color = K9TextColor.secondary
    @ViewBuilder let content: () -> Content

    var body: some View {
        K9LabeledRowLayout(labelWidth: K9Layout.labelWidth, gap: K9Layout.labelGap) {
            Text(title)
                .font(.k9(.caption))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct K9LabeledRowLayout: Layout {
    let labelWidth: CGFloat
    let gap: CGFloat
    var stackingRatio: CGFloat = 4.5
    private let stackedGap: CGFloat = 4

    private struct Placement {
        var size: CGSize
        var origins: [CGPoint]
        var widths: [CGFloat]
    }

    private func placement(width: CGFloat, subviews: Subviews) -> Placement {
        guard subviews.count == 2 else { return Placement(size: .zero, origins: [], widths: []) }
        if width < labelWidth * stackingRatio {
            let label = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let content = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return Placement(
                size: CGSize(width: width, height: label.height + stackedGap + content.height),
                origins: [.zero, CGPoint(x: 0, y: label.height + stackedGap)],
                widths: [width, width]
            )
        }
        let contentX = labelWidth + gap
        let contentWidth = max(0, width - contentX)
        let label = subviews[0].dimensions(in: ProposedViewSize(width: labelWidth, height: nil))
        let content = subviews[1].dimensions(in: ProposedViewSize(width: contentWidth, height: nil))
        let labelLine = label[VerticalAlignment.firstTextBaseline]
        let contentLine = content[VerticalAlignment.firstTextBaseline]
        let line = max(labelLine, contentLine)
        let labelY = line - labelLine
        let contentY = line - contentLine
        return Placement(
            size: CGSize(width: width, height: max(labelY + label.height, contentY + content.height)),
            origins: [CGPoint(x: 0, y: labelY), CGPoint(x: contentX, y: contentY)],
            widths: [labelWidth, contentWidth]
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? labelWidth + gap + (subviews.last?.sizeThatFits(.unspecified).width ?? 0)
        return placement(width: width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placement = placement(width: bounds.width, subviews: subviews)
        for (index, subview) in subviews.enumerated() where index < placement.origins.count {
            subview.place(
                at: CGPoint(x: bounds.minX + placement.origins[index].x, y: bounds.minY + placement.origins[index].y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: placement.widths[index], height: nil)
            )
        }
    }
}

struct K9FilePathRow: View {
    let path: String

    private var directory: String {
        URL(fileURLWithPath: path).deletingLastPathComponent().relativePath
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.k9(.meta, weight: .medium, design: .monospaced))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .layoutPriority(1)
            if !directory.isEmpty, directory != "." {
                Text(directory)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .help(path)
    }
}

struct K9EdgeFade: View {
    enum Side {
        case top
        case bottom
        case leading
        case trailing

        var start: UnitPoint {
            switch self {
            case .top: return .top
            case .bottom: return .bottom
            case .leading: return .leading
            case .trailing: return .trailing
            }
        }

        var end: UnitPoint {
            switch self {
            case .top: return .bottom
            case .bottom: return .top
            case .leading: return .trailing
            case .trailing: return .leading
            }
        }

        var isHorizontal: Bool {
            self == .leading || self == .trailing
        }
    }

    let color: Color
    var side: Side = .top
    var height: CGFloat = K9Layout.topFadeHeight
    var solidFraction: CGFloat = 0.4

    var body: some View {
        LinearGradient(
            stops: Self.stops(color: color, solidFraction: solidFraction),
            startPoint: side.start,
            endPoint: side.end
        )
        .frame(width: side.isHorizontal ? height : nil, height: side.isHorizontal ? nil : height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func stops(color: Color, solidFraction: CGFloat) -> [Gradient.Stop] {
        let ramp: [(CGFloat, Double)] = [(0, 1), (0.2, 0.8), (0.4, 0.54), (0.6, 0.28), (0.8, 0.09), (1, 0)]
        return [Gradient.Stop(color: color, location: 0)] + ramp.map { step in
            Gradient.Stop(
                color: color.opacity(step.1),
                location: solidFraction + (1 - solidFraction) * step.0
            )
        }
    }
}

struct K9PinnedHeaderFade: View {
    let color: Color
    private var height: CGFloat { K9TextScale.shared.scaled(28) }

    var body: some View {
        color
            .overlay {
                VStack(spacing: 0) {
                    Color.clear
                    K9EdgeFade(color: color, height: height, solidFraction: 0.3)
                }
                .padding(.bottom, -height)
                .visualEffect { content, proxy in
                    content.opacity(proxy.frame(in: .scrollView).minY < 0.5 ? 1 : 0)
                }
            }
            .allowsHitTesting(false)
    }
}

private struct K9ScrollEdgeFadeModifier: ViewModifier {
    let color: Color
    let topHeight: CGFloat
    let bottomHeight: CGFloat
    @State private var isAtTop = true
    @State private var isAtBottom = true

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top <= 1
            } action: { _, isAtTop in
                self.isAtTop = isAtTop
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxY >= geometry.contentSize.height + geometry.contentInsets.bottom - 1
            } action: { _, isAtBottom in
                self.isAtBottom = isAtBottom
            }
            .overlay(alignment: .top) {
                K9EdgeFade(color: color, height: topHeight)
                    .opacity(isAtTop ? 0 : 1)
                    .animation(K9Motion.hoverEase, value: isAtTop)
            }
            .overlay(alignment: .bottom) {
                K9EdgeFade(color: color, side: .bottom, height: bottomHeight)
                    .opacity(isAtBottom ? 0 : 1)
                    .animation(K9Motion.hoverEase, value: isAtBottom)
            }
    }
}

struct K9RowDivider: View {
    var followsIcon: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(K9Surface.hairlineBorder(colorScheme))
            .frame(height: 0.5)
            .padding(.leading, followsIcon ? K9Layout.rowTextInset : K9Layout.cardInset)
            .padding(.trailing, K9Layout.cardInset)
    }
}

struct K9RowBackground: View {
    let isSelected: Bool
    let isHovered: Bool
    let colorScheme: ColorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
        if isSelected {
            K9RaisedBackground(shape: shape)
        } else {
            shape
                .fill(isHovered ? K9Surface.rowHoverFill(colorScheme) : .clear)
                .animation(K9Motion.hoverEase, value: isHovered)
        }
    }
}

struct K9IconButtonLabel: View {
    enum Size {
        case compact
        case regular
        case large

        var side: CGSize {
            switch self {
            case .compact: return CGSize(width: 22, height: 22)
            case .regular: return CGSize(width: 26, height: 24)
            case .large: return CGSize(width: 28, height: 28)
            }
        }

        var iconSize: CGFloat {
            self == .compact ? K9IconSize.compact : K9IconSize.standard
        }
    }

    let symbolName: String
    var size: Size = .regular
    var isOn: Bool = false
    var isLoading: Bool = false
    var isHighlighted: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        ZStack {
            if isLoading {
                K9Spinner()
            } else {
                Image(systemName: symbolName)
                    .font(.k9Icon(size.iconSize, weight: .medium))
                    .foregroundStyle(tone)
                    .contentTransition(.identity)
                    .transaction(value: symbolName) { $0.animation = nil }
            }
        }
        .frame(width: slot(size.side.width), height: slot(size.side.height))
        .background(shape.fill(fill))
        .contentShape(shape)
    }

    private func slot(_ side: CGFloat) -> CGFloat {
        (side + K9TextScale.shared.scaled(side)) / 2
    }

    private var tone: Color {
        guard isEnabled else { return K9TextColor.disabled }
        return isOn || isHighlighted ? K9TextColor.primary : K9TextColor.secondary
    }

    private var fill: Color {
        if isOn {
            return K9Surface.activeFill(colorScheme)
        }
        return isHighlighted ? K9Surface.hoverFill(colorScheme) : .clear
    }
}

struct K9IconButton: View {
    let symbolName: String
    let label: String
    var shortcut: String? = nil
    var size: K9IconButtonLabel.Size = .regular
    var isOn: Bool = false
    var isLoading: Bool = false
    var disabledReason: String? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button {
            guard !isLoading else { return }
            action()
        } label: {
            K9IconButtonLabel(
                symbolName: symbolName,
                size: size,
                isOn: isOn,
                isLoading: isLoading,
                isHighlighted: isHovered && isEnabled && !isLoading
            )
        }
        .buttonStyle(K9BareButtonStyle())
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(helpText)
        .accessibilityLabel(label)
    }

    private var helpText: String {
        if !isEnabled, let disabledReason {
            return disabledReason
        }
        return shortcut.map { "\(label) (\($0))" } ?? label
    }
}

struct K9IconMenu<Content: View>: View {
    var symbolName: String = "ellipsis"
    let label: String
    var size: K9IconButtonLabel.Size = .regular
    var disabledReason: String? = nil
    @ViewBuilder let content: () -> Content

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Menu {
            content()
        } label: {
            K9IconButtonLabel(symbolName: symbolName, size: size, isHighlighted: isHovered && isEnabled)
        }
        .menuStyle(.button)
        .buttonStyle(K9BareButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(isEnabled ? label : disabledReason ?? label)
        .accessibilityLabel(label)
    }
}

struct K9SearchField: View {
    let prompt: String
    @Binding var text: String
    let isFocused: FocusState<Bool>.Binding
    var shortcut: String? = nil
    var onLeave: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.k9Icon(K9IconSize.compact, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .k9IconSlot(14, height: 14)
                .accessibilityHidden(true)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(K9TextColor.tertiary))
                .textFieldStyle(.plain)
                .font(.k9(.body))
                .truncationMode(.tail)
                .focused(isFocused)
                .onExitCommand(perform: leaveOrClear)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.k9Icon(K9IconSize.standard))
                        .foregroundStyle(K9TextColor.tertiary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "Clear Search"))
                .accessibilityLabel(String(localized: "Clear Search"))
            } else if let shortcut {
                Text(verbatim: shortcut)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 3)
        .frame(height: K9TextScale.shared.scaled(30))
        .k9InputSurface()
    }

    private func leaveOrClear() {
        if !text.isEmpty {
            text = ""
        } else if let onLeave {
            onLeave()
        } else {
            isFocused.wrappedValue = false
        }
    }
}

struct K9EmptyState<Action: View>: View {
    let symbolName: String
    var hue: K9Hue? = nil
    let title: String
    let message: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.empty, weight: .light))
                .foregroundStyle(hue?.symbolColor ?? K9TextColor.tertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .frame(maxWidth: 320)
            action()
                .buttonStyle(.k9Filled)
                .controlSize(.small)
                .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension K9EmptyState where Action == EmptyView {
    init(symbolName: String, title: String, message: String) {
        self.init(symbolName: symbolName, title: title, message: message, action: { EmptyView() })
    }
}

struct K9EmptyRow: View {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var body: some View {
        Text(message)
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .padding(K9Layout.cardInset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct K9Callout<Content: View, Actions: View>: View {
    let hue: K9Hue?
    let symbolName: String
    var title: String? = nil
    let message: String
    var isAgentText: Bool = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    private var textInset: CGFloat {
        K9Layout.rowIconSlot + K9Layout.rowIconGap
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 16, verticalSpacing: 8, stackedTrailingInset: textInset) {
                HStack(alignment: .top, spacing: K9Layout.rowIconGap) {
                    K9LineAlignedIcon(
                        symbolName: symbolName,
                        color: hue?.symbolColor ?? K9TextColor.secondary,
                        boxWidth: 18,
                        lineHeight: title == nil ? 16 : 18
                    )
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        if let title {
                            Text(title)
                                .font(.k9(.body, weight: .semibold))
                                .foregroundStyle(K9TextColor.primary)
                                .accessibilityAddTraits(.isHeader)
                        }
                        messageText
                            .font(.k9(.caption))
                            .lineSpacing(2)
                            .foregroundStyle(title == nil ? K9TextColor.primary : K9TextColor.secondary)
                            .textSelection(.enabled)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } trailing: {
                HStack(alignment: .center, spacing: 8) {
                    actions()
                }
            }
            content()
                .padding(.leading, textInset)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var messageText: Text {
        isAgentText ? Text(K9MarkdownBlock.inline(message)) : Text(message)
    }
}

extension K9Callout where Content == EmptyView {
    init(
        hue: K9Hue?,
        symbolName: String,
        title: String? = nil,
        message: String,
        isAgentText: Bool = false,
        @ViewBuilder actions: @escaping () -> Actions
    ) {
        self.init(
            hue: hue,
            symbolName: symbolName,
            title: title,
            message: message,
            isAgentText: isAgentText,
            content: { EmptyView() },
            actions: actions
        )
    }
}

extension K9Callout where Actions == EmptyView {
    @_disfavoredOverload
    init(
        hue: K9Hue?,
        symbolName: String,
        title: String? = nil,
        message: String,
        isAgentText: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            hue: hue,
            symbolName: symbolName,
            title: title,
            message: message,
            isAgentText: isAgentText,
            content: content,
            actions: { EmptyView() }
        )
    }
}

extension K9Callout where Content == EmptyView, Actions == EmptyView {
    init(hue: K9Hue?, symbolName: String, title: String? = nil, message: String, isAgentText: Bool = false) {
        self.init(
            hue: hue,
            symbolName: symbolName,
            title: title,
            message: message,
            isAgentText: isAgentText,
            content: { EmptyView() },
            actions: { EmptyView() }
        )
    }
}

struct K9StatusStrip<Actions: View>: View {
    let hue: K9Hue
    let symbolName: String
    let message: String
    var detail: String? = nil
    @ViewBuilder let actions: () -> Actions
    @Environment(\.k9LeadingPanelMargin) private var leadingPanelMargin

    var body: some View {
        K9AdaptiveRow(horizontalSpacing: 16, verticalSpacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                K9LineAlignedIcon(
                    symbolName: symbolName,
                    color: hue.symbolColor,
                    iconSize: K9IconSize.standard,
                    boxWidth: 16,
                    lineHeight: 18
                )
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(message)
                        .font(.k9(.body, weight: .medium))
                        .foregroundStyle(K9TextColor.primary)
                    if let detail {
                        Text(detail)
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }
        } trailing: {
            actions()
        }
        .padding(.leading, K9Layout.cardInset)
        .padding(.trailing, K9Layout.listInset)
        .padding(.vertical, K9Layout.listInset)
        .k9CardSurface()
        .padding(.leading, leadingPanelMargin)
        .padding(.trailing, K9Layout.panelMargin)
        .padding(.bottom, K9Layout.panelMargin)
    }
}

struct K9Toast<Trailing: View>: View {
    enum Tone {
        case done
        case failed
    }

    let tone: Tone
    let message: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            K9LineAlignedIcon(
                symbolName: tone == .done ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                color: tone == .done ? K9Hue.green.symbolColor : K9Hue.red.symbolColor,
                iconSize: K9IconSize.standard,
                boxWidth: 15,
                lineHeight: 16
            )
            Text(displayMessage)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(tone == .done ? 2 : 4)
            trailing()
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 10)
        .background(K9RaisedBackground(
            shape: RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous),
            level: .floating
        ))
    }

    private var displayMessage: String {
        guard let period = message.last, period == "." || period == "。" else { return message }
        let sentence = String(message.dropLast())
        guard let ending = sentence.last, ending != ".", ending != "…" else { return message }
        let sentenceBreaks = [". ", "! ", "? ", "。", "！", "？", "\n"]
        return sentenceBreaks.contains(where: { sentence.contains($0) }) ? message : sentence
    }
}

extension K9Toast where Trailing == EmptyView {
    init(tone: Tone, message: String) {
        self.init(tone: tone, message: message, trailing: { EmptyView() })
    }
}

struct K9InlineError: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            K9LineAlignedIcon(
                symbolName: "exclamationmark.triangle.fill",
                color: K9Hue.red.symbolColor,
                iconSize: K9IconSize.standard,
                boxWidth: 15,
                lineHeight: 16
            )
            Text(message)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9Hue.red.textColor)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct K9SheetFooter<Leading: View>: View {
    let primaryTitle: String?
    var isSubmitting: Bool = false
    var isPrimaryEnabled: Bool = true
    var primaryHelp: String? = nil
    var primaryShortcut: KeyboardShortcut? = .defaultAction
    var isDestructive: Bool = false
    var deleteTitle: String? = nil
    var onDelete: (() -> Void)? = nil
    var cancelTitle: String? = String(localized: "Cancel")
    var isCancelEnabled: Bool = true
    var onCancel: () -> Void = {}
    var onPrimary: () -> Void = {}
    @ViewBuilder let leading: () -> Leading

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let deleteTitle, let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Text(deleteTitle)
                        .font(.k9(.caption, weight: .medium))
                }
                .disabled(isSubmitting)
            }
            leading()
            Spacer(minLength: 8)
            if let cancelTitle {
                Button(action: onCancel) {
                    Text(cancelTitle)
                        .font(.k9(.caption, weight: .medium))
                }
                .fixedSize(horizontal: true, vertical: false)
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting || !isCancelEnabled)
            }
            if let primaryTitle {
                Button(role: isDestructive ? .destructive : nil, action: onPrimary) {
                    K9ActionButtonLabel(
                        title: primaryTitle,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.k9Primary)
                .tint(isDestructive ? K9Hue.red.solidFillColor : nil)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!isPrimaryEnabled || isSubmitting)
                .keyboardShortcut(isDestructive ? nil : primaryShortcut)
                .help(primaryHelp ?? "")
                .background {
                    if cancelTitle == nil, !isDestructive {
                        escapeRunsPrimary
                    }
                }
            }
        }
        .buttonStyle(.k9Filled)
    }

    private var escapeRunsPrimary: some View {
        Button(action: onPrimary) {
            Color.clear
                .frame(width: 1, height: 1)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .disabled(!isPrimaryEnabled || isSubmitting)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension K9SheetFooter where Leading == EmptyView {
    init(
        primaryTitle: String?,
        isSubmitting: Bool = false,
        isPrimaryEnabled: Bool = true,
        primaryHelp: String? = nil,
        primaryShortcut: KeyboardShortcut? = .defaultAction,
        isDestructive: Bool = false,
        deleteTitle: String? = nil,
        onDelete: (() -> Void)? = nil,
        cancelTitle: String? = String(localized: "Cancel"),
        isCancelEnabled: Bool = true,
        onCancel: @escaping () -> Void = {},
        onPrimary: @escaping () -> Void = {}
    ) {
        self.init(
            primaryTitle: primaryTitle,
            isSubmitting: isSubmitting,
            isPrimaryEnabled: isPrimaryEnabled,
            primaryHelp: primaryHelp,
            primaryShortcut: primaryShortcut,
            isDestructive: isDestructive,
            deleteTitle: deleteTitle,
            onDelete: onDelete,
            cancelTitle: cancelTitle,
            isCancelEnabled: isCancelEnabled,
            onCancel: onCancel,
            onPrimary: onPrimary,
            leading: { EmptyView() }
        )
    }
}

struct K9CheckboxRow<Detail: View>: View {
    let title: String
    @Binding var isOn: Bool
    var isDisabled: Bool = false
    @ViewBuilder let detail: () -> Detail

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let canToggle = isEnabled && !isDisabled
        VStack(alignment: .leading, spacing: 2) {
            Button {
                isOn.toggle()
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    K9CheckboxMark(isOn: isOn, isDisabled: !canToggle, isHighlighted: isHovered && canToggle)
                    Text(title)
                        .font(.k9(.caption))
                        .foregroundStyle(canToggle ? K9TextColor.primary : K9TextColor.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(K9BareButtonStyle())
            .disabled(!canToggle)
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHovered = hovering
                }
            }
            .accessibilityLabel(title)
            .accessibilityValue(isOn ? String(localized: "On") : String(localized: "Off"))
            detail()
                .padding(.leading, K9TextScale.shared.scaled(K9CheckboxMark.defaultWidth) + 8)
        }
    }
}

extension K9CheckboxRow where Detail == EmptyView {
    init(title: String, isOn: Binding<Bool>, isDisabled: Bool = false) {
        self.init(title: title, isOn: isOn, isDisabled: isDisabled, detail: { EmptyView() })
    }
}

struct K9TextButton: View {
    let title: String
    var symbolName: String? = nil
    var style: K9TextStyle = .caption
    var disabledReason: String? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let canPress = isEnabled && disabledReason == nil
        let isHighlighted = isHovered && canPress
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.k9Icon(K9IconSize.compact, weight: .regular))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.k9(style, weight: symbolName == nil ? .medium : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(canPress ? (isHighlighted ? K9TextColor.primary : K9TextColor.secondary) : K9TextColor.disabled)
            .frame(minHeight: 20)
            .background {
                shape
                    .fill(isHighlighted ? K9Surface.hoverFill(colorScheme) : Color.clear)
                    .padding(.horizontal, -6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(K9BareButtonStyle())
        .disabled(disabledReason != nil)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .k9Help(disabledReason)
    }
}

struct K9DisclosureButton: View {
    let title: String
    var count: Int? = nil
    let isExpanded: Bool
    var hidesChevronAtRest: Bool = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let isHighlighted = isHovered && isEnabled
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                Text(title)
                    .font(.k9(.caption))
                    .foregroundStyle(isHighlighted ? K9TextColor.primary : K9TextColor.secondary)
                    .lineLimit(1)
                if let count {
                    K9CountBadge(count: count)
                }
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHighlighted)
                    .opacity(hidesChevronAtRest && !isExpanded && !isHighlighted ? 0 : 1)
            }
            .frame(minHeight: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
    }
}

struct K9LinkTag: View {
    let text: String
    var hue: K9Hue? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            Text(text)
                .font(.k9(.meta, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(hue?.textColor ?? K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.right")
                .font(.k9Icon(K9IconSize.link, weight: .semibold))
                .foregroundStyle(K9TextColor.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 16)
    }
}

struct K9BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct K9TagButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        K9TagButtonBody(configuration: configuration)
    }
}

private struct K9TagButtonBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        configuration.label
            .frame(minHeight: 20)
            .background {
                shape
                    .fill(isHovered && isEnabled ? K9Surface.hoverFill(colorScheme) : Color.clear)
                    .padding(.horizontal, -6)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : K9Layout.disabledOpacity)
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHovered = hovering
                }
            }
    }
}

struct K9QuietButtonStyle: ButtonStyle {
    static let inset: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        K9QuietButtonBody(configuration: configuration)
    }
}

private struct K9QuietButtonBody: View {
    let configuration: ButtonStyleConfiguration

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        let isHighlighted = isHovered && isEnabled
        configuration.label
            .foregroundStyle(foreground(isHighlighted: isHighlighted))
            .padding(.horizontal, K9QuietButtonStyle.inset)
            .frame(minHeight: 26)
            .background(shape.fill(fill(isHighlighted: isHighlighted)))
            .contentShape(shape)
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHovered = hovering
                }
            }
    }

    private func foreground(isHighlighted: Bool) -> Color {
        guard isEnabled else { return K9TextColor.disabled }
        return isHighlighted ? K9TextColor.primary : K9TextColor.secondary
    }

    private func fill(isHighlighted: Bool) -> Color {
        if configuration.isPressed {
            return K9Surface.activeFill(colorScheme)
        }
        return isHighlighted ? K9Surface.hoverFill(colorScheme) : .clear
    }
}

struct K9ButtonStyle: ButtonStyle {
    enum Role {
        case filled
        case primary
    }

    let role: Role

    func makeBody(configuration: Configuration) -> some View {
        K9ButtonBody(configuration: configuration, role: role)
    }
}

extension ButtonStyle where Self == K9ButtonStyle {
    static var k9Filled: K9ButtonStyle { K9ButtonStyle(role: .filled) }
    static var k9Primary: K9ButtonStyle { K9ButtonStyle(role: .primary) }
}

private struct K9ButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let role: K9ButtonStyle.Role

    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: isLarge ? K9Radius.block : K9Radius.control,
            style: .continuous
        )
        configuration.label
            .font(.k9(.caption, weight: role == .primary ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalPadding)
            .frame(minHeight: K9TextScale.shared.scaled(height))
            .background {
                if role == .primary, isEnabled {
                    shape
                        .fill(.tint)
                        .overlay(shape.fill(primaryStateFill))
                } else {
                    shape
                        .fill(fill)
                        .overlay(K9SurfaceEdge(shape: shape))
                }
            }
            .contentShape(shape)
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHovered = hovering
                }
            }
    }

    private var isLarge: Bool {
        controlSize == .large || controlSize == .extraLarge
    }

    private var height: CGFloat {
        switch controlSize {
        case .mini, .small: return 24
        case .large, .extraLarge: return 32
        default: return 28
        }
    }

    private var horizontalPadding: CGFloat {
        switch controlSize {
        case .mini, .small: return 9
        case .large, .extraLarge: return 14
        default: return 12
        }
    }

    private var fill: Color {
        guard isEnabled else { return K9Surface.subtleFill(colorScheme) }
        if configuration.isPressed {
            return K9Surface.controlPressedFill(colorScheme)
        }
        return isHovered ? K9Surface.controlHoverFill(colorScheme) : K9Surface.controlFill(colorScheme)
    }

    private var primaryStateFill: Color {
        if configuration.isPressed {
            return .black.opacity(0.16)
        }
        return isHovered ? .white.opacity(0.12) : .clear
    }

    private var foreground: Color {
        guard isEnabled else { return K9TextColor.disabled }
        return role == .primary ? .white : K9TextColor.primary
    }
}

struct K9FloatingButton: View {
    let title: String
    var symbolName: String? = nil
    var detail: String? = nil
    var tone: K9StatusTone? = nil
    var showsTitle: Bool = true
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 6) {
                if let tone {
                    Circle()
                        .fill(tone.symbolColor)
                        .k9IconSlot(6, height: 6)
                }
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                }
                if let detail {
                    Text(detail)
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(1)
                }
                if showsTitle || symbolName == nil {
                    Text(title)
                        .foregroundStyle(detail == nil ? K9TextColor.primary : K9Hue.blue.textColor)
                        .fixedSize()
                }
            }
            .font(.k9(.caption, weight: .medium))
            .padding(.horizontal, showsTitle || detail != nil ? 12 : 8)
            .frame(minHeight: 30)
            .background {
                ZStack {
                    Capsule(style: .circular)
                        .fill(K9Surface.raisedFill(colorScheme))
                        .k9Elevation(.floating)
                    Capsule(style: .circular)
                        .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                }
            }
            .overlay(K9SurfaceEdge(shape: Capsule(style: .circular), color: K9Surface.strongBorder(colorScheme)))
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.97))
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(title)
        .accessibilityLabel([detail, title].compactMap { $0 }.joined(separator: ", "))
    }
}

struct K9ComposerActionButton: View {
    enum Role {
        case submit
        case stop
    }

    let role: Role
    let symbolName: String
    let label: String
    var shortcut: String? = nil
    var help: String? = nil
    var isLoading: Bool = false
    var disabledReason: String? = nil
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let side = K9TextScale.shared.scaled(28)
        Button {
            guard !isLoading else { return }
            action()
        } label: {
            ZStack {
                if isLoading {
                    K9Spinner()
                } else {
                    Image(systemName: symbolName)
                        .font(.k9Icon(K9IconSize.standard, weight: .semibold))
                        .foregroundStyle(symbolColor)
                }
            }
            .frame(width: side, height: side)
            .background(Circle().fill(fill))
            .overlay(Circle().fill(hoverFill))
            .contentShape(Circle())
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.92))
        .disabled(disabledReason != nil)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(helpText)
        .accessibilityLabel(label)
    }

    private var canPress: Bool {
        isEnabled && disabledReason == nil && !isLoading
    }

    private var fill: Color {
        role == .submit && canPress ? Color.accentColor : K9Surface.subtleFill(colorScheme)
    }

    private var hoverFill: Color {
        guard isHovered, canPress else { return .clear }
        return role == .submit ? Color.white.opacity(0.14) : K9Surface.hoverFill(colorScheme)
    }

    private var symbolColor: Color {
        guard canPress else { return K9TextColor.tertiary }
        return role == .submit ? .white : K9TextColor.primary
    }

    private var helpText: String {
        if let disabledReason {
            return disabledReason
        }
        return help ?? shortcut.map { "\(label) (\($0))" } ?? label
    }
}

struct K9ContextChip: View {
    let symbolName: String
    var symbolColor: Color = K9TextColor.secondary
    let title: String
    var detail: String? = nil
    let removeLabel: String
    var onOpen: (() -> Void)? = nil
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        HStack(alignment: .center, spacing: 4) {
            if let onOpen {
                Button(action: onOpen) {
                    label
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(K9Motion.hoverEase) {
                        isHovered = hovering
                    }
                }
            } else {
                label
                    .accessibilityElement(children: .combine)
            }
            K9RowHoverButton(symbolName: "xmark", help: removeLabel, action: onRemove)
        }
        .padding(.leading, 8)
        .padding(.trailing, 2)
        .frame(minHeight: 24)
        .background(shape.fill(isHovered ? K9Surface.activeFill(colorScheme) : K9Surface.subtleFill(colorScheme)))
    }

    private var label: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.compact, weight: .medium))
                .foregroundStyle(symbolColor)
                .accessibilityHidden(true)
            Text(title)
                .font(.k9(.meta, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let detail, !detail.isEmpty {
                ViewThatFits(in: .horizontal) {
                    detailText(detail)
                    detailText(detail)
                        .frame(minWidth: 44, idealWidth: 44, maxWidth: .infinity, alignment: .leading)
                    Color.clear
                        .frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
            }
        }
        .frame(minHeight: 20)
    }

    private func detailText(_ detail: String) -> some View {
        Text(detail)
            .font(.k9(.meta))
            .foregroundStyle(K9TextColor.tertiary)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

struct K9CountBadge: View {
    let count: Int
    var hue: K9Hue? = nil

    var body: some View {
        Text(String(count))
            .font(.k9(.meta, weight: hue == nil ? .regular : .semibold))
            .monospacedDigit()
            .foregroundStyle(hue?.textColor ?? K9TextColor.tertiary)
    }
}

struct K9ProgressBar: View {
    let percent: Int
    var tone: K9StatusTone = .blue
    var height: CGFloat = 3
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Capsule()
            .fill(K9Surface.activeFill(colorScheme))
            .overlay(
                K9ProgressFill(fraction: CGFloat(min(100, max(0, percent))) / 100)
                    .fill(tone.symbolColor)
            )
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

private struct K9ProgressFill: Shape {
    let fraction: CGFloat

    func path(in rect: CGRect) -> Path {
        let width = min(rect.width, max(6, rect.width * fraction))
        return Path(
            roundedRect: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height),
            cornerRadius: rect.height / 2,
            style: .continuous
        )
    }
}

struct K9MiniTag: View {
    let text: String
    let symbolName: String
    let hue: K9Hue?

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                .foregroundStyle(hue?.symbolColor ?? K9TextColor.tertiary)
                .frame(height: K9TextScale.shared.scaled(12), alignment: .center)
            Text(text)
                .font(.k9(.meta))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(textColor)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var textColor: Color {
        hue == .red ? K9Hue.red.textColor : K9TextColor.secondary
    }
}

struct K9Octicon: View {
    let name: String
    var size: CGFloat = 14

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        Image(name)
            .renderingMode(.template)
            .resizable()
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

struct K9DisclosureChevron: View {
    let isExpanded: Bool
    var isHighlighted: Bool = false

    var body: some View {
        let side = K9TextScale.shared.scaled(12)
        Image(systemName: "chevron.right")
            .font(.k9Icon(K9IconSize.mini, weight: .semibold))
            .foregroundStyle(isHighlighted ? K9TextColor.primary : K9TextColor.tertiary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .frame(width: side, height: side)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            .accessibilityHidden(true)
    }
}

struct K9Spinner: View {
    enum Size {
        case inline
        case area
    }

    var size: Size = .inline

    var body: some View {
        let side = size == .inline ? K9TextScale.shared.scaled(12) : 16
        ProgressView()
            .controlSize(.small)
            .scaleEffect(side / 16)
            .frame(width: side, height: side)
    }
}

struct K9LoadingRow: View {
    let message: String

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            K9Spinner(size: .area)
            Text(message)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

enum K9SegmentAccessory: Equatable {
    case count(Int)
    case working(label: String)
    case dot(K9StatusTone, label: String)
}

struct K9SegmentOption: Identifiable, Equatable {
    let id: String
    let title: String
    var symbolName: String? = nil
    var isEnabled: Bool = true
    var help: String? = nil
    var accessory: K9SegmentAccessory? = nil
}

private struct K9SegmentsModifier<Spoken: View>: ViewModifier {
    let step: (Int) -> Void
    @ViewBuilder let spoken: Spoken
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(true)
            .overlay {
                Color.clear
                    .allowsHitTesting(false)
                    .accessibilityRepresentation {
                        spoken
                            .pickerStyle(.segmented)
                            .labelsHidden()
                    }
            }
            .focusable(isEnabled, interactions: .activate)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                step(press.key == .leftArrow ? -1 : 1)
                return .handled
            }
    }
}

struct K9SegmentedPicker<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    let options: Options

    private let inset: CGFloat = 2

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @State private var hoveredId: Subview.ID?

    init(_ title: String, selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        _selection = selection
        self.options = options()
    }

    var body: some View {
        let track = RoundedRectangle(cornerRadius: K9Radius.control + inset, style: .continuous)
        Group(subviews: options) { subviews in
            HStack(spacing: inset) {
                ForEach(subviews) { subview in
                    segment(subview)
                }
            }
            .labelStyle(.titleOnly)
            .padding(inset)
            .background(track.fill(K9Surface.inputFill(colorScheme)))
            .overlay(K9SurfaceEdge(shape: track, color: K9Surface.hairlineBorder(colorScheme)))
            .modifier(K9SegmentsModifier { step in
                move(step, in: subviews.compactMap { $0.containerValues.tag(for: Value.self) })
            } spoken: {
                Picker(title, selection: $selection) {
                    options
                }
            })
        }
        .fixedSize()
    }

    private func move(_ step: Int, in values: [Value]) {
        guard let index = values.firstIndex(of: selection), values.indices.contains(index + step) else { return }
        selection = values[index + step]
    }

    private func segment(_ subview: Subview) -> some View {
        let value = subview.containerValues.tag(for: Value.self)
        let isSelected = value == selection
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        return Button {
            if let value {
                selection = value
            }
        } label: {
            subview
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(tone(isActive: isSelected || hoveredId == subview.id))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: K9TextScale.shared.scaled(controlSize == .small ? 22 : 24))
                .background {
                    if isSelected {
                        K9RaisedBackground(shape: shape)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(K9BareButtonStyle())
        .focusable(false)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredId = hovering ? subview.id : (hoveredId == subview.id ? nil : hoveredId)
            }
        }
    }

    private func tone(isActive: Bool) -> Color {
        guard isEnabled else { return K9TextColor.disabled }
        return isActive ? K9TextColor.primary : K9TextColor.secondary
    }
}

struct K9MenuPicker<Value: Hashable, Options: View>: View {
    let title: String
    let value: String
    let image: NSImage?
    @Binding var selection: Value
    let options: Options

    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: String,
        value: String,
        image: NSImage? = nil,
        selection: Binding<Value>,
        @ViewBuilder options: () -> Options
    ) {
        self.title = title
        self.value = value
        self.image = image
        _selection = selection
        self.options = options()
    }

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                options
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(alignment: .center, spacing: 6) {
                if let image {
                    Image(nsImage: image)
                        .accessibilityHidden(true)
                }
                Text(verbatim: value)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(isEnabled ? K9TextColor.tertiary : K9TextColor.disabled)
                    .accessibilityHidden(true)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.k9Filled)
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

struct K9SegmentedControl: View {
    var label: String = ""
    let options: [K9SegmentOption]
    let selection: String
    var height: CGFloat = 24
    var showsTitles: Bool = true
    let onSelect: (String) -> Void

    static let inset: CGFloat = 10
    static let compactInset: CGFloat = 8

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hoveredId: String?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                segment(option)
            }
        }
        .modifier(K9SegmentsModifier(step: move) {
            Picker(label, selection: Binding(get: { selection }, set: select)) {
                ForEach(options) { option in
                    Text(spokenTitle(option))
                        .tag(option.id)
                        .help(option.help ?? option.title)
                        .selectionDisabled(!option.isEnabled)
                }
            }
        })
        .fixedSize()
    }

    private func select(_ id: String) {
        guard options.contains(where: { $0.id == id && $0.isEnabled }) else { return }
        onSelect(id)
    }

    private func move(_ step: Int) {
        let ids = options.filter(\.isEnabled).map(\.id)
        guard let index = ids.firstIndex(of: selection), ids.indices.contains(index + step) else { return }
        onSelect(ids[index + step])
    }

    private func spokenTitle(_ option: K9SegmentOption) -> String {
        switch option.accessory {
        case .count(let count) where count > 0: return "\(option.title), \(count)"
        case .working(let label), .dot(_, let label): return "\(option.title), \(label)"
        default: return option.title
        }
    }

    private func segment(_ option: K9SegmentOption) -> some View {
        let isSelected = option.id == selection
        let canPress = isEnabled && option.isEnabled
        let isHighlighted = canPress && (isSelected || hoveredId == option.id)
        let showsTitle = showsTitles || option.symbolName == nil
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        return Button {
            onSelect(option.id)
        } label: {
            HStack(spacing: 4) {
                if let symbolName = option.symbolName, !showsTitle {
                    Image(systemName: symbolName)
                        .font(.k9Icon(K9IconSize.standard, weight: .medium))
                }
                if showsTitle {
                    Text(option.title)
                        .font(.k9(height >= 24 ? .caption : .meta, weight: .medium))
                        .lineLimit(1)
                }
                if let accessory = option.accessory {
                    accessoryMark(accessory)
                }
            }
            .foregroundStyle(canPress ? (isHighlighted ? K9TextColor.primary : K9TextColor.secondary) : K9TextColor.disabled)
            .padding(.horizontal, height >= 24 && showsTitle ? Self.inset : Self.compactInset)
            .frame(height: K9TextScale.shared.scaled(height))
            .background {
                if isSelected {
                    K9RaisedBackground(shape: shape)
                } else if isHighlighted {
                    shape.fill(K9Surface.hoverFill(colorScheme))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(K9BareButtonStyle())
        .disabled(!option.isEnabled)
        .focusable(false)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredId = hovering ? option.id : (hoveredId == option.id ? nil : hoveredId)
            }
        }
        .help(option.help ?? option.title)
    }

    private func accessoryMark(_ accessory: K9SegmentAccessory) -> some View {
        ZStack {
            switch accessory {
            case .count(let count):
                if count > 0 {
                    Text(String(count))
                        .font(.k9(.meta, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                }
            case .working(let label):
                K9Spinner()
                    .help(label)
            case .dot(let tone, let label):
                Circle()
                    .fill(tone.symbolColor)
                    .k9IconSlot(6, height: 6)
                    .help(label)
            }
        }
        .frame(minWidth: K9TextScale.shared.scaled(14))
    }
}
