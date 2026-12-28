import SwiftUI

enum K9Layout {
    static let cardInset: CGFloat = 14
    static let cardGap: CGFloat = 14
    static let rowIconGap: CGFloat = 10
    static let sheetPadding: CGFloat = 20
    static let readingWidth: CGFloat = 680
    static let formWidth: CGFloat = 780
    static let disabledOpacity: Double = 0.45

    static var rowIconSlot: CGFloat {
        K9TextScale.shared.scaled(18)
    }

    static func pageGutter(for width: CGFloat) -> CGFloat {
        width < 520 ? 12 : 20
    }
}

enum K9SheetWidth: CGFloat {
    case compact = 460
    case standard = 540
    case wide = 720
}

enum K9Elevation {
    case floating
    case drawer(HorizontalEdge)

    var radius: CGFloat {
        switch self {
        case .floating: return 12
        case .drawer: return 20
        }
    }

    var offset: CGSize {
        switch self {
        case .floating: return CGSize(width: 0, height: 4)
        case .drawer(.leading): return CGSize(width: 4, height: 0)
        case .drawer(.trailing): return CGSize(width: -4, height: 0)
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

private struct K9SurfaceModifier: ViewModifier {
    let radius: CGFloat
    let fill: (ColorScheme) -> Color
    let border: (ColorScheme) -> Color
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(fill(colorScheme)))
            .overlay(shape.strokeBorder(border(colorScheme), lineWidth: 0.5))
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

    func k9CardSurface() -> some View {
        modifier(K9SurfaceModifier(radius: K9Radius.card, fill: K9Surface.cardFill, border: K9Surface.hairlineBorder))
    }

    func k9WellSurface() -> some View {
        modifier(K9SurfaceModifier(radius: K9Radius.block, fill: K9Surface.subtleFill, border: K9Surface.hairlineBorder))
    }

    func k9InputSurface(isEditor: Bool = false) -> some View {
        modifier(K9SurfaceModifier(
            radius: K9Radius.control,
            fill: K9Surface.inputFill,
            border: isEditor ? K9Surface.strongBorder : K9Surface.hairlineBorder
        ))
    }

    func k9SheetFrame(_ width: K9SheetWidth) -> some View {
        padding(K9Layout.sheetPadding)
            .frame(width: width.rawValue)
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

struct K9RowDivider: View {
    var followsIcon: Bool = false

    var body: some View {
        Divider()
            .padding(
                .leading,
                followsIcon
                    ? K9Layout.cardInset + K9Layout.rowIconSlot + K9Layout.rowIconGap
                    : K9Layout.cardInset
            )
    }
}

struct K9RowBackground: View {
    enum Kind: Equatable {
        case content(isWindowKey: Bool)
        case place
    }

    let kind: Kind
    let isSelected: Bool
    let isHovered: Bool
    let colorScheme: ColorScheme

    var body: some View {
        RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
            .fill(fill)
            .animation(K9Motion.hoverEase, value: isHovered)
    }

    private var fill: Color {
        guard isSelected else {
            return isHovered ? K9Surface.sidebarHoverFill(colorScheme) : .clear
        }
        return kind == .content(isWindowKey: true)
            ? K9Surface.selectedContentFill
            : K9Surface.sidebarSelectedFill(colorScheme)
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
    var isHighlighted: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        Image(systemName: symbolName)
            .font(.k9Icon(size.iconSize, weight: .medium))
            .foregroundStyle(isOn ? Color.accentColor : (isHighlighted ? Color.primary : K9TextColor.secondary))
            .frame(width: size.side.width, height: size.side.height)
            .background(shape.fill(fill))
            .contentShape(shape)
    }

    private var fill: Color {
        if isOn {
            return K9Surface.toggledFill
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
    var disabledReason: String? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            K9IconButtonLabel(
                symbolName: symbolName,
                size: size,
                isOn: isOn,
                isHighlighted: isHovered && isEnabled
            )
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : K9Layout.disabledOpacity)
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
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(isEnabled ? 1 : K9Layout.disabledOpacity)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(label)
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
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.k9(.body))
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
                .help(String(localized: "Clear search"))
                .accessibilityLabel(String(localized: "Clear search"))
            } else if let shortcut {
                Text(verbatim: shortcut)
                    .font(.k9(.micro, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.trailing, 6)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 3)
        .frame(height: K9TextScale.shared.scaled(28))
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
    let title: String
    let message: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.empty, weight: .light))
                .foregroundStyle(K9TextColor.tertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.tertiary)
                .frame(maxWidth: 320)
            action()
                .buttonStyle(.bordered)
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
            .foregroundStyle(K9TextColor.tertiary)
            .padding(K9Layout.cardInset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct K9Callout<Actions: View>: View {
    let hue: K9Hue?
    let symbolName: String
    var title: String? = nil
    let message: String
    @ViewBuilder let actions: () -> Actions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        K9AdaptiveRow(horizontalSpacing: 10, verticalSpacing: 8) {
            if let title {
                K9SheetHeaderIcon(symbolName: symbolName, color: hue?.symbolColor ?? K9TextColor.secondary, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.k9(.body, weight: .semibold))
                    Text(message)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    K9LineAlignedIcon(
                        symbolName: symbolName,
                        color: hue?.symbolColor ?? K9TextColor.secondary,
                        iconSize: K9IconSize.standard,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(message)
                        .font(.k9(.caption, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            actions()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(hue?.calloutFillColor ?? K9Surface.subtleFill(colorScheme)))
        .overlay(shape.strokeBorder(hue?.borderColor ?? K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
    }
}

extension K9Callout where Actions == EmptyView {
    init(hue: K9Hue?, symbolName: String, title: String? = nil, message: String) {
        self.init(hue: hue, symbolName: symbolName, title: title, message: message, actions: { EmptyView() })
    }
}

struct K9StatusStrip<Actions: View>: View {
    let hue: K9Hue
    let symbolName: String
    let message: String
    var detail: String? = nil
    @ViewBuilder let actions: () -> Actions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            K9AdaptiveRow(horizontalSpacing: 10, verticalSpacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    K9LineAlignedIcon(
                        symbolName: symbolName,
                        color: hue.symbolColor,
                        iconSize: K9IconSize.standard,
                        boxWidth: 16,
                        lineHeight: 16
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message)
                            .font(.k9(.caption, weight: .medium))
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
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(hue.softFillColor)
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
        }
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
        HStack(alignment: .center, spacing: 8) {
            K9LineAlignedIcon(
                symbolName: tone == .done ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                color: tone == .done ? K9Hue.green.symbolColor : K9Hue.red.symbolColor,
                iconSize: K9IconSize.standard,
                boxWidth: 15,
                lineHeight: 16
            )
            Text(message)
                .font(.k9(.caption, weight: .medium))
                .lineLimit(tone == .done ? 2 : 4)
            trailing()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThickMaterial, in: shape)
        .overlay(
            shape.strokeBorder(
                tone == .done ? K9Surface.hairlineBorder(colorScheme) : K9Hue.red.borderColor,
                lineWidth: 0.5
            )
        )
        .k9Elevation(.floating)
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

struct K9SheetFooter: View {
    let primaryTitle: String
    let primarySymbol: String
    let isSubmitting: Bool
    let isPrimaryEnabled: Bool
    var primaryHelp: String? = nil
    var isDestructive: Bool = false
    var deleteTitle: String? = nil
    var onDelete: (() -> Void)? = nil
    let onCancel: () -> Void
    let onPrimary: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let deleteTitle, let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Text(deleteTitle)
                        .font(.k9(.caption, weight: .medium))
                }
                .disabled(isSubmitting)
            }
            Spacer()
            Button(action: onCancel) {
                Text("Cancel")
                    .font(.k9(.caption, weight: .medium))
            }
            .keyboardShortcut(.cancelAction)
            .disabled(isSubmitting)
            Button(role: isDestructive ? .destructive : nil, action: onPrimary) {
                K9ActionButtonLabel(
                    title: primaryTitle,
                    symbolName: primarySymbol,
                    weight: .semibold,
                    isLoading: isSubmitting
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(isDestructive ? K9Hue.red.solidFillColor : nil)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(!isPrimaryEnabled || isSubmitting)
            .keyboardShortcut(isDestructive ? nil : .defaultAction)
            .help(primaryHelp ?? "")
        }
    }
}

struct K9CountBadge: View {
    let count: Int
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(String(count))
            .font(.k9(.micro, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(K9TextColor.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(K9Surface.subtleFill(colorScheme)))
    }
}

struct K9MiniTag: View {
    let text: String
    let symbolName: String
    let hue: K9Hue?
    let inverted: Bool
    let colorScheme: ColorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                .frame(height: 12, alignment: .center)
            Text(text)
                .font(.k9(.micro, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(inverted ? K9TextColor.onSelection : (hue?.textColor ?? K9TextColor.secondary))
        .padding(.horizontal, 5.5)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(inverted ? Color.white.opacity(0.2) : (hue?.softFillColor ?? K9Surface.subtleFill(colorScheme)))
        )
        .fixedSize(horizontal: true, vertical: false)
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
            .foregroundStyle(isHighlighted ? Color.primary : K9TextColor.secondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .frame(width: side, height: side)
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

struct K9SegmentOption: Identifiable, Equatable {
    let id: String
    let title: String
    var symbolName: String? = nil
    var isEnabled: Bool = true
    var help: String? = nil
}

struct K9SegmentedControl: View {
    let options: [K9SegmentOption]
    let selection: String
    var height: CGFloat = 24
    let onSelect: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredId: String?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                segment(option)
            }
        }
        .padding(2)
        .k9WellSurface()
        .fixedSize()
    }

    private func segment(_ option: K9SegmentOption) -> some View {
        let isSelected = option.id == selection
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        return Button {
            onSelect(option.id)
        } label: {
            HStack(spacing: 4) {
                if let symbolName = option.symbolName {
                    Image(systemName: symbolName)
                        .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                }
                Text(option.title)
                    .font(.k9(height >= 24 ? .caption : .meta, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected || hoveredId == option.id ? Color.primary : K9TextColor.secondary)
            .padding(.horizontal, height >= 24 ? 12 : 8)
            .frame(height: K9TextScale.shared.scaled(height))
            .background(shape.fill(isSelected ? K9Surface.activeFill(colorScheme) : Color.clear))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!option.isEnabled)
        .opacity(option.isEnabled ? 1 : K9Layout.disabledOpacity)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredId = hovering ? option.id : (hoveredId == option.id ? nil : hoveredId)
            }
        }
        .help(option.help ?? option.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
