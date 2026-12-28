import AppKit
import GhosttyTerminal
import SwiftUI

struct LiveRexSplitView: View {
    @Bindable var store: K9Store
    @Bindable var manager: K9TerminalManager
    let tabId: String
    let descriptor: K9TerminalDescriptor?
    let isActiveTab: Bool
    let bottomInset: CGFloat
    let onToggleTerminalList: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let layout = manager.layout(forTabId: tabId)
        let zoomedPaneId = layout.zoomedPaneId.flatMap { layout.root.contains(paneId: $0) ? $0 : nil }
        let isZoomed = zoomedPaneId != nil
        let showsSplitChrome = !isZoomed && layout.paneCount > 1
        let leafPaneIds = layout.root.leafPaneIds
        let topLeadingPaneId = zoomedPaneId ?? layout.root.firstLeafPaneId

        GeometryReader { geometry in
            let computed = LiveRexSplitLayoutGeometry.compute(root: layout.root, size: geometry.size)

            ZStack(alignment: .topLeading) {
                ForEach(leafPaneIds, id: \.self) { paneId in
                    let isVisiblePane = !isZoomed || zoomedPaneId == paneId
                    let targetRect: CGRect = {
                        if zoomedPaneId == paneId {
                            return CGRect(origin: .zero, size: geometry.size)
                        }
                        return computed.paneRects[paneId] ?? CGRect(origin: .zero, size: geometry.size)
                    }()

                    LiveRexSplitLeafView(
                        store: store,
                        manager: manager,
                        tabId: tabId,
                        paneId: paneId,
                        descriptor: descriptor,
                        isActiveTab: isActiveTab,
                        isFocusedPane: layout.focusedPaneId == paneId,
                        showsHeader: isActiveTab && isVisiblePane,
                        isZoomed: zoomedPaneId == paneId,
                        paneCount: layout.paneCount,
                        width: targetRect.width,
                        bottomInset: targetRect.maxY >= geometry.size.height - 1 ? bottomInset : 0,
                        showsSplitChrome: showsSplitChrome,
                        onToggleTerminalList: paneId == topLeadingPaneId ? onToggleTerminalList : nil
                    )
                    .id(paneId)
                    .frame(width: max(0, targetRect.width), height: max(0, targetRect.height))
                    .offset(x: targetRect.minX, y: targetRect.minY)
                    .opacity(isVisiblePane ? 1 : 0)
                    .allowsHitTesting(isActiveTab && isVisiblePane)
                }

                if !isZoomed {
                    ForEach(computed.dividers) { divider in
                        LiveRexSplitDivider(
                            divider: divider,
                            seamColor: K9Surface.hairlineBorder(colorScheme),
                            onResize: { ratio, commit in
                                manager.resizeSplit(
                                    tabId: tabId,
                                    splitId: divider.id,
                                    ratio: ratio,
                                    commit: commit
                                )
                            }
                        )
                        .zIndex(10)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SplitDividerGeometry: Identifiable {
    let id: String
    let direction: K9SplitDirection
    let ratio: Double
    let parentRect: CGRect
    let dividerRect: CGRect
}

private struct ComputedSplitLayout {
    var paneRects: [String: CGRect] = [:]
    var dividers: [SplitDividerGeometry] = []
}

private enum LiveRexSplitLayoutGeometry {
    private static let dividerThickness: CGFloat = 1

    static func compute(root: K9TerminalSplitNode, size: CGSize) -> ComputedSplitLayout {
        var result = ComputedSplitLayout()
        let bounds = CGRect(origin: .zero, size: CGSize(width: max(0, size.width), height: max(0, size.height)))
        layout(node: root, in: bounds, into: &result)
        return result
    }

    private static func layout(
        node: K9TerminalSplitNode,
        in rect: CGRect,
        into result: inout ComputedSplitLayout
    ) {
        switch node {
        case .leaf(let paneId):
            result.paneRects[paneId] = rect
        case .split(let splitId, let direction, let ratio, let before, let after):
            let clampedRatio = min(max(ratio, 0.05), 0.95)
            switch direction {
            case .horizontal:
                let thickness = min(dividerThickness, rect.width)
                let usable = max(0, rect.width - thickness)
                let beforeWidth = floor(usable * CGFloat(clampedRatio))
                let afterWidth = max(0, usable - beforeWidth)
                let beforeRect = CGRect(x: rect.minX, y: rect.minY, width: beforeWidth, height: rect.height)
                let dividerRect = CGRect(x: rect.minX + beforeWidth, y: rect.minY, width: thickness, height: rect.height)
                let afterRect = CGRect(x: rect.minX + beforeWidth + thickness, y: rect.minY, width: afterWidth, height: rect.height)
                result.dividers.append(
                    SplitDividerGeometry(
                        id: splitId,
                        direction: direction,
                        ratio: clampedRatio,
                        parentRect: rect,
                        dividerRect: dividerRect
                    )
                )
                layout(node: before, in: beforeRect, into: &result)
                layout(node: after, in: afterRect, into: &result)
            case .vertical:
                let thickness = min(dividerThickness, rect.height)
                let usable = max(0, rect.height - thickness)
                let beforeHeight = floor(usable * CGFloat(clampedRatio))
                let afterHeight = max(0, usable - beforeHeight)
                let beforeRect = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: beforeHeight)
                let dividerRect = CGRect(x: rect.minX, y: rect.minY + beforeHeight, width: rect.width, height: thickness)
                let afterRect = CGRect(x: rect.minX, y: rect.minY + beforeHeight + thickness, width: rect.width, height: afterHeight)
                result.dividers.append(
                    SplitDividerGeometry(
                        id: splitId,
                        direction: direction,
                        ratio: clampedRatio,
                        parentRect: rect,
                        dividerRect: dividerRect
                    )
                )
                layout(node: before, in: beforeRect, into: &result)
                layout(node: after, in: afterRect, into: &result)
            }
        }
    }
}

private struct LiveRexSplitLeafView: View {
    @Bindable var store: K9Store
    @Bindable var manager: K9TerminalManager
    let tabId: String
    let paneId: String
    let descriptor: K9TerminalDescriptor?
    let isActiveTab: Bool
    let isFocusedPane: Bool
    let showsHeader: Bool
    let isZoomed: Bool
    let paneCount: Int
    let width: CGFloat
    let bottomInset: CGFloat
    let showsSplitChrome: Bool
    let onToggleTerminalList: (() -> Void)?

    var body: some View {
        if let session = manager.paneSession(forPaneId: paneId) {
            LiveRexSplitSessionPane(
                store: store,
                manager: manager,
                tabId: tabId,
                paneId: paneId,
                descriptor: descriptor,
                session: session,
                viewState: session.viewState,
                isActiveTab: isActiveTab,
                isFocusedPane: isFocusedPane,
                showsHeader: showsHeader,
                isZoomed: isZoomed,
                paneCount: paneCount,
                width: width,
                bottomInset: bottomInset,
                showsSplitChrome: showsSplitChrome,
                onToggleTerminalList: onToggleTerminalList
            )
        } else {
            Color.clear
        }
    }
}

private struct LiveRexSplitSessionPane: View {
    @Bindable var store: K9Store
    @Bindable var manager: K9TerminalManager
    let tabId: String
    let paneId: String
    let descriptor: K9TerminalDescriptor?
    @ObservedObject var session: K9TerminalSession
    @ObservedObject var viewState: TerminalViewState
    let isActiveTab: Bool
    let isFocusedPane: Bool
    let showsHeader: Bool
    let isZoomed: Bool
    let paneCount: Int
    let width: CGFloat
    let bottomInset: CGFloat
    let showsSplitChrome: Bool
    let onToggleTerminalList: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let isDimmed = showsSplitChrome && !isFocusedPane
        let isDarkSurface = K9TerminalHex.luminance(viewState.backgroundColor) < 128
        let contentFadeOpacity: Double = isDimmed ? (isDarkSurface ? 0.24 : 0.28) : 0
        let surfaceRecessOpacity: Double = isDimmed ? (isDarkSurface ? 0.14 : 0.03) : 0
        let fadeAnimation = K9Motion.selectionSpring(reduceMotion: reduceMotion)

        ZStack {
            LiveRexCanvasBackground(viewState: viewState)

            VStack(spacing: 0) {
                Group {
                    if showsHeader {
                        LiveRexPaneHeader(
                            store: store,
                            manager: manager,
                            tabId: tabId,
                            paneId: paneId,
                            descriptor: descriptor,
                            session: session,
                            viewState: viewState,
                            isFocusedPane: isFocusedPane,
                            isHovered: isHovered,
                            isZoomed: isZoomed,
                            paneCount: paneCount,
                            width: width,
                            onToggleTerminalList: onToggleTerminalList
                        )
                    } else {
                        Color.clear
                    }
                }
                .frame(height: LiveRexPaneHeader.scaledHeight)
                LiveRexSurfaceContainer(session: session, isActive: isActiveTab)
                    .padding(.bottom, bottomInset)
            }

            Color(viewState.backgroundColor)
                .opacity(contentFadeOpacity)
                .allowsHitTesting(false)
                .animation(fadeAnimation, value: isDimmed)

            Color.black
                .opacity(surfaceRecessOpacity)
                .allowsHitTesting(false)
                .animation(fadeAnimation, value: isDimmed)
        }
        .clipped()
        .onHover { hovering in
            isHovered = hovering
        }
        .onChange(of: showsHeader) { _, shown in
            if !shown {
                isHovered = false
            }
        }
        .onAppear {
            wireMouseDownFocus()
            applyPendingFocusIfNeeded()
        }
        .onChange(of: tabId) { _, _ in
            wireMouseDownFocus()
        }
        .onChange(of: paneId) { _, _ in
            wireMouseDownFocus()
            applyPendingFocusIfNeeded()
        }
        .onChange(of: manager.focusRequestNonce) { _, _ in
            applyPendingFocusIfNeeded()
        }
        .onChange(of: manager.pendingFocusPaneId) { _, _ in
            applyPendingFocusIfNeeded()
        }
        .onChange(of: isActiveTab) { _, active in
            if active {
                wireMouseDownFocus()
                applyPendingFocusIfNeeded()
            }
        }
        .onChange(of: viewState.surfaceSize) { _, _ in
            wireMouseDownFocus()
            applyPendingFocusIfNeeded()
        }
        .onChange(of: viewState.isFocused) { _, focused in
            guard focused, isActiveTab, !isFocusedPane else { return }
            manager.focusPane(tabId: tabId, paneId: paneId)
        }
    }

    private func wireMouseDownFocus() {
        let handler: @MainActor () -> Void = {
            manager.focusPane(tabId: tabId, paneId: paneId)
        }
        session.onMouseDownFocus = handler
        if let terminalView = viewState.attachedPlatformView as? K9TerminalView {
            terminalView.onMouseDownFocus = handler
        }
    }

    private func applyPendingFocusIfNeeded() {
        guard isActiveTab, manager.pendingFocusPaneId == paneId, !store.isSideChatFocused else { return }
        if let terminalView = viewState.attachedPlatformView,
           let window = terminalView.window
        {
            window.makeFirstResponder(terminalView)
            manager.consumePendingFocus(paneId: paneId)
        } else {
            session.focusTerminal()
            DispatchQueue.main.async {
                guard isActiveTab, manager.pendingFocusPaneId == paneId, !store.isSideChatFocused else { return }
                if let terminalView = viewState.attachedPlatformView,
                   let window = terminalView.window
                {
                    window.makeFirstResponder(terminalView)
                } else {
                    session.focusTerminal()
                }
                manager.consumePendingFocus(paneId: paneId)
            }
        }
    }
}

private struct LiveRexSplitDivider: View {
    let divider: SplitDividerGeometry
    let seamColor: Color
    let onResize: (Double, Bool) -> Void

    @State private var dragStartRatio: Double?
    @State private var lastRatio: Double?

    private static let minRatio: Double = 0.15
    private static let maxRatio: Double = 0.85

    private var span: CGFloat {
        let length = divider.direction == .horizontal ? divider.parentRect.width : divider.parentRect.height
        return max(1, length - 1)
    }

    var body: some View {
        K9ColumnResizeDivider(
            axis: divider.direction == .horizontal ? .horizontal : .vertical,
            seamColor: seamColor,
            onDragBegan: {
                dragStartRatio = divider.ratio
            },
            onDragChanged: { translation in
                let baseRatio = dragStartRatio ?? divider.ratio
                let ratio = min(max(baseRatio + Double(translation / span), Self.minRatio), Self.maxRatio)
                lastRatio = ratio
                onResize(ratio, false)
            },
            onDragEnded: {
                onResize(lastRatio ?? divider.ratio, true)
                dragStartRatio = nil
                lastRatio = nil
            },
            onReset: {
                onResize(0.5, true)
            }
        )
        .frame(width: divider.dividerRect.width, height: divider.dividerRect.height)
        .offset(x: divider.dividerRect.minX, y: divider.dividerRect.minY)
    }
}
