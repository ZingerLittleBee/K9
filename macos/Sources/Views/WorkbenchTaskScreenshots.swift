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
    var onOpenLightbox: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: String?
    @State private var pixelSizes: [String: CGSize] = [:]

    private static let pairGap: CGFloat = 14
    private static let slideGap: CGFloat = 28
    private static let labelHeight: CGFloat = 24
    private static let thumbnailHeight: CGFloat = 92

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
            Text(String(localized: "This task has no screenshots"))
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                caption(slides, index: index)
                stage(slides, index: index)
                    .padding(.vertical, 12)
                Rectangle()
                    .fill(K9Surface.columnSeam(colorScheme))
                    .frame(height: 0.5)
                filmstrip(slides, index: index)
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
        return HStack(alignment: .center, spacing: 10) {
            Text(slide.title)
                .font(.k9(.body, weight: .semibold))
                .lineLimit(2)
                .textSelection(.enabled)
                .layoutPriority(1)
            Text("\(groupTitle(isPair: slide.isPair, hasPairs: slides.contains(where: \.isPair))) \(position) / \(group.count)")
                .font(.k9(.caption))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 4)
            WorkbenchPaneIconButton(
                symbolName: "chevron.left",
                help: String(localized: "Previous screenshot"),
                isEnabled: index > 0
            ) {
                _ = step(-1, in: slides, from: index)
            }
            WorkbenchPaneIconButton(
                symbolName: "chevron.right",
                help: String(localized: "Next screenshot"),
                isEnabled: index < slides.count - 1
            ) {
                _ = step(1, in: slides, from: index)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .frame(minHeight: 30)
    }

    private func groupTitle(isPair: Bool, hasPairs: Bool) -> String {
        if isPair {
            return String(localized: "Before and after")
        }
        return hasPairs ? String(localized: "New screens") : String(localized: "Screenshots")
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
                .help(isCurrent ? String(localized: "Open large") : slide.title)
                .accessibilityLabel(slide.isPair ? "\(slide.title), \(entry.style.label)" : slide.title)
            }
        }
        .opacity(isCurrent ? 1 : 0.32)
    }

    private func image(_ entry: ScreenshotGalleryEntry, height: CGFloat) -> some View {
        let radius: CGFloat = entry.layout.frame == .browser ? 6 : max(6, height * 0.03)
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
                HStack(alignment: .top, spacing: 28) {
                    if !pairs.isEmpty {
                        filmGroup(groupTitle(isPair: true, hasPairs: true), slides: pairs, current: slides[index].id)
                    }
                    if !singles.isEmpty {
                        filmGroup(groupTitle(isPair: false, hasPairs: !pairs.isEmpty), slides: singles, current: slides[index].id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 14)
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
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize()
            HStack(spacing: 9) {
                ForEach(slides) { slide in
                    filmFrame(slide, isSelected: slide.id == current)
                        .id(slide.id)
                }
            }
        }
    }

    private func filmFrame(_ slide: WorkbenchScreenshotSlide, isSelected: Bool) -> some View {
        Button {
            select(slide)
        } label: {
            HStack(spacing: 3) {
                ForEach(slide.entries) { entry in
                    K9AsyncThumbnailImage(url: entry.shot.url, contentMode: .fill, maxPixelSize: 260, cacheVersion: task.updatedAt)
                        .frame(width: min(150, Self.thumbnailHeight * entry.aspectRatio), height: Self.thumbnailHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .padding(3)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(slide.title)
        .accessibilityLabel(slide.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
