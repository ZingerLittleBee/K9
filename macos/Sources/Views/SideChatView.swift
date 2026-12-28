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

    private static let stageCoordinateSpace = "k9-sidechat-stage"
    private static let idleAutoDockSeconds: Double = 6.0
    private static let defaultFloatingWidth: CGFloat = 380
    private static let defaultFloatingHeight: CGFloat = 520
    private static let minFloatingWidth: CGFloat = 320
    private static let minFloatingHeight: CGFloat = 340
    private static let edgeInset: CGFloat = K9Layout.floatingInset
    private static var pillHeight: CGFloat { K9TextScale.shared.scaled(28) }
    static var pillStripHeight: CGFloat { pillHeight + 12 }
    private static let panelRadius = K9Radius.panel + K9Layout.panelMargin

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

    private var clampedFloatingSize: CGSize {
        let desired = liveFloatingSize ?? CGSize(
            width: CGFloat(store.sideChatFloatingWidth),
            height: CGFloat(store.sideChatFloatingHeight)
        )
        let maxW = max(Self.minFloatingWidth, stageWidth - Self.edgeInset * 2)
        let maxH = max(Self.minFloatingHeight, windowHeight - topSafeInset - Self.edgeInset - expandedBottomInset)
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
        let y: CGFloat = max(topSafeInset, windowHeight - expandedBottomInset - size.height)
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
        ((session?.busy ?? false) && store.connectionState != .serverStopped) || isSendingForActiveSession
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
        guard store.connectionState.isConnected else {
            return .offline(store.connectionState)
        }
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
        .animation(K9Motion.sidebarSpring(reduceMotion: reduceMotion), value: store.inspectorTab)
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
        let horizontalTrailing = isLeft ? 0 : (windowWidth - stageMaxX) + dockedTrailingInset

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
            } else {
                Group {
                    if agentStatus.isBusy {
                        islandBusyPill
                    } else {
                        islandCompactPill
                    }
                }
                .onGeometryChange(for: Double.self) { proxy in
                    proxy.size.width.rounded(.up)
                } action: { width in
                    store.sideChatPillWidth = width
                }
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
        .accessibilityValue(store.isSideChatUnread ? String(localized: "Unread Reply") : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                store.expandSideChat(focusComposer: true)
            }
        }
        .help(String(localized: "Click to open Side Chat (⌘J). Drag it up, down or to the other side."))
    }

    private var islandAccessibilityLabel: String {
        String(localized: "K9 Side Chat: \(agentStatus.displayLabel)")
    }

    private var unreadDot: some View {
        Circle()
            .fill(K9Hue.blue.symbolColor)
            .k9IconSlot(6, height: 6)
            .help(String(localized: "Unread Reply"))
            .accessibilityLabel(String(localized: "Unread Reply"))
    }

    private var islandCompactPill: some View {
        HStack(alignment: .center, spacing: 6) {
            statusCueView(for: agentStatus)
            SideChatStarGlyph()
                .fill(K9TextColor.primary)
                .k9IconSlot(12.5, height: 12.5)
            Text(agentStatus.displayLabel)
                .font(.k9(.meta, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
            if store.isSideChatUnread {
                unreadDot
            }
            if case .idle = agentStatus {
                shortcutHint
            }
        }
        .modifier(SideChatPillSurface(height: Self.pillHeight, isInActionBar: isInActionBar))
    }

    private var islandBusyPill: some View {
        HStack(alignment: .center, spacing: 8) {
            statusCueView(for: agentStatus)
            Text(agentStatus.displayLabel)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 128, alignment: .leading)
        }
        .fixedSize(horizontal: true, vertical: true)
        .modifier(SideChatPillSurface(height: Self.pillHeight, isInActionBar: isInActionBar))
    }

    private var islandHoverBloom: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                statusCueView(for: agentStatus)
                SideChatStarGlyph()
                    .fill(K9TextColor.primary)
                    .k9IconSlot(12.5, height: 12.5)
                Text(session?.title ?? String(localized: "New Conversation"))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if store.isSideChatUnread {
                    unreadDot
                }
                shortcutHint
            }
            HStack(alignment: .center, spacing: 8) {
                if let ctx = activeContext {
                    K9MetaTag(text: ctx.label, symbolName: ctx.symbolName)
                }
                Spacer(minLength: 4)
                Text(agentStatus.displayLabel)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(agentStatus.tone.textColor)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minWidth: 224, maxWidth: 268, alignment: .leading)
        .k9FloatingSurface(RoundedRectangle(cornerRadius: K9Radius.panel, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: K9Radius.panel, style: .continuous))
    }

    private var floatingPanelContainer: some View {
        let rect = floatingPanelRect
        return floatingPanelCard(width: rect.width, height: rect.height)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }

    private func floatingPanelCard(width: CGFloat, height: CGFloat) -> some View {
        let gutter = K9Layout.pageGutter(for: width)
        return ZStack {
            SideChatEventAbsorber {
                store.isSideChatFocused = true
                noteInteraction()
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous))

            VStack(spacing: 0) {
                floatingHeader
                    .padding(.horizontal, gutter)
                floatingBody(width: width, gutter: gutter)
                if let activeContext {
                    contextBar(activeContext)
                        .padding(.horizontal, gutter - K9Layout.raisedInset)
                        .padding(.top, 6)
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
                .padding(.horizontal, gutter)
                .padding(.top, 6)
                .padding(.bottom, K9Layout.panelMargin)
            }
            .coordinateSpace(.named(WorkbenchComposer.popupSpace))
            .background(K9Surface.panelBackground(colorScheme))
            .clipShape(RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous)
                    .strokeBorder(
                        isPanelDropTargeted ? Color.accentColor : K9Surface.strongBorder(colorScheme),
                        lineWidth: isPanelDropTargeted ? 2 : 0.5
                    )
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
                .fill(K9TextColor.primary)
                .k9IconSlot(13, height: 13)

            SideChatSessionMenu(
                store: store,
                sessionId: sessionId,
                title: session?.title ?? String(localized: "New Conversation"),
                onInteraction: noteInteraction
            )

            headerStatus

            HStack(alignment: .center, spacing: 4) {
                K9IconButton(symbolName: "square.and.pencil", label: String(localized: "New Conversation")) {
                    store.startSideChatNewConversation()
                    noteInteraction()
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
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        store.dockSideChat()
                    }
                    store.returnKeyboardToLiveRexTerminal()
                }
                .accessibilityIdentifier("k9.sideChat.dockButton")
            }
        }
        .frame(height: K9TextScale.shared.scaled(36))
    }

    private var headerStatus: some View {
        Group {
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
        .help(statusDetail)
    }

    private var statusDetail: String {
        guard case .error(let message?) = agentStatus else { return agentStatus.displayLabel }
        return message
    }

    @ViewBuilder
    private func floatingBody(width: CGFloat, gutter: CGFloat) -> some View {
        if session != nil || isSendingForActiveSession {
            WorkbenchTranscriptView(
                store: store,
                sessionId: sessionId,
                compact: true,
                suppressInlineApprovals: true,
                columnWidth: width,
                horizontalPadding: gutter,
                topPadding: 12,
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
                    noteInteraction()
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
                        noteInteraction()
                    }
                )
                .help([context.label, context.detail].compactMap { $0 }.joined(separator: " · "))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("k9.sideChat.contextChip")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                let maxH = max(Self.minFloatingHeight, windowHeight - topSafeInset - Self.edgeInset - expandedBottomInset)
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
    private func statusCueView(for status: K9SideChatAgentStatus) -> some View {
        switch status {
        case .offline(.connecting), .offline(.disconnected):
            K9Spinner()
        case .offline, .watching, .idle, .error:
            Circle()
                .fill(status.tone.symbolColor)
                .k9IconSlot(7, height: 7)
        case .thinking:
            SideChatBreathingDot(color: status.tone.symbolColor)
        case .tool:
            SideChatSpinnerRing(color: status.tone.symbolColor)
        case .writing:
            SideChatWaveformBars(color: status.tone.symbolColor)
        }
    }

    private var shortcutHint: some View {
        Text(verbatim: "⌘J")
            .font(.k9(.meta, weight: .medium))
            .foregroundStyle(K9TextColor.tertiary)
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

private struct SideChatPillSurface: ViewModifier {
    let height: CGFloat
    let isInActionBar: Bool

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .frame(minHeight: height)
            .background {
                Capsule(style: .circular)
                    .fill(K9Surface.raisedFill(colorScheme))
                    .k9Elevation(isInActionBar ? nil : .floating)
            }
            .overlay {
                K9SurfaceEdge(shape: Capsule(style: .circular), color: K9Surface.raisedEdge(colorScheme))
            }
            .contentShape(Capsule(style: .circular))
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
