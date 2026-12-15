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
                .frame(height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isPresented || isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 1) {
                content { isPresented = false }
            }
            .padding(5)
            .frame(width: width)
            .focusEffectDisabled()
        }
        .padding(.horizontal, -5)
        .fixedSize()
    }
}

struct K9PopoverMenuRow: View {
    let title: String
    var subtitle: String? = nil
    var symbolName: String? = nil
    var isSelected: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(width: 16, height: 16, alignment: .center)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(K9TextColor.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 10)
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 14, height: 14, alignment: .center)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, subtitle == nil ? 5 : 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct K9PopoverMenuSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(K9TextColor.tertiary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            .padding(.bottom, 2)
    }
}

struct K9PopoverMenuDivider: View {
    var body: some View {
        Divider()
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
    }
}
