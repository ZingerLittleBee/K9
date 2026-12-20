import AppKit
import SwiftUI

private func screenshotTrimmed(_ value: String?) -> String? {
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
        return nil
    }
    return trimmed
}

struct ScreenshotPhaseStyle {
    let phase: ScreenshotPhase?

    var label: String {
        phase?.shortLabel ?? String(localized: "Screenshot")
    }

    var hue: K9Hue? {
        switch phase {
        case .before: return .amber
        case .after: return .green
        case nil: return nil
        }
    }

    var dotColor: Color {
        hue?.symbolColor ?? K9TextColor.tertiary
    }

    var textColor: Color {
        hue?.textColor ?? K9TextColor.secondary
    }

    var pillFill: Color {
        hue?.baseColor.opacity(0.16) ?? Color.primary.opacity(0.08)
    }

    var tagFill: Color {
        hue?.solidFillColor ?? Color(nsColor: .k9RGB(0x55555A))
    }

    func ringColor(emphasized: Bool) -> Color {
        (hue?.baseColor ?? Color.primary).opacity(emphasized ? 0.4 : 0.26)
    }
}

struct ScreenshotGalleryEntry: Identifiable, Hashable {
    let index: Int
    let shot: TaskScreenshot
    let layout: K9ScreenshotLayout

    var id: String { shot.id }

    var numberText: String {
        String(localized: "Shot \(String(index + 1))")
    }

    var style: ScreenshotPhaseStyle {
        ScreenshotPhaseStyle(phase: shot.phase)
    }

    var caption: String? {
        screenshotTrimmed(shot.caption)
    }

    var notes: String? {
        screenshotTrimmed(shot.notes)
    }

    var title: String {
        caption ?? shot.filename
    }

    var draftTitle: String {
        shot.phase == nil ? numberText : "\(numberText) · \(style.label)"
    }

    var aspectRatio: CGFloat {
        max(0.3, min(3.2, layout.aspectRatio))
    }
}

struct ScreenshotGalleryPair: Identifiable, Hashable {
    let position: Int
    let before: ScreenshotGalleryEntry
    let after: ScreenshotGalleryEntry
    let label: String?

    var id: String { "\(before.id)::\(after.id)" }

    var number: Int { position + 1 }

    var title: String {
        screenshotTrimmed(label)
            ?? after.caption
            ?? before.caption
            ?? "\(before.numberText) → \(after.numberText)"
    }
}

struct ScreenshotGalleryGroup: Identifiable {
    let id: String
    let phase: ScreenshotPhase?
    let title: String
    let entries: [ScreenshotGalleryEntry]
}

struct ScreenshotGalleryModel {
    let entries: [ScreenshotGalleryEntry]
    let pairs: [ScreenshotGalleryPair]
    let unpairedGroups: [ScreenshotGalleryGroup]
    let phaseGroups: [ScreenshotGalleryGroup]
    let symbolName: String

    init(
        task: TaskRecord,
        screenshots: [TaskScreenshot],
        pairs: [TaskScreenshotPair],
        simulatorName: String?,
        pixelSizesByPath: [String: CGSize] = [:]
    ) {
        let entries = screenshots.enumerated().map { offset, shot in
            ScreenshotGalleryEntry(
                index: offset,
                shot: shot,
                layout: K9ScreenshotLayout(
                    task: task,
                    simulatorName: simulatorName,
                    url: shot.url,
                    imageSize: pixelSizesByPath[shot.path]
                )
            )
        }
        var indexById: [String: Int] = [:]
        for entry in entries where indexById[entry.id] == nil {
            indexById[entry.id] = entry.index
        }
        var resolved: [ScreenshotGalleryPair] = []
        for pair in pairs {
            guard let beforeIndex = indexById[pair.before.id],
                  let afterIndex = indexById[pair.after.id],
                  beforeIndex != afterIndex else {
                continue
            }
            resolved.append(
                ScreenshotGalleryPair(
                    position: resolved.count,
                    before: entries[beforeIndex],
                    after: entries[afterIndex],
                    label: pair.label
                )
            )
        }
        let pairedIds = Set(resolved.flatMap { [$0.before.id, $0.after.id] })
        self.entries = entries
        self.pairs = resolved
        self.unpairedGroups = Self.groups(entries.filter { !pairedIds.contains($0.id) }, unpaired: !resolved.isEmpty)
        self.phaseGroups = Self.groups(entries, unpaired: false)
        self.symbolName = K9ScreenshotLayout.collectionSymbolName(
            task: task,
            simulatorName: simulatorName,
            layouts: entries.map(\.layout)
        )
    }

    private static func groups(_ entries: [ScreenshotGalleryEntry], unpaired: Bool) -> [ScreenshotGalleryGroup] {
        let before = entries.filter { $0.shot.phase == .before }
        let after = entries.filter { $0.shot.phase == .after }
        let other = entries.filter { $0.shot.phase == nil }
        var groups: [ScreenshotGalleryGroup] = []
        if !before.isEmpty {
            groups.append(
                ScreenshotGalleryGroup(
                    id: "before",
                    phase: .before,
                    title: unpaired ? String(localized: "Unpaired Before") : String(localized: "Before"),
                    entries: before
                )
            )
        }
        if !after.isEmpty {
            groups.append(
                ScreenshotGalleryGroup(
                    id: "after",
                    phase: .after,
                    title: unpaired ? String(localized: "Unpaired After") : String(localized: "After"),
                    entries: after
                )
            )
        }
        if !other.isEmpty {
            groups.append(ScreenshotGalleryGroup(id: "other", phase: nil, title: String(localized: "Other"), entries: other))
        }
        return groups
    }

    var unpairedEntries: [ScreenshotGalleryEntry] {
        unpairedGroups.flatMap(\.entries)
    }

    var countText: String {
        let shots = String(entries.count)
        if pairs.isEmpty {
            return String(localized: "\(shots) shots")
        }
        return String(localized: "\(String(pairs.count)) pairs · \(shots) shots")
    }

    var cardImageHeight: CGFloat {
        let widest = entries.map(\.aspectRatio).max() ?? 0.46
        if widest <= 0.62 {
            return 291
        }
        if widest < 1 {
            return 248
        }
        return 176
    }

    var prefersDetailPanel: Bool {
        !entries.isEmpty && entries.allSatisfy { $0.layout.frame == .phone && !$0.layout.isLandscape }
    }

    var prefersSlider: Bool {
        !entries.isEmpty && entries.allSatisfy { $0.layout.frame == .browser }
    }

    func entry(forPath path: String) -> ScreenshotGalleryEntry? {
        entries.first { $0.shot.path == path }
    }
}

struct ScreenshotFrameMetrics {
    let padding: CGFloat
    let outerRadius: CGFloat
    let innerRadius: CGFloat
    let chromeHeight: CGFloat
    let dotSize: CGFloat
    let background: Color

    private static let bezel = Color(nsColor: .k9RGB(0x0F0F13))
    private static let stageBezel = Color(nsColor: .k9RGB(0x08080A))
    private static let browserBackground = Color(nsColor: .k9RGB(0x2B2B2E))

    static func card(_ frame: K9ScreenshotFrame) -> ScreenshotFrameMetrics {
        switch frame {
        case .phone:
            return ScreenshotFrameMetrics(padding: 4, outerRadius: 22, innerRadius: 18, chromeHeight: 0, dotSize: 0, background: bezel)
        case .tablet:
            return ScreenshotFrameMetrics(padding: 4, outerRadius: 12, innerRadius: 8, chromeHeight: 0, dotSize: 0, background: bezel)
        case .browser:
            return ScreenshotFrameMetrics(padding: 0, outerRadius: 8, innerRadius: 0, chromeHeight: 14, dotSize: 5, background: browserBackground)
        }
    }

    static func stagePadding(_ frame: K9ScreenshotFrame) -> CGFloat {
        switch frame {
        case .phone: return 4
        case .tablet: return 5
        case .browser: return 0
        }
    }

    static func stageChromeHeight(_ frame: K9ScreenshotFrame) -> CGFloat {
        frame == .browser ? 24 : 0
    }

    static func stage(_ frame: K9ScreenshotFrame, imageSize: CGSize) -> ScreenshotFrameMetrics {
        let shortEdge = min(imageSize.width, imageSize.height)
        let padding = stagePadding(frame)
        switch frame {
        case .phone:
            let inner = min(max((shortEdge * 0.1).rounded(), 12), 48)
            return ScreenshotFrameMetrics(padding: padding, outerRadius: inner + padding, innerRadius: inner, chromeHeight: 0, dotSize: 0, background: stageBezel)
        case .tablet:
            let inner = min(max((shortEdge * 0.025).rounded(), 6), 22)
            return ScreenshotFrameMetrics(padding: padding, outerRadius: inner + padding, innerRadius: inner, chromeHeight: 0, dotSize: 0, background: stageBezel)
        case .browser:
            return ScreenshotFrameMetrics(padding: 0, outerRadius: 10, innerRadius: 0, chromeHeight: stageChromeHeight(frame), dotSize: 8, background: browserBackground)
        }
    }

    func outerSize(for imageSize: CGSize) -> CGSize {
        CGSize(
            width: imageSize.width + padding * 2 + 2,
            height: imageSize.height + padding * 2 + 2 + chromeHeight
        )
    }
}

struct ScreenshotBrowserChromeBar: View {
    let height: CGFloat
    let dotSize: CGFloat

    var body: some View {
        HStack(spacing: dotSize * 0.75) {
            Circle().fill(Color(nsColor: .k9RGB(0xFF5F57))).frame(width: dotSize, height: dotSize)
            Circle().fill(Color(nsColor: .k9RGB(0xFEBC2E))).frame(width: dotSize, height: dotSize)
            Circle().fill(Color(nsColor: .k9RGB(0x28C840))).frame(width: dotSize, height: dotSize)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, dotSize * 1.3)
        .frame(height: height)
    }
}

struct ScreenshotFrameContainer<Content: View>: View {
    let metrics: ScreenshotFrameMetrics
    let imageSize: CGSize
    let ringColor: Color
    var showsShadow: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let outer = RoundedRectangle(cornerRadius: metrics.outerRadius, style: .continuous)
        VStack(spacing: 0) {
            if metrics.chromeHeight > 0 {
                ScreenshotBrowserChromeBar(height: metrics.chromeHeight, dotSize: metrics.dotSize)
            }
            content()
                .frame(width: imageSize.width, height: imageSize.height, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: metrics.innerRadius, style: .continuous))
        }
        .padding(metrics.padding)
        .padding(1)
        .background(outer.fill(metrics.background))
        .clipShape(outer)
        .overlay(outer.strokeBorder(ringColor, lineWidth: 1))
        .shadow(color: Color.black.opacity(showsShadow ? 0.35 : 0), radius: showsShadow ? 15 : 0, y: showsShadow ? 10 : 0)
    }
}

struct ScreenshotFramedImage: View {
    let url: URL
    let metrics: ScreenshotFrameMetrics
    let imageSize: CGSize
    let ringColor: Color
    var showsShadow: Bool = false
    var cacheVersion: String? = nil

    var body: some View {
        ScreenshotFrameContainer(metrics: metrics, imageSize: imageSize, ringColor: ringColor, showsShadow: showsShadow) {
            K9AsyncThumbnailImage(
                url: url,
                contentMode: .fill,
                maxPixelSize: max(64, max(imageSize.width, imageSize.height) * 2),
                cacheVersion: cacheVersion
            )
        }
    }
}

struct ScreenshotNumberBadge: View {
    let number: Int
    var size: CGFloat = 18

    var body: some View {
        Text(String(number))
            .font(.system(size: size * 0.58, weight: .semibold, design: .monospaced))
            .foregroundStyle(K9TextColor.secondary)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
    }
}

struct ScreenshotDraftChip: View {
    let isInDraft: Bool
    var isLarge: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isLarge ? 6 : 5, style: .continuous)
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: isInDraft ? "checkmark" : "plus.bubble")
                    .font(.k9Icon(isLarge ? 10.5 : 9.5, weight: .bold))
                Text(isInDraft ? String(localized: "Added") : String(localized: "Chat"))
                    .font(.k9(.meta, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isInDraft ? K9Hue.blue.textColor : Color.primary.opacity(0.86))
            .padding(.horizontal, isLarge ? 8 : 6)
            .frame(height: isLarge ? 24 : 20)
            .background(shape.fill(isInDraft ? K9Hue.blue.baseColor.opacity(0.18) : K9Surface.subtleFill(colorScheme)))
            .overlay(shape.strokeBorder(isInDraft ? Color.clear : K9Surface.strongBorder(colorScheme), lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.95))
        .fixedSize()
        .help(
            isInDraft
                ? String(localized: "In the Agent chat draft. Click to remove.")
                : String(localized: "Add to Agent chat")
        )
    }
}

private struct ScreenshotShotLabelRow: View {
    let entry: ScreenshotGalleryEntry
    let isInDraft: Bool
    let allowsChat: Bool
    let revealsAddButton: Bool
    let onToggleDraft: () -> Void

    var body: some View {
        let style = entry.style
        HStack(spacing: 5) {
            Circle()
                .fill(style.dotColor)
                .frame(width: 6, height: 6)
            Text(style.label)
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(style.textColor)
                .lineLimit(1)
                .fixedSize()
            Text(entry.numberText)
                .font(.k9(.meta, design: .monospaced))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if allowsChat {
                ScreenshotDraftChip(isInDraft: isInDraft, action: onToggleDraft)
                    .opacity(isInDraft || revealsAddButton ? 1 : 0)
                    .allowsHitTesting(isInDraft || revealsAddButton)
            }
        }
        .frame(height: 20)
    }
}

private struct ScreenshotGalleryShotColumn: View {
    let entry: ScreenshotGalleryEntry
    let imageHeight: CGFloat
    let isInDraft: Bool
    let allowsChat: Bool
    var cacheVersion: String? = nil
    let onOpen: () -> Void
    let onToggleDraft: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    static func imageSize(for entry: ScreenshotGalleryEntry, imageHeight: CGFloat) -> CGSize {
        CGSize(width: (imageHeight * entry.aspectRatio).rounded(), height: imageHeight)
    }

    static func width(for entry: ScreenshotGalleryEntry, imageHeight: CGFloat) -> CGFloat {
        ScreenshotFrameMetrics.card(entry.layout.frame).outerSize(for: imageSize(for: entry, imageHeight: imageHeight)).width
    }

    var body: some View {
        let metrics = ScreenshotFrameMetrics.card(entry.layout.frame)
        let size = Self.imageSize(for: entry, imageHeight: imageHeight)
        VStack(alignment: .leading, spacing: 6) {
            ScreenshotShotLabelRow(
                entry: entry,
                isInDraft: isInDraft,
                allowsChat: allowsChat,
                revealsAddButton: isHovered,
                onToggleDraft: onToggleDraft
            )
            Button(action: onOpen) {
                ScreenshotFramedImage(
                    url: entry.shot.url,
                    metrics: metrics,
                    imageSize: size,
                    ringColor: isHovered ? Color.primary.opacity(0.4) : entry.style.ringColor(emphasized: false),
                    cacheVersion: cacheVersion
                )
                .offset(y: isHovered && !reduceMotion ? -2 : 0)
            }
            .buttonStyle(.plain)
            .help(entry.shot.filename)
            .accessibilityLabel(Text(verbatim: "\(entry.style.label) · \(entry.numberText) · \(entry.shot.filename)"))
            .accessibilityAction(named: isInDraft ? String(localized: "Remove from Agent chat") : String(localized: "Add to Agent chat")) {
                if allowsChat {
                    onToggleDraft()
                }
            }
        }
        .frame(width: metrics.outerSize(for: size).width, alignment: .leading)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
    }
}

private struct ScreenshotGalleryCardBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .background(shape.fill(K9Surface.cardFill(colorScheme)))
            .overlay(shape.strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5))
    }
}

private struct ScreenshotGalleryPairCard: View {
    let pair: ScreenshotGalleryPair
    let imageHeight: CGFloat
    let draftPaths: Set<String>
    let allowsChat: Bool
    var cacheVersion: String? = nil
    let onOpen: () -> Void
    let onToggleDraft: (ScreenshotGalleryEntry) -> Void

    var body: some View {
        let columns = [pair.before, pair.after]
        let width = 24 + 12 + columns.reduce(CGFloat(0)) { total, entry in
            total + ScreenshotGalleryShotColumn.width(for: entry, imageHeight: imageHeight)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                ScreenshotNumberBadge(number: pair.number)
                    .padding(.top, -1)
                Text(pair.title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .topLeading)
                    .help(pair.title)
            }
            HStack(alignment: .bottom, spacing: 12) {
                ForEach(columns) { entry in
                    ScreenshotGalleryShotColumn(
                        entry: entry,
                        imageHeight: imageHeight,
                        isInDraft: draftPaths.contains(entry.shot.path),
                        allowsChat: allowsChat,
                        cacheVersion: cacheVersion,
                        onOpen: onOpen,
                        onToggleDraft: { onToggleDraft(entry) }
                    )
                }
            }
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .modifier(ScreenshotGalleryCardBackground())
    }
}

private struct ScreenshotGallerySingleCard: View {
    let entry: ScreenshotGalleryEntry
    let imageHeight: CGFloat
    let isInDraft: Bool
    let allowsChat: Bool
    var cacheVersion: String? = nil
    let onOpen: () -> Void
    let onToggleDraft: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let metrics = ScreenshotFrameMetrics.card(entry.layout.frame)
        let size = ScreenshotGalleryShotColumn.imageSize(for: entry, imageHeight: imageHeight)
        let frameWidth = metrics.outerSize(for: size).width
        VStack(alignment: .leading, spacing: 6) {
            ScreenshotShotLabelRow(
                entry: entry,
                isInDraft: isInDraft,
                allowsChat: allowsChat,
                revealsAddButton: isHovered,
                onToggleDraft: onToggleDraft
            )
            Button(action: onOpen) {
                ScreenshotFramedImage(
                    url: entry.shot.url,
                    metrics: metrics,
                    imageSize: size,
                    ringColor: isHovered ? Color.primary.opacity(0.4) : entry.style.ringColor(emphasized: false),
                    cacheVersion: cacheVersion
                )
                .offset(y: isHovered && !reduceMotion ? -2 : 0)
            }
            .buttonStyle(.plain)
            .help(entry.shot.filename)
            .accessibilityLabel(Text(verbatim: "\(entry.style.label) · \(entry.numberText) · \(entry.shot.filename)"))
            .accessibilityAction(named: isInDraft ? String(localized: "Remove from Agent chat") : String(localized: "Add to Agent chat")) {
                if allowsChat {
                    onToggleDraft()
                }
            }
            Group {
                if let caption = entry.caption {
                    Text(caption)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.8))
                        .lineSpacing(2)
                        .lineLimit(2)
                        .help(caption)
                } else {
                    Text(entry.shot.filename)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(entry.shot.path)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .topLeading)
            .padding(.top, 2)
        }
        .padding(12)
        .frame(width: 24 + frameWidth, alignment: .leading)
        .modifier(ScreenshotGalleryCardBackground())
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
    }
}

private struct ScreenshotGalleryGroupHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
            Text(String(count))
                .font(.k9(.meta, weight: .medium, design: .monospaced))
                .foregroundStyle(K9TextColor.tertiary)
        }
        .frame(height: 20)
    }
}

struct ScreenshotGallerySection: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    let artifacts: TaskArtifacts
    let checks: [RunCheckItem]
    let simulatorName: String?
    let allowsChat: Bool
    let onOpenLightbox: (ScreenshotLightboxContext) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.inspector.screenshotsExpanded") private var isExpanded = true
    @State private var showsAll = false
    @State private var showsTrailingFade = false
    @State private var pixelSizesByPath: [String: CGSize] = [:]
    @State private var lastVersionByTaskId: [String: String] = [:]

    private var dimensionLoadKey: String {
        "\(task.id)|\(task.updatedAt)|\(artifacts.screenshots.count)|\(artifacts.screenshots.first?.path ?? "")|\(artifacts.screenshots.last?.path ?? "")"
    }

    var body: some View {
        let model = ScreenshotGalleryModel(
            task: task,
            screenshots: artifacts.screenshots,
            pairs: artifacts.screenshotPairs,
            simulatorName: simulatorName,
            pixelSizesByPath: pixelSizesByPath
        )
        let draftPaths = store.followupDraftScreenshotPaths(for: task.id)
        let draftEntries = draftPaths.compactMap { model.entry(forPath: $0) }

        K9CollapsibleSectionCard(
            title: task.isWebRepo
                ? String(localized: "Browser Screenshot Gallery")
                : String(localized: "Simulator Screenshot Gallery"),
            symbolName: model.symbolName,
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            headerAccessory(model: model)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ScreenshotBaselineNotice(artifacts: artifacts)
                strip(model: model, draftPaths: Set(draftPaths), cacheVersion: dimensionLoadKey)
                if allowsChat && !draftEntries.isEmpty {
                    draftFooter(entries: draftEntries)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: draftEntries.isEmpty)
        }
        .onChange(of: task.id) { _, _ in
            showsAll = false
            showsTrailingFade = false
        }
        .task(id: dimensionLoadKey) {
            let currentVersion = dimensionLoadKey
            var merged = pixelSizesByPath
            var didMutate = false
            if let previousVersion = lastVersionByTaskId[task.id], previousVersion != currentVersion {
                K9ImageCache.shared.invalidate(urls: artifacts.screenshots.map(\.url))
                for shot in artifacts.screenshots {
                    if merged.removeValue(forKey: shot.path) != nil {
                        didMutate = true
                    }
                }
            }
            lastVersionByTaskId[task.id] = currentVersion

            var toProbe: [(String, URL)] = []
            for shot in artifacts.screenshots {
                if let cached = K9ImageCache.shared.cachedPixelSize(for: shot.url) {
                    if merged[shot.path] != cached {
                        merged[shot.path] = cached
                        didMutate = true
                    }
                } else if merged[shot.path] == nil {
                    toProbe.append((shot.path, shot.url))
                }
            }
            if didMutate {
                pixelSizesByPath = merged
            }
            guard !toProbe.isEmpty else { return }
            let loaded = await Task.detached(priority: .userInitiated) {
                var result: [String: CGSize] = [:]
                for (path, url) in toProbe {
                    if Task.isCancelled { break }
                    if let size = K9ImageCache.shared.pixelSize(for: url) {
                        result[path] = size
                    }
                }
                return result
            }.value
            guard !Task.isCancelled, !loaded.isEmpty else { return }
            var finalSizes = pixelSizesByPath
            for (path, size) in loaded {
                finalSizes[path] = size
            }
            pixelSizesByPath = finalSizes
        }
    }

    private func headerAccessory(model: ScreenshotGalleryModel) -> some View {
        HStack(spacing: 8) {
            Text(model.countText)
                .font(.k9(.meta, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
            if isExpanded && !model.pairs.isEmpty {
                ScreenshotSegmentedControl(
                    options: [
                        ScreenshotSegmentOption(id: "compare", title: String(localized: "Compare"), symbolName: "rectangle.split.2x1"),
                        ScreenshotSegmentOption(id: "all", title: String(localized: "All"), symbolName: "square.grid.2x2"),
                    ],
                    selection: showsAll ? "all" : "compare",
                    height: 22
                ) { id in
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        showsAll = id == "all"
                    }
                }
            }
            Button {
                if let first = model.pairs.first {
                    open(shotIndex: first.before.index, compare: true)
                } else {
                    open(shotIndex: 0, compare: false)
                }
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.k9Icon(10.5, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .frame(width: 28, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(K9PressableStyle(pressedScale: 0.94))
            .help(String(localized: "Open in Screenshot Viewer"))
            .accessibilityLabel(String(localized: "Open in Screenshot Viewer"))
        }
    }

    private func strip(model: ScreenshotGalleryModel, draftPaths: Set<String>, cacheVersion: String) -> some View {
        let imageHeight = model.cardImageHeight
        let showsPairs = !showsAll && !model.pairs.isEmpty
        let groups = model.pairs.isEmpty || showsAll ? model.phaseGroups : model.unpairedGroups
        let hidesOnlyHeader = model.pairs.isEmpty && groups.count == 1 && groups.first?.phase == nil
        let fadeColor = colorScheme == .dark
            ? Color(red: 32 / 255, green: 32 / 255, blue: 33 / 255)
            : Color(red: 248 / 255, green: 248 / 255, blue: 250 / 255)
        return ScrollView(.horizontal, showsIndicators: true) {
            LazyHStack(alignment: .top, spacing: 22) {
                if showsPairs {
                    VStack(alignment: .leading, spacing: 8) {
                        ScreenshotGalleryGroupHeader(title: String(localized: "Before / After Compare"), count: model.pairs.count)
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(model.pairs) { pair in
                                ScreenshotGalleryPairCard(
                                    pair: pair,
                                    imageHeight: imageHeight,
                                    draftPaths: draftPaths,
                                    allowsChat: allowsChat,
                                    cacheVersion: cacheVersion,
                                    onOpen: { open(shotIndex: pair.before.index, compare: true) },
                                    onToggleDraft: { entry in toggleDraft(entry, isInDraft: draftPaths.contains(entry.shot.path)) }
                                )
                            }
                        }
                    }
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        if !hidesOnlyHeader {
                            ScreenshotGalleryGroupHeader(title: group.title, count: group.entries.count)
                        }
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(group.entries) { entry in
                                let isInDraft = draftPaths.contains(entry.shot.path)
                                ScreenshotGallerySingleCard(
                                    entry: entry,
                                    imageHeight: imageHeight,
                                    isInDraft: isInDraft,
                                    allowsChat: allowsChat,
                                    cacheVersion: cacheVersion,
                                    onOpen: { open(shotIndex: entry.index, compare: false) },
                                    onToggleDraft: { toggleDraft(entry, isInDraft: isInDraft) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentSize.width - (geometry.contentOffset.x + geometry.containerSize.width) > 4
        } action: { _, overflows in
            showsTrailingFade = overflows
        }
        .overlay(alignment: .trailing) {
            if showsTrailingFade {
                LinearGradient(colors: [fadeColor.opacity(0), fadeColor], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 56)
                    .allowsHitTesting(false)
            }
        }
    }

    private func draftFooter(entries: [ScreenshotGalleryEntry]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: "bubble.left")
                .font(.k9Icon(12, weight: .semibold))
                .foregroundStyle(K9Hue.blue.symbolColor)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    draftSummaryText(count: entries.count)
                    Text(entries.map(\.numberText).joined(separator: " · "))
                        .font(.k9(.meta, weight: .medium, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                draftSummaryText(count: entries.count)
                Text(String(entries.count))
                    .font(.k9(.caption, weight: .semibold, design: .monospaced))
            }
            Spacer(minLength: 6)
            Button(String(localized: "Clear")) {
                store.clearFollowupDraftScreenshots(taskId: task.id)
            }
            .buttonStyle(.plain)
            .font(.k9(.caption, weight: .medium))
            .foregroundStyle(K9TextColor.secondary)
            .padding(.horizontal, 6)
            .fixedSize()
            Button {
                store.requestFollowupComposer(taskId: task.id, workbenchSessionId: nil)
            } label: {
                HStack(spacing: 5) {
                    Text(String(localized: "Go to Agent Chat"))
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.k9Icon(10, weight: .bold))
                }
                .font(.k9(.caption, weight: .semibold))
                .foregroundStyle(K9Hue.blue.textColor)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(K9Hue.blue.baseColor.opacity(0.16)))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(K9PressableStyle(pressedScale: 0.96))
            .fixedSize()
            .help(String(localized: "Switch to the Agent tab and focus the input"))
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 40)
        .background(shape.fill(K9Hue.blue.baseColor.opacity(0.08)))
        .overlay(shape.strokeBorder(K9Hue.blue.baseColor.opacity(0.3), lineWidth: 0.5))
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }

    private func draftSummaryText(count: Int) -> some View {
        Text(String(localized: "\(String(count)) screenshots added to the Agent chat draft"))
            .font(.k9(.caption, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
    }

    private func toggleDraft(_ entry: ScreenshotGalleryEntry, isInDraft: Bool) {
        if isInDraft {
            store.removeScreenshotsFromFollowupDraft(paths: [entry.shot.path], taskId: task.id)
        } else {
            store.addScreenshotsToFollowupDraft([(entry.shot, entry.draftTitle)], taskId: task.id)
        }
    }

    private func open(shotIndex: Int, compare: Bool) {
        onOpenLightbox(
            ScreenshotLightboxContext(
                task: task,
                screenshots: artifacts.screenshots,
                checks: checks,
                simulatorName: simulatorName,
                initialIndex: shotIndex,
                initialCompareMode: compare,
                pairs: artifacts.screenshotPairs,
                allowsChat: allowsChat
            )
        )
    }
}

struct ScreenshotBaselineNotice: View {
    let artifacts: TaskArtifacts

    var body: some View {
        let hasBefore = artifacts.screenshots.contains { $0.phase == .before }
        let pairedAfterIds = Set(artifacts.screenshotPairs.map(\.after.id))
        let hasUnpairedAfter = artifacts.screenshots.contains { $0.phase == .after && !pairedAfterIds.contains($0.id) }
        if let reason = artifacts.baselineSkipReason {
            if !hasBefore {
                row(
                    symbolName: "info.circle",
                    tint: K9TextColor.secondary,
                    text: String(localized: "No before screenshot: \(reason)")
                )
            } else if hasUnpairedAfter {
                row(
                    symbolName: "info.circle",
                    tint: K9TextColor.secondary,
                    text: String(localized: "Some after shots have no before shot: \(reason)")
                )
            }
        } else if artifacts.missingBaseline {
            row(
                symbolName: "exclamationmark.triangle.fill",
                tint: K9Hue.amber.symbolColor,
                text: String(localized: "No before screenshot was captured to compare against")
            )
        }
    }

    private func row(symbolName: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            K9LineAlignedIcon(
                symbolName: symbolName,
                color: tint,
                iconSize: 11.5,
                boxWidth: 14,
                lineHeight: 16
            )
            Text(text)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.top, 11)
    }
}

struct ScreenshotSegmentOption: Identifiable {
    let id: String
    let title: String
    var symbolName: String? = nil
    var isEnabled: Bool = true
    var help: String? = nil
}

struct ScreenshotSegmentedControl: View {
    let options: [ScreenshotSegmentOption]
    let selection: String
    var height: CGFloat = 24
    let onSelect: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option.id == selection
                Button {
                    onSelect(option.id)
                } label: {
                    HStack(spacing: 4) {
                        if let symbolName = option.symbolName {
                            Image(systemName: symbolName)
                                .font(.system(size: height * 0.44, weight: .semibold))
                        }
                        Text(option.title)
                            .font(.k9(height >= 24 ? .caption : .meta, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.primary : K9TextColor.secondary)
                    .padding(.horizontal, height >= 24 ? 12 : 8)
                    .frame(height: height)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isSelected ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.1) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!option.isEnabled)
                .opacity(option.isEnabled ? 1 : 0.4)
                .help(option.help ?? option.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .fixedSize()
    }
}
