import SwiftUI

private struct WorkbenchScreenshotSlide: Identifiable {
    let entries: [ScreenshotGalleryEntry]
    let title: String
    let isPair: Bool

    var id: String { entries.map(\.id).joined(separator: "::") }
}

struct WorkbenchTaskScreenshotsView: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    let artifacts: TaskArtifacts
    let gutter: CGFloat
    var onOpenLightbox: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: String?
    @State private var pixelSizes: [String: CGSize] = [:]

    private static let pairGap: CGFloat = 14
    private static let slideGap: CGFloat = 28
    private static var labelHeight: CGFloat { K9TextScale.shared.scaled(24) }

    private var slides: [WorkbenchScreenshotSlide] {
        let model = ScreenshotGalleryModel(
            task: task,
            screenshots: artifacts.screenshots,
            pairs: artifacts.screenshotPairs,
            simulatorName: nil,
            pixelSizesByPath: pixelSizes
        )
        let pairs = model.pairs.map { WorkbenchScreenshotSlide(entries: [$0.before, $0.after], title: $0.title, isPair: true) }
        let singles = (model.pairs.isEmpty ? model.entries : model.unpairedEntries).map { entry in
            WorkbenchScreenshotSlide(entries: [entry], title: entry.caption ?? entry.numberText, isPair: false)
        }
        return pairs + singles
    }

    var body: some View {
        let slides = self.slides
        let index = slides.firstIndex(where: { $0.id == selection }) ?? 0
        if slides.isEmpty {
            K9EmptyState(
                symbolName: "photo",
                title: String(localized: "No Screenshots"),
                message: String(localized: "Screenshots the agent takes of this task show up here.")
            )
        } else {
            VStack(spacing: 0) {
                caption(slides, index: index)
                stage(slides, index: index)
                    .padding(.vertical, 12)
                if slides.count > 1 {
                    filmstrip(slides, index: index)
                }
            }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) {
                step(-1, in: slides, from: index)
            }
            .onKeyPress(.rightArrow) {
                step(1, in: slides, from: index)
            }
            .onChange(of: slides[index].id, initial: true) {
                store.workbenchViewingItem = slides[index].title
            }
            .task(id: artifacts.screenshots.map(\.path)) {
                for shot in artifacts.screenshots where pixelSizes[shot.path] == nil {
                    if let size = await K9ImageCache.shared.loadPixelSize(for: shot.url) {
                        pixelSizes[shot.path] = size
                    }
                }
            }
        }
    }

    private func caption(_ slides: [WorkbenchScreenshotSlide], index: Int) -> some View {
        let slide = slides[index]
        let group = slides.filter { $0.isPair == slide.isPair }
        let position = (group.firstIndex(where: { $0.id == slide.id }) ?? 0) + 1
        return HStack(alignment: .center, spacing: 8) {
            Text(slide.title)
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(2)
                .textSelection(.enabled)
                .layoutPriority(1)
            Text(verbatim: "\(groupTitle(isPair: slide.isPair, hasPairs: slides.contains(where: \.isPair))) \(position) / \(group.count)")
                .font(.k9(.caption))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 4)
            if slides.count > 1 {
                stepButtons(slides, index: index)
            }
        }
        .padding(.horizontal, gutter)
        .padding(.top, 12)
    }

    private func stepButtons(_ slides: [WorkbenchScreenshotSlide], index: Int) -> some View {
        HStack(spacing: 2) {
            K9IconButton(
                symbolName: "chevron.left",
                label: String(localized: "Previous Screenshot"),
                shortcut: "←",
                size: .compact,
                disabledReason: String(localized: "This is the first screenshot.")
            ) {
                _ = step(-1, in: slides, from: index)
            }
            .disabled(index <= 0)
            K9IconButton(
                symbolName: "chevron.right",
                label: String(localized: "Next Screenshot"),
                shortcut: "→",
                size: .compact,
                disabledReason: String(localized: "This is the last screenshot.")
            ) {
                _ = step(1, in: slides, from: index)
            }
            .disabled(index >= slides.count - 1)
        }
    }

    private func groupTitle(isPair: Bool, hasPairs: Bool) -> String {
        if isPair {
            return String(localized: "Before and After")
        }
        return hasPairs ? String(localized: "New Screens") : String(localized: "Screenshots")
    }

    private func stage(_ slides: [WorkbenchScreenshotSlide], index: Int) -> some View {
        GeometryReader { geo in
            let visible = (max(0, index - 1)...min(slides.count - 1, index + 1)).map { $0 }
            let current = size(of: slides[index], in: geo.size).width
            ZStack {
                ForEach(visible, id: \.self) { position in
                    let slide = slides[position]
                    let width = size(of: slide, in: geo.size).width
                    let offset = position == index
                        ? 0
                        : (current / 2 + Self.slideGap + width / 2) * (position < index ? -1 : 1)
                    slideView(slide, isCurrent: position == index, stage: geo.size) {
                        if position == index {
                            onOpenLightbox($0.shot.path)
                        } else {
                            select(slide)
                        }
                    }
                    .offset(x: offset)
                    .id(slide.id)
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .clipped()
    }

    private func slideView(
        _ slide: WorkbenchScreenshotSlide,
        isCurrent: Bool,
        stage: CGSize,
        onSelect: @escaping (ScreenshotGalleryEntry) -> Void
    ) -> some View {
        let height = size(of: slide, in: stage).height
        return HStack(alignment: .top, spacing: Self.pairGap) {
            ForEach(slide.entries) { entry in
                Button {
                    onSelect(entry)
                } label: {
                    VStack(spacing: 6) {
                        image(entry, height: height)
                        if slide.isPair {
                            Text(entry.style.label)
                                .font(.k9(.meta, weight: .medium))
                                .foregroundStyle(K9TextColor.secondary)
                                .frame(height: Self.labelHeight - 6)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(isCurrent ? String(localized: "Open Screenshot Details") : slide.title)
                .accessibilityLabel(slide.isPair ? "\(slide.title), \(entry.style.label)" : slide.title)
            }
        }
        .opacity(isCurrent ? 1 : 0.32)
    }

    private func image(_ entry: ScreenshotGalleryEntry, height: CGFloat) -> some View {
        let radius: CGFloat = entry.layout.frame == .browser ? K9Radius.control : max(K9Radius.control, height * 0.03)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return K9AsyncThumbnailImage(url: entry.shot.url, contentMode: .fit, maxPixelSize: 1600, cacheVersion: task.updatedAt)
            .frame(width: height * entry.aspectRatio, height: height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5))
    }

    private func size(of slide: WorkbenchScreenshotSlide, in stage: CGSize) -> CGSize {
        let gaps = Self.pairGap * CGFloat(slide.entries.count - 1)
        let ratio = slide.entries.map(\.aspectRatio).reduce(0, +)
        let maxWidth = max(120, stage.width - 120 - gaps)
        let height = min(max(80, stage.height - (slide.isPair ? Self.labelHeight : 0)), maxWidth / ratio)
        return CGSize(width: height * ratio + gaps, height: height)
    }

    private func filmstrip(_ slides: [WorkbenchScreenshotSlide], index: Int) -> some View {
        let pairs = slides.filter(\.isPair)
        let singles = slides.filter { !$0.isPair }
        return ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    if !pairs.isEmpty {
                        filmGroup(groupTitle(isPair: true, hasPairs: true), slides: pairs, current: slides[index].id)
                    }
                    if !singles.isEmpty {
                        filmGroup(groupTitle(isPair: false, hasPairs: !pairs.isEmpty), slides: singles, current: slides[index].id)
                    }
                }
                .padding(.horizontal, gutter)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.never)
            .onChange(of: slides[index].id) { _, id in
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    private func filmGroup(_ title: String, slides: [WorkbenchScreenshotSlide], current: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                ForEach(slides) { slide in
                    WorkbenchFilmFrame(slide: slide, isSelected: slide.id == current, cacheVersion: task.updatedAt) {
                        select(slide)
                    }
                    .id(slide.id)
                }
            }
        }
    }

    private func select(_ slide: WorkbenchScreenshotSlide) {
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            selection = slide.id
        }
    }

    private func step(_ delta: Int, in slides: [WorkbenchScreenshotSlide], from index: Int) -> KeyPress.Result {
        let next = index + delta
        guard slides.indices.contains(next) else { return .ignored }
        select(slides[next])
        return .handled
    }
}

private struct WorkbenchFilmFrame: View {
    let slide: WorkbenchScreenshotSlide
    let isSelected: Bool
    let cacheVersion: String
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private static let height: CGFloat = 92

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
        Button(action: onSelect) {
            HStack(spacing: 4) {
                ForEach(slide.entries) { entry in
                    K9AsyncThumbnailImage(url: entry.shot.url, contentMode: .fill, maxPixelSize: 260, cacheVersion: cacheVersion)
                        .frame(width: min(150, Self.height * entry.aspectRatio), height: Self.height)
                        .clipShape(RoundedRectangle(cornerRadius: K9Radius.mark, style: .continuous))
                }
            }
            .padding(4)
            .background(shape.fill(isHovered && !isSelected ? K9Surface.hoverFill(colorScheme) : Color.clear))
            .overlay(shape.strokeBorder(isSelected ? K9TextColor.primary : Color.clear, lineWidth: 1.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(slide.title)
        .accessibilityLabel(slide.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
