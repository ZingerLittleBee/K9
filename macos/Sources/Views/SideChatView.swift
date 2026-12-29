import AppKit
import SwiftUI

struct SideChatStarGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let sx = w / 24
        let sy = h / 24
        var path = Path()
        path.move(to: CGPoint(x: 12 * sx, y: 2.5 * sy))
        path.addCurve(
            to: CGPoint(x: 21.5 * sx, y: 12 * sy),
            control1: CGPoint(x: 12.6 * sx, y: 8 * sy),
            control2: CGPoint(x: 16 * sx, y: 11.4 * sy)
        )
        path.addCurve(
            to: CGPoint(x: 12 * sx, y: 21.5 * sy),
            control1: CGPoint(x: 16 * sx, y: 12.6 * sy),
            control2: CGPoint(x: 12.6 * sx, y: 16 * sy)
        )
        path.addCurve(
            to: CGPoint(x: 2.5 * sx, y: 12 * sy),
            control1: CGPoint(x: 11.4 * sx, y: 16 * sy),
            control2: CGPoint(x: 8 * sx, y: 12.6 * sy)
        )
        path.addCurve(
            to: CGPoint(x: 12 * sx, y: 2.5 * sy),
            control1: CGPoint(x: 8 * sx, y: 11.4 * sy),
            control2: CGPoint(x: 11.4 * sx, y: 8 * sy)
        )
        path.closeSubpath()
        return path
    }
}

private enum SideChatForm: Hashable {
    case pill
    case card
    case panel
}

@MainActor
private struct SideChatConversation {
    let store: K9Store

    var sessionId: String? {
        store.sideChatSessionId
    }

    var session: WorkbenchSessionSummary? {
        store.sideChatSession
    }

    var messages: [WorkbenchMessage] {
        store.sideChatMessages ?? []
    }

    var liveStream: WorkbenchLiveStream? {
        guard let session, let stream = store.workbenchStreamsBySessionId[session.id] else {
            return nil
        }
        if let awaitingId = stream.awaitingMessageId, messages.contains(where: { $0.id == awaitingId }) {
            return nil
        }
        return stream
    }

    var isSending: Bool {
        store.isSendingWorkbenchMessage && store.pendingWorkbenchTargetSessionId == sessionId
    }

    var isCompacting: Bool {
        sessionId.map { store.compactingWorkbenchSessionIds.contains($0) } ?? false
    }

    var isBusy: Bool {
        (((session?.busy ?? false) || isCompacting) && store.connectionState != .serverStopped) || isSending
    }

    var draft: WorkbenchDraft {
        store.workbenchDrafts[store.workbenchDraftKey(sessionId)] ?? WorkbenchDraft()
    }

    var hasQueuedMessage: Bool {
        sessionId.flatMap { store.queuedWorkbenchMessages[$0] } != nil
    }

    var isSettled: Bool {
        !isBusy && !hasQueuedMessage && draft.isEmpty
    }

    var userHistory: [String] {
        messages
            .filter { $0.role == "user" }
            .map { WorkbenchAttachment.split($0.text).text }
            .filter { !$0.isEmpty }
            .reversed()
    }

    var attachedContext: K9SideChatContext? {
        guard let context = store.activeSideChatContext else { return nil }
        return store.sideChatDismissedContextId == context.id ? nil : context
    }

    var status: K9SideChatAgentStatus {
        guard store.connectionState.isConnected else {
            return .offline(store.connectionState)
        }
        if isBusy {
            if let activity = session?.activity {
                if activity.phase == "tool", let name = activity.toolName {
                    return .tool(WorkbenchFormat.toolTitle(name))
                }
                if activity.phase == "compacting" {
                    return .compacting
                }
                if activity.phase == "writing" {
                    return .writing
                }
            }
            if isCompacting {
                return .compacting
            }
            if let liveStream, liveStream.phase == "writing", !liveStream.text.isEmpty {
                return .writing
            }
            return .thinking
        }
        if let last = messages.last, last.role == "error", last.code == "failed" {
            return .error(last.text)
        }
        if let watching = session?.watchedTaskIds, !watching.isEmpty {
            return .watching(watching.count)
        }
        return .idle
    }
}

@MainActor
private final class SideChatPointer {
    var isInside = false
    static var hasWarmedUp = false

    var quietUntil = Date.distantPast
    var cardHeight: CGFloat = 56
    var pillWidth: CGFloat = 0
    var preview: Task<Void, Never>?
    var mounting: Task<Void, Never>?
}

@MainActor
private final class SideChatIdleDock {
    private static let seconds: Double = 6.0

    var panelRect: CGRect = .zero
    var hasPresentedSheet = false
    var isPointerInside = false
    var isResizing = false
    private var pending: Task<Void, Never>?

    func note(_ store: K9Store, reduceMotion: Bool) {
        cancel()
        guard canDock(store) else { return }
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.seconds))
            guard !Task.isCancelled, let self, self.canDock(store) else { return }
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                store.dockSideChat()
            }
        }
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func canDock(_ store: K9Store) -> Bool {
        let conversation = SideChatConversation(store: store)
        return store.isSideChatVisible
            && conversation.isSettled
            && conversation.liveStream == nil
            && !store.isSideChatComposerFocused
            && !store.isSideChatUnread
            && !isPointerInside
            && !isResizing
            && !hasPresentedSheet
            && NSApp.modalWindow == nil
            && NSApp.keyWindow?.attachedSheet == nil
    }
}

private struct SideChatIdleWatch: View {
    let store: K9Store
    let idle: SideChatIdleDock
    let hasPresentedSheet: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fingerprint: [Bool] {
        let conversation = SideChatConversation(store: store)
        return [
            store.isSideChatVisible,
            conversation.isSettled,
            conversation.liveStream == nil,
            store.isSideChatComposerFocused,
            store.isSideChatUnread,
            hasPresentedSheet
        ]
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onChange(of: fingerprint, initial: true) {
                idle.hasPresentedSheet = hasPresentedSheet
                idle.note(store, reduceMotion: reduceMotion)
            }
    }
}

struct SideChatView: View {
    @Bindable var store: K9Store
    let windowWidth: CGFloat
    let windowHeight: CGFloat
    let sidebarOccupiedWidth: CGFloat
    let dockedLivePanelWidth: CGFloat
    let hasPresentedSheet: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isPreviewing = false
    @State private var isPanelMounted = false
    @State private var isDraggingIsland = false
    @State private var islandDragTranslation: CGSize = .zero
    @State private var islandDragStartOffset: CGFloat = 0
    @State private var islandDragTargetSide: K9SideChatDockSide?

    @State private var resizeStartSize: CGSize = .zero
    @State private var liveFloatingSize: CGSize?
    @State private var imageLightbox: K9ImageLightboxItem?
    @State private var outsideClickMonitor: Any?
    @State private var pointer = SideChatPointer()
    @State private var idle = SideChatIdleDock()

    private static let stageCoordinateSpace = "k9-sidechat-stage"
    private static let previewDelay: Double = 0.09
    private static let previewGrace: Double = 0.14
    private static let previewQuiet: Double = 0.45
    private static let previewHandover: Double = 0.3
    private static let mountDelay: Double = 0.35
    private static let unmountDelay: Double = 0.4
    private static let warmUpDelay: Double = 1.5
    private static let snapToBarOffset: CGFloat = 12
    private static let minFloatingWidth: CGFloat = 320
    private static let minFloatingHeight: CGFloat = 340
    private static let edgeInset: CGFloat = K9Layout.floatingInset
    fileprivate static var pillHeight: CGFloat { K9TextScale.shared.scaled(28) }
    static var pillStripHeight: CGFloat { pillHeight + 12 }
    private static let panelRadius = K9Radius.panel + K9Layout.panelMargin

    private var conversation: SideChatConversation {
        SideChatConversation(store: store)
    }

    private var form: SideChatForm {
        if store.isSideChatExpanded { return .panel }
        return showsCard ? .card : .pill
    }

    private var showsCard: Bool {
        isPreviewing && (isDraggingIsland || !conversation.status.isBusy)
    }

    private var isOnRight: Bool {
        store.sideChatDockSide == .right
    }

    private var corner: Alignment {
        isOnRight ? .bottomTrailing : .bottomLeading
    }

    private var stageMinX: CGFloat {
        sidebarOccupiedWidth
    }

    private var stageMaxX: CGFloat {
        max(stageMinX + 240, windowWidth - dockedLivePanelWidth)
    }

    private var stageWidth: CGFloat {
        max(240, stageMaxX - stageMinX)
    }

    private var topSafeInset: CGFloat {
        K9Surface.topChromeHeight + 12
    }

    private var isOnTaskPage: Bool {
        store.selectedTab.showsTaskList && store.activeInspectorTask != nil
    }

    private var isInActionBar: Bool {
        isOnTaskPage && store.isSideChatPillInActionBar && !isDraggingIsland
    }

    private var dockedBottomSafeInset: CGFloat {
        if store.selectedTab == .liveRex {
            return K9Layout.panelMargin + (Self.pillStripHeight - Self.pillHeight) / 2
        }
        guard isOnTaskPage else { return Self.edgeInset }
        if store.sideChatDockSide == .right {
            return K9Layout.panelMargin + (K9Layout.actionBarHeight - Self.pillHeight) / 2
        }
        let aboveBar = K9Layout.panelMargin + K9Layout.actionBarHeight + 8
        return store.inspectorTab == .agent
            ? aboveBar + 76 + K9TextScale.shared.scaled(stageWidth < 760 ? 88 : 58)
            : aboveBar
    }

    private var expandedBottomInset: CGFloat {
        isOnTaskPage ? K9Layout.panelMargin + K9Layout.actionBarHeight : Self.edgeInset
    }

    private var dockedTrailingInset: CGFloat {
        isOnTaskPage
            ? K9Layout.panelMargin + K9Layout.pageColumnInset(for: stageWidth - K9Layout.panelMargin)
            : Self.edgeInset
    }

    private var maxDockedVerticalOffset: CGFloat {
        max(0, windowHeight - topSafeInset - dockedBottomSafeInset - 54)
    }

    private var effectiveVerticalOffset: CGFloat {
        let raw: CGFloat = isDraggingIsland
            ? islandDragStartOffset - islandDragTranslation.height
            : CGFloat(store.sideChatDockVerticalOffset)
        return min(max(0, raw), maxDockedVerticalOffset)
    }

    private var maxFloatingSize: CGSize {
        CGSize(
            width: max(Self.minFloatingWidth, stageWidth - Self.edgeInset * 2),
            height: max(Self.minFloatingHeight, windowHeight - topSafeInset - Self.edgeInset - expandedBottomInset)
        )
    }

    private var clampedFloatingSize: CGSize {
        let desired = liveFloatingSize ?? CGSize(
            width: CGFloat(store.sideChatFloatingWidth),
            height: CGFloat(store.sideChatFloatingHeight)
        )
        return CGSize(
            width: min(max(Self.minFloatingWidth, desired.width), maxFloatingSize.width),
            height: min(max(Self.minFloatingHeight, desired.height), maxFloatingSize.height)
        )
    }

    private var floatingPanelRect: CGRect {
        let size = clampedFloatingSize
        let maxAllowedX = max(Self.edgeInset, stageMaxX - Self.edgeInset - size.width)
        let x: CGFloat = isOnRight ? maxAllowedX : min(stageMinX + Self.edgeInset, maxAllowedX)
        let y: CGFloat = max(topSafeInset, windowHeight - expandedBottomInset - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    var body: some View {
        let form = form
        let panelRect = floatingPanelRect
        let _ = idle.panelRect = panelRect
        ZStack(alignment: .topLeading) {
            if isDraggingIsland, let targetSide = islandDragTargetSide {
                magneticGuideRail(for: targetSide)
                    .transition(.opacity)
            }

            surface(form, panelRect: panelRect)
                .id(reduceMotion ? form : .pill)
                .transition(.opacity)

            if form == .panel || isPanelMounted {
                panel(panelRect, isOpen: form == .panel)
                    .transition(reveal(panelRect))
            }

            SideChatIdleWatch(store: store, idle: idle, hasPresentedSheet: hasPresentedSheet)
        }
        .frame(width: windowWidth, height: windowHeight, alignment: .topLeading)
        .coordinateSpace(name: Self.stageCoordinateSpace)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: form)
        .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: conversation.status.displayLabel)
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.sideChatDockSide)
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: sidebarOccupiedWidth)
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.inspectorTab)
        .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: isDraggingIsland)
        .sheet(item: $imageLightbox) { item in
            K9ImageLightboxSheet(urls: item.urls, initialIndex: item.initialIndex, title: item.title, titles: item.titles)
                .focusEffectDisabled()
        }
        .onChange(of: store.isSideChatExpanded, initial: true) { _, expanded in
            pointer.preview?.cancel()
            pointer.mounting?.cancel()
            if expanded {
                isPanelMounted = true
                isDraggingIsland = false
                islandDragTranslation = .zero
                islandDragTargetSide = nil
                endPreview(after: Self.previewHandover)
                installOutsideClickMonitor()
                store.loadWorkbenchSessionIfNeeded(store.sideChatSessionId)
            } else {
                isPreviewing = false
                if pointer.pillWidth > 0 {
                    reservePillWidth()
                }
                pointer.quietUntil = Date().addingTimeInterval(Self.previewQuiet)
                removeOutsideClickMonitor()
                idle.isPointerInside = false
                idle.isResizing = false
                liveFloatingSize = nil
                if isPanelMounted {
                    mountPanel(false, after: Self.unmountDelay)
                }
            }
        }
        .onChange(of: store.selectedTab) {
            if store.isSideChatSuppressed {
                removeOutsideClickMonitor()
                idle.cancel()
            }
        }
        .task {
            await warmUp()
        }
        .onDisappear {
            pointer.preview?.cancel()
            pointer.mounting?.cancel()
            removeOutsideClickMonitor()
            idle.cancel()
        }
    }

    private func surface(_ form: SideChatForm, panelRect: CGRect) -> some View {
        let isPanel = form == .panel
        let look = SideChatSurfaceLook(form: form, isFlat: form == .pill && isInActionBar, scheme: colorScheme)
        let shape = RoundedRectangle(
            cornerRadius: look.radius(pillHeight: Self.pillHeight, panelRadius: Self.panelRadius),
            style: form == .pill ? .circular : .continuous
        )
        let panelInset = isOnRight ? windowWidth - panelRect.maxX : panelRect.minX
        return island(form)
            .frame(width: isPanel ? panelRect.width : nil, height: isPanel ? panelRect.height : nil, alignment: corner)
            .clipShape(shape)
            .background {
                shape
                    .fill(look.fill)
                    .shadow(color: .black.opacity(look.wideShadow.opacity), radius: look.wideShadow.radius, y: look.wideShadow.offset)
                    .shadow(color: .black.opacity(look.tightShadow.opacity), radius: look.tightShadow.radius, y: look.tightShadow.offset)
            }
            .overlay {
                K9SurfaceEdge(shape: shape, color: look.edge)
            }
            .offset(x: isDraggingIsland ? islandDragTranslation.width : 0)
            .scaleEffect(isDraggingIsland ? 1.04 : 1, anchor: isOnRight ? .bottomTrailing : .bottomLeading)
            .padding(isOnRight ? .trailing : .leading, isPanel ? panelInset : dockedInset)
            .padding(.bottom, isPanel ? windowHeight - panelRect.maxY : dockedBottomSafeInset + effectiveVerticalOffset)
            .frame(width: windowWidth, height: windowHeight, alignment: corner)
    }

    private var dockedInset: CGFloat {
        isOnRight
            ? (windowWidth - stageMaxX) + dockedTrailingInset
            : stageMinX + Self.edgeInset
    }

    private var dockedRect: CGRect {
        let size = showsCard
            ? CGSize(width: SideChatIslandLayout.cardWidth, height: pointer.cardHeight)
            : CGSize(width: CGFloat(store.sideChatPillWidth), height: Self.pillHeight)
        let origin = CGPoint(
            x: isOnRight ? windowWidth - dockedInset - size.width : dockedInset,
            y: windowHeight - dockedBottomSafeInset - effectiveVerticalOffset - size.height
        )
        return CGRect(origin: origin, size: size)
    }

    private var dockedShape: SideChatRevealShape {
        SideChatRevealShape(rect: dockedRect, radius: showsCard ? K9Radius.panel : Self.pillHeight / 2)
    }

    private func reveal(_ panelRect: CGRect) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return AnyTransition(SideChatReveal(
            docked: dockedShape,
            opened: SideChatRevealShape(rect: panelRect, radius: Self.panelRadius)
        ))
        .combined(with: .opacity.animation(contentFade(isOpen: true)))
    }

    private func island(_ form: SideChatForm) -> some View {
        let isPanel = form == .panel
        let isCard = form == .card || (isPanel && showsCard)
        let status = conversation.status
        return SideChatIsland(store: store, status: status, isCard: isCard)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                if isCard {
                    pointer.cardHeight = size.height
                    return
                }
                pointer.pillWidth = size.width.rounded(.up)
                if form == .pill {
                    reservePillWidth()
                }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                pointer.isInside = inside
                schedulePreview()
            }
            .gesture(islandDragGesture)
            .help(String(localized: "Click to open Side Chat (⌘J). Drag it up, down or to the other side."))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("k9.sideChat.island")
            .accessibilityLabel(Text(String(localized: "K9 Side Chat: \(status.displayLabel)")))
            .accessibilityValue(store.isSideChatUnread ? String(localized: "Unread Reply") : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                expand()
            }
            .accessibilityHidden(isPanel)
            .allowsHitTesting(!isPanel)
            .animation(reduceMotion ? nil : .easeOut(duration: isPanel ? 0.09 : 0.16).delay(isPanel ? 0 : 0.06)) { content in
                content.opacity(isPanel ? 0 : 1)
            }
    }

    private func reservePillWidth() {
        let width = Double(pointer.pillWidth)
        let reserved = conversation.status.isBusy ? max(width, store.sideChatPillWidth) : width
        if store.sideChatPillWidth != reserved {
            store.sideChatPillWidth = reserved
        }
    }

    private func panel(_ rect: CGRect, isOpen: Bool) -> some View {
        ZStack {
            SideChatPanel(
                store: store,
                width: rect.width,
                isOpen: isOpen,
                onInteraction: noteInteraction,
                onDock: dock,
                onOpenImageLightbox: { imageLightbox = $0 }
            )
            resizeHandlesOverlay(currentSize: rect.size)
        }
        .frame(width: rect.width, height: rect.height)
        .overlay {
            K9SurfaceEdge(
                shape: RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous),
                color: K9Surface.strongBorder(colorScheme)
            )
        }
        .onHover { hovering in
            idle.isPointerInside = hovering
            noteInteraction()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("k9.sideChat.panel")
        .accessibilityHidden(!isOpen)
        .allowsHitTesting(isOpen)
        .offset(x: rect.minX, y: rect.minY)
        .clipShape(isOpen || reduceMotion ? SideChatRevealShape(rect: rect, radius: Self.panelRadius) : dockedShape)
        .animation(contentFade(isOpen: isOpen)) { view in
            view.opacity(isOpen ? 1 : 0)
        }
    }

    private func contentFade(isOpen: Bool) -> Animation {
        if reduceMotion { return .easeInOut(duration: 0.14) }
        return isOpen ? .easeOut(duration: 0.18).delay(0.03) : .easeOut(duration: 0.12)
    }

    private func schedulePreview() {
        pointer.preview?.cancel()
        guard !isDraggingIsland, !store.isSideChatExpanded, pointer.isInside != isPreviewing else { return }
        let wanted = pointer.isInside
        let delay = wanted
            ? max(Self.previewDelay, pointer.quietUntil.timeIntervalSinceNow)
            : Self.previewGrace
        pointer.preview = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, !store.isSideChatExpanded, !isDraggingIsland else { return }
            isPreviewing = wanted
            mountPanel(wanted, after: wanted ? Self.mountDelay : 0)
        }
    }

    private func endPreview(after delay: Double) {
        guard isPreviewing else { return }
        pointer.preview = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            isPreviewing = false
        }
    }

    private func mountPanel(_ wanted: Bool, after delay: Double) {
        pointer.mounting?.cancel()
        pointer.mounting = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, !store.isSideChatExpanded, !(wanted && isDraggingIsland) else { return }
            isPanelMounted = wanted
        }
    }

    private func warmUp() async {
        guard !SideChatPointer.hasWarmedUp else { return }
        try? await Task.sleep(for: .seconds(Self.warmUpDelay))
        guard !Task.isCancelled, !SideChatPointer.hasWarmedUp else { return }
        SideChatPointer.hasWarmedUp = true
        guard !store.isSideChatExpanded, !isPreviewing else { return }
        isPanelMounted = true
        mountPanel(false, after: Self.unmountDelay)
    }

    private func expand() {
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            store.expandSideChat(focusComposer: true)
        }
    }

    private func dock() {
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            store.dockSideChat()
        }
    }

    private func noteInteraction() {
        idle.note(store, reduceMotion: reduceMotion)
    }

    private var islandDragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.stageCoordinateSpace))
            .onChanged { value in
                guard !store.isSideChatExpanded else { return }
                if !isDraggingIsland {
                    pointer.preview?.cancel()
                    guard hypot(value.translation.width, value.translation.height) >= 5 else { return }
                    isPreviewing = showsCard
                    isDraggingIsland = true
                    islandDragStartOffset = CGFloat(store.sideChatDockVerticalOffset)
                }
                islandDragTranslation = value.translation
                let midpoint = stageMinX + stageWidth / 2
                islandDragTargetSide = value.location.x < midpoint ? .left : .right
            }
            .onEnded { value in
                guard !store.isSideChatExpanded else { return }
                if !isDraggingIsland {
                    expand()
                    return
                }
                let dropped = min(
                    max(0, islandDragStartOffset - value.translation.height),
                    maxDockedVerticalOffset
                )
                let midpoint = stageMinX + stageWidth / 2
                let finalSide: K9SideChatDockSide = value.location.x < midpoint ? .left : .right
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    store.sideChatDockSide = finalSide
                    store.sideChatDockVerticalOffset = dropped < Self.snapToBarOffset ? 0 : Double(dropped)
                    isDraggingIsland = false
                    islandDragTranslation = .zero
                    islandDragTargetSide = nil
                }
                if isPreviewing {
                    mountPanel(true, after: Self.mountDelay)
                }
                schedulePreview()
            }
    }

    private func magneticGuideRail(for side: K9SideChatDockSide) -> some View {
        let railX = side == .left ? stageMinX + 6 : stageMaxX - 10
        let railHeight = max(120, windowHeight - topSafeInset - 36)
        return ZStack {
            Capsule(style: .continuous)
                .fill(K9Hue.blue.symbolColor.opacity(0.85))
                .frame(width: 3.5, height: railHeight)
        }
        .position(x: railX + 2, y: topSafeInset + railHeight / 2 + 8)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func resizeHandlesOverlay(currentSize: CGSize) -> some View {
        let isRight = store.sideChatDockSide == .right
        ZStack {
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: 6)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering {
                            NSCursor.resizeUpDown.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(resizeGesture(horizontalSign: 0, verticalSign: -1, currentSize: currentSize))
                Spacer(minLength: 0)
            }

            HStack(spacing: 0) {
                if !isRight {
                    Spacer(minLength: 0)
                }
                Color.clear
                    .frame(width: 6)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        if hovering {
                            NSCursor.resizeLeftRight.push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    .gesture(resizeGesture(horizontalSign: isRight ? -1 : 1, verticalSign: 0, currentSize: currentSize))
                if isRight {
                    Spacer(minLength: 0)
                }
            }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if !isRight {
                        Spacer(minLength: 0)
                    }
                    Color.clear
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                        .gesture(resizeGesture(horizontalSign: isRight ? -1 : 1, verticalSign: -1, currentSize: currentSize))
                    if isRight {
                        Spacer(minLength: 0)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func resizeGesture(horizontalSign: CGFloat, verticalSign: CGFloat, currentSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.stageCoordinateSpace))
            .onChanged { value in
                if !idle.isResizing {
                    idle.isResizing = true
                    idle.cancel()
                    resizeStartSize = currentSize
                }
                let nextW = min(max(Self.minFloatingWidth, resizeStartSize.width + value.translation.width * horizontalSign), maxFloatingSize.width)
                let nextH = min(max(Self.minFloatingHeight, resizeStartSize.height + value.translation.height * verticalSign), maxFloatingSize.height)
                liveFloatingSize = CGSize(width: nextW.rounded(), height: nextH.rounded())
            }
            .onEnded { _ in
                if let final = liveFloatingSize {
                    store.sideChatFloatingWidth = Double(final.width)
                    store.sideChatFloatingHeight = Double(final.height)
                }
                liveFloatingSize = nil
                idle.isResizing = false
                noteInteraction()
            }
    }

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                guard store.isSideChatVisible,
                      event.clickCount == 1,
                      let window = event.window,
                      window === NSApp.keyWindow || window === NSApp.mainWindow,
                      window.attachedSheet == nil,
                      NSApp.modalWindow == nil,
                      !idle.hasPresentedSheet
                else { return }
                let contentHeight = window.contentLayoutRect.height > 0
                    ? window.contentLayoutRect.height
                    : window.frame.height
                let pt = CGPoint(
                    x: event.locationInWindow.x,
                    y: contentHeight - event.locationInWindow.y
                )
                let inside = idle.panelRect.insetBy(dx: -4, dy: -4).contains(pt)
                if inside {
                    store.isSideChatFocused = true
                    noteInteraction()
                } else {
                    store.isSideChatFocused = false
                    store.isSideChatComposerFocused = false
                    if conversation.isSettled {
                        dock()
                    }
                }
            }
            return event
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }
}

private struct SideChatSurfaceLook {
    struct Shadow {
        var opacity: Double = 0
        var radius: CGFloat = 0
        var offset: CGFloat = 0
    }

    let form: SideChatForm
    let isFlat: Bool
    let scheme: ColorScheme

    func radius(pillHeight: CGFloat, panelRadius: CGFloat) -> CGFloat {
        switch form {
        case .pill: return pillHeight / 2
        case .card: return K9Radius.panel
        case .panel: return panelRadius
        }
    }

    var fill: Color {
        switch form {
        case .pill: return K9Surface.raisedFill(scheme)
        case .card: return K9Surface.floatingFill(scheme)
        case .panel: return K9Surface.panelBackground(scheme)
        }
    }

    var edge: Color {
        switch form {
        case .pill: return K9Surface.raisedEdge(scheme)
        case .card: return K9Surface.hairlineBorder(scheme)
        case .panel: return .clear
        }
    }

    var wideShadow: Shadow {
        if form == .panel {
            return Shadow(opacity: scheme == .dark ? 0.56 : 0.18, radius: 26, offset: 12)
        }
        guard !isFlat else { return Shadow() }
        let floating = K9Elevation.floating
        return Shadow(opacity: floating.opacity(scheme), radius: floating.radius, offset: floating.offset.height)
    }

    var tightShadow: Shadow {
        form == .panel ? Shadow(opacity: scheme == .dark ? 0.30 : 0.08, radius: 6, offset: 2) : Shadow()
    }
}

private struct SideChatRevealShape: Shape {
    var rect: CGRect
    var radius: CGFloat

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(rect.animatableData, radius) }
        set {
            rect.animatableData = newValue.first
            radius = newValue.second
        }
    }

    func path(in _: CGRect) -> Path {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
    }
}

private struct SideChatReveal: Transition {
    let docked: SideChatRevealShape
    let opened: SideChatRevealShape

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.clipShape(phase.isIdentity ? opened : docked)
    }
}

private struct SideChatIslandLayout: Layout {
    static let cardWidth: CGFloat = 268
    private static let inset: CGFloat = 12
    private static let cardInset: CGFloat = 8
    private static let gap: CGFloat = 6

    let isCard: Bool
    let isBusy: Bool
    let showsUnread: Bool
    let showsShortcut: Bool
    let pillHeight: CGFloat

    private struct Parts {
        let cue, star, status, unread, shortcut, title, context: LayoutSubview

        init(_ views: Subviews) {
            cue = views[0]
            star = views[1]
            status = views[2]
            unread = views[3]
            shortcut = views[4]
            title = views[5]
            context = views[6]
        }
    }

    private struct Sizes {
        let cue, star, status, unread, shortcut, title, context: CGSize
        let rowHeight: CGFloat
        let detailHeight: CGFloat
    }

    private func sizes(_ parts: Parts) -> Sizes {
        let cue = parts.cue.sizeThatFits(.unspecified)
        let star = parts.star.sizeThatFits(.unspecified)
        let status = parts.status.sizeThatFits(.unspecified)
        let unread = parts.unread.sizeThatFits(.unspecified)
        let shortcut = parts.shortcut.sizeThatFits(.unspecified)
        let content = Self.cardWidth - Self.inset * 2
        let title = parts.title.sizeThatFits(ProposedViewSize(
            width: max(0, content - cue.width - star.width - shortcut.width - Self.gap * 3 - (showsUnread ? unread.width + Self.gap : 0)),
            height: nil
        ))
        let context = parts.context.sizeThatFits(ProposedViewSize(
            width: max(0, content - min(status.width, content / 2) - Self.gap * 2),
            height: nil
        ))
        return Sizes(
            cue: cue,
            star: star,
            status: status,
            unread: unread,
            shortcut: shortcut,
            title: title,
            context: context,
            rowHeight: max(cue.height, star.height, title.height, shortcut.height),
            detailHeight: max(context.height, status.height)
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = sizes(Parts(subviews))
        if isCard {
            return CGSize(
                width: Self.cardWidth,
                height: Self.cardInset * 2 + sizes.rowHeight + Self.gap + sizes.detailHeight
            )
        }
        var width = Self.inset * 2 + sizes.cue.width + sizes.status.width
        if isBusy {
            width += Self.gap + 2
        } else {
            width += Self.gap * 2 + sizes.star.width
            if showsUnread { width += Self.gap + sizes.unread.width }
            if showsShortcut { width += Self.gap + sizes.shortcut.width }
        }
        return CGSize(width: width, height: max(pillHeight, sizes.status.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let parts = Parts(subviews)
        let sizes = sizes(parts)
        let top = isCard ? bounds.minY + Self.cardInset + sizes.rowHeight / 2 : bounds.midY
        let detail = isCard
            ? bounds.minY + Self.cardInset + sizes.rowHeight + Self.gap + sizes.detailHeight / 2
            : bounds.midY + sizes.rowHeight / 2 + Self.gap + sizes.detailHeight / 2
        let leading = bounds.minX + Self.inset
        let trailing = bounds.maxX - Self.inset

        func put(_ view: LayoutSubview, _ size: CGSize, x: CGFloat, y: CGFloat) {
            view.place(at: CGPoint(x: x, y: y), anchor: .leading, proposal: ProposedViewSize(size))
        }

        put(parts.cue, sizes.cue, x: leading, y: top)
        let starX = leading + sizes.cue.width + Self.gap
        put(parts.star, sizes.star, x: starX, y: top)
        let textX = starX + sizes.star.width + Self.gap
        put(parts.title, sizes.title, x: textX, y: top)
        put(parts.context, sizes.context, x: leading, y: detail)
        put(parts.shortcut, sizes.shortcut, x: trailing - sizes.shortcut.width, y: top)

        if isCard {
            put(parts.status, sizes.status, x: trailing - sizes.status.width, y: detail)
            put(parts.unread, sizes.unread, x: trailing - sizes.shortcut.width - Self.gap - sizes.unread.width, y: top)
        } else {
            let statusX = isBusy ? leading + sizes.cue.width + Self.gap + 2 : textX
            put(parts.status, sizes.status, x: statusX, y: top)
            put(parts.unread, sizes.unread, x: statusX + sizes.status.width + Self.gap, y: top)
        }
    }
}

private struct SideChatIsland: View {
    let store: K9Store
    let status: K9SideChatAgentStatus
    let isCard: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsShortcut: Bool {
        isCard || status == .idle
    }

    private var isUnread: Bool {
        store.isSideChatUnread
    }

    var body: some View {
        let isBusy = status.isBusy
        let context = store.activeSideChatContext
        SideChatIslandLayout(
            isCard: isCard,
            isBusy: isBusy,
            showsUnread: isUnread,
            showsShortcut: showsShortcut,
            pillHeight: SideChatView.pillHeight
        ) {
            cue
            SideChatStarGlyph()
                .fill(K9TextColor.primary)
                .k9IconSlot(12.5, height: 12.5)
                .opacity(isBusy ? 0 : 1)
            Text(status.displayLabel)
                .font(isBusy ? .k9(.caption) : .k9(.meta, weight: .medium))
                .foregroundStyle(isCard ? status.tone.textColor : K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: isBusy ? 128 : nil, alignment: .leading)
                .fixedSize()
            Circle()
                .fill(K9Hue.blue.symbolColor)
                .k9IconSlot(6, height: 6)
                .help(String(localized: "Unread Reply"))
                .accessibilityLabel(String(localized: "Unread Reply"))
                .accessibilityHidden(!isUnread)
                .opacity(isUnread && !isBusy ? 1 : 0)
            Text(verbatim: "⌘J")
                .font(.k9(.meta, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize()
                .opacity(showsShortcut && !isBusy ? 1 : 0)
            revealed {
                Text(SideChatConversation(store: store).session?.title ?? String(localized: "New Conversation"))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            revealed {
                K9MetaTag(text: context?.label ?? "", symbolName: context?.symbolName)
            }
        }
    }

    private func revealed(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .accessibilityHidden(!isCard)
            .animation(reduceMotion ? nil : .easeOut(duration: isCard ? 0.14 : 0.06).delay(isCard ? 0.11 : 0)) { view in
                view.opacity(isCard ? 1 : 0)
            }
    }

    @ViewBuilder
    private var cue: some View {
        switch status {
        case .offline(.connecting), .offline(.disconnected):
            K9Spinner()
        case .offline, .watching, .idle, .error:
            Circle()
                .fill(status.tone.symbolColor)
                .k9IconSlot(7, height: 7)
        case .thinking:
            SideChatBreathingDot(color: status.tone.symbolColor)
        case .tool, .compacting:
            SideChatSpinnerRing(color: status.tone.symbolColor)
        case .writing:
            SideChatWaveformBars(color: status.tone.symbolColor)
        }
    }
}

private struct SideChatPanel: View {
    let store: K9Store
    let width: CGFloat
    let isOpen: Bool
    let onInteraction: () -> Void
    let onDock: () -> Void
    let onOpenImageLightbox: (K9ImageLightboxItem) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var externalDrop: WorkbenchDropBatch?
    @State private var isDropTargeted = false

    private var conversation: SideChatConversation {
        SideChatConversation(store: store)
    }

    var body: some View {
        let gutter = K9Layout.pageGutter(for: width)
        ZStack {
            SideChatEventAbsorber {
                store.isSideChatFocused = true
                onInteraction()
            }

            VStack(spacing: 0) {
                floatingHeader
                    .padding(.horizontal, gutter)
                transcript(gutter: gutter)
                if let context = store.activeSideChatContext {
                    contextBar(context)
                        .padding(.horizontal, gutter - K9Layout.raisedInset)
                        .padding(.top, 6)
                }
                composer
                    .padding(.horizontal, gutter)
                    .padding(.top, 6)
                    .padding(.bottom, K9Layout.panelMargin)
            }
            .coordinateSpace(.named(WorkbenchComposer.popupSpace))
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: K9Radius.panel + K9Layout.panelMargin, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: WorkbenchDropItem.self) { items, _ in
                guard store.connectionState.isConnected, !items.isEmpty else { return false }
                externalDrop = WorkbenchDropBatch(items: items)
                onInteraction()
                return true
            } isTargeted: { targeted in
                isDropTargeted = targeted && store.connectionState.isConnected
            }
        }
    }

    private var composer: some View {
        let context = conversation.attachedContext
        return WorkbenchComposer(
            store: store,
            sessionId: conversation.sessionId,
            isBusy: conversation.isBusy,
            history: conversation.userHistory,
            focusRequest: store.sideChatFocusRequestId,
            autoFocus: store.isSideChatFocused,
            holdsFocus: isOpen,
            compact: true,
            externalDrop: externalDrop,
            onConsumeExternalDrop: { externalDrop = nil },
            onNewConversation: {
                store.startSideChatNewConversation()
                onInteraction()
            },
            onCompact: { focus in
                guard let sessionId = conversation.sessionId else { return }
                onInteraction()
                Task { await store.compactWorkbenchSession(sessionId: sessionId, focus: focus) }
            },
            onFocusChange: { focused in
                store.isSideChatComposerFocused = focused
                if focused {
                    store.isSideChatFocused = true
                }
                onInteraction()
            },
            onUserInteraction: onInteraction,
            onEscapeWhenIdle: handleComposerEscape,
            contextPrefix: context?.promptPrefix,
            contextTaskId: context?.taskId,
            onDidSend: onInteraction
        )
    }

    private func handleComposerEscape() {
        NSApp.keyWindow?.makeFirstResponder(nil)
        if conversation.draft.isEmpty {
            onDock()
        } else {
            store.isSideChatComposerFocused = false
            store.isSideChatFocused = false
            onInteraction()
        }
        store.returnKeyboardToLiveRexTerminal()
    }

    private var floatingHeader: some View {
        HStack(alignment: .center, spacing: 6) {
            SideChatStarGlyph()
                .fill(K9TextColor.primary)
                .k9IconSlot(13, height: 13)

            SideChatSessionMenu(
                store: store,
                sessionId: conversation.sessionId,
                title: conversation.session?.title ?? String(localized: "New Conversation"),
                onInteraction: onInteraction
            )

            headerStatus

            HStack(alignment: .center, spacing: 4) {
                K9IconButton(symbolName: "square.and.pencil", label: String(localized: "New Conversation")) {
                    store.startSideChatNewConversation()
                    onInteraction()
                }
                .accessibilityIdentifier("k9.sideChat.newSessionButton")

                K9IconButton(symbolName: "arrow.right.circle", label: String(localized: "Open in Workbench")) {
                    store.openSideChatInWorkbench()
                }
                .accessibilityIdentifier("k9.sideChat.openWorkbenchButton")

                K9IconButton(
                    symbolName: store.sideChatDockSide == .right ? "arrow.down.right" : "arrow.down.left",
                    label: String(localized: "Hide Side Chat"),
                    shortcut: "⌘J"
                ) {
                    onDock()
                    store.returnKeyboardToLiveRexTerminal()
                }
                .accessibilityIdentifier("k9.sideChat.dockButton")
            }
        }
        .frame(height: K9TextScale.shared.scaled(36))
    }

    private var headerStatus: some View {
        let agentStatus = conversation.status
        return Group {
            if agentStatus.tone == .blue {
                K9Spinner()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(agentStatus.displayLabel)
            } else {
                K9StatusBadge(text: agentStatus.displayLabel, tone: agentStatus.tone, style: .subtleDot)
            }
        }
        .frame(maxWidth: 120, alignment: .trailing)
        .fixedSize(horizontal: true, vertical: false)
        .help(statusDetail(agentStatus))
    }

    private func statusDetail(_ status: K9SideChatAgentStatus) -> String {
        guard case .error(let message?) = status else { return status.displayLabel }
        return message
    }

    @ViewBuilder
    private func transcript(gutter: CGFloat) -> some View {
        if conversation.session != nil || conversation.isSending {
            WorkbenchTranscriptView(
                store: store,
                sessionId: conversation.sessionId,
                compact: true,
                suppressInlineApprovals: true,
                workingDirectory: store.terminalManager.activeSession?.viewState.workingDirectory,
                columnWidth: width,
                horizontalPadding: gutter,
                topPadding: 12,
                onOpenTask: { task in
                    store.jumpToTaskDetail(task)
                },
                onOpenInWorkbench: {
                    store.openSideChatInWorkbench()
                },
                onOpenImageLightbox: onOpenImageLightbox
            )
            .equatable()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "server.rack",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "Your conversation with K9 Agent shows up here once the K9 server is running.")
            )
        } else if !store.connectionState.isConnected || store.snapshot == nil {
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ViewThatFits(in: .vertical) {
                startScreen
                ScrollView {
                    startScreen
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var startScreen: some View {
        let prompts: [(String, String, String)] = [
            (String(localized: "How is K9 doing right now?"), "gauge.with.dots.needle.33percent", String(localized: "Check Status")),
            (String(localized: "Which tasks are stuck or failed, and why?"), "exclamationmark.triangle", String(localized: "Find Stuck Tasks")),
            (String(localized: "What is waiting on my decision?"), "tray.full", String(localized: "Show What Waits for You"))
        ]
        return VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "workbench.intro.title", defaultValue: "Ask K9 Agent"))
                .font(.k9(.headline, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .accessibilityAddTraits(.isHeader)

            Text(String(localized: "Ask about the current terminal, task, or logs without leaving this page."))
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(prompts, id: \.0) { prompt, symbol, title in
                    WorkbenchSuggestionRow(title: title, symbolName: symbol) {
                        sendQuickPrompt(prompt)
                    }
                    .disabled(store.isSendingWorkbenchMessage)
                    .help(prompt)
                }
            }
            .padding(.horizontal, -12)
            .padding(.top, 8)
        }
        .frame(maxWidth: 360, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(20)
    }

    private func sendQuickPrompt(_ prompt: String) {
        guard store.connectionState.isConnected, !store.isSendingWorkbenchMessage else { return }
        var text = prompt
        var taskIds: [String] = []
        if let ctx = conversation.attachedContext {
            text = "\(ctx.promptPrefix)\n\n\(prompt)"
            if let taskId = ctx.taskId {
                taskIds.append(taskId)
            }
        }
        let target = conversation.sessionId
        onInteraction()
        Task {
            _ = await store.sendWorkbenchMessage(WorkbenchOutgoing(text: text, taskIds: taskIds), to: target)
        }
    }

    private func chipTexts(_ context: K9SideChatContext) -> (title: String, detail: String?) {
        guard context.kind == .task,
              let task = context.taskId.flatMap({ store.task(for: $0) }),
              context.label.hasSuffix(task.title)
        else {
            return (context.label, context.detail)
        }
        return ([task.workbenchReferenceLabel, context.detail].compactMap { $0 }.joined(separator: " · "), task.title)
    }

    private func contextBar(_ context: K9SideChatContext) -> some View {
        let texts = chipTexts(context)
        return HStack(alignment: .center, spacing: 6) {
            if store.sideChatDismissedContextId == context.id {
                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        store.sideChatDismissedContextId = nil
                    }
                    onInteraction()
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Attach Context"), symbolName: "paperclip")
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
                .help(context.label)
            } else {
                K9ContextChip(
                    symbolName: context.symbolName,
                    title: texts.title,
                    detail: texts.detail,
                    removeLabel: String(localized: "Remove Context"),
                    onRemove: {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.sideChatDismissedContextId = context.id
                        }
                        onInteraction()
                    }
                )
                .help([context.label, context.detail].compactMap { $0 }.joined(separator: " · "))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("k9.sideChat.contextChip")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SideChatSessionMenu: View {
    let store: K9Store
    let sessionId: String?
    let title: String
    let onInteraction: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        Menu {
            ForEach(store.sideChatSessions.prefix(12)) { item in
                Toggle(item.title, isOn: Binding(
                    get: { item.id == sessionId },
                    set: { _ in
                        store.selectSideChatSession(item)
                        onInteraction()
                    }
                ))
            }
            if !store.sideChatSessions.isEmpty {
                Divider()
            }
            Button {
                store.startSideChatNewConversation()
                onInteraction()
            } label: {
                Label(String(localized: "New Conversation"), systemImage: "square.and.pencil")
            }
        } label: {
            HStack(alignment: .center, spacing: 4) {
                Text(title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(shape.fill(isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear))
            .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(String(localized: "Switch Conversation"))
        .accessibilityLabel(String(localized: "Switch Conversation"))
        .accessibilityValue(title)
        .accessibilityIdentifier("k9.sideChat.sessionMenu")
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

private struct SideChatBreathingDot: View {
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDimmed = false

    var body: some View {
        Circle()
            .fill(color)
            .k9IconSlot(7, height: 7)
            .scaleEffect(isDimmed ? 0.82 : 1.0)
            .opacity(isDimmed ? 0.48 : 1.0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: true)) {
                    isDimmed = true
                }
            }
    }
}

private struct SideChatSpinnerRing: View {
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var degrees: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.22), lineWidth: 1.7)
            Circle()
                .trim(from: 0, to: 0.55)
                .stroke(color, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                .rotationEffect(.degrees(degrees))
        }
        .frame(width: 11.5, height: 11.5)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                degrees = 360
            }
        }
    }
}

private struct SideChatWaveformBars: View {
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    var body: some View {
        HStack(alignment: .center, spacing: 1.8) {
            bar(from: 0.45, to: 0.9)
            bar(from: 1, to: 0.5)
            bar(from: 0.4, to: 0.8)
        }
        .frame(width: 10, height: 11)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.52).repeatForever(autoreverses: true)) {
                phase = true
            }
        }
    }

    private func bar(from low: CGFloat, to high: CGFloat) -> some View {
        Capsule(style: .continuous)
            .fill(color)
            .frame(width: 2, height: 10)
            .scaleEffect(x: 1, y: phase ? high : low)
    }
}

private struct SideChatEventAbsorber: NSViewRepresentable {
    let onInteract: () -> Void

    func makeNSView(context: Context) -> AbsorberView {
        let view = AbsorberView()
        view.onInteract = onInteract
        return view
    }

    func updateNSView(_ nsView: AbsorberView, context: Context) {
        nsView.onInteract = onInteract
    }

    final class AbsorberView: NSView {
        var onInteract: (() -> Void)?

        override var isOpaque: Bool { false }

        override func mouseDown(with event: NSEvent) {
            onInteract?()
        }

        override func rightMouseDown(with event: NSEvent) {
            onInteract?()
        }

        override func otherMouseDown(with event: NSEvent) {
            onInteract?()
        }

        override func scrollWheel(with event: NSEvent) {
            onInteract?()
        }
    }
}
