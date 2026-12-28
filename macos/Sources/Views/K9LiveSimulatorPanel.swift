import AppKit
import IOSurface
import QuartzCore
import SwiftUI

final class K9SimulatorDisplayNSView: NSView {
    var session: K9SimulatorScreenSession?

    private let surfaceLayer = CALayer()
    private var isDraggingTouch = false
    private var activeTouchEdge: UInt32 = 0
    private var scrollActive = false
    private var scrollCurrentNorm = CGPoint.zero
    private var scrollEndWorkItem: DispatchWorkItem?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        surfaceLayer.contentsGravity = .resize
        surfaceLayer.magnificationFilter = .trilinear
        surfaceLayer.minificationFilter = .trilinear
        surfaceLayer.isOpaque = true
        layer?.addSublayer(surfaceLayer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surfaceLayer.frame = bounds
        CATransaction.commit()
    }

    func updateSurface(_ surface: IOSurface) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surfaceLayer.frame = bounds
        surfaceLayer.contents = nil
        surfaceLayer.contents = surface
        CATransaction.commit()
    }

    func clearSurface() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surfaceLayer.contents = nil
        CATransaction.commit()
    }

    private func normalizedPoint(from event: NSEvent) -> CGPoint? {
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        let local = convert(event.locationInWindow, from: nil)
        let x = min(max(local.x / bounds.width, 0), 1)
        let y = min(max(local.y / bounds.height, 0), 1)
        return CGPoint(x: x, y: y)
    }

    private func edgeForStartPoint(_ norm: CGPoint) -> UInt32 {
        if norm.y >= 0.94 {
            return 3
        }
        if norm.y <= 0.045 {
            return 1
        }
        return 0
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let session,
              let hidClient = session.activeHIDClient(),
              let norm = normalizedPoint(from: event)
        else {
            return
        }
        isDraggingTouch = true
        activeTouchEdge = edgeForStartPoint(norm)
        K9SimulatorBridge.shared.sendMouseTouch(
            normalizedPoint: norm,
            eventType: .leftMouseDown,
            edge: activeTouchEdge,
            via: hidClient
        ) { [weak session] in
            session?.invalidateHIDClient()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDraggingTouch,
              let session,
              let hidClient = session.activeHIDClient(),
              let norm = normalizedPoint(from: event)
        else {
            return
        }
        K9SimulatorBridge.shared.sendMouseTouch(
            normalizedPoint: norm,
            eventType: .leftMouseDragged,
            edge: activeTouchEdge,
            via: hidClient
        )
    }

    override func mouseUp(with event: NSEvent) {
        guard isDraggingTouch else { return }
        isDraggingTouch = false
        let edge = activeTouchEdge
        activeTouchEdge = 0
        guard let session,
              let hidClient = session.activeHIDClient(),
              let norm = normalizedPoint(from: event)
        else {
            return
        }
        K9SimulatorBridge.shared.sendMouseTouch(
            normalizedPoint: norm,
            eventType: .leftMouseUp,
            edge: edge,
            via: hidClient
        )
    }

    override func scrollWheel(with event: NSEvent) {
        guard let session,
              let hidClient = session.activeHIDClient(),
              let norm = normalizedPoint(from: event),
              bounds.width > 1, bounds.height > 1
        else {
            return
        }

        let dy = event.scrollingDeltaY
        let dx = event.scrollingDeltaX
        if abs(dx) < 0.2, abs(dy) < 0.2 {
            return
        }

        if event.phase == .began || !scrollActive {
            scrollActive = true
            scrollCurrentNorm = norm
            K9SimulatorBridge.shared.sendMouseTouch(
                normalizedPoint: scrollCurrentNorm,
                eventType: .leftMouseDown,
                via: hidClient
            ) { [weak session] in
                session?.invalidateHIDClient()
            }
        }

        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 8.0
        scrollCurrentNorm.x = min(max(scrollCurrentNorm.x + (dx * scale) / bounds.width, 0.01), 0.99)
        scrollCurrentNorm.y = min(max(scrollCurrentNorm.y + (dy * scale) / bounds.height, 0.01), 0.99)

        K9SimulatorBridge.shared.sendMouseTouch(
            normalizedPoint: scrollCurrentNorm,
            eventType: .leftMouseDragged,
            via: hidClient
        )

        scrollEndWorkItem?.cancel()
        if event.phase == .ended || event.phase == .cancelled {
            finishScroll()
        } else {
            let item = DispatchWorkItem { [weak self] in
                self?.finishScroll()
            }
            scrollEndWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
        }
    }

    private func finishScroll() {
        guard scrollActive else { return }
        scrollActive = false
        scrollEndWorkItem?.cancel()
        scrollEndWorkItem = nil
        guard let hidClient = session?.activeHIDClient() else { return }
        K9SimulatorBridge.shared.sendMouseTouch(
            normalizedPoint: scrollCurrentNorm,
            eventType: .leftMouseUp,
            via: hidClient
        )
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        guard let session, let hidClient = session.activeHIDClient() else {
            super.keyDown(with: event)
            return
        }
        K9SimulatorBridge.shared.sendKeyboardEvent(event, via: hidClient) { [weak session] in
            session?.invalidateHIDClient()
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            super.keyUp(with: event)
            return
        }
        guard let session, let hidClient = session.activeHIDClient() else {
            super.keyUp(with: event)
            return
        }
        K9SimulatorBridge.shared.sendKeyboardEvent(event, via: hidClient)
    }
}

@MainActor
@Observable
final class K9SimulatorPanelController {
    var streamState: K9SimulatorStreamState = .connecting
    private(set) var currentUDID: String?
    private(set) var session: K9SimulatorScreenSession?
    weak var displayView: K9SimulatorDisplayNSView? {
        didSet {
            displayView?.session = session
            if let surface = session?.currentSurface {
                displayView?.updateSurface(surface)
            }
        }
    }

    func attach(udid: String) {
        if currentUDID == udid, session != nil {
            displayView?.session = session
            if let surface = session?.currentSurface {
                displayView?.updateSurface(surface)
            }
            return
        }
        teardown()
        currentUDID = udid
        streamState = .connecting

        let newSession = K9SimulatorScreenSession(udid: udid)
        session = newSession
        displayView?.session = newSession

        newSession.onSurfaceUpdate = { [weak self] surface in
            self?.displayView?.updateSurface(surface)
        }
        newSession.onStateChange = { [weak self] state in
            self?.streamState = state
        }

        newSession.start()
    }

    func teardown() {
        session?.stop()
        session = nil
        displayView?.session = nil
        displayView?.clearSurface()
        currentUDID = nil
    }
}

struct K9SimulatorDisplayRepresentable: NSViewRepresentable {
    let controller: K9SimulatorPanelController

    func makeNSView(context: Context) -> K9SimulatorDisplayNSView {
        let view = K9SimulatorDisplayNSView(frame: .zero)
        controller.displayView = view
        return view
    }

    func updateNSView(_ nsView: K9SimulatorDisplayNSView, context: Context) {
        if controller.displayView !== nsView {
            controller.displayView = nsView
        }
    }
}

private struct K9DeviceFrameMetrics {
    let screenWidth: CGFloat
    let screenHeight: CGFloat
    let bezel: CGFloat
    let screenRadius: CGFloat
    let outerWidth: CGFloat
    let outerHeight: CGFloat
    let outerRadius: CGFloat
    let showSideButtons: Bool
    let isClassicHomeButton: Bool

    static func compute(
        availableSize: CGSize,
        aspectRatio: CGFloat,
        deviceName: String
    ) -> K9DeviceFrameMetrics {
        let ratio = screenCornerRatio(for: deviceName)
        let isPhone = !deviceName.lowercased().contains("ipad")
        let buttonMargin: CGFloat = isPhone ? 3.5 : 0
        let estimatedBezel: CGFloat = isPhone ? 9.0 : 12.0
        let maxScreenW = max(120, availableSize.width - (estimatedBezel + buttonMargin) * 2)
        let maxScreenH = max(200, availableSize.height - estimatedBezel * 2)

        let screenW: CGFloat
        let screenH: CGFloat
        if maxScreenW / maxScreenH > aspectRatio {
            screenH = floor(maxScreenH)
            screenW = floor(screenH * aspectRatio)
        } else {
            screenW = floor(maxScreenW)
            screenH = floor(screenW / aspectRatio)
        }

        let shortEdge = min(screenW, screenH)
        let bezel = isPhone
            ? min(max(round(shortEdge * 0.032), 8), 10)
            : min(max(round(shortEdge * 0.036), 10), 14)
        let screenRadius = ratio > 0 ? shortEdge * ratio * 0.73 : 0
        let outerRadius = screenRadius > 0 ? screenRadius + bezel : 14

        return K9DeviceFrameMetrics(
            screenWidth: screenW,
            screenHeight: screenH,
            bezel: bezel,
            screenRadius: screenRadius,
            outerWidth: screenW + bezel * 2,
            outerHeight: screenH + bezel * 2,
            outerRadius: outerRadius,
            showSideButtons: isPhone,
            isClassicHomeButton: isPhone && ratio == 0
        )
    }

    static func screenCornerRatio(for deviceName: String) -> CGFloat {
        let lower = deviceName.lowercased()
        if lower.contains("ipad") {
            return (lower.contains("mini") || lower.contains("pro") || lower.contains("air")) ? 0.044 : 0.03
        }
        if lower.contains("iphone se") || lower.contains("iphone 8") || lower.contains("iphone 7") || lower.contains("iphone 6") {
            return 0
        }
        if lower.contains("iphone 18") || lower.contains("iphone 17") || lower.contains("iphone 16") || lower.contains("iphone air") {
            if lower.contains("pro max") {
                return 0.194
            }
            if lower.contains("pro") || lower.contains("17") || lower.contains("18") || lower.contains("air") {
                return 0.211
            }
            if lower.contains("plus") {
                return 0.174
            }
            return 0.19
        }
        if lower.contains("iphone 15") || lower.contains("iphone 14 pro") {
            return (lower.contains("max") || lower.contains("plus")) ? 0.174 : 0.19
        }
        if lower.contains("iphone 14") || lower.contains("iphone 13") || lower.contains("iphone 12") {
            if lower.contains("mini") {
                return 0.169
            }
            if lower.contains("max") || lower.contains("plus") {
                return 0.176
            }
            return 0.19
        }
        if lower.contains("iphone 11") || lower.contains("iphone x") {
            return 0.14
        }
        return 0.211
    }
}

struct K9LiveSimulatorPanel: View {
    @Bindable var store: K9Store
    let udid: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var controller = K9SimulatorPanelController()
    @State private var demoScreen: K9DemoSimulatorScreen?

    private var streamState: K9SimulatorStreamState {
        if let demoScreen {
            return .streaming(width: demoScreen.pixelWidth, height: demoScreen.pixelHeight)
        }
        return controller.streamState
    }

    private var activeLease: SimulatorLease? {
        store.simulator(for: udid)
    }

    private var rawDeviceName: String {
        activeLease?.name ?? "iPhone 17 Pro"
    }

    private var displayName: String {
        activeLease?.name ?? String(udid.prefix(8))
    }

    private var aspectRatio: CGFloat {
        if case .streaming(let w, let h) = streamState, w > 0, h > 0 {
            return CGFloat(w) / CGFloat(h)
        }
        return 1206.0 / 2622.0
    }

    private var isClassicHomeButton: Bool {
        K9DeviceFrameMetrics.screenCornerRatio(for: rawDeviceName) == 0 && !rawDeviceName.lowercased().contains("ipad")
    }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader

            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)

            GeometryReader { proxy in
                let metrics = K9DeviceFrameMetrics.compute(
                    availableSize: CGSize(
                        width: max(0, proxy.size.width - 28),
                        height: max(0, proxy.size.height - 28)
                    ),
                    aspectRatio: aspectRatio,
                    deviceName: rawDeviceName
                )
                ZStack {
                    K9Surface.sidebarBackground(colorScheme)
                    deviceBezel(metrics: metrics)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)

            controlFooter
        }
        .background(K9Surface.sidebarBackground(colorScheme))
        .onAppear {
            connect(udid: udid)
        }
        .onChange(of: udid) { _, newUdid in
            connect(udid: newUdid)
        }
        .onDisappear {
            controller.teardown()
        }
    }

    private func connect(udid: String) {
        let screen = K9DemoMode.simulatorScreen(udid: udid)
        demoScreen = screen
        if !K9DemoMode.isEnabled {
            controller.attach(udid: udid)
            return
        }
        controller.teardown()
        if screen == nil {
            controller.streamState = .unavailable(K9DemoMode.unavailableMessage)
        }
    }

    private func reconnect() {
        controller.teardown()
        connect(udid: udid)
    }

    private func simulatorControl(_ action: () -> Void) {
        guard !K9DemoMode.isEnabled else {
            store.errorMessage = K9DemoMode.unavailableMessage
            return
        }
        action()
    }

    private var panelHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            if store.simulators.count > 1 {
                K9PopoverMenu(width: 260) {
                    HStack(alignment: .center, spacing: 6) {
                        simulatorTitle
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                            .foregroundStyle(K9TextColor.tertiary)
                            .accessibilityHidden(true)
                    }
                } content: { dismiss in
                    ForEach(store.simulators) { simulator in
                        K9PopoverMenuRow(
                            title: simulator.name,
                            subtitle: pickerSubtitle(for: simulator),
                            symbolName: K9ScreenshotFrame.symbolName(forSimulatorName: simulator.name),
                            isSelected: simulator.udid.caseInsensitiveCompare(udid) == .orderedSame
                        ) {
                            dismiss()
                            store.openSimulator(simulator.udid)
                        }
                    }
                }
            } else {
                simulatorTitle
            }

            Spacer(minLength: 0)

            if let taskId = activeLease?.taskId, let task = store.task(for: taskId) {
                Button {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        store.jumpToTaskDetail(task)
                    }
                } label: {
                    K9MetaTag(text: task.displayNumber, symbolName: "arrow.right.circle")
                }
                .buttonStyle(K9TagButtonStyle())
                .help(String(localized: "Open Task"))
                .accessibilityLabel(
                    Text(verbatim: [String(localized: "Open Task"), task.displayNumber].joined(separator: ", "))
                )
            }

            K9IconButton(symbolName: "xmark", label: String(localized: "Close Simulator Panel")) {
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    store.closeSimulator()
                }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: K9Surface.topChromeHeight)
        .background(K9WindowDragArea())
    }

    private var simulatorTitle: some View {
        HStack(alignment: .center, spacing: 6) {
            ZStack {
                if isConnecting {
                    K9Spinner()
                } else {
                    Circle()
                        .fill(statusTone.symbolColor)
                        .frame(width: 7, height: 7)
                }
            }
            .k9IconSlot(12)
            .help(statusLabel)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(statusLabel)
            Text(displayName)
                .font(.k9(.caption, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func pickerSubtitle(for simulator: SimulatorLease) -> String {
        var parts: [String] = []
        if let taskId = simulator.taskId {
            parts.append(store.displayNumber(of: taskId))
        }
        parts.append(simulator.displayLabel)
        if store.simulators.filter({ $0.name == simulator.name }).count > 1 {
            parts.append(String(simulator.udid.prefix(8)))
        }
        return parts.joined(separator: " · ")
    }

    private func deviceBezel(metrics: K9DeviceFrameMetrics) -> some View {
        let rimGradient = LinearGradient(
            colors: colorScheme == .dark
                ? [
                    Color(white: 0.44),
                    Color(white: 0.24),
                    Color(white: 0.34),
                    Color(white: 0.20),
                    Color(white: 0.38)
                ]
                : [
                    Color(white: 0.36),
                    Color(white: 0.22),
                    Color(white: 0.30),
                    Color(white: 0.18),
                    Color(white: 0.32)
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        let buttonFill = colorScheme == .dark ? Color(white: 0.34) : Color(white: 0.30)

        return ZStack {
            if metrics.showSideButtons {
                sideHardwareButtons(metrics: metrics, fill: buttonFill)
            }

            RoundedRectangle(cornerRadius: metrics.outerRadius, style: .continuous)
                .fill(Color(red: 10 / 255, green: 10 / 255, blue: 12 / 255))
                .frame(width: metrics.outerWidth, height: metrics.outerHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.outerRadius, style: .continuous)
                        .strokeBorder(rimGradient, lineWidth: 2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: max(0, metrics.outerRadius - 1.5), style: .continuous)
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.12), lineWidth: 0.5)
                        .padding(1.5)
                )

            ZStack {
                if let demoScreen {
                    Image(nsImage: demoScreen.image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else {
                    K9SimulatorDisplayRepresentable(controller: controller)
                        .opacity(isStreaming ? 1 : 0)
                }

                if !isStreaming {
                    overlayStateView
                }
            }
            .frame(width: metrics.screenWidth, height: metrics.screenHeight)
            .clipShape(RoundedRectangle(cornerRadius: metrics.screenRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: metrics.screenRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
            )
        }
    }

    private func sideHardwareButtons(metrics: K9DeviceFrameMetrics, fill: Color) -> some View {
        let halfW = metrics.outerWidth / 2
        let h = metrics.outerHeight
        return ZStack {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(fill)
                .frame(width: 2.5, height: max(14, h * 0.036))
                .offset(x: -(halfW + 1.2), y: -h * 0.26)

            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(fill)
                .frame(width: 2.5, height: max(26, h * 0.072))
                .offset(x: -(halfW + 1.2), y: -h * 0.175)

            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(fill)
                .frame(width: 2.5, height: max(26, h * 0.072))
                .offset(x: -(halfW + 1.2), y: -h * 0.085)

            Button {
                simulatorControl { controller.session?.pressLock() }
            } label: {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(fill)
                    .frame(width: 2.5, height: max(38, h * 0.105))
                    .padding(.leading, 3)
                    .frame(width: 20, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isStreaming)
            .help(isStreaming ? String(localized: "Lock") : disconnectedReason)
            .accessibilityLabel(String(localized: "Lock"))
            .offset(x: halfW + 6.95, y: -h * 0.145)
        }
    }

    private var overlayStateView: some View {
        ZStack {
            K9Surface.canvasBackground(.dark)

            switch streamState {
            case .connecting, .idle:
                K9LoadingRow(message: String(localized: "Connecting to simulator…"))

            case .booting:
                K9LoadingRow(message: String(localized: "Booting simulator…"))

            case .shutdown:
                K9EmptyState(
                    symbolName: "iphone.slash",
                    title: String(localized: "Simulator Is Off"),
                    message: String(localized: "Boot it to see its screen here.")
                ) {
                    Button {
                        controller.session?.bootAndConnect()
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Boot Simulator"), symbolName: "power")
                    }
                }

            case .unavailable(let reason):
                K9EmptyState(
                    symbolName: "exclamationmark.triangle.fill",
                    title: String(localized: "Couldn't show the simulator"),
                    message: reason
                ) {
                    K9FlowLayout(spacing: 8, lineSpacing: 8, centersLines: true) {
                        Button(action: reconnect) {
                            K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
                        }
                        Button(action: openInSimulatorApp) {
                            K9ActionButtonLabel(
                                title: String(localized: "Open in Simulator.app"),
                                symbolName: "arrow.up.forward.app"
                            )
                        }
                    }
                }

            case .streaming:
                EmptyView()
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var controlFooter: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(streamStatusSummary)
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Text(verbatim: String(udid.prefix(8)))
                    .font(.k9(.micro, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                K9IconButton(
                    symbolName: "house",
                    label: String(localized: "Home"),
                    disabledReason: disconnectedReason
                ) {
                    simulatorControl { controller.session?.pressHome(useClassicButton: isClassicHomeButton) }
                }
                .disabled(!isStreaming)

                K9IconButton(
                    symbolName: "lock",
                    label: String(localized: "Lock"),
                    disabledReason: disconnectedReason
                ) {
                    simulatorControl { controller.session?.pressLock() }
                }
                .disabled(!isStreaming)

                K9IconButton(
                    symbolName: "camera",
                    label: String(localized: "Copy Screenshot"),
                    disabledReason: disconnectedReason,
                    action: copyScreenshot
                )
                .disabled(!isStreaming)

                K9IconButton(
                    symbolName: "arrow.up.forward.app",
                    label: String(localized: "Open in Simulator.app"),
                    action: openInSimulatorApp
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func copyScreenshot() {
        if let demoScreen {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([demoScreen.image])
            store.noticeMessage = String(localized: "Simulator screenshot copied to clipboard")
        } else if controller.session?.copyScreenshotToClipboard() == true {
            store.noticeMessage = String(localized: "Simulator screenshot copied to clipboard")
        }
    }

    private func openInSimulatorApp() {
        simulatorControl { K9SimulatorBridge.shared.openInSimulatorApp(udid: udid) }
    }

    private var isStreaming: Bool {
        if case .streaming = streamState { return true }
        return false
    }

    private var isConnecting: Bool {
        switch streamState {
        case .idle, .connecting, .booting: return true
        case .shutdown, .streaming, .unavailable: return false
        }
    }

    private var disconnectedReason: String {
        String(localized: "The simulator is not connected.")
    }

    private var busyLease: SimulatorLease? {
        guard isStreaming, let activeLease, activeLease.isBusy else { return nil }
        return activeLease
    }

    private var statusTone: K9StatusTone {
        busyLease?.tone ?? streamState.tone
    }

    private var statusLabel: String {
        busyLease?.displayLabel ?? streamState.displayLabel
    }

    private var streamStatusSummary: String {
        if case .streaming(let width, let height) = streamState {
            return "\(streamState.displayLabel) · \(width)×\(height)"
        }
        return streamState.displayLabel
    }
}
