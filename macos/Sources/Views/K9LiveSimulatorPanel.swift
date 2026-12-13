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
    @State private var hoveredButton: String?
    @State private var showDevicePicker = false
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
        if let name = activeLease?.name {
            return name.replacingOccurrences(of: "Heeler ", with: "")
        }
        return String(udid.prefix(8))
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
            controller.streamState = .unavailable(K9DemoMode.unavailableMessage("The Simulator stream"))
        }
    }

    private func simulatorControl(_ action: () -> Void) {
        guard !K9DemoMode.isEnabled else {
            store.errorMessage = K9DemoMode.unavailableMessage("Simulator control")
            return
        }
        action()
    }

    private var panelHeader: some View {
        HStack(alignment: .center, spacing: 6) {
            Button {
                if store.simulators.count > 1 {
                    showDevicePicker.toggle()
                }
            } label: {
                HStack(alignment: .center, spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6.5, height: 6.5)
                    Text(displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if store.simulators.count > 1 {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(K9TextColor.tertiary)
                    }
                }
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hoveredButton == "picker" && store.simulators.count > 1 ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                hoveredButton = hovering ? "picker" : (hoveredButton == "picker" ? nil : hoveredButton)
            }
            .popover(isPresented: $showDevicePicker, arrowEdge: .bottom) {
                simulatorPickerPopover
            }

            Spacer(minLength: 4)

            if let taskId = activeLease?.taskId, let task = store.task(for: taskId) {
                Button {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        store.jumpToTaskDetail(task)
                    }
                } label: {
                    Text(taskId)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(K9Hue.blue.textColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(K9Hue.blue.softFillColor))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Jump to \(taskId)"))
            }

            Button {
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    store.closeSimulator()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(hoveredButton == "close" ? Color.primary : K9TextColor.secondary)
                    .frame(width: 24, height: 24, alignment: .center)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(hoveredButton == "close" ? K9Surface.hoverFill(colorScheme) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                hoveredButton = hovering ? "close" : (hoveredButton == "close" ? nil : hoveredButton)
            }
            .accessibilityLabel(String(localized: "Close Simulator"))
            .help(String(localized: "Close Simulator Panel"))
        }
        .padding(.horizontal, 10)
        .frame(height: K9Surface.topChromeHeight)
        .background(K9WindowDragArea())
    }

    private var simulatorPickerPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(store.simulators) { sim in
                let friendly = sim.name.replacingOccurrences(of: "Heeler ", with: "")
                let isSelected = sim.udid.caseInsensitiveCompare(udid) == .orderedSame
                Button {
                    showDevicePicker = false
                    store.openSimulator(sim.udid)
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(sim.isBusy ? K9Hue.blue.symbolColor : K9Hue.green.symbolColor)
                            .frame(width: 6.5, height: 6.5)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(friendly)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let taskId = sim.taskId {
                                Text(taskId)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(K9TextColor.secondary)
                            } else {
                                Text(String(sim.udid.prefix(8)))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(K9TextColor.tertiary)
                            }
                        }
                        Spacer(minLength: 10)
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 14, height: 14, alignment: .center)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .frame(minWidth: 220)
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
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.55 : 0.22), radius: 18, x: 0, y: 8)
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
                    .padding(.horizontal, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isStreaming)
            .offset(x: halfW + 1.2, y: -h * 0.145)
            .help(String(localized: "Lock"))
        }
    }

    @ViewBuilder
    private var overlayStateView: some View {
        VStack(spacing: 12) {
            switch streamState {
            case .connecting, .idle:
                ProgressView()
                    .controlSize(.regular)
                Text("Connecting to Simulator...")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)

            case .booting:
                ProgressView()
                    .controlSize(.regular)
                Text("Booting Simulator...")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)

            case .shutdown:
                Image(systemName: "iphone.slash")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(K9TextColor.secondary)
                Text("Simulator is Shutdown")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(displayName)
                    .font(.system(size: 11.5))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    controller.session?.bootAndConnect()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Boot Simulator"),
                        symbolName: "power",
                        iconSize: 11,
                        fontSize: 12,
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .padding(.top, 4)

            case .unavailable(let reason):
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(K9Hue.amber.symbolColor)
                Text("Unable to Stream Simulator")
                    .font(.system(size: 13, weight: .semibold))
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                Button("Open in Simulator.app") {
                    simulatorControl { K9SimulatorBridge.shared.openInSimulatorApp(udid: udid) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

            case .streaming:
                EmptyView()
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 14 / 255, green: 14 / 255, blue: 16 / 255))
    }

    private var controlFooter: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                footerActionButton(
                    id: "home",
                    symbol: "house",
                    title: String(localized: "Home"),
                    disabled: !isStreaming
                ) {
                    simulatorControl { controller.session?.pressHome(useClassicButton: isClassicHomeButton) }
                }

                footerActionButton(
                    id: "lock",
                    symbol: "lock",
                    title: String(localized: "Lock"),
                    disabled: !isStreaming
                ) {
                    simulatorControl { controller.session?.pressLock() }
                }

                footerActionButton(
                    id: "copy",
                    symbol: "camera",
                    title: String(localized: "Screenshot"),
                    disabled: !isStreaming
                ) {
                    if let demoScreen {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([demoScreen.image])
                        store.noticeMessage = String(localized: "Simulator screenshot copied to clipboard")
                    } else if controller.session?.copyScreenshotToClipboard() == true {
                        store.noticeMessage = String(localized: "Simulator screenshot copied to clipboard")
                    }
                }

                footerActionButton(
                    id: "external",
                    symbol: "arrow.up.forward.square",
                    title: String(localized: "Simulator.app"),
                    disabled: false
                ) {
                    simulatorControl { K9SimulatorBridge.shared.openInSimulatorApp(udid: udid) }
                }
            }

            HStack(spacing: 6) {
                Text(streamStatusSummary)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                Spacer()
                Text(String(udid.prefix(8)))
                    .font(.system(size: 10, weight: .regular, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func footerActionButton(
        id: String,
        symbol: String,
        title: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredButton == id && !disabled
        return Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
        .onHover { hovering in
            hoveredButton = hovering ? id : (hoveredButton == id ? nil : hoveredButton)
        }
    }

    private var isStreaming: Bool {
        if case .streaming = streamState { return true }
        return false
    }

    private var statusDotColor: Color {
        switch streamState {
        case .streaming:
            return activeLease?.isBusy == true ? K9Hue.blue.symbolColor : K9Hue.green.symbolColor
        case .connecting, .booting:
            return K9Hue.amber.symbolColor
        case .shutdown, .idle, .unavailable:
            return K9TextColor.tertiary
        }
    }

    private var streamStatusSummary: String {
        switch streamState {
        case .streaming(let w, let h):
            return String(localized: "Live · \(String(w))×\(String(h))")
        case .connecting, .idle:
            return String(localized: "Connecting...")
        case .booting:
            return String(localized: "Booting...")
        case .shutdown:
            return String(localized: "Shutdown")
        case .unavailable:
            return String(localized: "Unavailable")
        }
    }
}
