import SwiftUI

struct K9PopoverMenu<Label: View, Content: View>: View {
    var width: CGFloat = 232
    @ViewBuilder let label: () -> Label
    @ViewBuilder let content: (_ dismiss: @escaping () -> Void) -> Content

    @Environment(\.colorScheme) private var colorScheme
    @State private var isPresented = false
    @State private var isHovered = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            label()
                .padding(.horizontal, 5)
                .frame(minHeight: 20)
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(isPresented || isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityValue(isPresented ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 1) {
                content { isPresented = false }
            }
            .padding(5)
            .frame(width: width)
            .focusEffectDisabled()
        }
        .padding(.horizontal, -5)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct K9PopoverMenuRow<Leading: View>: View {
    let title: String
    var titleText: Text? = nil
    var subtitle: String? = nil
    var tone: K9StatusTone? = nil
    var toneLabel: String? = nil
    var count: Int? = nil
    var trailingText: String? = nil
    var trailingSymbolName: String? = nil
    var isSelected: Bool = false
    var isHighlighted: Bool = false
    @ViewBuilder let leading: () -> Leading
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                if let tone {
                    toneDot(tone)
                }
                leading()
                VStack(alignment: .leading, spacing: 1) {
                    (titleText ?? Text(title))
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let subtitle {
                        Text(subtitle)
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 10)
                if let trailingText {
                    Text(trailingText)
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize()
                }
                if let count {
                    K9CountBadge(count: count)
                        .fixedSize()
                }
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                        .foregroundStyle(K9TextColor.primary)
                        .k9IconSlot(14, height: 14)
                        .accessibilityHidden(true)
                } else if let trailingSymbolName {
                    Image(systemName: trailingSymbolName)
                        .font(.k9Icon(K9IconSize.compact, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                        .k9IconSlot(14, height: 14)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "checkmark")
                        .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                        .foregroundStyle(K9TextColor.primary)
                        .k9IconSlot(14, height: 14)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, subtitle == nil ? 5 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill((isHovered || isHighlighted) && isEnabled ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toneDot(_ tone: K9StatusTone) -> some View {
        Circle()
            .fill(tone.symbolColor)
            .k9IconSlot(7, height: 7)
            .k9Help(toneLabel)
            .accessibilityLabel(toneLabel ?? "")
            .accessibilityHidden(toneLabel == nil)
    }
}

extension K9PopoverMenuRow where Leading == EmptyView {
    init(
        title: String,
        titleText: Text? = nil,
        subtitle: String? = nil,
        tone: K9StatusTone? = nil,
        toneLabel: String? = nil,
        count: Int? = nil,
        trailingText: String? = nil,
        trailingSymbolName: String? = nil,
        isSelected: Bool = false,
        isHighlighted: Bool = false,
        action: @escaping () -> Void
    ) {
        self.init(
            title: title,
            titleText: titleText,
            subtitle: subtitle,
            tone: tone,
            toneLabel: toneLabel,
            count: count,
            trailingText: trailingText,
            trailingSymbolName: trailingSymbolName,
            isSelected: isSelected,
            isHighlighted: isHighlighted,
            leading: { EmptyView() },
            action: action
        )
    }
}

struct K9PopoverMenuSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.k9(.meta, weight: .semibold))
            .foregroundStyle(K9TextColor.secondary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }
}
