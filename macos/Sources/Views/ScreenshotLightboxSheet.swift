import AppKit
import SwiftUI

private enum ScreenshotLightboxItem: Identifiable, Equatable {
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

struct ScreenshotLightboxSheet: View {
    @Bindable var store: K9Store
    let context: ScreenshotLightboxContext
    let availableSize: CGSize

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlActiveState) private var controlActiveState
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
    private static let slotSpacing: CGFloat = 8
    private static var slotHeaderHeight: CGFloat { K9TextScale.shared.scaled(26) }
    private static var slotCaptionHeight: CGFloat { K9TextScale.shared.scaled(38) }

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

    private var isWindowKey: Bool {
        controlActiveState == .key || controlActiveState == .active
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
                        .transition(
                            reduceMotion
                                ? AnyTransition.opacity
                                : AnyTransition.move(edge: .trailing).combined(with: .opacity)
                        )
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(width: size.width, height: size.height)
        .background(K9Surface.canvasBackground(colorScheme))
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
        return HStack(spacing: 8) {
            Image(systemName: model.symbolName)
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .k9IconSlot(18)
                .accessibilityHidden(true)
            Text(verbatim: "\(context.task.displayTag) · \(isShowingCompare ? String(localized: "Before and After") : String(localized: "Screenshot Details"))")
                .font(.k9(.title, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if width >= 640 {
                K9MetaTag(text: counter)
                    .monospacedDigit()
                    .fixedSize()
            }
            Spacer(minLength: 8)
            K9SegmentedControl(
                options: [
                    K9SegmentOption(id: "single", title: String(localized: "Single")),
                    K9SegmentOption(
                        id: "compare",
                        title: String(localized: "Compare"),
                        isEnabled: currentPair != nil || customCompare != nil,
                        help: currentPair != nil ? String(localized: "Before and After") : unpairedHint
                    ),
                ],
                selection: isShowingCompare ? "compare" : "single"
            ) { id in
                setCompare(id == "compare")
            }
            if width >= 700 {
                HStack(spacing: 2) {
                    K9IconButton(symbolName: "folder", label: String(localized: "Reveal in Finder")) {
                        reveal(visibleEntries)
                    }
                    K9IconButton(symbolName: "arrow.up.forward.app", label: String(localized: "Open in Preview")) {
                        openInPreview(visibleEntries)
                    }
                }
            }
            if width >= 560 {
                zoomGroup
            }
            if canShowDetail {
                K9IconButton(
                    symbolName: "sidebar.right",
                    label: showsDetail ? String(localized: "Hide Details") : String(localized: "Show Details"),
                    shortcut: "⌥⌘I",
                    isOn: showsDetail
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        prefersDetail.toggle()
                    }
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
            K9SheetCloseButton {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var zoomGroup: some View {
        let index = Self.zoomSteps.firstIndex(of: zoom) ?? 2
        let zoomText = "\(String(Int((zoom * 100).rounded())))%"
        return HStack(spacing: 2) {
            K9IconButton(symbolName: "minus.magnifyingglass", label: String(localized: "Zoom Out"), shortcut: "⌘-") {
                setZoom(Self.zoomSteps[max(0, index - 1)])
            }
            .disabled(index == 0)
            .keyboardShortcut("-", modifiers: .command)
            K9TextButton(title: zoom == 1 ? String(localized: "Fit") : zoomText, isQuiet: true) {
                setZoom(1)
            }
            .monospacedDigit()
            .frame(minWidth: K9TextScale.shared.scaled(44))
            .keyboardShortcut("0", modifiers: .command)
            .help(Text(verbatim: "\(String(localized: "Fit to Window")) (⌘0)"))
            .accessibilityLabel(String(localized: "Fit to Window"))
            .accessibilityValue(Text(verbatim: zoomText))
            K9IconButton(symbolName: "plus.magnifyingglass", label: String(localized: "Zoom In"), shortcut: "⌘=") {
                setZoom(Self.zoomSteps[min(Self.zoomSteps.count - 1, index + 1)])
            }
            .disabled(index == Self.zoomSteps.count - 1)
            .keyboardShortcut("=", modifiers: .command)
        }
        .fixedSize()
    }

    private var rail: some View {
        VStack(spacing: 0) {
            Text(model.countText)
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .frame(minHeight: K9TextScale.shared.scaled(36))
                .overlay(alignment: .bottom) {
                    seam(horizontal: true)
                }
            let draft = Set(draftPaths)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if let header = railSectionHeader(at: index) {
                                Text(header)
                                    .font(.k9(.meta, weight: .semibold))
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .padding(.horizontal, 4)
                                    .padding(.top, 8)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ScreenshotLightboxRailRow(
                                item: item,
                                isSelected: index == selection,
                                isWindowKey: isWindowKey,
                                draftPaths: draft.intersection(item.entries.map(\.shot.path)),
                                colorScheme: colorScheme
                            ) {
                                select(index)
                            }
                            .equatable()
                            .contextMenu {
                                railMenu(item.entries)
                            }
                            .id(item.id)
                        }
                    }
                    .padding(8)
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
        .background(K9Surface.listBackground(colorScheme))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Screenshot List"))
    }

    @ViewBuilder
    private func railMenu(_ entries: [ScreenshotGalleryEntry]) -> some View {
        if context.allowsChat {
            Button(isEveryEntryInDraft(entries) ? String(localized: "Remove from Chat") : chatTitle(for: entries)) {
                toggleChat(entries)
            }
            Divider()
        }
        Button(String(localized: "Reveal in Finder")) {
            reveal(entries)
        }
        Button(String(localized: "Open in Preview")) {
            openInPreview(entries)
        }
    }

    private func reveal(_ entries: [ScreenshotGalleryEntry]) {
        NSWorkspace.shared.activateFileViewerSelecting(entries.map(\.shot.url))
    }

    private func openInPreview(_ entries: [ScreenshotGalleryEntry]) {
        for entry in entries {
            NSWorkspace.shared.open(entry.shot.url)
        }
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
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "ellipsis.bubble")
                    .font(.k9Icon(K9IconSize.standard, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .k9IconSlot(18)
                    .accessibilityHidden(true)
                Text(String(localized: "Attached Screenshots"))
                    .font(.k9(.meta, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                K9CountBadge(count: entries.count)
            }
            .frame(minHeight: K9TextScale.shared.scaled(22))

            if entries.isEmpty {
                Text(String(localized: "Screenshots you add to the conversation show up here and go out with your next message."))
                    .font(.k9(.caption))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(K9Layout.wellInset)
                    .frame(maxWidth: .infinity, minHeight: K9TextScale.shared.scaled(76), alignment: .topLeading)
                    .k9WellSurface()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(entries) { entry in
                            draftTrayThumb(entry)
                        }
                    }
                    .padding(.top, 6)
                    .padding(.trailing, 6)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: K9TextScale.shared.scaled(76), alignment: .top)
            }

            K9FlowLayout(spacing: 8, lineSpacing: 6) {
                if !entries.isEmpty {
                    K9TextButton(title: String(localized: "Clear")) {
                        store.clearFollowupDraftScreenshots(taskId: context.task.id)
                    }
                }
                Button {
                    goToAgentChat()
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Go to Agent Chat"), symbolName: "arrow.right.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(goToAgentChatHelp)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .background(K9Surface.sidebarBackground(colorScheme))
        .overlay(alignment: .top) {
            seam(horizontal: true)
        }
    }

    private var goToAgentChatHelp: String {
        context.workbenchSessionId == nil
            ? String(localized: "Close this window, switch to Agent Follow-up, and focus the input.")
            : String(localized: "Close this window and focus the chat input.")
    }

    private func draftTrayThumb(_ entry: ScreenshotGalleryEntry) -> some View {
        let width = max(24, (52 * entry.aspectRatio).rounded())
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        let isShown = visibleEntries.contains { $0.id == entry.id }
        return VStack(spacing: 4) {
            Button {
                jump(to: entry)
            } label: {
                K9AsyncThumbnailImage(url: entry.shot.url, contentMode: .fill)
                    .frame(width: width, height: 52, alignment: .top)
                    .clipShape(shape)
                    .overlay(
                        shape.strokeBorder(
                            isShown ? Color.accentColor : entry.style.ringColor(emphasized: true),
                            lineWidth: isShown ? 1 : 0.5
                        )
                    )
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .help(entry.draftTitle)
            .accessibilityLabel(entry.draftTitle)
            .accessibilityAddTraits(isShown ? .isSelected : [])
            Text(entry.numberText)
                .font(.k9(.micro))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .topTrailing) {
            K9RowHoverButton(
                symbolName: "xmark",
                help: String(localized: "Remove \(entry.numberText) from Your Message"),
                isOnImage: true
            ) {
                store.removeScreenshotsFromFollowupDraft(paths: [entry.shot.path], taskId: context.task.id)
            }
            .offset(x: 6, y: -6)
        }
    }

    private var stage: some View {
        let compact = mainWidth < 700
        return VStack(spacing: 0) {
            if !showsDetail {
                VStack(alignment: .leading, spacing: 4) {
                    Text(eyebrowText)
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                    Text(itemTitle)
                        .font(.k9(.title, weight: .semibold))
                        .foregroundStyle(K9TextColor.primary)
                        .lineSpacing(2.5)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(itemTitle)
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.bottom, 14)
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
        .padding(compact ? 14 : 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(K9Surface.sidebarBackground(colorScheme))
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
                            .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(K9Surface.subtleFill(colorScheme)))
                            .overlay(Circle().strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5))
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
        let header = Self.slotHeaderHeight + Self.slotSpacing
        let caption = showsText ? Self.slotCaptionHeight + Self.slotSpacing : 0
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
        let availableWidth = isShowingCompare ? (stageSize.width - 56) / 2 : stageSize.width
        let minimumWidth = min(K9TextScale.shared.scaled(220), max(220, availableWidth))
        return VStack(alignment: .leading, spacing: Self.slotSpacing) {
            HStack(spacing: 8) {
                K9MetaTag(text: entry.style.label, hue: entry.style.hue)
                    .fixedSize()
                shotPicker(for: slot)
                Spacer(minLength: 0)
                if context.allowsChat {
                    ScreenshotDraftChip(isInDraft: isInDraft) {
                        toggleDraft([entry])
                    }
                }
            }
            .frame(height: Self.slotHeaderHeight)
            ScreenshotFramedImage(
                url: entry.shot.url,
                metrics: metrics,
                imageSize: slot.imageSize,
                ringColor: entry.style.ringColor(emphasized: true)
            )
            .help(entry.shot.filename)
            if !showsDetail {
                stageCaption(entry.caption ?? matchingCheck(for: entry)?.name, alignment: .leading)
            }
        }
        .frame(width: max(outer.width, minimumWidth), alignment: .leading)
    }

    private func stageCaption(_ text: String?, alignment: TextAlignment) -> some View {
        Text(text ?? "")
            .font(.k9(.caption))
            .lineSpacing(3)
            .foregroundStyle(K9TextColor.secondary)
            .multilineTextAlignment(alignment)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: alignment == .leading ? .topLeading : .topTrailing)
            .frame(height: Self.slotCaptionHeight, alignment: .top)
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
                .font(.k9(.meta, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .menuStyle(.borderlessButton)
        .foregroundStyle(K9TextColor.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .help(String(localized: "Choose Another Screenshot"))
    }

    private func sliderView(before: ScreenshotGalleryEntry, after: ScreenshotGalleryEntry, imageSize: CGSize) -> some View {
        let metrics = ScreenshotFrameMetrics.stage(after.layout.frame, imageSize: imageSize)
        let outer = metrics.outerSize(for: imageSize)
        let position = sliderPosition
        let minimumWidth = min(K9TextScale.shared.scaled(320), max(320, stageSize.width))
        return VStack(alignment: .leading, spacing: Self.slotSpacing) {
            HStack(spacing: 8) {
                K9MetaTag(text: before.style.label, hue: before.style.hue)
                    .fixedSize()
                Text(before.numberText)
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize()
                Spacer(minLength: 6)
                Text(String(localized: "Drag to compare"))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
                Spacer(minLength: 6)
                Text(after.numberText)
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize()
                K9MetaTag(text: after.style.label, hue: after.style.hue)
                    .fixedSize()
            }
            .frame(height: Self.slotHeaderHeight)
            ScreenshotFrameContainer(
                metrics: metrics,
                imageSize: imageSize,
                ringColor: K9Surface.strongBorder(colorScheme)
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
                        .offset(x: imageSize.width * position - 1)
                    Image(systemName: "arrow.left.and.right")
                        .font(.k9Icon(12, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .k9RGB(0x111111)))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white))
                        .k9Elevation(.floating)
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
                HStack(alignment: .top, spacing: 20) {
                    stageCaption(before.caption, alignment: .leading)
                    stageCaption(after.caption, alignment: .trailing)
                }
            }
        }
        .frame(width: max(outer.width, minimumWidth), alignment: .leading)
    }

    private var unpairedHint: String {
        switch shownEntry?.shot.phase {
        case .after: return String(localized: "This screenshot has no before version.")
        case .before: return String(localized: "This screenshot has no after version.")
        case nil: return String(localized: "This screenshot has no pair.")
        }
    }

    private var footer: some View {
        let wide = mainWidth >= 760
        return ZStack {
            HStack(spacing: 8) {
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
        .padding(.horizontal, 20)
        .frame(minHeight: K9TextScale.shared.scaled(56))
        .background(K9Surface.canvasBackground(colorScheme))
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
            K9IconButton(
                symbolName: "chevron.left",
                label: String(localized: "Previous Screenshot"),
                shortcut: "←",
                disabledReason: String(localized: "This is the first screenshot.")
            ) {
                step(-1)
            }
            .disabled(selection <= 0 && customCompare == nil)
            .keyboardShortcut(.leftArrow, modifiers: [])
            Text(pagerText)
                .font(.k9(.caption, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .frame(minWidth: K9TextScale.shared.scaled(96))
                .fixedSize()
            K9IconButton(
                symbolName: "chevron.right",
                label: String(localized: "Next Screenshot"),
                shortcut: "→",
                disabledReason: String(localized: "This is the last screenshot.")
            ) {
                step(1)
            }
            .disabled(selection >= items.count - 1 && customCompare == nil)
            .keyboardShortcut(.rightArrow, modifiers: [])
        }
    }

    @ViewBuilder
    private func centerControls(showsHint: Bool) -> some View {
        if isShowingCompare {
            K9SegmentedControl(
                options: [
                    K9SegmentOption(
                        id: ScreenshotCompareLayout.split.rawValue,
                        title: String(localized: "Split"),
                        help: String(localized: "Show both screenshots, side by side or stacked to fit.")
                    ),
                    K9SegmentOption(
                        id: ScreenshotCompareLayout.slider.rawValue,
                        title: String(localized: "Slider"),
                        help: String(localized: "Overlay both screenshots and drag the handle to compare.")
                    ),
                ],
                selection: compareLayout.rawValue
            ) { id in
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    compareLayout = ScreenshotCompareLayout(rawValue: id) ?? .split
                }
            }
        } else if let pair = currentPair {
            HStack(spacing: 8) {
                K9SegmentedControl(
                    options: [
                        K9SegmentOption(id: ScreenshotPhase.before.rawValue, title: pair.before.style.label),
                        K9SegmentOption(id: ScreenshotPhase.after.rawValue, title: pair.after.style.label),
                    ],
                    selection: side.rawValue
                ) { id in
                    side = ScreenshotPhase(rawValue: id) ?? .after
                }
                if showsHint {
                    Text(String(localized: "Press Space to switch"))
                        .font(.k9(.meta))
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
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var footerActions: some View {
        HStack(spacing: 8) {
            if isShowingCompare && compareLayout == .split {
                K9IconButton(symbolName: "arrow.left.arrow.right", label: String(localized: "Swap Sides"), size: .large) {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        isSwapped.toggle()
                    }
                }
            }
            if context.allowsChat {
                chatButton
            }
        }
    }

    @ViewBuilder
    private var chatButton: some View {
        let entries = visibleEntries
        let isAdded = isEveryEntryInDraft(entries)
        let button = Button {
            toggleChat(entries)
        } label: {
            K9ActionButtonLabel(
                title: chatTitle(for: entries),
                symbolName: ScreenshotDraftChip.symbolName(isInDraft: isAdded),
                weight: isAdded ? .medium : .semibold
            )
        }
        .fixedSize()
        .disabled(entries.isEmpty)
        .help(ScreenshotDraftChip.tooltip(isInDraft: isAdded))
        if isAdded {
            button.buttonStyle(.bordered)
        } else {
            button.buttonStyle(.borderedProminent)
        }
    }

    private func isEveryEntryInDraft(_ entries: [ScreenshotGalleryEntry]) -> Bool {
        let paths = Set(draftPaths)
        return !entries.isEmpty && entries.allSatisfy { paths.contains($0.shot.path) }
    }

    private func chatTitle(for entries: [ScreenshotGalleryEntry]) -> String {
        let isAdded = isEveryEntryInDraft(entries)
        if entries.count < 2 {
            return isAdded ? String(localized: "In Chat") : String(localized: "Add to Chat")
        }
        if isAdded {
            return String(localized: "Both in Chat")
        }
        let paths = Set(draftPaths)
        return entries.contains { paths.contains($0.shot.path) }
            ? String(localized: "Add the Other to Chat")
            : String(localized: "Add Both to Chat")
    }

    private func toggleChat(_ entries: [ScreenshotGalleryEntry]) {
        if isEveryEntryInDraft(entries) {
            toggleDraft(entries)
        } else {
            let paths = Set(draftPaths)
            toggleDraft(entries.filter { !paths.contains($0.shot.path) })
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
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                    Text(itemTitle)
                        .font(.k9(.title, weight: .semibold))
                        .foregroundStyle(K9TextColor.primary)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(entries) { entry in
                    detailBlock(entry)
                        .opacity(shownId == nil || shownId == entry.id ? 1 : K9Layout.disabledOpacity)
                }
            }
            .textSelection(.enabled)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(K9Surface.canvasBackground(colorScheme))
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
            HStack(spacing: 8) {
                K9MetaTag(text: entry.style.label, hue: entry.style.hue)
                    .fixedSize()
                Text(entry.numberText)
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                Spacer(minLength: 0)
                if let check {
                    K9StatusBadge(text: check.displayLabel, tone: check.tone, symbolName: check.symbolName)
                        .help(check.name)
                }
            }
            Text(title)
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            if let notes {
                Text(notes)
                    .font(.k9(.caption))
                    .lineSpacing(3)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(dimensions)
                .font(.k9(.meta, design: .monospaced))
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

private struct ScreenshotLightboxRailRow: View, Equatable {
    let item: ScreenshotLightboxItem
    let isSelected: Bool
    let isWindowKey: Bool
    let draftPaths: Set<String>
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    static func == (lhs: ScreenshotLightboxRailRow, rhs: ScreenshotLightboxRailRow) -> Bool {
        lhs.item == rhs.item
            && lhs.isSelected == rhs.isSelected
            && lhs.isWindowKey == rhs.isWindowKey
            && lhs.draftPaths == rhs.draftPaths
            && lhs.colorScheme == rhs.colorScheme
    }

    private var isEmphasized: Bool {
        isSelected && isWindowKey
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let pair = item.pair {
                        ScreenshotNumberBadge(number: pair.number, isOnAccent: isEmphasized)
                    }
                    Text(item.title)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(isEmphasized ? Color.white : K9TextColor.primary)
                        .lineSpacing(1.5)
                        .lineLimit(2, reservesSpace: true)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(item.entries) { entry in
                        thumb(entry)
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                K9RowBackground(
                    kind: .content(isWindowKey: isWindowKey),
                    isSelected: isSelected,
                    isHovered: isHovered,
                    colorScheme: colorScheme
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(item.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func thumb(_ entry: ScreenshotGalleryEntry) -> some View {
        let ratio = entry.aspectRatio
        let height = floor(min(ratio < 1 ? 122 : 64, 84 / ratio))
        let width = (height * ratio).rounded()
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        return ZStack(alignment: .bottomLeading) {
            K9AsyncThumbnailImage(url: entry.shot.url, contentMode: .fill)
                .frame(width: width, height: height, alignment: .top)
                .clipShape(shape)
                .overlay(shape.strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5))
            Text(entry.style.label)
                .font(.k9(.micro, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(entry.style.tagFill))
                .padding(4)
        }
        .frame(width: width, height: height)
        .overlay(alignment: .topTrailing) {
            if draftPaths.contains(entry.shot.path) {
                Image(systemName: "checkmark")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(.white)
                    .k9IconSlot(16, height: 16)
                    .background(Circle().fill(Color.accentColor))
                    .overlay(Circle().strokeBorder(K9Surface.listBackground(colorScheme), lineWidth: 1))
                    .offset(x: 4, y: -4)
                    .help(String(localized: "Attached to your next message"))
                    .accessibilityLabel(String(localized: "Attached to your next message"))
            }
        }
    }
}
