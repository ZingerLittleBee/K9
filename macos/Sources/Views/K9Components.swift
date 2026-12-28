import SwiftUI

enum K9Layout {
    static let cardInset: CGFloat = 14
    static let cardGap: CGFloat = 14
    static let rowIconGap: CGFloat = 10
    static let wellInset: CGFloat = 10
    static let sheetPadding: CGFloat = 20
    static let pageBottomInset: CGFloat = 64
    static let readingWidth: CGFloat = 680
    static let formWidth: CGFloat = 780
    static let disabledOpacity: Double = 0.45

    static var rowIconSlot: CGFloat {
        K9TextScale.shared.scaled(18)
    }

    static var rowTextInset: CGFloat {
        cardInset + rowIconSlot + rowIconGap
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

private struct K9FloatingSurfaceModifier<SurfaceShape: InsettableShape>: ViewModifier {
    let shape: SurfaceShape
    let border: Color?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(.ultraThickMaterial, in: shape)
            .overlay(shape.strokeBorder(border ?? K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5))
            .k9Elevation(.floating)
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
            .padding(.leading, followsIcon ? K9Layout.rowTextInset : K9Layout.cardInset)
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
    var isLoading: Bool = false
    var isHighlighted: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        ZStack {
            if isLoading {
                K9Spinner()
            } else {
                Image(systemName: symbolName)
                    .font(.k9Icon(size.iconSize, weight: .medium))
                    .foregroundStyle(isOn ? Color.accentColor : (isHighlighted ? K9TextColor.primary : K9TextColor.secondary))
            }
        }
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
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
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
                .foregroundStyle(K9TextColor.secondary)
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            K9AdaptiveRow(horizontalSpacing: 10, verticalSpacing: 8) {
                if let title {
                    K9SheetHeaderIcon(symbolName: symbolName, color: hue?.symbolColor ?? K9TextColor.secondary, size: 30)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.k9(.body, weight: .semibold))
                            .foregroundStyle(K9TextColor.primary)
                            .accessibilityAddTraits(.isHeader)
                        messageText
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .textSelection(.enabled)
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
                        .accessibilityHidden(true)
                        messageText
                            .font(.k9(.caption, weight: .medium))
                            .foregroundStyle(K9TextColor.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } trailing: {
                actions()
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(hue?.calloutFillColor ?? K9Surface.subtleFill(colorScheme)))
        .overlay(shape.strokeBorder(hue?.borderColor ?? K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
    }

    private var messageText: Text {
        isAgentText ? Text(K9MarkdownBlock.inline(message)) : Text(message)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .k9FloatingSurface(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous),
            border: tone == .failed ? K9Hue.red.borderColor : nil
        )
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
    var primarySymbol: String? = nil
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
                        symbolName: primarySymbol,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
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
        primarySymbol: String? = nil,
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
            primarySymbol: primarySymbol,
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
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(canToggle ? K9TextColor.primary : K9TextColor.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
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
    var isQuiet: Bool = false
    var disabledReason: String? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let canPress = isEnabled && disabledReason == nil
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.k9(style, weight: .medium))
                    .underline(isHovered && canPress)
                    .lineLimit(1)
            }
            .foregroundStyle(isQuiet ? K9TextColor.secondary : K9Hue.blue.textColor)
            .frame(minHeight: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
    let isExpanded: Bool
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let isHighlighted = isHovered && isEnabled
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHighlighted)
                Text(title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(isHighlighted ? K9TextColor.primary : K9TextColor.secondary)
                    .lineLimit(1)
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
            .overlay {
                shape
                    .fill(isHovered && isEnabled ? K9Surface.hoverFill(colorScheme) : Color.clear)
                    .allowsHitTesting(false)
            }
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : K9Layout.disabledOpacity)
            .frame(minHeight: 20)
            .contentShape(shape)
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHovered = hovering
                }
            }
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
                        .frame(width: 6, height: 6)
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
                    Capsule()
                        .fill(K9Surface.canvasBackground(colorScheme))
                        .k9Elevation(.floating)
                    Capsule()
                        .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                }
            }
            .overlay(
                Capsule()
                    .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(Capsule())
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
        .background(shape.fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme)))
        .overlay(shape.strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5))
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(String(count))
            .font(.k9(.micro, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(hue?.textColor ?? K9TextColor.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(hue?.softFillColor ?? K9Surface.subtleFill(colorScheme)))
    }
}

struct K9ProgressBar: View {
    let percent: Int
    var tone: K9StatusTone = .blue
    var inverted: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Capsule()
            .fill(inverted ? Color.white.opacity(0.24) : K9Surface.activeFill(colorScheme))
            .overlay(
                K9ProgressFill(fraction: CGFloat(min(100, max(0, percent))) / 100)
                    .fill(inverted ? Color.white : tone.symbolColor)
            )
            .frame(height: 3.5)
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
    let inverted: Bool
    let colorScheme: ColorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            Image(systemName: symbolName)
                .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                .frame(height: K9TextScale.shared.scaled(12), alignment: .center)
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
            .foregroundStyle(isHighlighted ? K9TextColor.primary : K9TextColor.secondary)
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

struct K9SegmentedControl: View {
    let options: [K9SegmentOption]
    let selection: String
    var height: CGFloat = 24
    var showsTitles: Bool = true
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
        let showsTitle = showsTitles || option.symbolName == nil
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        return Button {
            onSelect(option.id)
        } label: {
            HStack(spacing: 4) {
                if let symbolName = option.symbolName {
                    Image(systemName: symbolName)
                        .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                        .accessibilityLabel(option.title)
                        .accessibilityHidden(showsTitle)
                }
                if showsTitle {
                    Text(option.title)
                        .font(.k9(height >= 24 ? .caption : .meta, weight: .semibold))
                        .lineLimit(1)
                }
                if let accessory = option.accessory {
                    accessoryMark(accessory)
                }
            }
            .foregroundStyle(isSelected || hoveredId == option.id ? K9TextColor.primary : K9TextColor.secondary)
            .padding(.horizontal, height >= 24 && showsTitle ? 12 : 8)
            .frame(height: K9TextScale.shared.scaled(height))
            .background(shape.fill(isSelected ? K9Surface.activeFill(colorScheme) : Color.clear))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!option.isEnabled)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredId = hovering ? option.id : (hoveredId == option.id ? nil : hoveredId)
            }
        }
        .help(option.help ?? option.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessoryMark(_ accessory: K9SegmentAccessory) -> some View {
        ZStack {
            switch accessory {
            case .count(let count):
                if count > 0 {
                    Text(String(count))
                        .font(.k9(.micro, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                }
            case .working(let label):
                K9Spinner()
                    .help(label)
                    .accessibilityLabel(label)
            case .dot(let tone, let label):
                Circle()
                    .fill(tone.symbolColor)
                    .frame(width: 6, height: 6)
                    .help(label)
                    .accessibilityLabel(label)
            }
        }
        .frame(minWidth: K9TextScale.shared.scaled(14))
    }
}
