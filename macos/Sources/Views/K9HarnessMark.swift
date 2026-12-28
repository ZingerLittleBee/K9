import AppKit
import SwiftUI

struct K9HarnessArtwork: Hashable, Sendable {
    let key: String
    let displayName: String
    let templateName: String
    let artName: String?
    let lightTint: UInt32?
    let darkTint: UInt32?

    init(
        key: String,
        displayName: String,
        art: Bool = false,
        tint: UInt32? = nil,
        darkTint: UInt32? = nil
    ) {
        self.key = key
        self.displayName = displayName
        self.templateName = "AgentMark/\(key)"
        self.artName = art ? "AgentArt/\(key)" : nil
        self.lightTint = tint
        self.darkTint = darkTint ?? tint
    }
}

enum K9HarnessMark {
    static func artwork(for rawName: String?) -> K9HarnessArtwork? {
        guard let rawName else { return nil }
        let normalized = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }

        let canonical: String = {
            if normalized == "claude" || normalized == "anthropic" || normalized == "claude-code" || normalized.hasPrefix("claude-") {
                return "claude"
            }
            if normalized == "gemini" || normalized == "google" || normalized.hasPrefix("gemini-") {
                return "gemini"
            }
            if normalized == "agy" || normalized == "antigravity" || normalized == "antigravity-cli" {
                return "agy"
            }
            if normalized == "codex" || normalized == "openai" || normalized.hasPrefix("gpt-") || normalized.hasPrefix("o3") || normalized.hasPrefix("o4") {
                return "codex"
            }
            if normalized == "chatgpt" || normalized.hasPrefix("chatgpt-") {
                return "chatgpt"
            }
            return normalized
        }()

        switch canonical {
        case "chatgpt":
            return K9HarnessArtwork(key: "codex", displayName: "ChatGPT", art: true, tint: 0x5B6CFF)
        case "claude":
            return K9HarnessArtwork(key: "claude", displayName: "Claude", art: true, tint: 0xD97757)
        case "gemini":
            return K9HarnessArtwork(key: "gemini", displayName: "Gemini", art: true, tint: 0x207CFE)
        case "agy":
            return K9HarnessArtwork(key: "agy", displayName: "Antigravity", art: true, tint: 0x3186FF)
        case "codex":
            return K9HarnessArtwork(key: "codex", displayName: "Codex", art: true, tint: 0x5B6CFF)
        case "amp":
            return K9HarnessArtwork(key: "amp", displayName: "Amp", art: true, tint: 0xF34E3F)
        case "devin":
            return K9HarnessArtwork(key: "devin", displayName: "Devin", art: true, tint: 0x0294DE)
        case "kimi":
            return K9HarnessArtwork(key: "kimi", displayName: "Kimi", tint: 0x1783FF)
        case "kiro":
            return K9HarnessArtwork(key: "kiro", displayName: "Kiro", art: true, tint: 0x9046FF, darkTint: 0x9955FF)
        case "qwen":
            return K9HarnessArtwork(key: "qwen", displayName: "Qwen", art: true, tint: 0x6336E7, darkTint: 0x8866ED)
        case "qodercli":
            return K9HarnessArtwork(key: "qodercli", displayName: "Qoder", art: true, tint: 0x20A646, darkTint: 0x2ADB5C)
        case "pi":
            return K9HarnessArtwork(key: "pi", displayName: "Pi", art: true, tint: 0x4D9ABF, darkTint: 0x5EB0D8)
        case "omp":
            return K9HarnessArtwork(key: "omp", displayName: "Oh My Pi", art: true, tint: 0x9B4DFF, darkTint: 0xAD6BFF)
        case "opencode":
            return K9HarnessArtwork(key: "opencode", displayName: "OpenCode")
        case "cursor":
            return K9HarnessArtwork(key: "cursor", displayName: "Cursor")
        case "copilot":
            return K9HarnessArtwork(key: "copilot", displayName: "Copilot")
        case "cline":
            return K9HarnessArtwork(key: "cline", displayName: "Cline")
        case "grok":
            return K9HarnessArtwork(key: "grok", displayName: "Grok")
        case "kilo":
            return K9HarnessArtwork(key: "kilo", displayName: "Kilo")
        case "mastracode":
            return K9HarnessArtwork(key: "mastracode", displayName: "Mastra")
        case "hermes":
            return K9HarnessArtwork(key: "hermes", displayName: "Hermes")
        default:
            return nil
        }
    }

    static func displayTitle(for rawName: String?) -> String {
        guard let rawName, !rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "-"
        }
        return artwork(for: rawName)?.displayName ?? rawName
    }

    static func color(rgb: UInt32) -> Color {
        Color(
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0
        )
    }

    static func nsColor(rgb: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255.0,
            green: CGFloat((rgb >> 8) & 0xFF) / 255.0,
            blue: CGFloat(rgb & 0xFF) / 255.0,
            alpha: 1.0
        )
    }

    private static let menuImageCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        return cache
    }()

    static func menuNSImage(for rawName: String?, pointSize: CGFloat = 15) -> NSImage? {
        guard let artwork = artwork(for: rawName) else { return nil }
        let cacheKey = "\(artwork.key)|\(pointSize)" as NSString
        if let cached = menuImageCache.object(forKey: cacheKey) {
            return cached
        }
        let targetSize = NSSize(width: pointSize, height: pointSize)

        let image: NSImage?
        if let artName = artwork.artName, let source = NSImage(named: artName) {
            image = renderedImage(source: source, targetSize: targetSize, tint: nil, template: false)
        } else if let source = NSImage(named: artwork.templateName) {
            if let rgb = artwork.lightTint {
                image = renderedImage(source: source, targetSize: targetSize, tint: nsColor(rgb: rgb), template: false)
            } else {
                image = renderedImage(source: source, targetSize: targetSize, tint: nil, template: true)
            }
        } else {
            image = nil
        }

        if let image {
            menuImageCache.setObject(image, forKey: cacheKey)
        }
        return image
    }

    private static func renderedImage(
        source: NSImage,
        targetSize: NSSize,
        tint: NSColor?,
        template: Bool
    ) -> NSImage {
        let image = NSImage(size: targetSize, flipped: false) { rect in
            let srcSize = source.size
            let drawRect: NSRect
            if srcSize.width > 0, srcSize.height > 0 {
                let scale = min(rect.width / srcSize.width, rect.height / srcSize.height)
                let w = srcSize.width * scale
                let h = srcSize.height * scale
                drawRect = NSRect(
                    x: rect.midX - w / 2,
                    y: rect.midY - h / 2,
                    width: w,
                    height: h
                )
            } else {
                drawRect = rect
            }
            source.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            if let tint {
                tint.setFill()
                rect.fill(using: .sourceAtop)
            }
            return true
        }
        image.isTemplate = template
        return image
    }
}

struct K9HarnessIcon: View {
    let name: String?
    var size: CGFloat = 14
    var fallbackSymbol: String = "cpu"
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        if let artwork = K9HarnessMark.artwork(for: name) {
            if let artName = artwork.artName {
                Image(artName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: side, height: side)
            } else {
                let tintRgb = colorScheme == .dark ? artwork.darkTint : artwork.lightTint
                Image(artwork.templateName)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: side, height: side)
                    .foregroundStyle(tintRgb.map(K9HarnessMark.color(rgb:)) ?? Color.primary)
            }
        } else {
            Image(systemName: fallbackSymbol)
                .font(.k9Icon(max(10, size * 0.85), weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .frame(width: side, height: side, alignment: .center)
        }
    }
}

struct K9HarnessBadge: View {
    let name: String?
    var size: CGFloat = 26
    var fallbackSymbol: String = "cpu"
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        let corner = (side * 0.27).rounded()
        let tintRgb: UInt32? = {
            guard let art = K9HarnessMark.artwork(for: name) else { return nil }
            return colorScheme == .dark ? art.darkTint : art.lightTint
        }()
        let fill: Color = tintRgb.map { K9HarnessMark.color(rgb: $0).opacity(colorScheme == .dark ? 0.14 : 0.10) }
            ?? Color.primary.opacity(0.06)

        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(fill)
            K9HarnessIcon(
                name: name,
                size: (size * 0.62).rounded(),
                fallbackSymbol: fallbackSymbol
            )
        }
        .frame(width: side, height: side)
    }
}

struct K9HarnessMetaTag: View {
    let name: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            K9HarnessIcon(name: name, size: 11.5)
            Text(K9HarnessMark.displayTitle(for: name))
                .font(.k9(.meta, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
    }
}

struct K9HarnessPickerMenuContent: View {
    let sectionTitle: String
    let activeValue: String?
    let options: [String]
    let chainLabel: String?
    let effort: String?
    let onSelect: (String) -> Void

    var body: some View {
        Section(sectionTitle) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == activeValue
                Button {
                    onSelect(option)
                } label: {
                    let display = K9HarnessMark.displayTitle(for: option)
                    let title = display.lowercased() == option.lowercased()
                        ? display
                        : "\(display) (\(option))"
                    let labelText = isSelected ? "✓ \(title)" : title
                    if let nsImage = K9HarnessMark.menuNSImage(for: option, pointSize: 15) {
                        Label {
                            Text(labelText)
                        } icon: {
                            Image(nsImage: nsImage)
                        }
                    } else {
                        Label(labelText, systemImage: "cpu")
                    }
                }
                .disabled(isSelected)
            }
        }

        if let chainLabel, !chainLabel.isEmpty {
            Divider()
            let detail = effort.map { "\($0) · \(chainLabel)" } ?? chainLabel
            Text(String(localized: "Fallback: \(detail)"))
        }
    }
}

struct K9HarnessPickerPopover: View {
    let title: String
    let activeValue: String?
    let options: [String]
    let chainLabel: String?
    let effort: String?
    let onSelect: (String) -> Void
    @State private var hoveredOption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                Spacer()
                if let effort, !effort.isEmpty {
                    Text(effort)
                        .font(.k9(.micro, weight: .semibold, design: .monospaced))
                        .foregroundStyle(K9Hue.blue.textColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(K9Hue.blue.softFillColor))
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)

            VStack(spacing: 3) {
                ForEach(options, id: \.self) { option in
                    let isSelected = option == activeValue
                    let isHovered = hoveredOption == option
                    let display = K9HarnessMark.displayTitle(for: option)

                    Button {
                        onSelect(option)
                    } label: {
                        HStack(alignment: .center, spacing: 9) {
                            K9HarnessBadge(name: option, size: 24)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(display)
                                    .font(.k9(.body, weight: .medium))
                                    .foregroundStyle(.primary)
                                if display.lowercased() != option.lowercased() {
                                    Text(option)
                                        .font(.k9(.micro, design: .monospaced))
                                        .foregroundStyle(K9TextColor.tertiary)
                                }
                            }

                            Spacer(minLength: 8)

                            Image(systemName: "checkmark")
                                .font(.k9Icon(11, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                                .k9IconSlot(14, height: 14)
                                .opacity(isSelected ? 1 : 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(
                                    isSelected
                                        ? Color.accentColor.opacity(0.12)
                                        : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                                )
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredOption = hovering ? option : (hoveredOption == option ? nil : hoveredOption)
                    }
                }
            }

            if let chainLabel, !chainLabel.isEmpty {
                Divider()
                    .padding(.vertical, 2)
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.k9Icon(9.5, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                    Text(String(localized: "Fallback: \(chainLabel)"))
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 2)
            }
        }
        .padding(10)
        .frame(width: 224)
    }
}

