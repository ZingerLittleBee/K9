import AppKit
import SwiftUI
import WebKit

struct K9PreviewWebView: NSViewRepresentable {
    let url: URL
    let reloadToken: Int

    final class Coordinator {
        var loadedURL: URL?
        var reloadToken = 0
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.isInspectable = true
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        context.coordinator.loadedURL = url
        context.coordinator.reloadToken = reloadToken
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if context.coordinator.loadedURL != url {
            context.coordinator.loadedURL = url
            context.coordinator.reloadToken = reloadToken
            webView.load(URLRequest(url: url))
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

    var body: some View {
        VStack(spacing: 0) {
            panelHeader

            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)

            content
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
    private var content: some View {
        if let preview, preview.isRunning, let previewURL {
            K9PreviewWebView(url: previewURL, reloadToken: reloadToken)
        } else if let preview, preview.isStarting {
            placeholder(symbol: nil, title: String(localized: "Starting the preview…"), detail: preview.command)
        } else if let preview, preview.isFailed {
            failurePlaceholder(preview)
        } else {
            placeholder(symbol: "globe", title: String(localized: "The preview is not running"), detail: stoppedDetail, showsStart: true)
        }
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
