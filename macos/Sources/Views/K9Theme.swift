import AppKit
import SwiftUI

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

struct K9SheetHeaderIcon: View {
    let symbolName: String
    let color: Color
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(color.opacity(0.15))
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(color.opacity(0.32), lineWidth: 0.5)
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
                .lineLimit(1)
        }
    }
}

extension K9StatusTone {
    var foregroundColor: Color {
        switch self {
        case .green:
            return Color(nsColor: .systemGreen)
        case .blue:
            return Color(nsColor: .systemBlue)
        case .purple:
            return Color(nsColor: .systemPurple)
        case .amber:
            return Color(nsColor: .systemOrange)
        case .red:
            return Color(nsColor: .systemRed)
        case .gray:
            return Color(nsColor: .secondaryLabelColor)
        }
    }

    var softBackgroundColor: Color {
        foregroundColor.opacity(0.14)
    }

    var borderColor: Color {
        foregroundColor.opacity(0.32)
    }
}

struct K9StatusBadge: View {
    let text: String
    let tone: K9StatusTone
    var symbolName: String? = nil
    var inverted: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 4.5) {
            if let symbolName {
                Image(systemName: symbolName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(height: 14, alignment: .center)
            } else {
                Circle()
                    .fill(inverted ? Color.white : tone.foregroundColor)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(inverted ? Color.white : tone.foregroundColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(inverted ? Color.white.opacity(0.22) : tone.softBackgroundColor)
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    inverted ? Color.white.opacity(0.3) : tone.borderColor,
                    lineWidth: 0.5
                )
        )
    }
}

struct K9MetaTag: View {
    let text: String
    var symbolName: String? = nil
    var monospaced: Bool = false
    var tint: Color? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 4.5) {
            if let symbolName {
                Image(systemName: symbolName)
                    .font(.system(size: 10.5, weight: .medium))
                    .frame(height: 14, alignment: .center)
            }
            Text(text)
                .font(monospaced ? .system(size: 10.5, weight: .medium, design: .monospaced) : .system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(tint ?? Color.secondary)
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .fill(tint?.opacity(0.12) ?? Color.primary.opacity(0.06))
        )
    }
}

struct K9SectionCard<HeaderTrailing: View, Content: View>: View {
    let title: String
    let symbolName: String
    var expandVertically: Bool = false
    @ViewBuilder let headerTrailing: () -> HeaderTrailing
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: symbolName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 15, height: 15, alignment: .center)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                headerTrailing()
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))

            Divider()

            content()

            if expandVertically {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: expandVertically ? .infinity : nil, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.38))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
        )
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    onToggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 12, height: 15, alignment: .center)
                        Image(systemName: symbolName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 15, height: 15, alignment: .center)
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    headerTrailing()
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                content()
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.38))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
        )
    }
}

struct K9AsyncThumbnailImage: View {
    let url: URL
    var contentMode: ContentMode = .fill
    @State private var loadedImage: NSImage?

    var body: some View {
        Group {
            if let loadedImage {
                Image(nsImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity.animation(.easeOut(duration: 0.16)))
            } else {
                ZStack {
                    Color.primary.opacity(0.06)
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .task(id: url) {
            let targetURL = url
            let image = await Task.detached(priority: .userInitiated) {
                NSImage(contentsOf: targetURL)
            }.value
            await MainActor.run {
                loadedImage = image
            }
        }
    }
}

struct K9Checkbox: View {
    @Binding var isOn: Bool
    var boxWidth: CGFloat = 16
    var lineHeight: CGFloat = 17
    var isDisabled: Bool = false
    var accessibilityTitle: String = ""

    @State private var isHovered: Bool = false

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
                            : (isHovered ? Color.primary.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.95)),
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
        .onHover { hovering in
            isHovered = hovering
        }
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

struct ScreenshotLightboxContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
    let screenshots: [TaskScreenshot]
    let checks: [RunCheckItem]
    let simulatorName: String?
    let initialIndex: Int
    let initialCompareMode: Bool

    init(
        task: TaskRecord,
        screenshots: [TaskScreenshot],
        checks: [RunCheckItem],
        simulatorName: String?,
        initialIndex: Int,
        initialCompareMode: Bool = false
    ) {
        self.task = task
        self.screenshots = screenshots
        self.checks = checks
        self.simulatorName = simulatorName
        self.initialIndex = initialIndex
        self.initialCompareMode = initialCompareMode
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

struct CreatePRContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
    let decisionCard: DecisionCard?
    let diffSummary: WorktreeDiffSummary?
    let defaultTitle: String
    let defaultBody: String
    let branchName: String
}
