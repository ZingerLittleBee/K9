import AppKit
import SwiftUI
import WebKit

private enum K9PreviewOrientation: String, Equatable {
    case portrait
    case landscape

    var toggled: K9PreviewOrientation {
        self == .portrait ? .landscape : .portrait
    }
}

private enum K9PreviewViewportPreset: String, CaseIterable, Identifiable, Equatable {
    case desktop
    case phone
    case compactPhone
    case tablet

    var id: String { rawValue }

    var isFixedDevice: Bool {
        self != .desktop
    }

    var shortLabel: String {
        switch self {
        case .desktop:
            return String(localized: "Fill")
        case .phone:
            return String(localized: "Phone")
        case .compactPhone:
            return String(localized: "Compact")
        case .tablet:
            return String(localized: "Tablet")
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .desktop:
            return String(localized: "Desktop (Fill)")
        case .phone:
            return String(localized: "Phone (390 × 844)")
        case .compactPhone:
            return String(localized: "Compact Phone (375 × 667)")
        case .tablet:
            return String(localized: "Tablet (768 × 1024)")
        }
    }

    var symbolName: String {
        switch self {
        case .desktop:
            return "desktopcomputer"
        case .phone:
            return "iphone"
        case .compactPhone:
            return "iphone.gen1"
        case .tablet:
            return "ipad"
        }
    }

    var portraitSize: CGSize? {
        switch self {
        case .desktop:
            return nil
        case .phone:
            return CGSize(width: 390, height: 844)
        case .compactPhone:
            return CGSize(width: 375, height: 667)
        case .tablet:
            return CGSize(width: 768, height: 1024)
        }
    }

    func logicalSize(for orientation: K9PreviewOrientation) -> CGSize? {
        guard let portraitSize else { return nil }
        switch orientation {
        case .portrait:
            return portraitSize
        case .landscape:
            return CGSize(width: portraitSize.height, height: portraitSize.width)
        }
    }

    var customUserAgent: String? {
        switch self {
        case .desktop:
            return nil
        case .phone, .compactPhone:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        case .tablet:
            return "Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        }
    }

    var bezelWidth: CGFloat {
        switch self {
        case .desktop:
            return 0
        case .phone, .compactPhone:
            return 8
        case .tablet:
            return 10
        }
    }

    func screenCornerRadius(for zoomScale: CGFloat) -> CGFloat {
        switch self {
        case .desktop:
            return 0
        case .phone:
            return min(20, max(10, 20 * zoomScale))
        case .compactPhone:
            return min(8, max(4, 8 * zoomScale))
        case .tablet:
            return min(14, max(8, 14 * zoomScale))
        }
    }
}

private struct K9PreviewViewportLayout {
    let isDeviceFrame: Bool
    let logicalSize: CGSize
    let screenSize: CGSize
    let outerSize: CGSize
    let zoomScale: CGFloat
    let bezelWidth: CGFloat
    let screenCornerRadius: CGFloat
    let outerCornerRadius: CGFloat

    var zoomPercentage: Int {
        Int((zoomScale * 100).rounded())
    }

    var zoomLabel: String {
        "\(zoomPercentage)%"
    }

    var dimensionsLabel: String {
        "\(Int(logicalSize.width.rounded())) × \(Int(logicalSize.height.rounded()))"
    }

    static func compute(
        preset: K9PreviewViewportPreset,
        orientation: K9PreviewOrientation,
        availableSize: CGSize
    ) -> K9PreviewViewportLayout {
        let safeAvailable = CGSize(
            width: max(0, availableSize.width),
            height: max(0, availableSize.height)
        )

        guard let logical = preset.logicalSize(for: orientation) else {
            return K9PreviewViewportLayout(
                isDeviceFrame: false,
                logicalSize: safeAvailable,
                screenSize: safeAvailable,
                outerSize: safeAvailable,
                zoomScale: 1,
                bezelWidth: 0,
                screenCornerRadius: 0,
                outerCornerRadius: 0
            )
        }

        let matPadding: CGFloat = (safeAvailable.width < 340 || safeAvailable.height < 340) ? 12 : 20
        let bezel = preset.bezelWidth
        let maxScreenW = max(1, safeAvailable.width - (matPadding + bezel) * 2)
        let maxScreenH = max(1, safeAvailable.height - (matPadding + bezel) * 2)

        let rawScale = min(maxScreenW / logical.width, maxScreenH / logical.height)
        let clampedScale = max(0.1, min(1.0, rawScale))
        let screenW = max(1, floor(logical.width * clampedScale))
        let exactScale = max(0.1, screenW / logical.width)
        let screenH = max(1, logical.height * exactScale)
        let screenRadius = preset.screenCornerRadius(for: exactScale)

        return K9PreviewViewportLayout(
            isDeviceFrame: true,
            logicalSize: logical,
            screenSize: CGSize(width: screenW, height: screenH),
            outerSize: CGSize(width: screenW + bezel * 2, height: screenH + bezel * 2),
            zoomScale: exactScale,
            bezelWidth: bezel,
            screenCornerRadius: screenRadius,
            outerCornerRadius: screenRadius + bezel
        )
    }
}

struct K9PreviewWebView: NSViewRepresentable {
    let url: URL
    let reloadToken: Int
    var customUserAgent: String? = nil
    var pageZoom: CGFloat = 1

    final class Coordinator {
        var loadedURL: URL?
        var reloadToken = 0
        var appliedUserAgent: String?
        var hasAppliedUserAgent = false
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.isInspectable = true
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = customUserAgent
        webView.pageZoom = max(0.1, pageZoom)
        webView.load(URLRequest(url: url))
        context.coordinator.loadedURL = url
        context.coordinator.reloadToken = reloadToken
        context.coordinator.appliedUserAgent = customUserAgent
        context.coordinator.hasAppliedUserAgent = true
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let clampedZoom = max(0.1, pageZoom)
        if abs(webView.pageZoom - clampedZoom) > 0.001 {
            webView.pageZoom = clampedZoom
        }

        let userAgentChanged = !context.coordinator.hasAppliedUserAgent
            || context.coordinator.appliedUserAgent != customUserAgent
        if userAgentChanged {
            context.coordinator.hasAppliedUserAgent = true
            context.coordinator.appliedUserAgent = customUserAgent
            webView.customUserAgent = customUserAgent
        }

        if context.coordinator.loadedURL != url {
            context.coordinator.loadedURL = url
            context.coordinator.reloadToken = reloadToken
            webView.load(URLRequest(url: url))
        } else if userAgentChanged {
            context.coordinator.reloadToken = reloadToken
            if webView.url != nil {
                webView.reloadFromOrigin()
            } else {
                webView.load(URLRequest(url: url))
            }
        } else if context.coordinator.reloadToken != reloadToken {
            context.coordinator.reloadToken = reloadToken
            webView.reload()
        }
    }
}

struct K9LivePreviewPanel: View {
    static let width: CGFloat = 560

    @Bindable var store: K9Store
    let taskId: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("k9.livePreview.viewportPreset") private var storedViewportPreset: String = K9PreviewViewportPreset.desktop.rawValue
    @AppStorage("k9.livePreview.orientation") private var storedOrientation: String = K9PreviewOrientation.portrait.rawValue
    @State private var reloadToken = 0

    private var task: TaskRecord? {
        store.task(for: taskId)
    }

    private var preview: WebPreview? {
        store.preview(forTaskId: taskId)
    }

    private var isRunning: Bool {
        preview?.isRunning == true
    }

    private var viewportToolbarHeight: CGFloat {
        K9TextScale.shared.scaled(34)
    }

    private var previewURL: URL? {
        preview.flatMap { URL(string: $0.url) }
    }

    private var viewportPreset: K9PreviewViewportPreset {
        K9PreviewViewportPreset(rawValue: storedViewportPreset) ?? .desktop
    }

    private var orientation: K9PreviewOrientation {
        K9PreviewOrientation(rawValue: storedOrientation) ?? .portrait
    }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader

            GeometryReader { proxy in
                let stageSize = CGSize(
                    width: proxy.size.width,
                    height: max(0, proxy.size.height - viewportToolbarHeight - 0.5)
                )
                let layout = K9PreviewViewportLayout.compute(
                    preset: viewportPreset,
                    orientation: orientation,
                    availableSize: stageSize
                )

                VStack(spacing: 0) {
                    viewportToolbar(panelWidth: proxy.size.width, layout: layout)

                    Rectangle()
                        .fill(K9Surface.hairlineBorder(colorScheme))
                        .frame(height: 0.5)

                    content(availableSize: stageSize, layout: layout)
                        .frame(width: stageSize.width, height: stageSize.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(K9Surface.hairlineBorder(colorScheme))
                .frame(height: 0.5)

            footer
        }
        .background(K9Surface.panelBackground(colorScheme))
    }

    private var panelHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                statusMark
                Text(task?.title ?? String(localized: "Preview"))
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 0)

            if let task {
                Button {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        store.jumpToTaskDetail(task)
                    }
                } label: {
                    K9LinkTag(text: task.displayTagWithoutRepo)
                }
                .buttonStyle(K9TagButtonStyle())
                .help(String(localized: "Open Task"))
                .accessibilityLabel(
                    Text(verbatim: [String(localized: "Open Task"), task.displayTagWithoutRepo].joined(separator: ", "))
                )
            }

            HStack(spacing: 4) {
                K9IconButton(
                    symbolName: "arrow.clockwise",
                    label: String(localized: "Reload Preview"),
                    disabledReason: String(localized: "Preview Not Running")
                ) {
                    reloadToken += 1
                }
                .disabled(!isRunning)

                K9IconButton(
                    symbolName: "arrow.up.right.square",
                    label: String(localized: "Open in Browser"),
                    disabledReason: String(localized: "Preview Not Running")
                ) {
                    guard let previewURL else { return }
                    NSWorkspace.shared.open(previewURL)
                }
                .disabled(!isRunning || previewURL == nil)

                K9IconButton(symbolName: "xmark", label: String(localized: "Close Preview Panel")) {
                    withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                        store.closePreview()
                    }
                }
            }
        }
        .padding(.leading, K9Layout.raisedInset)
        .padding(.trailing, 8)
        .frame(height: K9Surface.topChromeHeight)
        .background(K9WindowDragArea())
    }

    private var statusMark: some View {
        let label = preview?.displayLabel ?? String(localized: "Preview Not Running")
        return ZStack {
            if preview?.isStarting == true {
                K9Spinner()
            } else {
                Circle()
                    .fill((preview?.tone ?? .gray).symbolColor)
                    .k9IconSlot(7, height: 7)
            }
        }
        .help(label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func viewportToolbar(panelWidth: CGFloat, layout: K9PreviewViewportLayout) -> some View {
        let showsDesktopDimensions = panelWidth >= K9TextScale.shared.scaled(490)
            && layout.logicalSize.width > 0
            && layout.logicalSize.height > 0

        return HStack(alignment: .center, spacing: 8) {
            K9SegmentedControl(
                options: K9PreviewViewportPreset.allCases.map { preset in
                    K9SegmentOption(
                        id: preset.id,
                        title: preset.shortLabel,
                        symbolName: preset.symbolName,
                        help: preset.accessibilityTitle
                    )
                },
                selection: viewportPreset.id,
                height: 20,
                showsTitles: panelWidth >= K9TextScale.shared.scaled(450)
            ) { id in
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    storedViewportPreset = id
                }
            }

            if viewportPreset.isFixedDevice {
                orientationButton
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
            }

            Spacer(minLength: 0)

            viewportReadout(layout: layout, showsDesktopDimensions: showsDesktopDimensions)
        }
        .padding(.leading, K9Layout.raisedInset - K9SegmentedControl.compactInset)
        .padding(.trailing, K9Layout.raisedInset)
        .frame(height: viewportToolbarHeight)
        .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: viewportPreset)
        .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: orientation)
    }

    private var orientationButton: some View {
        let isLandscape = orientation == .landscape
        return K9IconButton(
            symbolName: "rotate.right",
            label: isLandscape ? String(localized: "Rotate to Portrait") : String(localized: "Rotate to Landscape"),
            size: .compact,
            isOn: isLandscape
        ) {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                storedOrientation = orientation.toggled.rawValue
            }
        }
    }

    private func viewportReadout(layout: K9PreviewViewportLayout, showsDesktopDimensions: Bool) -> some View {
        var parts = layout.isDeviceFrame
            ? [layout.dimensionsLabel, layout.zoomLabel]
            : [viewportPreset.shortLabel]
        if !layout.isDeviceFrame, showsDesktopDimensions {
            parts.append(layout.dimensionsLabel)
        }
        return Text(verbatim: parts.joined(separator: " · "))
            .font(.k9(.meta))
            .monospacedDigit()
            .foregroundStyle(K9TextColor.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .help(
                layout.isDeviceFrame
                    ? String(localized: "\(viewportPreset.shortLabel) · \(layout.dimensionsLabel) · \(layout.zoomLabel) · Mobile Safari user agent")
                    : String(localized: "Desktop · Default user agent")
            )
    }

    @ViewBuilder
    private func content(availableSize: CGSize, layout: K9PreviewViewportLayout) -> some View {
        if let preview, preview.isRunning, let previewURL {
            previewStage(url: previewURL, availableSize: availableSize, layout: layout)
        } else if let preview, preview.isFailed {
            failureState(preview)
        } else if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "globe",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "The preview opens here once the K9 server is running.")
            )
        } else if store.snapshot == nil {
            K9Spinner(size: .area)
        } else if let preview, preview.isStarting {
            VStack(spacing: 8) {
                K9LoadingRow(message: String(localized: "Starting the preview…"))
                if let command = preview.command, !command.isEmpty {
                    Text(verbatim: command)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .frame(maxWidth: 320)
                }
            }
            .padding(20)
        } else {
            K9EmptyState(
                symbolName: "globe",
                title: String(localized: "Preview Not Running"),
                message: stoppedDetail
                    ?? String(localized: "Start the preview to see this task's page here.")
            ) {
                startButton(title: String(localized: "Start Preview"), symbolName: "play.fill")
            }
        }
    }

    private func previewStage(url: URL, availableSize: CGSize, layout: K9PreviewViewportLayout) -> some View {
        ZStack {
            if layout.isDeviceFrame {
                K9Surface.panelBackground(colorScheme)
                deviceBezelBackground(layout: layout)
            }

            K9PreviewWebView(
                url: url,
                reloadToken: reloadToken,
                customUserAgent: viewportPreset.customUserAgent,
                pageZoom: layout.zoomScale
            )
            .frame(
                width: layout.isDeviceFrame ? layout.screenSize.width : nil,
                height: layout.isDeviceFrame ? layout.screenSize.height : nil
            )
            .frame(
                maxWidth: layout.isDeviceFrame ? nil : .infinity,
                maxHeight: layout.isDeviceFrame ? nil : .infinity
            )
            .clipShape(RoundedRectangle(cornerRadius: layout.screenCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: layout.screenCornerRadius, style: .continuous)
                    .strokeBorder(
                        layout.isDeviceFrame
                            ? (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.10))
                            : Color.clear,
                        lineWidth: 0.5
                    )
                    .allowsHitTesting(false)
            )
        }
        .frame(width: availableSize.width, height: availableSize.height)
        .clipped()
    }

    private func deviceBezelBackground(layout: K9PreviewViewportLayout) -> some View {
        let rimGradient = LinearGradient(
            colors: colorScheme == .dark
                ? [
                    Color(white: 0.42),
                    Color(white: 0.22),
                    Color(white: 0.32),
                    Color(white: 0.19),
                    Color(white: 0.36)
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

        return RoundedRectangle(cornerRadius: layout.outerCornerRadius, style: .continuous)
            .fill(
                colorScheme == .dark
                    ? Color(red: 12 / 255, green: 12 / 255, blue: 14 / 255)
                    : Color(red: 20 / 255, green: 20 / 255, blue: 23 / 255)
            )
            .frame(width: layout.outerSize.width, height: layout.outerSize.height)
            .overlay(
                RoundedRectangle(cornerRadius: layout.outerCornerRadius, style: .continuous)
                    .strokeBorder(rimGradient, lineWidth: 1.5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: max(0, layout.outerCornerRadius - 1.5), style: .continuous)
                    .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.08 : 0.12), lineWidth: 0.5)
                    .padding(1.5)
            )
            .allowsHitTesting(false)
    }

    private var stoppedDetail: String? {
        guard let task else { return nil }
        if task.repoPreviewCommand.isEmpty {
            return String(localized: "Set a preview command for this repository in Settings › Projects to start it from K9.")
        }
        if !hasWorktree {
            return String(localized: "This task has no worktree yet. Run it first.")
        }
        return nil
    }

    private var hasWorktree: Bool {
        guard let path = task?.worktreePath, !path.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    private var canStart: Bool {
        guard let task else { return false }
        return !task.repoPreviewCommand.isEmpty && hasWorktree
    }

    private func failureState(_ preview: WebPreview) -> some View {
        K9EmptyState(
            symbolName: "exclamationmark.triangle.fill",
            hue: .red,
            title: String(localized: "The preview stopped with an error"),
            message: preview.error ?? ""
        ) {
            VStack(spacing: 12) {
                if let tail = preview.logTail, !tail.isEmpty {
                    Text(verbatim: tail)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(12)
                        .multilineTextAlignment(.leading)
                        .textSelection(.enabled)
                        .padding(K9Layout.wellInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .k9WellSurface()
                        .frame(maxWidth: 420)
                }
                HStack(spacing: 8) {
                    if let tail = preview.logTail, !tail.isEmpty {
                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: preview.logPath))
                        } label: {
                            K9ActionButtonLabel(
                                title: String(localized: "Open Log"),
                                symbolName: "arrow.up.forward.app"
                            )
                        }
                        .buttonStyle(K9QuietButtonStyle())
                    }
                    startButton(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
                }
            }
        }
    }

    @ViewBuilder
    private func startButton(title: String, symbolName: String) -> some View {
        if canStart, let task {
            Button {
                Task { await store.startPreview(task) }
            } label: {
                K9ActionButtonLabel(
                    title: title,
                    symbolName: symbolName,
                    isLoading: store.isPerforming(.previewStart, on: task.id)
                )
            }
            .k9Disabled(store.offlineReason, when: store.isPerformingAction)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(preview?.url ?? String(localized: "No port assigned yet"))
                .font(.k9(.meta, design: preview == nil ? nil : .monospaced))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if let preview, preview.isActive, let task {
                Button {
                    Task { await store.stopPreview(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Stop Preview"),
                        symbolName: "stop.fill",
                        isLoading: store.isPerforming(.previewStop, on: task.id)
                    )
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
                .k9Disabled(store.offlineReason, when: store.isPerformingAction)
            }
        }
        .padding(.horizontal, K9Layout.raisedInset)
        .padding(.vertical, 8)
        .frame(minHeight: K9TextScale.shared.scaled(36))
    }
}
