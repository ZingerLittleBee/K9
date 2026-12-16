import AppKit
import SwiftUI

private enum ScreenshotLightboxItem: Identifiable {
    case pair(ScreenshotGalleryPair)
    case single(ScreenshotGalleryEntry, position: Int)

    var id: String {
        switch self {
        case .pair(let pair): return "pair:\(pair.id)"
        case .single(let entry, _): return "shot:\(entry.id)"
        }
    }

    var pair: ScreenshotGalleryPair? {
        if case .pair(let pair) = self {
            return pair
        }
        return nil
    }

    var entries: [ScreenshotGalleryEntry] {
        switch self {
        case .pair(let pair): return [pair.before, pair.after]
        case .single(let entry, _): return [entry]
        }
    }

    var title: String {
        switch self {
        case .pair(let pair): return pair.title
        case .single(let entry, _): return entry.title
        }
    }
}

private enum ScreenshotCompareLayout: String {
    case split
    case slider
}

private struct ScreenshotCustomCompare: Equatable {
    var left: Int
    var right: Int
}

private struct ScreenshotStageSlot: Identifiable {
    let entry: ScreenshotGalleryEntry
    let imageSize: CGSize
    let position: Int

    var id: String { "\(position):\(entry.id)" }
}

private enum ScreenshotStageArrangement {
    case single(ScreenshotStageSlot)
    case split([ScreenshotStageSlot], Axis)
    case slider(before: ScreenshotGalleryEntry, after: ScreenshotGalleryEntry, imageSize: CGSize)
}

private enum ScreenshotLightboxPalette {
    static let sheet = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x1E1E20), light: .k9RGB(0xF6F6F7)))
    static let rail = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x1A1A1B), light: .k9RGB(0xEFEFF1)))
    static let tray = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x171718), light: .k9RGB(0xE9E9EC)))
    static let stage = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x111112), light: .k9RGB(0xE2E2E5)))
    static let footer = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x19191A), light: .k9RGB(0xF1F1F3)))
    static let accent = Color(nsColor: .k9RGB(0x0A84FF))
    static let removeBadge = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x48484C), light: .k9RGB(0x8E8E93)))
}

struct ScreenshotLightboxSheet: View {
    @Bindable var store: K9Store
    let context: ScreenshotLightboxContext
    let availableSize: CGSize

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let model: ScreenshotGalleryModel
    private let items: [ScreenshotLightboxItem]

    @State private var selection: Int
    @State private var isCompare: Bool
    @State private var side: ScreenshotPhase
    @State private var customCompare: ScreenshotCustomCompare?
    @State private var isSwapped = false
    @State private var compareLayout: ScreenshotCompareLayout
    @State private var prefersDetail: Bool
    @State private var zoom: CGFloat = 1
    @State private var sliderPosition: CGFloat = 0.5
    @State private var stageSize: CGSize = .zero

    private static let zoomSteps: [CGFloat] = [0.5, 0.75, 1, 1.5, 2, 3, 4]
    private static let railWidth: CGFloat = 212
    private static let detailWidth: CGFloat = 360

    init(store: K9Store, context: ScreenshotLightboxContext, availableSize: CGSize) {
        self.store = store
        self.context = context
        self.availableSize = availableSize
        let model = ScreenshotGalleryModel(
            task: context.task,
            screenshots: context.screenshots,
            pairs: context.pairs,
            simulatorName: context.simulatorName
        )
        var items: [ScreenshotLightboxItem] = model.pairs.map { .pair($0) }
        for (position, entry) in model.unpairedEntries.enumerated() {
            items.append(.single(entry, position: position))
        }
        self.model = model
        self.items = items

        let start = min(max(context.initialIndex, 0), max(0, context.screenshots.count - 1))
        var selection = 0
        var side: ScreenshotPhase = .after
        var compare = context.initialCompareMode
        if let pairPosition = model.pairs.firstIndex(where: { $0.before.index == start || $0.after.index == start }) {
            selection = pairPosition
            side = model.pairs[pairPosition].before.index == start ? .before : .after
        } else if let itemIndex = items.firstIndex(where: { $0.entries.contains { $0.index == start } }) {
            selection = itemIndex
            compare = false
        }
        _selection = State(initialValue: selection)
        _isCompare = State(initialValue: compare && items.indices.contains(selection) && items[selection].pair != nil)
        _side = State(initialValue: side)
        _compareLayout = State(initialValue: model.prefersSlider ? .slider : .split)
        _prefersDetail = State(initialValue: model.prefersDetailPanel)
    }

    private var sheetSize: CGSize {
        CGSize(
            width: max(400, availableSize.width - 48),
            height: max(440, availableSize.height - 72)
        )
    }

    private var showsRail: Bool {
        sheetSize.width >= 760
    }

    private var canShowDetail: Bool {
        sheetSize.width >= 1040
    }

    private var showsDetail: Bool {
        canShowDetail && prefersDetail
    }

    private var mainWidth: CGFloat {
        sheetSize.width - (showsRail ? Self.railWidth : 0) - (showsDetail ? Self.detailWidth : 0)
    }

    private var currentItem: ScreenshotLightboxItem? {
        items.indices.contains(selection) ? items[selection] : nil
    }

    private var currentPair: ScreenshotGalleryPair? {
        currentItem?.pair
    }

    private var compareEntries: [ScreenshotGalleryEntry]? {
        if let customCompare,
           model.entries.indices.contains(customCompare.left),
           model.entries.indices.contains(customCompare.right) {
            let entries = [model.entries[customCompare.left], model.entries[customCompare.right]]
            return isSwapped ? entries.reversed() : entries
        }
        guard isCompare, let pair = currentPair else { return nil }
        return isSwapped ? [pair.after, pair.before] : [pair.before, pair.after]
    }

    private var isShowingCompare: Bool {
        compareEntries != nil
    }

    private var shownEntry: ScreenshotGalleryEntry? {
        switch currentItem {
        case .pair(let pair): return side == .before ? pair.before : pair.after
        case .single(let entry, _): return entry
        case nil: return nil
        }
    }

    private var visibleEntries: [ScreenshotGalleryEntry] {
        compareEntries ?? shownEntry.map { [$0] } ?? []
    }

    private var draftPaths: [String] {
        store.followupDraftScreenshotPaths(for: context.task.id)
    }

    private var taskTag: String {
        let task = context.task
        return (task.isLocal || task.isFeatureEval) ? task.displayBadgeTag : "\(task.kind.shortLabel) #\(String(task.number))"
    }

    private var eyebrowText: String {
        if customCompare != nil {
            return String(localized: "Custom Compare")
        }
        switch currentItem {
        case .pair(let pair):
            return String(localized: "Pair \(String(pair.number)) / \(String(model.pairs.count))")
        case .single(let entry, _):
            return model.pairs.isEmpty ? entry.numberText : String(localized: "Unpaired · Shot \(String(entry.index + 1))")
        case nil:
            return ""
        }
    }

    private var itemTitle: String {
        if customCompare != nil, let entries = compareEntries {
            return entries.map(\.title).joined(separator: " ↔ ")
        }
        return currentItem?.title ?? ""
    }

    var body: some View {
        let size = sheetSize
        VStack(spacing: 0) {
            toolbar
            seam(horizontal: true)
            HStack(spacing: 0) {
                if showsRail {
                    rail
                        .frame(width: Self.railWidth)
                    seam(horizontal: false)
                }
                VStack(spacing: 0) {
                    stage
                    footer
                }
                .frame(maxWidth: .infinity)
                if showsDetail {
                    seam(horizontal: false)
                    detailPanel
                        .frame(width: Self.detailWidth)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height)
        .background(ScreenshotLightboxPalette.sheet)
        .onChange(of: selection) { _, _ in
            customCompare = nil
            zoom = 1
        }
    }

    private func seam(horizontal: Bool) -> some View {
        Rectangle()
            .fill(K9Surface.columnSeam(colorScheme))
            .frame(width: horizontal ? nil : 0.5, height: horizontal ? 0.5 : nil)
    }

    private var toolbar: some View {
        let width = sheetSize.width
        let counter: String = {
            if let entries = compareEntries, entries.count == 2 {
                return String(localized: "Shot \(String(entries[0].index + 1)) ↔ Shot \(String(entries[1].index + 1))")
            }
            guard let entry = shownEntry else { return "" }
            return String(localized: "Shot \(String(entry.index + 1)) / \(String(model.entries.count))")
        }()
        return HStack(spacing: 10) {
            Image(systemName: model.symbolName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .frame(width: 18)
            Text(verbatim: "\(taskTag) · \(isShowingCompare ? String(localized: "Before / After Compare") : String(localized: "Screenshot Details"))")
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if width >= 640 {
                Text(counter)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .fixedSize()
            }
            Spacer(minLength: 8)
            ScreenshotSegmentedControl(
                options: [
                    ScreenshotSegmentOption(id: "single", title: String(localized: "Single")),
                    ScreenshotSegmentOption(
                        id: "compare",
                        title: String(localized: "Compare"),
                        isEnabled: currentPair != nil || customCompare != nil,
                        help: currentPair != nil ? String(localized: "Before / After Compare") : unpairedHint
                    ),
                ],
                selection: isShowingCompare ? "compare" : "single"
            ) { id in
                setCompare(id == "compare")
            }
            if width >= 700 {
                ScreenshotToolbarGroup {
                    ScreenshotToolbarIconButton(symbolName: "folder", help: String(localized: "Reveal in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting(visibleEntries.map(\.shot.url))
                    }
                    ScreenshotToolbarGroupDivider()
                    ScreenshotToolbarIconButton(symbolName: "arrow.up.forward.square", help: String(localized: "Open in Preview")) {
                        for entry in visibleEntries {
                            NSWorkspace.shared.open(entry.shot.url)
                        }
                    }
                }
            }
            if width >= 560 {
                zoomGroup
            }
            if canShowDetail {
                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        prefersDetail.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(showsDetail ? Color.primary : K9TextColor.secondary)
                        .frame(width: 32, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(showsDetail ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.1) : K9Surface.subtleFill(colorScheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(K9PressableStyle(pressedScale: 0.95))
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help(String(localized: "Show or Hide Details (⌥⌘I)"))
                .accessibilityLabel(String(localized: "Details"))
                .accessibilityAddTraits(showsDetail ? .isSelected : [])
            }
            K9SheetCloseButton {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .padding(.leading, 4)
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .frame(height: 52)
    }

    private var zoomGroup: some View {
        let index = Self.zoomSteps.firstIndex(of: zoom) ?? 2
        return ScreenshotToolbarGroup {
            ScreenshotToolbarIconButton(symbolName: "minus.magnifyingglass", help: String(localized: "Zoom Out (⌘-)")) {
                setZoom(Self.zoomSteps[max(0, index - 1)])
            }
            .disabled(index == 0)
            .keyboardShortcut("-", modifiers: .command)
            ScreenshotToolbarGroupDivider()
            Button {
                setZoom(1)
            } label: {
                Text(zoom == 1 ? String(localized: "Fit") : "\(String(Int((zoom * 100).rounded())))%")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .frame(width: 52, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("0", modifiers: .command)
            .help(String(localized: "Fit to Window (⌘0)"))
            .accessibilityLabel(String(localized: "Reset Zoom"))
            ScreenshotToolbarGroupDivider()
            ScreenshotToolbarIconButton(symbolName: "plus.magnifyingglass", help: String(localized: "Zoom In (⌘=)")) {
                setZoom(Self.zoomSteps[min(Self.zoomSteps.count - 1, index + 1)])
            }
            .disabled(index == Self.zoomSteps.count - 1)
            .keyboardShortcut("=", modifiers: .command)
        }
    }

    private var rail: some View {
        VStack(spacing: 0) {
            Text(model.countText)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .overlay(alignment: .bottom) {
                    seam(horizontal: true)
                }
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if let header = railSectionHeader(at: index) {
                                Text(header)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .padding(.horizontal, 4)
                                    .padding(.top, 8)
                            }
                            ScreenshotLightboxRailRow(
                                item: item,
                                isSelected: index == selection,
                                draftPaths: Set(draftPaths)
                            ) {
                                select(index)
                            }
                            .id(item.id)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: selection) { _, newValue in
                    guard items.indices.contains(newValue) else { return }
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        proxy.scrollTo(items[newValue].id, anchor: .center)
                    }
                }
                .onAppear {
                    guard items.indices.contains(selection) else { return }
                    proxy.scrollTo(items[selection].id, anchor: .center)
                }
            }
            .frame(maxHeight: .infinity)
            if context.allowsChat {
                draftTray
            }
        }
        .background(ScreenshotLightboxPalette.rail)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Screenshot List"))
    }

    private func railSectionHeader(at index: Int) -> String? {
        guard case .single(let entry, _) = items[index] else { return nil }
        let previousPhase: ScreenshotPhase??
        if index > 0, case .single(let previous, _) = items[index - 1] {
            previousPhase = .some(previous.shot.phase)
        } else {
            previousPhase = nil
        }
        if let previousPhase, previousPhase == entry.shot.phase {
            return nil
        }
        guard let group = model.unpairedGroups.first(where: { $0.phase == entry.shot.phase }) else { return nil }
        if model.pairs.isEmpty && model.unpairedGroups.count == 1 && group.phase == nil {
            return nil
        }
        return "\(group.title) \(String(group.entries.count))"
    }

    private var draftTray: some View {
        let entries = draftPaths.compactMap { model.entry(forPath: $0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(K9Hue.blue.symbolColor)
                Text(String(localized: "Chat Draft"))
                    .font(.system(size: 12, weight: .semibold))
                Text(String(entries.count))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                Spacer(minLength: 0)
                if !entries.isEmpty {
                    Button(String(localized: "Clear")) {
                        store.clearFollowupDraftScreenshots(taskId: context.task.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(K9TextColor.secondary)
                    .padding(.horizontal, 6)
                }
            }
            .frame(height: 22)

            if entries.isEmpty {
                Text(String(localized: "Click “Add to Chat” to put shots into the Agent input, then write your question there and send."))
                    .font(.system(size: 11.5))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 76, maxHeight: 76, alignment: .topLeading)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(entries) { entry in
                            draftTrayThumb(entry)
                        }
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                }
                .frame(height: 76, alignment: .top)
            }

            Button {
                goToAgentChat()
            } label: {
                HStack(spacing: 6) {
                    Text(String(localized: "Go to Agent Chat"))
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10.5, weight: .bold))
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(K9Hue.blue.textColor)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(K9Hue.blue.baseColor.opacity(0.16)))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(K9Hue.blue.baseColor.opacity(0.35), lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(K9PressableStyle(pressedScale: 0.97))
            .help(goToAgentChatHelp)
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(ScreenshotLightboxPalette.tray)
        .overlay(alignment: .top) {
            seam(horizontal: true)
        }
    }

    private var goToAgentChatHelp: String {
        context.workbenchSessionId == nil
            ? String(localized: "Close this window, switch to the Agent tab, and focus the input")
            : String(localized: "Close this window and focus the chat input")
    }

    private func draftTrayThumb(_ entry: ScreenshotGalleryEntry) -> some View {
        let width = max(24, (52 * entry.aspectRatio).rounded())
        return VStack(spacing: 4) {
            Button {
                jump(to: entry)
            } label: {
                K9AsyncThumbnailImage(url: entry.shot.url, contentMode: .fill)
                    .frame(width: width, height: 52, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(entry.style.ringColor(emphasized: true), lineWidth: 1.5)
                    )
            }
            .buttonStyle(.plain)
            .help(entry.draftTitle)
            Text(entry.numberText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
        }
        .overlay(alignment: .topTrailing) {
            Button {
                store.removeScreenshotsFromFollowupDraft(paths: [entry.shot.path], taskId: context.task.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(ScreenshotLightboxPalette.removeBadge))
                    .overlay(Circle().strokeBorder(ScreenshotLightboxPalette.tray, lineWidth: 1.5))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel(String(localized: "Remove \(entry.numberText) from the chat draft"))
        }
    }

    private var stage: some View {
        let compact = mainWidth < 700
        return VStack(spacing: 0) {
            if !showsDetail {
                VStack(alignment: .leading, spacing: 4) {
                    Text(eyebrowText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                    Text(itemTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineSpacing(2.5)
                        .lineLimit(2)
                        .help(itemTitle)
                }
                .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62, alignment: .topLeading)
            }
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    stageContent
                }
                .onGeometryChange(for: CGSize.self) { proxy in
                    proxy.size
                } action: { newSize in
                    stageSize = newSize
                }
        }
        .padding(.vertical, compact ? 16 : 28)
        .padding(.horizontal, compact ? 18 : 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ScreenshotLightboxPalette.stage)
    }

    @ViewBuilder
    private var stageContent: some View {
        if let arrangement = arrangement(in: stageSize, showsText: !showsDetail) {
            if zoom > 1 {
                ScrollView([.horizontal, .vertical]) {
                    arrangementView(arrangement)
                        .frame(minWidth: stageSize.width, minHeight: stageSize.height)
                }
            } else {
                arrangementView(arrangement)
            }
        }
    }

    @ViewBuilder
    private func arrangementView(_ arrangement: ScreenshotStageArrangement) -> some View {
        switch arrangement {
        case .single(let slot):
            slotView(slot)
        case .split(let slots, let axis):
            let layout = axis == .horizontal
                ? AnyLayout(HStackLayout(alignment: .center, spacing: 14))
                : AnyLayout(VStackLayout(alignment: .center, spacing: 10))
            layout {
                ForEach(slots) { slot in
                    if slot.position == 1 {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(K9TextColor.secondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                            .rotationEffect(.degrees(axis == .horizontal ? 0 : 90))
                            .accessibilityHidden(true)
                    }
                    slotView(slot)
                }
            }
        case .slider(let before, let after, let imageSize):
            sliderView(before: before, after: after, imageSize: imageSize)
        }
    }

    private func arrangement(in size: CGSize, showsText: Bool) -> ScreenshotStageArrangement? {
        guard size.width > 1, size.height > 1 else { return nil }
        let header: CGFloat = 36
        let caption: CGFloat = showsText ? 44 : 0
        func extraWidth(_ entry: ScreenshotGalleryEntry) -> CGFloat {
            ScreenshotFrameMetrics.stagePadding(entry.layout.frame) * 2 + 2
        }
        func extraHeight(_ entry: ScreenshotGalleryEntry) -> CGFloat {
            ScreenshotFrameMetrics.stagePadding(entry.layout.frame) * 2 + 2 + ScreenshotFrameMetrics.stageChromeHeight(entry.layout.frame)
        }
        func fit(_ entry: ScreenshotGalleryEntry, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
            let ratio = entry.aspectRatio
            let width = floor(max(24, min(maxWidth, maxHeight * ratio)))
            return CGSize(width: width * zoom, height: floor(width / ratio) * zoom)
        }
        func area(_ sizes: [CGSize]) -> CGFloat {
            sizes.map { $0.width * $0.height }.min() ?? 0
        }

        if let entries = compareEntries, entries.count == 2 {
            if compareLayout == .slider {
                let before = entries.first { $0.shot.phase == .before } ?? entries[0]
                let after = entries.first { $0.id != before.id } ?? entries[1]
                let fitted = fit(
                    after,
                    maxWidth: size.width - extraWidth(after),
                    maxHeight: size.height - header - extraHeight(after) - caption
                )
                return .slider(before: before, after: after, imageSize: fitted)
            }
            let slotWidth = (size.width - 56) / 2
            let rowSizes = entries.map { entry in
                fit(entry, maxWidth: slotWidth - extraWidth(entry), maxHeight: size.height - header - extraHeight(entry) - caption)
            }
            let slotHeight = (size.height - 48) / 2
            let columnSizes = entries.map { entry in
                fit(entry, maxWidth: size.width - extraWidth(entry), maxHeight: slotHeight - header - extraHeight(entry) - caption)
            }
            let useColumn = area(columnSizes) > area(rowSizes)
            let sizes = useColumn ? columnSizes : rowSizes
            let slots = entries.enumerated().map { offset, entry in
                ScreenshotStageSlot(entry: entry, imageSize: sizes[offset], position: offset)
            }
            return .split(slots, useColumn ? .vertical : .horizontal)
        }
        guard let entry = shownEntry else { return nil }
        let fitted = fit(
            entry,
            maxWidth: size.width - extraWidth(entry),
            maxHeight: size.height - header - extraHeight(entry) - caption
        )
        return .single(ScreenshotStageSlot(entry: entry, imageSize: fitted, position: 0))
    }

    private func slotView(_ slot: ScreenshotStageSlot) -> some View {
        let entry = slot.entry
        let metrics = ScreenshotFrameMetrics.stage(entry.layout.frame, imageSize: slot.imageSize)
        let outer = metrics.outerSize(for: slot.imageSize)
        let isInDraft = draftPaths.contains(entry.shot.path)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ScreenshotPhasePill(style: entry.style)
                shotPicker(for: slot)
                Spacer(minLength: 0)
                if context.allowsChat {
                    ScreenshotDraftChip(isInDraft: isInDraft, isLarge: true) {
                        toggleDraft([entry])
                    }
                }
            }
            .frame(height: 26)
            ScreenshotFramedImage(
                url: entry.shot.url,
                metrics: metrics,
                imageSize: slot.imageSize,
                ringColor: entry.style.ringColor(emphasized: true),
                showsShadow: true
            )
            .help(entry.shot.filename)
            if !showsDetail {
                stageCaption(entry.caption ?? matchingCheck(for: entry)?.name, alignment: .leading)
            }
        }
        .frame(width: max(outer.width, 220), alignment: .leading)
    }

    private func stageCaption(_ text: String?, alignment: TextAlignment) -> some View {
        Text(text ?? "")
            .font(.system(size: 12))
            .lineSpacing(3)
            .foregroundStyle(Color.primary.opacity(0.72))
            .multilineTextAlignment(alignment)
            .lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: alignment == .leading ? .topLeading : .topTrailing)
            .help(text ?? "")
    }

    private func shotPicker(for slot: ScreenshotStageSlot) -> some View {
        Menu {
            ForEach(model.entries) { candidate in
                Button {
                    pick(candidate, forSlot: slot.position)
                } label: {
                    Text(verbatim: "\(candidate.numberText) · \(candidate.style.label) · \(candidate.shot.filename)")
                }
            }
        } label: {
            Text(verbatim: "\(slot.entry.numberText) · \(slot.entry.shot.filename)")
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .foregroundStyle(K9TextColor.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .help(String(localized: "Pick another shot"))
    }

    private func sliderView(before: ScreenshotGalleryEntry, after: ScreenshotGalleryEntry, imageSize: CGSize) -> some View {
        let metrics = ScreenshotFrameMetrics.stage(after.layout.frame, imageSize: imageSize)
        let outer = metrics.outerSize(for: imageSize)
        let position = sliderPosition
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                ScreenshotPhasePill(style: before.style)
                Text(before.numberText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                Spacer(minLength: 6)
                Text(String(localized: "Drag the handle to compare"))
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(after.numberText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                ScreenshotPhasePill(style: after.style)
            }
            .frame(height: 26)
            ScreenshotFrameContainer(
                metrics: metrics,
                imageSize: imageSize,
                ringColor: Color.primary.opacity(0.16),
                showsShadow: true
            ) {
                ZStack(alignment: .topLeading) {
                    K9AsyncThumbnailImage(url: before.shot.url, contentMode: .fill)
                        .frame(width: imageSize.width, height: imageSize.height, alignment: .top)
                        .clipped()
                    K9AsyncThumbnailImage(url: after.shot.url, contentMode: .fill)
                        .frame(width: imageSize.width, height: imageSize.height, alignment: .top)
                        .clipped()
                        .mask(alignment: .trailing) {
                            Rectangle()
                                .frame(width: imageSize.width * (1 - position))
                        }
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2, height: imageSize.height)
                        .shadow(color: .black.opacity(0.25), radius: 1)
                        .offset(x: imageSize.width * position - 1)
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(nsColor: .k9RGB(0x111111)))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white))
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                        .offset(x: imageSize.width * position - 15, y: imageSize.height / 2 - 15)
                }
                .frame(width: imageSize.width, height: imageSize.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            sliderPosition = min(max(value.location.x / max(imageSize.width, 1), 0), 1)
                        }
                )
                .pointerStyle(.columnResize)
                .accessibilityElement()
                .accessibilityLabel(String(localized: "Drag the handle to compare"))
                .accessibilityValue(Text(verbatim: "\(String(Int((position * 100).rounded())))%"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: sliderPosition = min(1, sliderPosition + 0.05)
                    case .decrement: sliderPosition = max(0, sliderPosition - 0.05)
                    @unknown default: break
                    }
                }
            }
            if !showsDetail {
                HStack(alignment: .top, spacing: 24) {
                    stageCaption(before.caption, alignment: .leading)
                    stageCaption(after.caption, alignment: .trailing)
                }
            }
        }
        .frame(width: max(outer.width, 320), alignment: .leading)
    }

    private var unpairedHint: String {
        switch shownEntry?.shot.phase {
        case .after: return String(localized: "This shot has no before shot")
        case .before: return String(localized: "This shot has no after shot")
        case nil: return String(localized: "This shot has no pair")
        }
    }

    private var footer: some View {
        let wide = mainWidth >= 760
        return ZStack {
            HStack(spacing: 10) {
                pager
                Spacer(minLength: 8)
                if !wide {
                    centerControls(showsHint: false)
                    Spacer(minLength: 8)
                }
                footerActions
            }
            if wide {
                centerControls(showsHint: true)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(ScreenshotLightboxPalette.footer)
        .overlay(alignment: .top) {
            seam(horizontal: true)
        }
    }

    private var pagerText: String {
        if customCompare != nil {
            return String(localized: "Custom Compare")
        }
        switch currentItem {
        case .pair(let pair):
            return String(localized: "Pair \(String(pair.number)) / \(String(model.pairs.count))")
        case .single(let entry, let position):
            if model.pairs.isEmpty {
                return String(localized: "Shot \(String(entry.index + 1)) / \(String(model.entries.count))")
            }
            return String(localized: "Unpaired \(String(position + 1)) / \(String(model.unpairedEntries.count))")
        case nil:
            return ""
        }
    }

    private var pager: some View {
        HStack(spacing: 2) {
            ScreenshotPagerButton(symbolName: "chevron.left", help: String(localized: "Previous (←)")) {
                step(-1)
            }
            .disabled(selection <= 0 && customCompare == nil)
            .keyboardShortcut(.leftArrow, modifiers: [])
            .accessibilityLabel(String(localized: "Previous Screenshot"))
            Text(pagerText)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .frame(minWidth: 96)
                .fixedSize()
            ScreenshotPagerButton(symbolName: "chevron.right", help: String(localized: "Next (→)")) {
                step(1)
            }
            .disabled(selection >= items.count - 1 && customCompare == nil)
            .keyboardShortcut(.rightArrow, modifiers: [])
            .accessibilityLabel(String(localized: "Next Screenshot"))
        }
    }

    @ViewBuilder
    private func centerControls(showsHint: Bool) -> some View {
        if isShowingCompare {
            ScreenshotSegmentedControl(
                options: [
                    ScreenshotSegmentOption(
                        id: ScreenshotCompareLayout.split.rawValue,
                        title: String(localized: "Split"),
                        help: String(localized: "Show both shots, side by side or stacked to fit")
                    ),
                    ScreenshotSegmentOption(
                        id: ScreenshotCompareLayout.slider.rawValue,
                        title: String(localized: "Slider"),
                        help: String(localized: "Overlay both shots and drag the handle to compare")
                    ),
                ],
                selection: compareLayout.rawValue
            ) { id in
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    compareLayout = ScreenshotCompareLayout(rawValue: id) ?? .split
                }
            }
        } else if let pair = currentPair {
            HStack(spacing: 10) {
                ScreenshotSegmentedControl(
                    options: [
                        ScreenshotSegmentOption(id: ScreenshotPhase.before.rawValue, title: pair.before.style.label),
                        ScreenshotSegmentOption(id: ScreenshotPhase.after.rawValue, title: pair.after.style.label),
                    ],
                    selection: side.rawValue
                ) { id in
                    side = ScreenshotPhase(rawValue: id) ?? .after
                }
                if showsHint {
                    Text(String(localized: "Space to switch"))
                        .font(.system(size: 11))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .background {
                Button("") {
                    side = side == .before ? .after : .before
                }
                .keyboardShortcut(.space, modifiers: [])
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        } else if showsHint {
            Text(unpairedHint)
                .font(.system(size: 11.5))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var footerActions: some View {
        let entries = visibleEntries
        let inDraft = entries.filter { draftPaths.contains($0.shot.path) }
        let allAdded = !entries.isEmpty && inDraft.count == entries.count
        let label: String = {
            if entries.count < 2 {
                return allAdded ? String(localized: "In Chat") : String(localized: "Add to Chat")
            }
            if allAdded {
                return String(localized: "Both in Chat")
            }
            return inDraft.count == 1 ? String(localized: "Add the Other to Chat") : String(localized: "Add Both to Chat")
        }()
        return HStack(spacing: 8) {
            if isShowingCompare && compareLayout == .split {
                Button {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        isSwapped.toggle()
                    }
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 32, height: 30)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(K9Surface.subtleFill(colorScheme)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(K9PressableStyle(pressedScale: 0.95))
                .help(String(localized: "Swap"))
                .accessibilityLabel(String(localized: "Swap"))
            }
            if context.allowsChat {
                Button {
                    if allAdded {
                        store.removeScreenshotsFromFollowupDraft(paths: Set(entries.map(\.shot.path)), taskId: context.task.id)
                    } else {
                        toggleDraft(entries.filter { !draftPaths.contains($0.shot.path) })
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: allAdded ? "checkmark" : "plus.bubble")
                            .font(.system(size: 12, weight: .semibold))
                        Text(label)
                            .lineLimit(1)
                    }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(allAdded ? K9Hue.blue.textColor : Color.white)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(allAdded ? K9Hue.blue.baseColor.opacity(0.16) : ScreenshotLightboxPalette.accent)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(allAdded ? K9Hue.blue.baseColor.opacity(0.35) : Color.white.opacity(0.2), lineWidth: 0.5)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(K9PressableStyle(pressedScale: 0.97))
                .fixedSize()
                .disabled(entries.isEmpty)
                .help(allAdded ? String(localized: "In the Agent chat draft. Click to remove.") : String(localized: "Add to Agent chat"))
            }
        }
    }

    private var detailPanel: some View {
        let entries: [ScreenshotGalleryEntry] = {
            if let compare = compareEntries {
                return compare
            }
            return currentItem?.entries ?? []
        }()
        let shownId = isShowingCompare ? nil : shownEntry?.id
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(eyebrowText)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                    Text(itemTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(entries) { entry in
                    detailBlock(entry)
                        .opacity(shownId == nil || shownId == entry.id ? 1 : 0.45)
                }
            }
            .textSelection(.enabled)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ScreenshotLightboxPalette.sheet)
    }

    private func detailBlock(_ entry: ScreenshotGalleryEntry) -> some View {
        let check = matchingCheck(for: entry)
        let title = entry.caption ?? check?.name ?? entry.shot.filename
        let notes = entry.notes ?? check?.notes.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let dimensions: String = {
            guard let size = entry.layout.imageSize else { return entry.shot.filename }
            return "\(entry.shot.filename) · \(String(Int(size.width))) × \(String(Int(size.height)))"
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                ScreenshotPhasePill(style: entry.style, compact: true)
                Text(entry.numberText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                Spacer(minLength: 0)
                if let check {
                    HStack(spacing: 4) {
                        Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 10.5))
                        Text(check.passed ? String(localized: "Check Passed") : String(localized: "Check Failed"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(check.passed ? K9Hue.green.textColor : K9Hue.red.textColor)
                    .help(check.name)
                }
            }
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if let notes {
                Text(notes)
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(dimensions)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(entry.shot.path)
        }
        .padding(.top, 14)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(K9Surface.hairlineBorder(colorScheme))
                .frame(height: 0.5)
        }
    }

    private func matchingCheck(for entry: ScreenshotGalleryEntry) -> RunCheckItem? {
        context.checks.first { check in
            guard let reference = check.screenshot,
                  let index = context.screenshots.index(matchingReference: reference) else {
                return false
            }
            return index == entry.index
        }
    }

    private func setCompare(_ compare: Bool) {
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            if !compare {
                customCompare = nil
            }
            isCompare = compare
            zoom = 1
        }
    }

    private func setZoom(_ value: CGFloat) {
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            zoom = value
        }
    }

    private func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        selection = index
        customCompare = nil
    }

    private func step(_ delta: Int) {
        if customCompare != nil {
            customCompare = nil
            return
        }
        select(min(max(0, selection + delta), items.count - 1))
    }

    private func jump(to entry: ScreenshotGalleryEntry) {
        guard let index = items.firstIndex(where: { $0.entries.contains { $0.id == entry.id } }) else { return }
        select(index)
        if items[index].pair != nil, !isShowingCompare {
            side = entry.shot.phase == .before ? .before : .after
        }
    }

    private func pick(_ candidate: ScreenshotGalleryEntry, forSlot position: Int) {
        guard var entries = compareEntries, entries.indices.contains(position) else {
            jump(to: candidate)
            return
        }
        entries[position] = candidate
        guard entries[0].id != entries[1].id else { return }
        if let pairIndex = items.firstIndex(where: { item in
            guard let pair = item.pair else { return false }
            return Set([pair.before.id, pair.after.id]) == Set(entries.map(\.id))
        }) {
            select(pairIndex)
            isSwapped = entries[0].id != items[pairIndex].pair?.before.id
            return
        }
        isSwapped = false
        customCompare = ScreenshotCustomCompare(left: entries[0].index, right: entries[1].index)
    }

    private func toggleDraft(_ entries: [ScreenshotGalleryEntry]) {
        let paths = Set(draftPaths)
        let removing = entries.filter { paths.contains($0.shot.path) }
        let adding = entries.filter { !paths.contains($0.shot.path) }
        if !removing.isEmpty {
            store.removeScreenshotsFromFollowupDraft(paths: Set(removing.map(\.shot.path)), taskId: context.task.id)
        }
        if !adding.isEmpty {
            store.addScreenshotsToFollowupDraft(adding.map { ($0.shot, $0.draftTitle) }, taskId: context.task.id)
        }
    }

    private func goToAgentChat() {
        store.requestFollowupComposer(taskId: context.task.id, workbenchSessionId: context.workbenchSessionId)
        dismiss()
    }
}

private struct ScreenshotPhasePill: View {
    let style: ScreenshotPhaseStyle
    var compact: Bool = false

    var body: some View {
        Text(style.label)
            .font(.system(size: compact ? 11 : 11.5, weight: .bold))
            .foregroundStyle(style.textColor)
            .lineLimit(1)
            .padding(.horizontal, compact ? 7 : 8)
            .padding(.vertical, compact ? 2 : 3)
            .background(RoundedRectangle(cornerRadius: compact ? 5 : 6, style: .continuous).fill(style.pillFill))
            .fixedSize()
    }
}

private struct ScreenshotToolbarGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .fixedSize()
    }
}

private struct ScreenshotToolbarGroupDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 0.5, height: 16)
    }
}

private struct ScreenshotToolbarIconButton: View {
    let symbolName: String
    let help: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isHovered && isEnabled ? Color.primary : Color.primary.opacity(0.82))
                .frame(width: 30, height: 28)
                .background(isHovered && isEnabled ? Color.primary.opacity(0.06) : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct ScreenshotPagerButton: View {
    let symbolName: String
    let help: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.94))
        .opacity(isEnabled ? 1 : 0.35)
        .help(help)
    }
}

private struct ScreenshotLightboxRailRow: View {
    let item: ScreenshotLightboxItem
    let isSelected: Bool
    let draftPaths: Set<String>
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 7) {
                    if let pair = item.pair {
                        ScreenshotNumberBadge(number: pair.number, size: 16)
                    }
                    Text(item.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.7))
                        .lineSpacing(1.5)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .topLeading)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(item.entries) { entry in
                        thumb(entry)
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(isSelected ? Color.primary.opacity(0.08) : (isHovered ? Color.primary.opacity(0.04) : Color.clear)))
            .overlay(shape.strokeBorder(isSelected ? Color.primary.opacity(0.18) : Color.clear, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(item.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
    }

    private func thumb(_ entry: ScreenshotGalleryEntry) -> some View {
        let ratio = entry.aspectRatio
        let height = floor(min(ratio < 1 ? 122 : 64, 84 / ratio))
        let width = (height * ratio).rounded()
        return ZStack(alignment: .bottomLeading) {
            K9AsyncThumbnailImage(url: entry.shot.url, contentMode: .fill)
                .frame(width: width, height: height, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                )
            Text(entry.style.label)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(entry.style.tagFill))
                .padding(4)
        }
        .frame(width: width, height: height)
        .overlay(alignment: .topTrailing) {
            if draftPaths.contains(entry.shot.path) {
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(ScreenshotLightboxPalette.accent))
                    .overlay(Circle().strokeBorder(ScreenshotLightboxPalette.rail, lineWidth: 1.5))
                    .offset(x: 4, y: -4)
                    .help(String(localized: "In the chat draft"))
            }
        }
    }
}
