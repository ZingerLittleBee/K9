import GhosttyTerminal
import SwiftUI

struct LiveRexPaneHeader: View {
    static var scaledHeight: CGFloat {
        K9TextScale.shared.scaled(36)
    }

    @Bindable var store: K9Store
    @Bindable var manager: K9TerminalManager
    let tabId: String
    let paneId: String
    let descriptor: K9TerminalDescriptor?
    @ObservedObject var session: K9TerminalSession
    @ObservedObject var viewState: TerminalViewState
    let isFocusedPane: Bool
    let isHovered: Bool
    let isZoomed: Bool
    let paneCount: Int
    let width: CGFloat
    let onToggleTerminalList: (() -> Void)?

    @Environment(\.controlActiveState) private var controlActiveState

    private enum Tool: CaseIterable {
        case openTask
        case splitRight
        case splitDown
        case openInRex
        case zoom
        case close

        var retentionRank: Int {
            switch self {
            case .close: return 0
            case .zoom: return 1
            case .splitRight: return 2
            case .splitDown: return 3
            case .openTask: return 4
            case .openInRex: return 5
            }
        }
    }

    private struct PaneTitle {
        let name: String
        let detail: String?

        var text: String {
            [name, detail].compactMap { $0 }.joined(separator: " ")
        }
    }

    private static let toolSide: CGFloat = 22
    private static let minimumTitleWidth: CGFloat = 110

    private var windowMeta: K9LiveRexWindowMeta? {
        store.liveRexWindowMeta(for: tabId)
    }

    private var hasKeyboardFocus: Bool {
        viewState.isFocused && controlActiveState == .key
    }

    private var paneMeta: K9LiveRexPaneMeta? {
        session.resolvedBlockId.flatMap { windowMeta?.panesByBlockId[$0] }
    }

    private var linkedTask: TaskRecord? {
        descriptor?.matchedTaskId.flatMap { store.task(for: $0) }
    }

    private var remoteHostSection: K9RemoteHostSection? {
        manager.remoteHostSections.first { $0.host == session.kind.rexHost }
    }

    private var remoteHostLabel: String? {
        remoteHostSection?.label
    }

    private var programKey: String? {
        if session.kind.isRex {
            return paneMeta?.programKey
        }
        return K9TerminalManager.detectedAgentArtwork(fromTitle: viewState.title)?.key
    }

    private var isMuted: Bool {
        store.isLiveRexTabMuted(tabId)
    }

    private var status: LiveRexTrailingStatus? {
        let linkedIndicator = paneCount == 1
            ? descriptor?.matchedTaskId.flatMap { store.agentIndicator(for: $0) }
            : nil
        let effectiveLinkedIndicator: K9AgentIndicator? = {
            guard let linkedIndicator else { return nil }
            if isMuted, case .replied = linkedIndicator {
                return nil
            }
            return linkedIndicator
        }()
        return LiveRexTrailingStatus.resolve(
            agentStatus: paneMeta?.agentStatus,
            isDoneUnread: false,
            linkedTaskIndicator: effectiveLinkedIndicator
        )
    }

    private var title: PaneTitle {
        if paneCount == 1 {
            if windowMeta?.isCustomLabel == true,
               let customTitle = windowMeta?.displayTitle,
               !customTitle.isEmpty
            {
                return PaneTitle(name: customTitle, detail: nil)
            }
            if let customTitle = descriptor?.customTitle, !customTitle.isEmpty {
                return PaneTitle(name: customTitle, detail: nil)
            }
        }
        if let name = paneMeta?.name {
            return PaneTitle(name: name, detail: paneMeta?.detail)
        }
        let reported = viewState.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .localShell(_, let initialDirectory) = session.kind {
            let isBareDirectory = reported.isEmpty || reported.hasPrefix("~") || reported.hasPrefix("/")
            guard isBareDirectory else {
                return PaneTitle(name: reported, detail: nil)
            }
            let directory = K9TerminalPathNormalizer.normalizeWorkingDirectory(viewState.workingDirectory)
                ?? initialDirectory
            return PaneTitle(
                name: Self.loginShellName,
                detail: K9TerminalPathNormalizer.abbreviatingHome(in: directory)
            )
        }
        return PaneTitle(name: reported.isEmpty ? (descriptor?.title ?? "") : reported, detail: nil)
    }

    private static let loginShellName: String = {
        let path = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        return (path as NSString).lastPathComponent
    }()

    private var availableTools: [Tool] {
        Tool.allCases.filter { tool in
            switch tool {
            case .openTask: return linkedTask != nil
            case .openInRex: return session.kind.rexHost?.isLocal == true
            case .zoom: return paneCount > 1
            case .splitRight, .splitDown, .close: return true
            }
        }
    }

    private var visibleTools: [Tool] {
        let available = availableTools
        let capacity = max(1, Int((width - Self.minimumTitleWidth) / Self.toolSide))
        guard available.count > capacity else { return available }
        let kept = available.sorted { $0.retentionRank < $1.retentionRank }.prefix(capacity)
        return available.filter { kept.contains($0) }
    }

    var body: some View {
        let isDark = K9TerminalHex.luminance(viewState.backgroundColor) < 128
        let title = title
        let toolOpacity = isHovered || hasKeyboardFocus ? 1 : 0.65

        HStack(spacing: 8) {
            if let onToggleTerminalList {
                K9IconButton(
                    symbolName: "list.bullet",
                    label: String(localized: "Show Terminal List"),
                    shortcut: "⌘B",
                    size: .compact,
                    action: onToggleTerminalList
                )
                .padding(.leading, -5)
            }

            HStack(spacing: 6) {
                LiveRexProgramGlyph(programKey: programKey, size: 14)
                    .foregroundStyle(K9TextColor.primary)

                HStack(spacing: 6) {
                    Text(verbatim: title.name)
                        .foregroundStyle(K9TextColor.primary)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                    if let detail = title.detail {
                        Text(verbatim: detail)
                            .foregroundStyle(K9TextColor.tertiary)
                            .truncationMode(.middle)
                    }
                }
                .font(.k9(.caption, weight: .medium))
                .lineLimit(1)
            }
            .contentShape(Rectangle())
            .help(helpText(title: title))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: [title.text, remoteHostLabel].compactMap { $0 }.joined(separator: ", ")))
            .accessibilityAddTraits(isFocusedPane ? [.isHeader, .isSelected] : .isHeader)
            .accessibilityAction(named: Text("Focus Pane")) {
                manager.activatePane(tabId: tabId, paneId: paneId)
            }

            indicators

            Spacer(minLength: 0)

            if isFocusedPane || isHovered {
                HStack(spacing: 0) {
                    ForEach(visibleTools, id: \.self) { tool in
                        let unavailableReason = disabledReason(for: tool)
                        K9IconButton(
                            symbolName: symbolName(for: tool),
                            label: label(for: tool),
                            shortcut: shortcut(for: tool),
                            size: .compact,
                            isOn: tool == .zoom && isZoomed,
                            disabledReason: unavailableReason
                        ) {
                            perform(tool)
                        }
                        .disabled(unavailableReason != nil)
                    }
                }
                .fixedSize()
                .opacity(toolOpacity)
                .animation(K9Motion.hoverEase, value: toolOpacity)
                .transition(.opacity)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(K9Motion.hoverEase, value: isHovered)
        .background(Color(viewState.backgroundColor))
        .environment(\.colorScheme, isDark ? .dark : .light)
        .contentShape(Rectangle())
        .onTapGesture {
            manager.activatePane(tabId: tabId, paneId: paneId)
        }
        .contextMenu {
            contextMenuItems
        }
    }

    @ViewBuilder
    private var indicators: some View {
        if let section = remoteHostSection {
            K9MetaTag(text: section.label, symbolName: section.symbolName)
                .accessibilityHidden(true)
        }
        if isMuted {
            Image(systemName: "speaker.slash")
                .font(.k9Icon(K9IconSize.compact, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .help(String(localized: "Muted"))
                .accessibilityLabel(String(localized: "Muted"))
        }
        if let status {
            K9AgentIndicatorView(mark: status.mark, label: status.label, message: status.message)
        }
        if session.kind.isRex, session.isSizeControlledElsewhere {
            Image(systemName: "rectangle.on.rectangle")
                .font(.k9Icon(K9IconSize.compact, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .help(String(localized: "Size controlled by another Rex client"))
                .accessibilityLabel(String(localized: "Size controlled by another Rex client"))
        }
        if session.kind.isRex, session.hasExited {
            let exited = K9TerminalPaneState.exited
            K9StatusBadge(text: exited.displayLabel, tone: exited.tone, symbolName: exited.symbolName)
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        if linkedTask != nil {
            menuButton(.openTask)
            Divider()
        }
        menuButton(.splitRight)
        menuButton(.splitDown)
        if paneCount > 1 {
            menuButton(.zoom)
        }
        if session.kind.isRex {
            Divider()
            Button {
                session.resync()
            } label: {
                Label("Resync Terminal", systemImage: "arrow.clockwise")
            }
            .disabled(session.hasExited)
            if session.kind.rexHost?.isLocal == true {
                menuButton(.openInRex)
            }
        }
        Divider()
        menuButton(.close)
    }

    private func menuButton(_ tool: Tool) -> some View {
        Button(role: tool == .close ? .destructive : nil) {
            perform(tool)
        } label: {
            Label(label(for: tool), systemImage: symbolName(for: tool))
        }
        .disabled(disabledReason(for: tool) != nil)
    }

    private func disabledReason(for tool: Tool) -> String? {
        guard tool == .openInRex, !K9DemoMode.isEnabled else { return nil }
        return store.offlineReason
    }

    private func perform(_ tool: Tool) {
        switch tool {
        case .openTask:
            guard let linkedTask else { return }
            store.jumpToTaskDetail(linkedTask)
        case .openInRex:
            guard case .rex(let host, let sessionId, _, let windowId, _) = session.kind, host.isLocal else { return }
            let label = windowMeta?.displayTitle ?? descriptor?.title ?? title.text
            Task {
                await store.openRexWindowInExternalApp(
                    sessionId: sessionId,
                    windowId: windowId,
                    label: label
                )
            }
        case .zoom:
            manager.togglePaneZoom(tabId: tabId, paneId: paneId)
        case .splitRight, .splitDown:
            manager.activatePane(tabId: tabId, paneId: paneId)
            manager.splitActivePane(direction: tool == .splitRight ? .horizontal : .vertical)
        case .close:
            manager.activatePane(tabId: tabId, paneId: paneId)
            manager.requestCloseActivePane()
        }
    }

    private func symbolName(for tool: Tool) -> String {
        switch tool {
        case .openTask: return "arrow.right.circle"
        case .splitRight: return "rectangle.split.2x1"
        case .splitDown: return "rectangle.split.1x2"
        case .openInRex: return "arrow.up.forward.app"
        case .zoom:
            return isZoomed
                ? "arrow.down.right.and.arrow.up.left"
                : "arrow.up.left.and.arrow.down.right"
        case .close: return "xmark"
        }
    }

    private func label(for tool: Tool) -> String {
        switch tool {
        case .openTask: return String(localized: "Open Task")
        case .splitRight: return String(localized: "Split Right")
        case .splitDown: return String(localized: "Split Down")
        case .openInRex: return String(localized: "Open in Rex.app")
        case .zoom: return isZoomed ? String(localized: "Restore Splits") : String(localized: "Zoom Pane")
        case .close: return paneCount > 1 ? String(localized: "Close Pane") : String(localized: "Close Terminal")
        }
    }

    private func shortcut(for tool: Tool) -> String? {
        switch tool {
        case .splitRight: return "⌘D"
        case .splitDown: return "⇧⌘D"
        case .close: return "⌘W"
        case .openTask, .openInRex, .zoom: return nil
        }
    }

    private func helpText(title: PaneTitle) -> String {
        var context: [String] = []
        if let remoteHostLabel {
            context.append(remoteHostLabel)
        }
        if let sessionLabel = descriptor?.sessionLabel, !sessionLabel.isEmpty {
            context.append(sessionLabel)
        }
        if let size = viewState.surfaceSize, size.columns > 0, size.rows > 0 {
            context.append("\(size.columns)×\(size.rows)")
        }
        guard !context.isEmpty else { return title.text }
        return "\(title.text)\n\(context.joined(separator: " · "))"
    }
}

struct LiveRexProgramGlyph: View {
    let programKey: String?
    let size: CGFloat

    static func isKnown(_ programKey: String?) -> Bool {
        K9HarnessMark.artwork(for: programKey) != nil || LiveRexProgramSymbol.name(for: programKey) != nil
    }

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        Group {
            if let artwork = K9HarnessMark.artwork(for: programKey) {
                Image(artwork.templateName)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else if let symbolName = LiveRexProgramSymbol.name(for: programKey) {
                Image(systemName: symbolName)
                    .font(.system(size: side * 0.86, weight: .medium))
            } else {
                LiveRexPromptShape()
                    .stroke(style: StrokeStyle(lineWidth: side * 0.1, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

private struct LiveRexPromptShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.2))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.4, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.08, y: rect.minY + rect.height * 0.8))
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.5, y: rect.minY + rect.height * 0.8))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.94, y: rect.minY + rect.height * 0.8))
        return path
    }
}

enum LiveRexProgramSymbol {
    static func name(for programKey: String?) -> String? {
        switch programKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "pnpm", "npm", "yarn", "bun", "npx", "pnpx", "corepack", "vite", "next", "turbo":
            return "cube.box"
        case "node", "nodejs", "deno", "tsx", "ts-node", "python", "python3", "uv", "pytest", "ipython", "pip", "pip3", "go":
            return "chevron.left.forwardslash.chevron.right"
        case "cargo", "rustc", "rustup", "make", "cmake", "xcodebuild", "swift", "gradle", "mvn":
            return "hammer"
        case "docker", "orb", "orbstack", "podman", "kubectl", "k9s":
            return "cube"
        case "nvim", "vim", "vi", "hx", "helix", "nano", "emacs":
            return "doc.text"
        case "git", "lazygit", "gh", "tig", "jj":
            return "arrow.triangle.branch"
        case "ssh", "mosh", "mosh-client":
            return "network"
        case "sqlite3", "psql", "mysql", "redis-cli", "mongosh":
            return "cylinder"
        default:
            return nil
        }
    }
}
