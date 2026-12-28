import AppKit
import SwiftUI

struct K9HarnessArtwork: Hashable, Sendable {
    let key: String
    let displayName: String

    var templateName: String { "AgentMark/\(key)" }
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
            return K9HarnessArtwork(key: "codex", displayName: "ChatGPT")
        case "claude":
            return K9HarnessArtwork(key: "claude", displayName: "Claude")
        case "gemini":
            return K9HarnessArtwork(key: "gemini", displayName: "Gemini")
        case "agy":
            return K9HarnessArtwork(key: "agy", displayName: "Antigravity")
        case "codex":
            return K9HarnessArtwork(key: "codex", displayName: "Codex")
        case "amp":
            return K9HarnessArtwork(key: "amp", displayName: "Amp")
        case "devin":
            return K9HarnessArtwork(key: "devin", displayName: "Devin")
        case "kimi":
            return K9HarnessArtwork(key: "kimi", displayName: "Kimi")
        case "kiro":
            return K9HarnessArtwork(key: "kiro", displayName: "Kiro")
        case "qwen":
            return K9HarnessArtwork(key: "qwen", displayName: "Qwen")
        case "qodercli":
            return K9HarnessArtwork(key: "qodercli", displayName: "Qoder")
        case "pi":
            return K9HarnessArtwork(key: "pi", displayName: "Pi")
        case "omp":
            return K9HarnessArtwork(key: "omp", displayName: "Oh My Pi")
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

    static func modelTitle(for raw: String) -> String {
        let parts = raw.components(separatedBy: " · ")
        guard parts.count == 2 else { return raw }
        return "\(displayTitle(for: parts[0])) · \(parts[1])"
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
        guard let source = NSImage(named: artwork.templateName) else { return nil }
        let image = renderedImage(source: source, targetSize: NSSize(width: pointSize, height: pointSize))
        menuImageCache.setObject(image, forKey: cacheKey)
        return image
    }

    private static func renderedImage(source: NSImage, targetSize: NSSize) -> NSImage {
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
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct K9HarnessIcon: View {
    let name: String?
    var size: CGFloat = 14
    var fallbackSymbol: String = "engine.combustion"
    var color: Color = K9TextColor.tertiary

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        Group {
            if let artwork = K9HarnessMark.artwork(for: name) {
                Image(artwork.templateName)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.k9Icon(max(10, size * 0.85), weight: .medium))
            }
        }
        .foregroundStyle(color)
        .frame(width: side, height: side)
    }
}

struct K9HarnessBadge: View {
    let name: String?
    var size: CGFloat = 26
    var fallbackSymbol: String = "engine.combustion"

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        K9HarnessIcon(
            name: name,
            size: (size * 0.72).rounded(),
            fallbackSymbol: fallbackSymbol
        )
        .frame(width: side, height: side)
    }
}

struct K9HarnessMetaTag: View {
    let name: String

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            K9HarnessIcon(name: name, size: 12)
            Text(K9HarnessMark.displayTitle(for: name))
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
        }
        .frame(minHeight: 16)
    }
}

struct K9HarnessPickerMenuContent: View {
    let sectionTitle: String
    let activeValue: String?
    let options: [String]
    let chainLabel: String?
    let effort: String?
    var fallbackSymbol: String = "engine.combustion"
    let onSelect: (String) -> Void

    var body: some View {
        Section(sectionTitle) {
            ForEach(options, id: \.self) { option in
                Toggle(isOn: selection(of: option)) {
                    Label {
                        Text(verbatim: title(for: option))
                    } icon: {
                        if let image = K9HarnessMark.menuNSImage(for: option, pointSize: 15) {
                            Image(nsImage: image)
                        } else {
                            Image(systemName: fallbackSymbol)
                        }
                    }
                }
            }
        }

        if let effort, !effort.isEmpty {
            Divider()
            Text(String(localized: "Effort: \(K9Effort.label(for: effort))"))
        }

        if let chainLabel, !chainLabel.isEmpty {
            Divider()
            Text(String(localized: "Fallback: \(chainLabel)"))
        }
    }

    private func selection(of option: String) -> Binding<Bool> {
        Binding(
            get: { option == activeValue },
            set: { _ in
                guard option != activeValue else { return }
                onSelect(option)
            }
        )
    }

    private func title(for option: String) -> String {
        let title = K9HarnessMark.displayTitle(for: option)
        let isShared = options.filter { K9HarnessMark.displayTitle(for: $0) == title }.count > 1
        return isShared ? "\(title) (\(option))" : title
    }
}
