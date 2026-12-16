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
    private static let viewportToolbarHeight: CGFloat = 34

    @Bindable var store: K9Store
    let taskId: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var viewportPillNamespace
    @AppStorage("k9.livePreview.viewportPreset") private var storedViewportPreset: String = K9PreviewViewportPreset.desktop.rawValue
    @AppStorage("k9.livePreview.orientation") private var storedOrientation: String = K9PreviewOrientation.portrait.rawValue
    @State private var hoveredButton: String?
    @State private var reloadToken = 0

    private var task: TaskRecord? {
        store.task(for: taskId)
    }

    private var preview: WebPreview? {
        store.preview(forTaskId: taskId)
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

            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)

            GeometryReader { proxy in
                let stageSize = CGSize(
                    width: proxy.size.width,
                    height: max(0, proxy.size.height - Self.viewportToolbarHeight - 0.5)
                )
                let layout = K9PreviewViewportLayout.compute(
                    preset: viewportPreset,
                    orientation: orientation,
                    availableSize: stageSize
                )

                VStack(spacing: 0) {
                    viewportToolbar(panelWidth: proxy.size.width, layout: layout)

                    Rectangle()
                        .fill(K9Surface.columnSeam(colorScheme))
                        .frame(height: 0.5)

                    content(availableSize: stageSize, layout: layout)
                        .frame(width: stageSize.width, height: stageSize.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)

            footer
        }
        .background(K9Surface.sidebarBackground(colorScheme))
    }

    private var panelHeader: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6.5, height: 6.5)
                Text(task?.title ?? taskId)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .allowsHitTesting(false)

            Spacer(minLength: 4)

            if let task {
                Button {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        store.jumpToTaskDetail(task)
                    }
                } label: {
                    Text(taskId)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(K9Hue.blue.textColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(K9Hue.blue.softFillColor))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Jump to \(taskId)"))
            }

            if preview?.isRunning == true {
                headerButton(id: "reload", symbol: "arrow.clockwise", label: String(localized: "Reload Preview")) {
                    reloadToken += 1
                }
            }

            if let previewURL, preview?.isRunning == true {
                headerButton(id: "browser", symbol: "arrow.up.right.square", label: String(localized: "Open in Browser")) {
                    NSWorkspace.shared.open(previewURL)
                }
            }

            headerButton(id: "close", symbol: "xmark", label: String(localized: "Close Preview Panel")) {
                withAnimation(K9Motion.sidebarSpring(reduceMotion: reduceMotion)) {
                    store.closePreview()
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: K9Surface.topChromeHeight)
        .background(K9WindowDragArea())
    }

    private func viewportToolbar(panelWidth: CGFloat, layout: K9PreviewViewportLayout) -> some View {
        let showsPresetLabels = panelWidth >= 430
        let showsDesktopDimensions = panelWidth >= 470 && layout.logicalSize.width > 0 && layout.logicalSize.height > 0

        return HStack(alignment: .center, spacing: 6) {
            HStack(spacing: 2) {
                ForEach(K9PreviewViewportPreset.allCases) { preset in
                    viewportPresetButton(preset: preset, showsLabel: showsPresetLabels)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(K9Surface.inputFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )

            if viewportPreset.isFixedDevice {
                orientationButton
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }

            Spacer(minLength: 4)

            viewportReadout(layout: layout, showsDesktopDimensions: showsDesktopDimensions)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.viewportToolbarHeight)
        .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: viewportPreset)
        .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: orientation)
    }

    private func viewportPresetButton(preset: K9PreviewViewportPreset, showsLabel: Bool) -> some View {
        let isActive = viewportPreset == preset
        let hoverKey = "preset.\(preset.rawValue)"
        let isHovered = hoveredButton == hoverKey

        return Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                storedViewportPreset = preset.rawValue
            }
        } label: {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: preset.symbolName)
                    .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                if showsLabel {
                    Text(preset.shortLabel)
                        .font(isActive ? K9Type.captionSemibold : K9Type.caption)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(isActive ? Color.primary : (isHovered ? Color.primary : K9TextColor.secondary))
            .padding(.horizontal, showsLabel ? 7 : 6)
            .frame(height: 20)
            .background {
                ZStack {
                    if isHovered && !isActive {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(K9Surface.hoverFill(colorScheme))
                    }
                    if isActive {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.13) : Color.white)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                            )
                            .shadow(
                                color: colorScheme == .dark ? .clear : Color.black.opacity(0.06),
                                radius: 1,
                                x: 0,
                                y: 0.5
                            )
                            .matchedGeometryEffect(id: "activeViewportPreset", in: viewportPillNamespace)
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.96))
        .onHover { hovering in
            hoveredButton = hovering ? hoverKey : (hoveredButton == hoverKey ? nil : hoveredButton)
        }
        .accessibilityLabel(preset.accessibilityTitle)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .help(preset.accessibilityTitle)
    }

    private var orientationButton: some View {
        let isLandscape = orientation == .landscape
        let isHovered = hoveredButton == "orientation"
        let label = isLandscape
            ? String(localized: "Rotate to Portrait")
            : String(localized: "Rotate to Landscape")

        return Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                storedOrientation = orientation.toggled.rawValue
            }
        } label: {
            Image(systemName: "rotate.right")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(
                    isLandscape
                        ? Color.accentColor
                        : (isHovered ? Color.primary : K9TextColor.secondary)
                )
                .frame(width: 24, height: 24, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            isLandscape
                                ? Color.accentColor.opacity(0.14)
                                : (isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.95))
        .onHover { hovering in
            hoveredButton = hovering ? "orientation" : (hoveredButton == "orientation" ? nil : hoveredButton)
        }
        .accessibilityLabel(label)
        .help(label)
    }

    private func viewportReadout(layout: K9PreviewViewportLayout, showsDesktopDimensions: Bool) -> some View {
        HStack(spacing: 4) {
            if layout.isDeviceFrame {
                Text(layout.dimensionsLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Text("·")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(layout.zoomLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
            } else {
                Text(String(localized: "Fill"))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                if showsDesktopDimensions {
                    Text("·")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                    Text(layout.dimensionsLabel)
                        .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .help(
            layout.isDeviceFrame
                ? String(localized: "\(viewportPreset.shortLabel) · \(layout.dimensionsLabel) · \(layout.zoomLabel) · Mobile Safari UA")
                : String(localized: "Desktop Fill · Default User Agent")
        )
    }

    private func headerButton(id: String, symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(hoveredButton == id ? Color.primary : K9TextColor.secondary)
                .frame(width: 24, height: 24, alignment: .center)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hoveredButton == id ? K9Surface.hoverFill(colorScheme) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredButton = hovering ? id : (hoveredButton == id ? nil : hoveredButton)
        }
        .accessibilityLabel(label)
        .help(label)
    }

    @ViewBuilder
    private func content(availableSize: CGSize, layout: K9PreviewViewportLayout) -> some View {
        if let preview, preview.isRunning, let previewURL {
            previewStage(url: previewURL, availableSize: availableSize, layout: layout)
        } else if let preview, preview.isStarting {
            placeholder(symbol: nil, title: String(localized: "Starting the preview…"), detail: preview.command)
        } else if let preview, preview.isFailed {
            failurePlaceholder(preview)
        } else {
            placeholder(symbol: "globe", title: String(localized: "The preview is not running"), detail: stoppedDetail, showsStart: true)
        }
    }

    private func previewStage(url: URL, availableSize: CGSize, layout: K9PreviewViewportLayout) -> some View {
        ZStack {
            if layout.isDeviceFrame {
                K9Surface.sidebarBackground(colorScheme)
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
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.50 : 0.20),
                radius: 16,
                x: 0,
                y: 7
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

    private func placeholder(symbol: String?, title: String, detail: String?, showsStart: Bool = false) -> some View {
        VStack(spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(K9TextColor.tertiary)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(title)
                .font(K9Type.sectionTitle)
                .foregroundStyle(.primary)
            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if showsStart {
                startButton
                    .padding(.top, 2)
            }
        }
        .padding(24)
        .frame(maxWidth: 380)
    }

    private func failurePlaceholder(_ preview: WebPreview) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(K9Hue.red.symbolColor)
            Text(String(localized: "The preview stopped with an error"))
                .font(K9Type.sectionTitle)
                .foregroundStyle(.primary)
            if let error = preview.error, !error.isEmpty {
                Text(error)
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let tail = preview.logTail, !tail.isEmpty {
                Text(tail)
                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(12)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                    )
            }
            HStack(spacing: 8) {
                startButton
                if let tail = preview.logTail, !tail.isEmpty {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: preview.logPath))
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Open Log"),
                            symbolName: "doc.text",
                            iconSize: 10.5,
                            fontSize: 11.5,
                            weight: .medium
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.top, 2)
        }
        .padding(24)
        .frame(maxWidth: 460)
    }

    @ViewBuilder
    private var startButton: some View {
        if canStart, let task {
            Button {
                Task { await store.startPreview(task) }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Start Preview"),
                    symbolName: "play.fill",
                    iconSize: 11,
                    fontSize: 11.5,
                    weight: .semibold
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(preview?.url ?? String(localized: "No port leased yet"))
                .font(.system(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            if let preview, preview.isActive, let task {
                Button {
                    Task { await store.stopPreview(task) }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Stop Preview"),
                        symbolName: "stop.fill",
                        iconSize: 10,
                        fontSize: 11,
                        weight: .medium
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private var statusDotColor: Color {
        switch preview?.status {
        case "running":
            return K9Hue.green.symbolColor
        case "starting":
            return K9Hue.amber.symbolColor
        case "failed":
            return K9Hue.red.symbolColor
        default:
            return K9TextColor.tertiary
        }
    }
}
