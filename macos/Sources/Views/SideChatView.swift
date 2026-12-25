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

private enum SideChatPalette {
    static let tealSymbol = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x2DD4BF), light: .k9RGB(0x0D9488)))
    static let tealText = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x74EFE0), light: .k9RGB(0x0F766E)))
    static let tealSoft = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x2DD4BF), light: .k9RGB(0x0D9488))).opacity(0.15)
    static let tealBorder = Color(nsColor: .k9Dynamic(dark: .k9RGB(0x2DD4BF), light: .k9RGB(0x0D9488))).opacity(0.36)

    static func islandTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 34 / 255, green: 37 / 255, blue: 45 / 255).opacity(0.70)
            : Color.white.opacity(0.78)
    }

    static func islandHoverTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 30 / 255, green: 32 / 255, blue: 39 / 255).opacity(0.86)
            : Color(red: 252 / 255, green: 253 / 255, blue: 255 / 255).opacity(0.92)
    }

    static func floatingTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 29 / 255, green: 30 / 255, blue: 34 / 255).opacity(0.88)
            : Color(red: 252 / 255, green: 252 / 255, blue: 254 / 255).opacity(0.92)
    }

    static func glassBorder(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.16)
            : Color.black.opacity(0.11)
    }

    static func specularTop(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.28)
            : Color.white.opacity(0.96)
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

    @State private var isHoveringIsland = false
    @State private var isDraggingIsland = false
    @State private var islandDragTranslation: CGSize = .zero
    @State private var islandDragStartOffset: CGFloat = 0
    @State private var islandDragTargetSide: K9SideChatDockSide?

    @State private var isHoveringPanel = false
    @State private var isResizingPanel = false
    @State private var resizeStartSize: CGSize = .zero
    @State private var liveFloatingSize: CGSize?
    @State private var externalDrop: WorkbenchDropBatch?
    @State private var isPanelDropTargeted = false
    @State private var imageLightbox: K9ImageLightboxItem?
    @State private var idleDockTask: Task<Void, Never>?
    @State private var outsideClickMonitor: Any?
    @State private var interactionNonce: Int = 0
    @State private var sheenAngle: Double = 0

    private static let stageCoordinateSpace = "k9-sidechat-stage"
    private static let idleAutoDockSeconds: Double = 6.0
    private static let defaultFloatingWidth: CGFloat = 380
    private static let defaultFloatingHeight: CGFloat = 520
    private static let minFloatingWidth: CGFloat = 320
    private static let minFloatingHeight: CGFloat = 340
    private static let edgeInset: CGFloat = 12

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

    private var dockedBottomSafeInset: CGFloat {
        if store.selectedTab.showsTaskList && store.activeInspectorTask != nil {
            return 64
        }
        return Self.edgeInset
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

    private var clampedFloatingSize: CGSize {
        let desired = liveFloatingSize ?? CGSize(
            width: CGFloat(store.sideChatFloatingWidth),
            height: CGFloat(store.sideChatFloatingHeight)
        )
        let maxW = max(Self.minFloatingWidth, stageWidth - Self.edgeInset * 2)
        let maxH = max(Self.minFloatingHeight, windowHeight - topSafeInset - Self.edgeInset * 2)
        return CGSize(
            width: min(max(Self.minFloatingWidth, desired.width), maxW),
            height: min(max(Self.minFloatingHeight, desired.height), maxH)
        )
    }

    private var floatingPanelRect: CGRect {
        let size = clampedFloatingSize
        let maxAllowedX = max(Self.edgeInset, stageMaxX - Self.edgeInset - size.width)
        let x: CGFloat = store.sideChatDockSide == .left
            ? min(stageMinX + Self.edgeInset, maxAllowedX)
            : max(Self.edgeInset, stageMaxX - Self.edgeInset - size.width)
        let y: CGFloat = max(topSafeInset, windowHeight - Self.edgeInset - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    private var session: WorkbenchSessionSummary? {
        store.sideChatSession
    }

    private var sessionId: String? {
        store.sideChatSessionId
    }

    private var messages: [WorkbenchMessage] {
        store.sideChatMessages ?? []
    }

    private var liveStream: WorkbenchLiveStream? {
        guard let session, let stream = store.workbenchStreamsBySessionId[session.id] else {
            return nil
        }
        if let awaitingId = stream.awaitingMessageId, messages.contains(where: { $0.id == awaitingId }) {
            return nil
        }
        return stream
    }

    private var isSendingForActiveSession: Bool {
        store.isSendingWorkbenchMessage && store.pendingWorkbenchTargetSessionId == sessionId
    }

    private var isBusy: Bool {
        (session?.busy ?? false) || isSendingForActiveSession
    }

    private var currentDraft: WorkbenchDraft {
        store.workbenchDrafts[store.workbenchDraftKey(sessionId)] ?? WorkbenchDraft()
    }

    private var hasQueuedMessage: Bool {
        sessionId.flatMap { store.queuedWorkbenchMessages[$0] } != nil
    }

    private var userHistory: [String] {
        messages
            .filter { $0.role == "user" }
            .map { WorkbenchAttachment.split($0.text).text }
            .filter { !$0.isEmpty }
            .reversed()
    }

    private var agentStatus: K9SideChatAgentStatus {
        if isBusy {
            if let activity = session?.activity {
                if activity.phase == "tool", let name = activity.toolName {
                    return .tool(WorkbenchFormat.toolTitle(name))
                }
                if activity.phase == "writing" {
                    return .writing
                }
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

    private var activeContext: K9SideChatContext? {
        store.activeSideChatContext
    }

    private var attachedContext: K9SideChatContext? {
        guard let activeContext else { return nil }
        return store.sideChatDismissedContextId == activeContext.id ? nil : activeContext
    }

    private var idleAutoDockFingerprint: String {
        [
            store.isSideChatVisible ? "1" : "0",
            isBusy ? "1" : "0",
            liveStream == nil ? "0" : "1",
            hasQueuedMessage ? "1" : "0",
            store.isSideChatComposerFocused ? "1" : "0",
            currentDraft.isEmpty ? "1" : "0",
            isHoveringPanel ? "1" : "0",
            isResizingPanel ? "1" : "0",
            hasPresentedSheet ? "1" : "0",
            store.isSideChatUnread ? "1" : "0",
            String(interactionNonce)
        ].joined(separator: "|")
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isDraggingIsland, let targetSide = islandDragTargetSide {
                magneticGuideRail(for: targetSide)
                    .transition(.opacity)
            }

            if store.isSideChatExpanded {
                floatingPanelContainer
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .scale(scale: 0.94, anchor: store.sideChatDockSide == .right ? .bottomTrailing : .bottomLeading)
                                .combined(with: .opacity)
                    )
            } else {
                dockedIslandContainer
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .scale(scale: 0.92, anchor: store.sideChatDockSide == .right ? .bottomTrailing : .bottomLeading)
                                .combined(with: .opacity)
                    )
            }
        }
        .frame(width: windowWidth, height: windowHeight, alignment: .topLeading)
        .coordinateSpace(name: Self.stageCoordinateSpace)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.isSideChatExpanded)
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.sideChatDockSide)
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: sidebarOccupiedWidth)
        .animation(K9Motion.hoverEase, value: isDraggingIsland)
        .sheet(item: $imageLightbox) { item in
            K9ImageLightboxSheet(urls: item.urls, initialIndex: item.initialIndex, title: item.title, titles: item.titles)
                .focusEffectDisabled()
        }
        .onChange(of: store.isSideChatExpanded, initial: true) { _, expanded in
            if expanded {
                isHoveringIsland = false
                installOutsideClickMonitor()
                if let activeId = sessionId {
                    store.loadWorkbenchSessionIfNeeded(activeId)
                }
            } else {
                removeOutsideClickMonitor()
                isHoveringPanel = false
                isResizingPanel = false
                liveFloatingSize = nil
            }
            rescheduleIdleAutoDock()
        }
        .onChange(of: idleAutoDockFingerprint) {
            rescheduleIdleAutoDock()
        }
        .onChange(of: store.selectedTab) {
            if store.isSideChatSuppressed {
                removeOutsideClickMonitor()
                idleDockTask?.cancel()
                idleDockTask = nil
            }
        }
        .onDisappear {
            removeOutsideClickMonitor()
            idleDockTask?.cancel()
            idleDockTask = nil
        }
    }

    private var dockedIslandContainer: some View {
        let baseBottom = dockedBottomSafeInset + effectiveVerticalOffset
        let isLeft = store.sideChatDockSide == .left
        let dragX = isDraggingIsland ? islandDragTranslation.width : 0
        let horizontalLeading = isLeft ? stageMinX + Self.edgeInset : 0
        let horizontalTrailing = isLeft ? 0 : (windowWidth - stageMaxX) + Self.edgeInset

        return VStack {
            Spacer(minLength: 0)
            HStack {
                if !isLeft {
                    Spacer(minLength: 0)
                }
                dockedIslandView
                    .offset(x: dragX, y: 0)
                    .scaleEffect(isDraggingIsland ? 1.04 : 1.0)
                    .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: isDraggingIsland)
                    .gesture(islandDragGesture)
                if isLeft {
                    Spacer(minLength: 0)
                }
            }
            .padding(.leading, horizontalLeading)
            .padding(.trailing, horizontalTrailing)
            .padding(.bottom, baseBottom)
        }
        .frame(width: windowWidth, height: windowHeight)
    }

    private var islandDragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.stageCoordinateSpace))
            .onChanged { value in
                let distance = hypot(value.translation.width, value.translation.height)
                if !isDraggingIsland && distance >= 5 {
                    isDraggingIsland = true
                    isHoveringIsland = false
                    islandDragStartOffset = CGFloat(store.sideChatDockVerticalOffset)
                }
                guard isDraggingIsland else { return }
                islandDragTranslation = value.translation
                let midpoint = stageMinX + stageWidth / 2
                islandDragTargetSide = value.location.x < midpoint ? .left : .right
            }
            .onEnded { value in
                if !isDraggingIsland {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        store.expandSideChat(focusComposer: true)
                    }
                    return
                }
                let finalOffset = min(
                    max(0, islandDragStartOffset - value.translation.height),
                    maxDockedVerticalOffset
                )
                let midpoint = stageMinX + stageWidth / 2
                let finalSide: K9SideChatDockSide = value.location.x < midpoint ? .left : .right
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    store.sideChatDockSide = finalSide
                    store.sideChatDockVerticalOffset = Double(finalOffset)
                    isDraggingIsland = false
                    islandDragTranslation = .zero
                    islandDragTargetSide = nil
                }
            }
    }

    private func magneticGuideRail(for side: K9SideChatDockSide) -> some View {
        let railX = side == .left ? stageMinX + 6 : stageMaxX - 10
        let railHeight = max(120, windowHeight - topSafeInset - 36)
        return ZStack {
            Capsule(style: .continuous)
                .fill(K9Hue.blue.symbolColor.opacity(0.24))
                .frame(width: 12, height: railHeight)
                .blur(radius: 6)
            Capsule(style: .continuous)
                .fill(K9Hue.blue.symbolColor.opacity(0.85))
                .frame(width: 3.5, height: railHeight)
        }
        .position(x: railX + 2, y: topSafeInset + railHeight / 2 + 8)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var dockedIslandView: some View {
        let showsHoverBloom = isHoveringIsland && !isDraggingIsland && !agentStatus.isBusy
        Group {
            if showsHoverBloom {
                islandHoverBloom
            } else if agentStatus.isBusy {
                islandBusyPill
            } else {
                islandCompactPill
            }
        }
        .onHover { hovering in
            if !isDraggingIsland {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    isHoveringIsland = hovering
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("k9.sideChat.island")
        .accessibilityLabel(Text(islandAccessibilityLabel))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                store.expandSideChat(focusComposer: true)
            }
        }
        .help(String(localized: "Click to open Side Chat (⌘J) · Drag to reposition or dock left/right"))
    }

    private var islandAccessibilityLabel: String {
        switch agentStatus {
        case .idle:
            return String(localized: "K9 Side Chat: Ready")
        case .thinking:
            return String(localized: "K9 Side Chat: Thinking")
        case .tool(let name):
            return String(localized: "K9 Side Chat: \(name)")
        case .writing:
            return String(localized: "K9 Side Chat: Replying")
        case .watching(let count):
            return String(localized: "K9 Side Chat: Watching \(count)")
        case .error:
            return String(localized: "K9 Side Chat: Error")
        }
    }

    private var islandCompactPill: some View {
        HStack(alignment: .center, spacing: 7) {
            statusCueView(for: agentStatus, compact: true)
            SideChatStarGlyph()
                .fill(Color.primary.opacity(0.92))
                .frame(width: 12.5, height: 12.5)
            Text(statusShortLabel(for: agentStatus))
                .font(.k9(.meta, weight: .medium))
                .foregroundStyle(statusLabelColor(for: agentStatus))
                .lineLimit(1)
            if store.isSideChatUnread {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6.5, height: 6.5)
                    .accessibilityLabel(String(localized: "Unread reply"))
            }
            if case .idle = agentStatus {
                kbdChip("⌘J")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 9)
        .frame(height: 32)
        .background(
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                Capsule(style: .continuous)
                    .fill(SideChatPalette.islandTint(colorScheme))
            }
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(SideChatPalette.glassBorder(colorScheme), lineWidth: 0.75)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [SideChatPalette.specularTop(colorScheme), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    ),
                    lineWidth: 0.75
                )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? (isDraggingIsland ? 0.56 : 0.44) : (isDraggingIsland ? 0.22 : 0.14)),
            radius: isDraggingIsland ? 20 : 12,
            y: isDraggingIsland ? 10 : 5
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.26 : 0.06),
            radius: 3,
            y: 1
        )
        .contentShape(Capsule(style: .continuous))
    }

    private var islandBusyPill: some View {
        let accent = statusAccentColor(for: agentStatus)
        return ZStack {
            Capsule(style: .continuous)
                .fill(
                    AngularGradient(
                        gradient: Gradient(stops: [
                            .init(color: accent.opacity(0.28), location: 0.0),
                            .init(color: accent.opacity(0.28), location: 0.55),
                            .init(color: accent, location: 0.78),
                            .init(color: Color.white.opacity(colorScheme == .dark ? 0.85 : 0.95), location: 0.90),
                            .init(color: accent.opacity(0.28), location: 1.0)
                        ]),
                        center: .center,
                        angle: .degrees(sheenAngle)
                    )
                )
            HStack(alignment: .center, spacing: 7) {
                statusCueView(for: agentStatus, compact: true)
                SideChatStarGlyph()
                    .fill(Color.primary.opacity(0.92))
                    .frame(width: 12.5, height: 12.5)
                Text(statusShortLabel(for: agentStatus))
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 168, alignment: .leading)
            }
            .padding(.leading, 10)
            .padding(.trailing, 11)
            .frame(height: 30)
            .background(
                ZStack {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                    Capsule(style: .continuous)
                        .fill(SideChatPalette.islandHoverTint(colorScheme))
                }
            )
            .padding(1.5)
        }
        .fixedSize(horizontal: true, vertical: true)
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.50 : 0.16),
            radius: 16,
            y: 6
        )
        .contentShape(Capsule(style: .continuous))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 2.6).repeatForever(autoreverses: false)) {
                sheenAngle = 360
            }
        }
        .onDisappear {
            sheenAngle = 0
        }
    }

    private var islandHoverBloom: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 7) {
                statusCueView(for: agentStatus, compact: true)
                SideChatStarGlyph()
                    .fill(Color.primary.opacity(0.92))
                    .frame(width: 12.5, height: 12.5)
                Text(session?.title ?? String(localized: "New Conversation"))
                    .font(.k9(.meta, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if store.isSideChatUnread {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6.5, height: 6.5)
                }
                kbdChip("⌘J")
            }
            HStack(alignment: .center, spacing: 8) {
                if let ctx = activeContext {
                    HStack(spacing: 4) {
                        Image(systemName: ctx.symbolName)
                            .font(.k9Icon(9.5, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                        Text(ctx.label)
                            .font(.k9(.micro, weight: .medium))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                    )
                }
                Spacer(minLength: 4)
                Text(statusHoverSubtitle(for: agentStatus))
                    .font(.k9(.micro, weight: .medium))
                    .foregroundStyle(statusTextColor(for: agentStatus))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(minWidth: 224, maxWidth: 268, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(SideChatPalette.islandHoverTint(colorScheme))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.75)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [SideChatPalette.specularTop(colorScheme), Color.clear],
                        startPoint: .top,
                        endPoint: .center
                    ),
                    lineWidth: 0.75
                )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.56 : 0.18),
            radius: 18,
            y: 8
        )
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private var floatingPanelContainer: some View {
        let rect = floatingPanelRect
        return floatingPanelCard(width: rect.width, height: rect.height)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }

    private func floatingPanelCard(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            SideChatEventAbsorber {
                store.isSideChatFocused = true
                noteInteraction()
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(spacing: 0) {
                floatingHeader
                Rectangle()
                    .fill(K9Surface.hairlineBorder(colorScheme))
                    .frame(height: 0.5)
                floatingBody(width: width)
                if let activeContext {
                    contextBar(activeContext)
                }
                WorkbenchComposer(
                    store: store,
                    sessionId: sessionId,
                    isBusy: isBusy,
                    history: userHistory,
                    focusRequest: store.sideChatFocusRequestId,
                    autoFocus: store.isSideChatFocused,
                    compact: true,
                    externalDrop: externalDrop,
                    onConsumeExternalDrop: { externalDrop = nil },
                    onNewConversation: {
                        store.startSideChatNewConversation()
                        noteInteraction()
                    },
                    onFocusChange: { focused in
                        store.isSideChatComposerFocused = focused
                        if focused {
                            store.isSideChatFocused = true
                        }
                        noteInteraction()
                    },
                    onUserInteraction: {
                        noteInteraction()
                    },
                    onEscapeWhenIdle: {
                        handleComposerEscape()
                    },
                    contextPrefix: attachedContext?.promptPrefix,
                    contextTaskId: attachedContext?.taskId,
                    onDidSend: {
                        noteInteraction()
                    }
                )
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 10)
            }
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(SideChatPalette.floatingTint(colorScheme))
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isPanelDropTargeted ? Color.accentColor.opacity(0.65) : SideChatPalette.glassBorder(colorScheme),
                        lineWidth: isPanelDropTargeted ? 1.5 : 0.75
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [SideChatPalette.specularTop(colorScheme).opacity(0.65), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.56 : 0.18),
                radius: 26,
                y: 12
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08),
                radius: 6,
                y: 2
            )
            .dropDestination(for: WorkbenchDropItem.self) { items, _ in
                guard store.connectionState.isConnected, !items.isEmpty else { return false }
                externalDrop = WorkbenchDropBatch(items: items)
                noteInteraction()
                return true
            } isTargeted: { targeted in
                isPanelDropTargeted = targeted && store.connectionState.isConnected
            }

            resizeHandlesOverlay(currentSize: CGSize(width: width, height: height))
        }
        .onHover { hovering in
            isHoveringPanel = hovering
            if hovering {
                noteInteraction()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("k9.sideChat.panel")
    }

    private var floatingHeader: some View {
        HStack(alignment: .center, spacing: 6) {
            SideChatStarGlyph()
                .fill(Color.primary.opacity(0.92))
                .frame(width: 13, height: 13)
                .padding(.leading, 2)

            Menu {
                ForEach(store.sideChatSessions.prefix(12)) { item in
                    Button {
                        store.selectSideChatSession(item)
                        noteInteraction()
                    } label: {
                        HStack {
                            Text(item.title)
                            if item.id == sessionId {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                if !store.sideChatSessions.isEmpty {
                    Divider()
                }
                Button {
                    store.startSideChatNewConversation()
                    noteInteraction()
                } label: {
                    Label(String(localized: "New Conversation"), systemImage: "plus")
                }
            } label: {
                HStack(alignment: .center, spacing: 4) {
                    Text(session?.title ?? String(localized: "New Conversation"))
                        .font(.k9(.caption, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.k9Icon(8.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("k9.sideChat.sessionMenu")
            .help(String(localized: "Switch conversation"))

            headerStatusPill

            SideChatHeaderIconButton(
                symbol: "plus",
                label: String(localized: "New Conversation"),
                help: String(localized: "New Conversation"),
                identifier: "k9.sideChat.newSessionButton"
            ) {
                store.startSideChatNewConversation()
                noteInteraction()
            }

            SideChatHeaderIconButton(
                symbol: "arrow.up.right.square",
                label: String(localized: "Open in Workbench"),
                help: String(localized: "Open in Workbench"),
                identifier: "k9.sideChat.openWorkbenchButton"
            ) {
                store.openSideChatInWorkbench()
            }

            SideChatHeaderIconButton(
                symbol: store.sideChatDockSide == .right ? "arrow.down.right" : "arrow.down.left",
                label: String(localized: "Dock Side Chat"),
                help: String(localized: "Dock Side Chat (Esc / ⌘J)"),
                identifier: "k9.sideChat.dockButton"
            ) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    store.dockSideChat()
                }
                store.returnKeyboardToLiveRexTerminal()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
    }

    private var headerStatusPill: some View {
        HStack(alignment: .center, spacing: 5) {
            statusCueView(for: agentStatus, compact: true)
            Text(statusBadgeLabel(for: agentStatus))
                .font(.k9(.micro, weight: .medium))
                .foregroundStyle(statusTextColor(for: agentStatus))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 96, alignment: .leading)
        }
        .padding(.horizontal, 7)
        .frame(height: 21)
        .background(
            Capsule(style: .continuous)
                .fill(statusSoftFill(for: agentStatus))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(statusBorderColor(for: agentStatus), lineWidth: 0.5)
        )
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func floatingBody(width: CGFloat) -> some View {
        if session == nil && !isSendingForActiveSession {
            sideChatEmptyState
        } else {
            WorkbenchTranscriptView(
                store: store,
                sessionId: sessionId,
                compact: true,
                suppressInlineApprovals: true,
                columnWidth: width,
                horizontalPadding: 13,
                topPadding: 12,
                showsTopFade: false,
                onOpenTask: { task in
                    store.jumpToTaskDetail(task)
                },
                onOpenInWorkbench: {
                    store.openSideChatInWorkbench()
                },
                onOpenImageLightbox: { item in
                    imageLightbox = item
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sideChatEmptyState: some View {
        let prompts: [(String, String, String)] = [
            (String(localized: "How is K9 doing right now?"), "gauge.with.dots.needle.33percent", String(localized: "Status overview")),
            (String(localized: "Which tasks are stuck or failed, and why?"), "exclamationmark.triangle", String(localized: "Stuck or failed")),
            (String(localized: "What is waiting on my decision?"), "tray.full", String(localized: "Waiting on me"))
        ]
        return ScrollView {
            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(K9Surface.subtleFill(colorScheme))
                        .frame(width: 36, height: 36)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                        )
                    SideChatStarGlyph()
                        .fill(Color.primary.opacity(0.9))
                        .frame(width: 18, height: 18)
                }
                .padding(.top, 22)

                Text(String(localized: "Ask K9 Agent"))
                    .font(.k9(.headline, weight: .semibold))
                    .foregroundStyle(Color.primary)

                Text(String(localized: "Ask about the current terminal, task, or logs without leaving your workspace."))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)

                VStack(spacing: 6) {
                    ForEach(prompts, id: \.0) { prompt, symbol, shortLabel in
                        Button {
                            sendQuickPrompt(prompt)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: symbol)
                                    .font(.k9Icon(11, weight: .medium))
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .frame(width: 15)
                                Text(shortLabel)
                                    .font(.k9(.caption, weight: .medium))
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.k9Icon(9.5, weight: .semibold))
                                    .foregroundStyle(K9TextColor.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(K9Surface.subtleFill(colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(K9PressableStyle(pressedScale: 0.98))
                        .disabled(!store.connectionState.isConnected || store.isSendingWorkbenchMessage)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sendQuickPrompt(_ prompt: String) {
        guard store.connectionState.isConnected, !store.isSendingWorkbenchMessage else { return }
        var text = prompt
        var taskIds: [String] = []
        if let ctx = attachedContext {
            text = "\(ctx.promptPrefix)\n\n\(prompt)"
            if let taskId = ctx.taskId {
                taskIds.append(taskId)
            }
        }
        let target = sessionId
        noteInteraction()
        Task {
            _ = await store.sendWorkbenchMessage(WorkbenchOutgoing(text: text, taskIds: taskIds), to: target)
        }
    }

    @ViewBuilder
    private func contextBar(_ context: K9SideChatContext) -> some View {
        let isDismissed = store.sideChatDismissedContextId == context.id
        HStack(alignment: .center, spacing: 6) {
            if isDismissed {
                Button {
                    withAnimation(K9Motion.hoverEase) {
                        store.sideChatDismissedContextId = nil
                    }
                    noteInteraction()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "paperclip")
                            .font(.k9Icon(9.5, weight: .semibold))
                        Text(String(localized: "Attach context"))
                            .font(.k9(.micro, weight: .medium))
                    }
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(
                        Capsule(style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .help(context.label)
            } else {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: context.symbolName)
                        .font(.k9Icon(9.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(context.label)
                        .font(.k9(.micro, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let detail = context.detail, !detail.isEmpty {
                        Text(verbatim: "·")
                            .font(.k9(.micro))
                            .foregroundStyle(K9TextColor.tertiary)
                        Text(detail)
                            .font(.k9(.micro))
                            .foregroundStyle(K9TextColor.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 110, alignment: .leading)
                    }
                    Button {
                        withAnimation(K9Motion.hoverEase) {
                            store.sideChatDismissedContextId = context.id
                        }
                        noteInteraction()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.k9Icon(8, weight: .bold))
                            .foregroundStyle(K9TextColor.tertiary)
                            .frame(width: 14, height: 14)
                            .background(Circle().fill(K9Surface.hoverFill(colorScheme)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Dismiss context"))
                    .help(String(localized: "Remove current context"))
                }
                .padding(.leading, 7)
                .padding(.trailing, 4)
                .frame(height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(K9Surface.subtleFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("k9.sideChat.contextChip")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.top, 6)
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
                if !isResizingPanel {
                    isResizingPanel = true
                    resizeStartSize = currentSize
                }
                let maxW = max(Self.minFloatingWidth, stageWidth - Self.edgeInset * 2)
                let maxH = max(Self.minFloatingHeight, windowHeight - topSafeInset - Self.edgeInset * 2)
                let nextW = min(max(Self.minFloatingWidth, resizeStartSize.width + value.translation.width * horizontalSign), maxW)
                let nextH = min(max(Self.minFloatingHeight, resizeStartSize.height + value.translation.height * verticalSign), maxH)
                liveFloatingSize = CGSize(width: nextW, height: nextH)
                noteInteraction()
            }
            .onEnded { _ in
                if let final = liveFloatingSize {
                    store.sideChatFloatingWidth = Double(final.width)
                    store.sideChatFloatingHeight = Double(final.height)
                }
                liveFloatingSize = nil
                isResizingPanel = false
                noteInteraction()
            }
    }

    @ViewBuilder
    private func statusCueView(for status: K9SideChatAgentStatus, compact: Bool) -> some View {
        switch status {
        case .idle:
            Circle()
                .fill(K9Hue.green.symbolColor)
                .frame(width: 7, height: 7)
                .shadow(color: K9Hue.green.symbolColor.opacity(0.45), radius: 3)
        case .thinking:
            SideChatBreathingDot(color: K9Hue.indigo.symbolColor, duration: 1.25)
        case .tool:
            SideChatSpinnerRing(color: K9Hue.blue.symbolColor, size: compact ? 11.5 : 12.5)
        case .writing:
            SideChatWaveformBars(color: K9Hue.blue.symbolColor)
        case .watching:
            SideChatBreathingDot(color: SideChatPalette.tealSymbol, duration: 2.0)
        case .error:
            Circle()
                .fill(K9Hue.red.symbolColor)
                .frame(width: 7, height: 7)
                .shadow(color: K9Hue.red.symbolColor.opacity(0.45), radius: 3)
        }
    }

    private func statusShortLabel(for status: K9SideChatAgentStatus) -> String {
        switch status {
        case .idle:
            return String(localized: "K9 Ready")
        case .thinking:
            return String(localized: "Thinking…")
        case .tool(let name):
            return name
        case .writing:
            return String(localized: "Replying…")
        case .watching(let count):
            return String(localized: "Watching \(count)")
        case .error:
            return String(localized: "Error")
        }
    }

    private func statusBadgeLabel(for status: K9SideChatAgentStatus) -> String {
        switch status {
        case .idle:
            return String(localized: "Ready")
        case .thinking:
            return String(localized: "Thinking…")
        case .tool(let name):
            return name
        case .writing:
            return String(localized: "Replying…")
        case .watching(let count):
            return String(localized: "Watching \(count)")
        case .error:
            return String(localized: "Error")
        }
    }

    private func statusHoverSubtitle(for status: K9SideChatAgentStatus) -> String {
        switch status {
        case .idle:
            return String(localized: "Ready")
        case .thinking:
            return String(localized: "Thinking…")
        case .tool(let name):
            return name
        case .writing:
            return String(localized: "Replying…")
        case .watching(let count):
            return String(localized: "Watching \(count)")
        case .error:
            return String(localized: "Error")
        }
    }

    private func statusLabelColor(for status: K9SideChatAgentStatus) -> Color {
        switch status {
        case .idle:
            return Color.primary
        case .thinking:
            return K9Hue.indigo.textColor
        case .tool, .writing:
            return K9Hue.blue.textColor
        case .watching:
            return SideChatPalette.tealText
        case .error:
            return K9Hue.red.textColor
        }
    }

    private func statusTextColor(for status: K9SideChatAgentStatus) -> Color {
        switch status {
        case .idle:
            return K9Hue.green.textColor
        case .thinking:
            return K9Hue.indigo.textColor
        case .tool, .writing:
            return K9Hue.blue.textColor
        case .watching:
            return SideChatPalette.tealText
        case .error:
            return K9Hue.red.textColor
        }
    }

    private func statusAccentColor(for status: K9SideChatAgentStatus) -> Color {
        switch status {
        case .idle:
            return K9Hue.green.symbolColor
        case .thinking:
            return K9Hue.indigo.symbolColor
        case .tool, .writing:
            return K9Hue.blue.symbolColor
        case .watching:
            return SideChatPalette.tealSymbol
        case .error:
            return K9Hue.red.symbolColor
        }
    }

    private func statusSoftFill(for status: K9SideChatAgentStatus) -> Color {
        switch status {
        case .idle:
            return K9Hue.green.softFillColor
        case .thinking:
            return K9Hue.indigo.softFillColor
        case .tool, .writing:
            return K9Hue.blue.softFillColor
        case .watching:
            return SideChatPalette.tealSoft
        case .error:
            return K9Hue.red.softFillColor
        }
    }

    private func statusBorderColor(for status: K9SideChatAgentStatus) -> Color {
        switch status {
        case .idle:
            return K9Hue.green.borderColor
        case .thinking:
            return K9Hue.indigo.borderColor
        case .tool, .writing:
            return K9Hue.blue.borderColor
        case .watching:
            return SideChatPalette.tealBorder
        case .error:
            return K9Hue.red.borderColor
        }
    }

    private func kbdChip(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.k9(.micro, weight: .medium))
            .foregroundStyle(K9TextColor.tertiary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(K9Surface.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
    }

    private func noteInteraction() {
        interactionNonce &+= 1
    }

    private func handleComposerEscape() {
        if !currentDraft.isEmpty {
            NSApp.keyWindow?.makeFirstResponder(nil)
            store.isSideChatComposerFocused = false
            store.isSideChatFocused = false
            noteInteraction()
        } else {
            NSApp.keyWindow?.makeFirstResponder(nil)
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                store.dockSideChat()
            }
        }
        store.returnKeyboardToLiveRexTerminal()
    }

    private func rescheduleIdleAutoDock() {
        idleDockTask?.cancel()
        idleDockTask = nil

        let canAutoDock = store.isSideChatVisible
            && !isBusy
            && liveStream == nil
            && !hasQueuedMessage
            && !store.isSideChatComposerFocused
            && currentDraft.isEmpty
            && !isHoveringPanel
            && !isResizingPanel
            && !hasPresentedSheet
            && !store.isSideChatUnread
            && NSApp.modalWindow == nil
            && NSApp.keyWindow?.attachedSheet == nil

        guard canAutoDock else { return }

        idleDockTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.idleAutoDockSeconds))
            guard !Task.isCancelled else { return }
            guard store.isSideChatVisible,
                  !isBusy,
                  liveStream == nil,
                  !hasQueuedMessage,
                  !store.isSideChatComposerFocused,
                  currentDraft.isEmpty,
                  !isHoveringPanel,
                  !isResizingPanel,
                  !hasPresentedSheet,
                  !store.isSideChatUnread,
                  NSApp.modalWindow == nil,
                  NSApp.keyWindow?.attachedSheet == nil
            else { return }
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                store.dockSideChat()
            }
        }
    }

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                guard store.isSideChatVisible,
                      let window = event.window,
                      window === NSApp.keyWindow || window === NSApp.mainWindow,
                      window.attachedSheet == nil,
                      NSApp.modalWindow == nil,
                      !hasPresentedSheet
                else { return }
                let contentHeight = window.contentLayoutRect.height > 0
                    ? window.contentLayoutRect.height
                    : window.frame.height
                let pt = CGPoint(
                    x: event.locationInWindow.x,
                    y: contentHeight - event.locationInWindow.y
                )
                let inside = floatingPanelRect.insetBy(dx: -4, dy: -4).contains(pt)
                if inside {
                    store.isSideChatFocused = true
                    noteInteraction()
                } else {
                    store.isSideChatFocused = false
                    store.isSideChatComposerFocused = false
                    if !isBusy && !hasQueuedMessage && currentDraft.isEmpty {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.dockSideChat()
                        }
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

private struct SideChatHeaderIconButton: View {
    let symbol: String
    let label: String
    let help: String
    let identifier: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.k9Icon(11.5, weight: .medium))
                .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                .frame(width: 24, height: 24, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .help(help)
    }
}

private struct SideChatBreathingDot: View {
    let color: Color
    let duration: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDimmed = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .scaleEffect(isDimmed ? 0.82 : 1.0)
            .opacity(isDimmed ? 0.48 : 1.0)
            .shadow(color: color.opacity(0.55), radius: 3)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true)) {
                    isDimmed = true
                }
            }
    }
}

private struct SideChatSpinnerRing: View {
    let color: Color
    let size: CGFloat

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
        .frame(width: size, height: size)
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
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2, height: phase ? 9 : 4.5)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2, height: phase ? 5 : 10)
            Capsule(style: .continuous)
                .fill(color)
                .frame(width: 2, height: phase ? 8 : 4)
        }
        .frame(width: 10, height: 11)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.52).repeatForever(autoreverses: true)) {
                phase = true
            }
        }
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
