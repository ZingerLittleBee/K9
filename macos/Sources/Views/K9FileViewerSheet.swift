import AppKit
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct K9FileViewerSheet: View {
    let initialTarget: K9FilePreviewTarget
    let onDismiss: () -> Void
    var onOpenTask: ((String) -> Void)? = nil
    var onOpenView: ((String) -> Void)? = nil
    var onNotice: ((String) -> Void)? = nil

    private enum MarkdownMode: String {
        case preview
        case source
    }

    private enum LoadState {
        case loading
        case code(K9LoadedTextFile)
        case markdown(K9LoadedTextFile)
        case image(K9LoadedImageFile)
        case pdf(K9LoadedPDFFile)
        case directory(K9LoadedDirectory)
        case binary(K9LoadedBinaryFile)
        case failure(K9FileLoadError)
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentTarget: K9FilePreviewTarget
    @State private var history: [K9FilePreviewTarget] = []
    @State private var loadState: LoadState = .loading
    @State private var loadNonce: Int = 0
    @State private var markdownMode: MarkdownMode
    @State private var wrapLines: Bool = false
    @State private var showHiddenFiles: Bool = false
    @State private var installedApps: [K9ExternalApp] = []
    @State private var copiedContent: Bool = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var activeMagnification: CGFloat = 1.0
    @State private var imageOffset: CGSize = .zero
    @State private var imageDragStart: CGSize?
    @State private var imageViewportSize: CGSize = .zero

    private static let minZoom: CGFloat = 0.5
    private static let maxZoom: CGFloat = 6.0
    private static let doubleClickZoom: CGFloat = 2.5

    init(
        initialTarget: K9FilePreviewTarget,
        onDismiss: @escaping () -> Void,
        onOpenTask: ((String) -> Void)? = nil,
        onOpenView: ((String) -> Void)? = nil,
        onNotice: ((String) -> Void)? = nil
    ) {
        self.initialTarget = initialTarget
        self.onDismiss = onDismiss
        self.onOpenTask = onOpenTask
        self.onOpenView = onOpenView
        self.onNotice = onNotice
        _currentTarget = State(initialValue: initialTarget)
        _markdownMode = State(initialValue: initialTarget.lineRange != nil ? .source : .preview)
    }

    private var loadTaskKey: String {
        "\(currentTarget.id)|\(loadNonce)"
    }

    private var fileExists: Bool {
        FileManager.default.fileExists(atPath: currentTarget.url.path)
    }

    private var effectiveZoom: CGFloat {
        Self.clampedZoom(zoomScale * activeMagnification)
    }

    private var currentTextContent: String? {
        switch loadState {
        case .code(let file), .markdown(let file):
            return file.text
        default:
            return nil
        }
    }

    private var isMarkdownFile: Bool {
        if case .markdown = loadState {
            return true
        }
        return false
    }

    private var fileDisplayName: String {
        let name = currentTarget.url.lastPathComponent
        return name.isEmpty ? currentTarget.url.path : name
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            contentStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footerBar
        }
        .frame(minWidth: 720, idealWidth: 860, maxWidth: 1040, minHeight: 520, idealHeight: 680, maxHeight: 820)
        .background(K9Surface.panelBackground(colorScheme))
        .onChange(of: initialTarget) { _, next in
            history = []
            currentTarget = next
            markdownMode = next.lineRange != nil ? .source : .preview
            resetImageZoom(animated: false)
        }
        .task(id: loadTaskKey) {
            await loadCurrentTarget()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 10) {
            if !history.isEmpty {
                K9IconButton(symbolName: "chevron.left", label: String(localized: "Back")) {
                    goBack()
                }
            }

            headerFileIcon

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 8) {
                    Text(verbatim: fileDisplayName)
                        .font(.k9(.headline, weight: .semibold))
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)

                    if let lineRange = currentTarget.lineRange {
                        K9MetaTag(text: lineRange.displayLabel, monospaced: true)
                            .fixedSize()
                    }
                }

                Text(verbatim: currentTarget.displayPath)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(currentTarget.url.path)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            if isMarkdownFile {
                K9SegmentedControl(
                    label: String(localized: "View Mode"),
                    options: [
                        K9SegmentOption(id: MarkdownMode.preview.rawValue, title: String(localized: "Preview")),
                        K9SegmentOption(id: MarkdownMode.source.rawValue, title: String(localized: "Source"))
                    ],
                    selection: markdownMode.rawValue
                ) { id in
                    if let next = MarkdownMode(rawValue: id) {
                        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                            markdownMode = next
                        }
                    }
                }
            }

            HStack(alignment: .center, spacing: 4) {
                Button {
                    K9ExternalOpener.openExternally(currentTarget.url)
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Open Externally"),
                        symbolName: "arrow.up.forward.app"
                    )
                }
                .buttonStyle(K9QuietButtonStyle())
                .disabled(!fileExists)
                .fixedSize()

                K9IconButton(symbolName: "folder", label: String(localized: "Reveal in Finder")) {
                    K9ExternalOpener.revealInFinder(currentTarget.url)
                }

                K9IconMenu(label: String(localized: "More Actions")) {
                    actionsMenuContent
                }

                K9SheetCloseButton(action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                    .padding(.leading, 4)
            }
        }
        .padding(.horizontal, K9Layout.sheetPadding)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var headerFileIcon: some View {
        let iconSide = K9TextScale.shared.scaled(18)
        if fileExists {
            Image(nsImage: Self.fileIcon(for: currentTarget.url.path, size: iconSide))
                .resizable()
                .interpolation(.high)
                .frame(width: iconSide, height: iconSide)
                .accessibilityHidden(true)
        } else {
            Image(systemName: currentTarget.isDirectory ? "folder" : "doc.text")
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .k9IconSlot(18, height: 18)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var actionsMenuContent: some View {
        if fileExists && !installedApps.isEmpty {
            Menu(String(localized: "Open With")) {
                ForEach(installedApps) { app in
                    Button {
                        K9ExternalOpener.open(currentTarget.url, withApplication: app.url)
                    } label: {
                        HStack(spacing: 6) {
                            Image(nsImage: Self.fileIcon(for: app.url.path, size: 16))
                            if app.isDefault {
                                Text(String(localized: "\(app.name) (Default)"))
                            } else {
                                Text(verbatim: app.name)
                            }
                        }
                    }
                }
            }
            Divider()
        }

        Button {
            K9ExternalOpener.revealInFinder(currentTarget.url)
        } label: {
            Label(String(localized: "Reveal in Finder"), systemImage: "folder")
        }

        Button {
            copyPath()
        } label: {
            Label(String(localized: "Copy Path"), systemImage: "doc.on.doc")
        }

        if let text = currentTextContent {
            Button {
                copyText(text)
            } label: {
                Label(String(localized: "Copy Content"), systemImage: "doc.on.doc")
            }
        }
    }

    private var contentStage: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let truncationMessage = truncationBannerMessage {
                K9Callout(hue: nil, symbolName: "info.circle", message: truncationMessage) {
                    Button {
                        K9ExternalOpener.openExternally(currentTarget.url)
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Open Externally"),
                            symbolName: "arrow.up.forward.app"
                        )
                    }
                    .buttonStyle(.k9Filled)
                    .controlSize(.small)
                }
            }

            contentBody
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .k9WellSurface()
                .clipShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .padding(.horizontal, K9Layout.sheetPadding)
    }

    private var truncationBannerMessage: String? {
        switch loadState {
        case .code(let file) where file.isTruncated,
             .markdown(let file) where file.isTruncated:
            if file.firstLineNumber > 1 {
                let endLine = file.firstLineNumber + max(0, file.displayedLineCount - 1)
                return String(localized: "Showing lines \(String(file.firstLineNumber))–\(String(endLine)) of this large file. Open externally to view the full file.")
            }
            return String(localized: "Showing a portion of this large file. Open externally to view the full file.")
        default:
            return nil
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        switch loadState {
        case .loading:
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .code(let file):
            codeViewer(for: file)

        case .markdown(let file):
            switch markdownMode {
            case .preview:
                markdownPreview(for: file)
            case .source:
                codeViewer(for: file)
            }

        case .image(let file):
            imageViewer(for: file)

        case .pdf(let file):
            K9PDFViewerView(document: file.document, colorScheme: colorScheme)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .directory(let directory):
            directoryViewer(for: directory)

        case .binary(let file):
            binaryViewer(for: file)

        case .failure(let error):
            errorViewer(for: error)
        }
    }

    private func codeViewer(for file: K9LoadedTextFile) -> some View {
        let highlightRange: ClosedRange<Int>? = currentTarget.lineRange.map { range in
            let start = max(1, range.startLine)
            let end = max(start, range.endLine ?? start)
            return start...end
        }
        return K9CodeViewerView(
            text: file.text,
            firstLineNumber: file.firstLineNumber,
            highlightedLines: highlightRange,
            scrollTargetLine: currentTarget.lineRange?.startLine,
            scrollKey: "\(currentTarget.id)|\(markdownMode.rawValue)",
            wrapLines: wrapLines,
            textScalePercent: K9TextScale.shared.percent,
            colorScheme: colorScheme
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func markdownPreview(for file: K9LoadedTextFile) -> some View {
        let roots = markdownBaseRoots
        return ScrollView {
            K9MarkdownBody(markdown: file.linkedMarkdown ?? file.text)
                .padding(K9Layout.raisedInset)
                .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .k9ScrollEdgeFade(K9Surface.wellBackground(colorScheme))
        .environment(\.k9MarkdownLinkContext, K9MarkdownLinkContext(
            baseRoots: roots,
            onOpenFileInK9: { target in
                navigate(to: target)
            },
            onNotice: onNotice
        ))
        .environment(\.openURL, OpenURLAction { url in
            handleMarkdownURL(url, baseRoots: roots)
            return .handled
        })
    }

    private var markdownBaseRoots: [URL] {
        var roots: [URL] = [currentTarget.url.deletingLastPathComponent()]
        for root in currentTarget.baseRoots where !roots.contains(root) {
            roots.append(root)
        }
        return roots
    }

    private func handleMarkdownURL(_ url: URL, baseRoots: [URL]) {
        guard let resolved = K9AgentLinkResolver.resolveURL(url, baseRoots: baseRoots) else {
            return
        }
        switch resolved {
        case .file(let target):
            navigate(to: target)
        case .externalURL(let externalURL):
            K9ExternalOpener.openExternalURL(externalURL)
        case .task(let taskId):
            onDismiss()
            onOpenTask?(taskId)
        case .view(let viewName):
            onDismiss()
            onOpenView?(viewName)
        }
    }

    private func imageViewer(for file: K9LoadedImageFile) -> some View {
        GeometryReader { proxy in
            ZStack {
                Color.clear
                Image(nsImage: file.image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(
                        maxWidth: max(1, proxy.size.width - 32),
                        maxHeight: max(1, proxy.size.height - 32)
                    )
                    .scaleEffect(effectiveZoom)
                    .offset(imageOffset)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                activeMagnification = value.magnification
                            }
                            .onEnded { value in
                                let next = Self.clampedZoom(zoomScale * value.magnification)
                                zoomScale = next
                                activeMagnification = 1.0
                                if next <= 1.01 {
                                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                                        imageOffset = .zero
                                    }
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                guard effectiveZoom > 1.01 else { return }
                                let base = imageDragStart ?? imageOffset
                                if imageDragStart == nil {
                                    imageDragStart = base
                                }
                                imageOffset = CGSize(
                                    width: base.width + value.translation.width,
                                    height: base.height + value.translation.height
                                )
                            }
                            .onEnded { _ in
                                imageDragStart = nil
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                            if zoomScale > 1.05 {
                                zoomScale = 1.0
                                imageOffset = .zero
                            } else {
                                zoomScale = Self.doubleClickZoom
                            }
                        }
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .onGeometryChange(for: CGSize.self) { geo in
                geo.size
            } action: { newSize in
                imageViewportSize = newSize
            }
        }
    }

    @ViewBuilder
    private func directoryViewer(for directory: K9LoadedDirectory) -> some View {
        let visibleEntries = showHiddenFiles ? directory.entries : directory.entries.filter { !$0.isHidden }
        if visibleEntries.isEmpty {
            K9EmptyState(
                symbolName: "folder",
                title: String(localized: "Empty Folder"),
                message: directory.hiddenCount > 0 && !showHiddenFiles
                    ? String(localized: "All items in this folder are hidden.")
                    : String(localized: "This folder has no files.")
            ) {
                if directory.hiddenCount > 0 && !showHiddenFiles {
                    Button {
                        showHiddenFiles = true
                    } label: {
                        K9ActionButtonLabel(title: String(localized: "Show Hidden Files"))
                    }
                }
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(visibleEntries.enumerated()), id: \.element.id) { index, entry in
                        K9DirectoryItemRow(entry: entry, colorScheme: colorScheme) {
                            openDirectoryEntry(entry)
                        }
                        .contextMenu {
                            Button {
                                openDirectoryEntry(entry)
                            } label: {
                                Label(String(localized: "Open in K9"), systemImage: "doc.text")
                            }
                            Button {
                                K9ExternalOpener.openExternally(entry.url)
                            } label: {
                                Label(String(localized: "Open Externally"), systemImage: "arrow.up.forward.app")
                            }
                            Divider()
                            Button {
                                K9ExternalOpener.revealInFinder(entry.url)
                            } label: {
                                Label(String(localized: "Reveal in Finder"), systemImage: "folder")
                            }
                            Button {
                                copyString(entry.url.path, notice: String(localized: "Copied path"))
                            } label: {
                                Label(String(localized: "Copy Path"), systemImage: "doc.on.doc")
                            }
                        }

                        if index < visibleEntries.count - 1 {
                            K9RowDivider(followsIcon: true)
                        }
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
            }
            .k9ScrollEdgeFade(K9Surface.wellBackground(colorScheme))
        }
    }

    private func binaryViewer(for file: K9LoadedBinaryFile) -> some View {
        VStack(spacing: 14) {
            Image(nsImage: Self.fileIcon(for: currentTarget.url.path, size: 48))
                .resizable()
                .interpolation(.high)
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text(verbatim: fileDisplayName)
                    .font(.k9(.headline, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                Text(String(localized: "This file can't be previewed in K9."))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)

                let metaParts = binaryMetaParts(for: file)
                if !metaParts.isEmpty {
                    Text(verbatim: metaParts.joined(separator: " · "))
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                }

                Text(verbatim: currentTarget.url.path)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .padding(.top, 4)
            }
            .frame(maxWidth: 460)

            HStack(spacing: 8) {
                Button {
                    K9ExternalOpener.revealInFinder(currentTarget.url)
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Reveal in Finder"),
                        symbolName: "folder"
                    )
                }
                .buttonStyle(.k9Filled)

                Button {
                    K9ExternalOpener.openExternally(currentTarget.url)
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Open Externally"),
                        symbolName: "arrow.up.forward.app",
                        weight: .semibold
                    )
                }
                .buttonStyle(.k9Primary)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorViewer(for error: K9FileLoadError) -> some View {
        K9EmptyState(
            symbolName: "exclamationmark.triangle.fill",
            hue: error.isMissing ? nil : .red,
            title: error.title,
            message: error.message
        ) {
            HStack(spacing: 8) {
                Button {
                    K9ExternalOpener.revealInFinder(currentTarget.url)
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Reveal in Finder"),
                        symbolName: "folder"
                    )
                }
                .buttonStyle(.k9Filled)

                Button {
                    copyPath()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Copy Path"),
                        symbolName: "doc.on.doc"
                    )
                }
                .buttonStyle(.k9Filled)

                if !error.isMissing {
                    Button {
                        loadNonce += 1
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Retry"),
                            symbolName: "arrow.clockwise"
                        )
                    }
                    .buttonStyle(.k9Filled)
                }
            }
        }
    }

    private var footerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            if let metadata = footerMetadata {
                Text(verbatim: metadata)
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            footerControls
        }
        .padding(.horizontal, K9Layout.sheetPadding)
        .padding(.vertical, 10)
        .frame(minHeight: K9TextScale.shared.scaled(40))
    }

    private var footerMetadata: String? {
        switch loadState {
        case .loading:
            return nil
        case .code(let file), .markdown(let file):
            var parts: [String] = [file.kindLabel]
            if !file.isTruncated {
                parts.append(String(localized: "\(file.totalLineCount) lines"))
            }
            parts.append(K9Formatter.formatFileSize(file.byteSize))
            return parts.joined(separator: " · ")
        case .image(let file):
            var parts: [String] = [file.kindLabel]
            if let width = file.pixelWidth, let height = file.pixelHeight, width > 0, height > 0 {
                parts.append("\(width)×\(height)")
            }
            if file.byteSize > 0 {
                parts.append(K9Formatter.formatFileSize(file.byteSize))
            }
            return parts.joined(separator: " · ")
        case .pdf(let file):
            var parts: [String] = ["PDF"]
            parts.append(String(localized: "\(file.pageCount) pages"))
            if file.byteSize > 0 {
                parts.append(K9Formatter.formatFileSize(file.byteSize))
            }
            return parts.joined(separator: " · ")
        case .directory(let dir):
            var parts: [String] = [String(localized: "Folder")]
            let visibleCount = showHiddenFiles ? dir.entries.count : (dir.entries.count - dir.hiddenCount)
            parts.append(String(localized: "\(visibleCount) items"))
            if dir.hiddenCount > 0 && !showHiddenFiles {
                parts.append(String(localized: "\(dir.hiddenCount) hidden"))
            }
            return parts.joined(separator: " · ")
        case .binary(let file):
            let parts = binaryMetaParts(for: file)
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .failure:
            return currentTarget.url.path
        }
    }

    private func binaryMetaParts(for file: K9LoadedBinaryFile) -> [String] {
        var parts: [String] = [file.kindLabel]
        if file.byteSize >= 0 {
            parts.append(K9Formatter.formatFileSize(file.byteSize))
        }
        if let modified = file.modifiedAt {
            parts.append(K9Formatter.formatStamp(modified.ISO8601Format()))
        }
        return parts
    }

    @ViewBuilder
    private var footerControls: some View {
        switch loadState {
        case .code(let file):
            textFooterControls(file: file, showWrapToggle: true)
        case .markdown(let file):
            textFooterControls(file: file, showWrapToggle: markdownMode == .source)
        case .image(let file):
            imageZoomControls(file: file)
        case .directory(let directory):
            if directory.hiddenCount > 0 {
                Button {
                    withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                        showHiddenFiles.toggle()
                    }
                } label: {
                    K9ActionButtonLabel(
                        title: showHiddenFiles
                            ? String(localized: "Hide Hidden Files")
                            : String(localized: "Show Hidden Files"),
                        symbolName: showHiddenFiles ? "eye.slash" : "eye"
                    )
                }
                .buttonStyle(K9QuietButtonStyle())
            }
        case .loading, .pdf, .binary, .failure:
            EmptyView()
        }
    }

    private func textFooterControls(file: K9LoadedTextFile, showWrapToggle: Bool) -> some View {
        HStack(alignment: .center, spacing: 6) {
            if showWrapToggle {
                Button {
                    wrapLines.toggle()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Wrap Lines"),
                        symbolName: wrapLines ? "checkmark" : nil
                    )
                }
                .buttonStyle(K9QuietButtonStyle())
                .accessibilityAddTraits(wrapLines ? .isSelected : [])
            }

            Button {
                copyText(file.text)
            } label: {
                K9ActionButtonLabel(
                    title: copiedContent ? String(localized: "Copied") : String(localized: "Copy"),
                    symbolName: copiedContent ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(K9QuietButtonStyle())
        }
    }

    private func imageZoomControls(file: K9LoadedImageFile) -> some View {
        let zoomText = "\(String(Int((effectiveZoom * 100).rounded())))%"
        return HStack(alignment: .center, spacing: 4) {
            K9IconButton(symbolName: "minus.magnifyingglass", label: String(localized: "Zoom Out"), shortcut: "⌘-") {
                adjustImageZoom(by: 1 / 1.35)
            }
            .disabled(effectiveZoom <= Self.minZoom + 0.01)
            .keyboardShortcut("-", modifiers: .command)

            K9TextButton(title: abs(effectiveZoom - 1.0) < 0.01 ? String(localized: "Fit") : zoomText) {
                resetImageZoom(animated: true)
            }
            .monospacedDigit()
            .frame(minWidth: K9TextScale.shared.scaled(44))
            .keyboardShortcut("0", modifiers: .command)
            .help(Text(verbatim: "\(String(localized: "Fit to Window")) (⌘0)"))
            .accessibilityLabel(String(localized: "Fit to Window"))

            K9TextButton(title: "100%") {
                applyActualImageSize(file: file)
            }
            .monospacedDigit()
            .help(String(localized: "Actual Size"))
            .accessibilityLabel(String(localized: "Actual Size"))

            K9IconButton(symbolName: "plus.magnifyingglass", label: String(localized: "Zoom In"), shortcut: "⌘+") {
                adjustImageZoom(by: 1.35)
            }
            .disabled(effectiveZoom >= Self.maxZoom - 0.01)
            .keyboardShortcut("+", modifiers: .command)
        }
    }

    private func navigate(to target: K9FilePreviewTarget) {
        history.append(currentTarget)
        currentTarget = target
        markdownMode = target.lineRange != nil ? .source : .preview
        resetImageZoom(animated: false)
    }

    private func goBack() {
        guard let previous = history.popLast() else { return }
        currentTarget = previous
        markdownMode = previous.lineRange != nil ? .source : .preview
        resetImageZoom(animated: false)
    }

    private func openDirectoryEntry(_ entry: K9DirectoryEntry) {
        if let target = K9AgentLinkResolver.resolvePathString(
            entry.url.path,
            baseRoots: currentTarget.baseRoots,
            requireExisting: false
        ) {
            navigate(to: target)
        }
    }

    private func copyPath() {
        copyString(currentTarget.url.path, notice: String(localized: "Copied path"))
    }

    private func copyText(_ text: String) {
        copyString(text, notice: String(localized: "Copied content"))
        copiedContent = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            copiedContent = false
        }
    }

    private func copyString(_ value: String, notice: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(value, forType: .string)
        onNotice?(notice)
    }

    private func adjustImageZoom(by factor: CGFloat) {
        let next = Self.clampedZoom(zoomScale * factor)
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            zoomScale = next
            if next <= 1.01 {
                imageOffset = .zero
            }
        }
    }

    private func applyActualImageSize(file: K9LoadedImageFile) {
        guard let pixelWidth = file.pixelWidth, let pixelHeight = file.pixelHeight,
              pixelWidth > 0, pixelHeight > 0,
              imageViewportSize.width > 40, imageViewportSize.height > 40
        else {
            resetImageZoom(animated: true)
            return
        }
        let scaleFactor = NSScreen.main?.backingScaleFactor ?? 2.0
        let naturalWidth = CGFloat(pixelWidth) / scaleFactor
        let naturalHeight = CGFloat(pixelHeight) / scaleFactor
        let maxW = max(1, imageViewportSize.width - 32)
        let maxH = max(1, imageViewportSize.height - 32)
        let fitScale = min(maxW / max(1, naturalWidth), maxH / max(1, naturalHeight))
        let targetZoom = fitScale > 0 ? Self.clampedZoom(1.0 / fitScale) : 1.0
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            zoomScale = targetZoom
            if targetZoom <= 1.01 {
                imageOffset = .zero
            }
        }
    }

    private func resetImageZoom(animated: Bool) {
        let apply = {
            zoomScale = 1.0
            activeMagnification = 1.0
            imageOffset = .zero
            imageDragStart = nil
        }
        if animated {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                apply()
            }
        } else {
            apply()
        }
    }

    private static func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(maxZoom, max(minZoom, value))
    }

    private static func fileIcon(for path: String, size: CGFloat) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        let copy = (icon.copy() as? NSImage) ?? icon
        copy.size = NSSize(width: size, height: size)
        return copy
    }

    private func loadCurrentTarget() async {
        loadState = .loading
        copiedContent = false
        installedApps = []
        let target = currentTarget
        let roots = markdownBaseRoots

        async let loadedPayload = Task.detached(priority: .userInitiated) {
            K9FileLoader.load(url: target.url, lineRange: target.lineRange, baseRoots: roots)
        }.value

        async let loadedApps = Task.detached(priority: .utility) {
            FileManager.default.fileExists(atPath: target.url.path)
                ? K9ExternalOpener.installedApps(for: target.url)
                : []
        }.value

        let payload = await loadedPayload
        guard !Task.isCancelled else { return }

        switch payload {
        case .code(let file):
            loadState = .code(file)
        case .markdown(let file):
            loadState = .markdown(file)
        case .image(let decoded):
            if let image = decoded.makeNSImage() {
                loadState = .image(K9LoadedImageFile(
                    image: image,
                    pixelWidth: decoded.pixelWidth,
                    pixelHeight: decoded.pixelHeight,
                    byteSize: decoded.byteSize,
                    kindLabel: decoded.kindLabel
                ))
            } else {
                loadState = .failure(K9FileLoadError(
                    title: String(localized: "Couldn't load image."),
                    message: target.url.path,
                    isMissing: false
                ))
            }
        case .pdf(let raw):
            if let document = PDFDocument(data: raw.data) {
                loadState = .pdf(K9LoadedPDFFile(
                    document: document,
                    pageCount: document.pageCount,
                    byteSize: raw.byteSize
                ))
            } else {
                loadState = .failure(K9FileLoadError(
                    title: String(localized: "Couldn't open PDF."),
                    message: target.url.path,
                    isMissing: false
                ))
            }
        case .directory(let directory):
            loadState = .directory(directory)
        case .binary(let file):
            loadState = .binary(file)
        case .failure(let error):
            loadState = .failure(error)
        }

        let apps = await loadedApps
        guard !Task.isCancelled else { return }
        installedApps = apps
    }
}

private struct K9LoadedTextFile: Sendable {
    let text: String
    let linkedMarkdown: String?
    let firstLineNumber: Int
    let displayedLineCount: Int
    let totalLineCount: Int
    let byteSize: Int64
    let isTruncated: Bool
    let kindLabel: String
}

private struct K9DecodedImagePayload: Sendable {
    let cgImage: CGImage?
    let fallbackURL: URL
    let pixelWidth: Int?
    let pixelHeight: Int?
    let byteSize: Int64
    let kindLabel: String

    func makeNSImage() -> NSImage? {
        if let cgImage {
            return NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
        }
        return NSImage(contentsOf: fallbackURL)
    }
}

private struct K9LoadedImageFile {
    let image: NSImage
    let pixelWidth: Int?
    let pixelHeight: Int?
    let byteSize: Int64
    let kindLabel: String
}

private struct K9RawPDFPayload: Sendable {
    let data: Data
    let byteSize: Int64
}

private struct K9LoadedPDFFile {
    let document: PDFDocument
    let pageCount: Int
    let byteSize: Int64
}

private struct K9DirectoryEntry: Identifiable, Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isHidden: Bool
    let fileSize: Int64?

    var id: String { url.path }
}

private struct K9LoadedDirectory: Sendable {
    let entries: [K9DirectoryEntry]
    let hiddenCount: Int
}

private struct K9LoadedBinaryFile: Sendable {
    let kindLabel: String
    let byteSize: Int64
    let modifiedAt: Date?
}

private struct K9FileLoadError: Sendable {
    let title: String
    let message: String
    let isMissing: Bool
}

private enum K9FileLoader {
    enum Payload: Sendable {
        case code(K9LoadedTextFile)
        case markdown(K9LoadedTextFile)
        case image(K9DecodedImagePayload)
        case pdf(K9RawPDFPayload)
        case directory(K9LoadedDirectory)
        case binary(K9LoadedBinaryFile)
        case failure(K9FileLoadError)
    }

    private static let largeFileThreshold: Int64 = 2 * 1024 * 1024
    private static let sliceByteLimit: Int = 512 * 1024
    private static let binaryProbeLength: Int = 8192
    private static let lineWindowLeadingContext: Int = 200

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdx", "mdown", "mkd"]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "icns", "ico"
    ]

    static func load(url: URL, lineRange: K9FileLineRange?, baseRoots: [URL]) -> Payload {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return .failure(K9FileLoadError(
                title: String(localized: "File not found."),
                message: url.path,
                isMissing: true
            ))
        }

        let resolvedURL = url.resolvingSymlinksInPath()

        if isDirectory.boolValue {
            return loadDirectory(url: resolvedURL, displayPath: url.path)
        }

        let values = try? resolvedURL.resourceValues(forKeys: [
            .fileSizeKey,
            .contentModificationDateKey,
            .localizedTypeDescriptionKey,
            .contentTypeKey
        ])
        let byteSize = Int64(values?.fileSize ?? 0)
        let modifiedAt = values?.contentModificationDate
        let ext = resolvedURL.pathExtension.isEmpty
            ? url.pathExtension.lowercased()
            : resolvedURL.pathExtension.lowercased()
        let kindLabel = resolvedKindLabel(url: resolvedURL, values: values)

        if imageExtensions.contains(ext) {
            return loadImage(url: resolvedURL, byteSize: byteSize, kindLabel: kindLabel)
        }

        if ext == "pdf" {
            return loadPDF(url: resolvedURL, byteSize: byteSize, displayPath: url.path)
        }

        do {
            let probe = try readPrefix(url: resolvedURL, maxBytes: binaryProbeLength)
            if isLikelyBinary(probe, contentType: values?.contentType) {
                return .binary(K9LoadedBinaryFile(
                    kindLabel: kindLabel,
                    byteSize: byteSize,
                    modifiedAt: modifiedAt
                ))
            }

            let isMarkdown = markdownExtensions.contains(ext)
            let loadedText: K9LoadedTextFile
            if byteSize > largeFileThreshold {
                loadedText = try loadLargeTextFile(
                    url: resolvedURL,
                    byteSize: byteSize,
                    lineRange: lineRange,
                    kindLabel: kindLabel,
                    linkifyBaseRoots: isMarkdown ? baseRoots : nil
                )
            } else {
                let data = try Data(contentsOf: resolvedURL, options: .mappedIfSafe)
                let decoded = decodeText(data)
                let normalized = normalizeLineEndings(decoded)
                let lines = countLines(in: normalized)
                let linked = isMarkdown
                    ? K9AgentLinkResolver.linkifyMarkdown(
                        normalized,
                        baseRoots: baseRoots,
                        resolveTask: { _ in nil }
                    )
                    : nil
                loadedText = K9LoadedTextFile(
                    text: normalized,
                    linkedMarkdown: linked,
                    firstLineNumber: 1,
                    displayedLineCount: lines,
                    totalLineCount: lines,
                    byteSize: byteSize,
                    isTruncated: false,
                    kindLabel: kindLabel
                )
            }

            if isMarkdown {
                return .markdown(loadedText)
            }
            return .code(loadedText)
        } catch {
            return .failure(K9FileLoadError(
                title: String(localized: "Couldn't open file."),
                message: "\(url.path)\n\(error.localizedDescription)",
                isMissing: false
            ))
        }
    }

    private static func loadDirectory(url: URL, displayPath: String) -> Payload {
        do {
            let fm = FileManager.default
            let urls = try fm.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey],
                options: []
            )
            var entries: [K9DirectoryEntry] = []
            var hiddenCount = 0
            for child in urls {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey, .fileSizeKey])
                var isDir = values?.isDirectory ?? false
                if !isDir && values?.isSymbolicLink == true {
                    var targetIsDir: ObjCBool = false
                    if fm.fileExists(atPath: child.path, isDirectory: &targetIsDir) {
                        isDir = targetIsDir.boolValue
                    }
                }
                let name = child.lastPathComponent
                let isHidden = (values?.isHidden ?? false) || name.hasPrefix(".")
                if isHidden {
                    hiddenCount += 1
                }
                let size: Int64? = isDir ? nil : values?.fileSize.map { Int64($0) }
                entries.append(K9DirectoryEntry(
                    url: child,
                    name: name,
                    isDirectory: isDir,
                    isHidden: isHidden,
                    fileSize: size
                ))
            }
            entries.sort { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory {
                    return lhs.isDirectory
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return .directory(K9LoadedDirectory(entries: entries, hiddenCount: hiddenCount))
        } catch {
            return .failure(K9FileLoadError(
                title: String(localized: "Couldn't open file."),
                message: "\(displayPath)\n\(error.localizedDescription)",
                isMissing: false
            ))
        }
    }

    private static func loadImage(url: URL, byteSize: Int64, kindLabel: String) -> Payload {
        var pixelWidth: Int?
        var pixelHeight: Int?
        var cgImage: CGImage?

        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                pixelWidth = props[kCGImagePropertyPixelWidth] as? Int
                pixelHeight = props[kCGImagePropertyPixelHeight] as? Int
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
            if pixelWidth == nil, let cgImage {
                pixelWidth = cgImage.width
                pixelHeight = cgImage.height
            }
        }

        return .image(K9DecodedImagePayload(
            cgImage: cgImage,
            fallbackURL: url,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            byteSize: byteSize,
            kindLabel: kindLabel
        ))
    }

    private static func loadPDF(url: URL, byteSize: Int64, displayPath: String) -> Payload {
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            return .pdf(K9RawPDFPayload(data: data, byteSize: byteSize))
        } catch {
            return .failure(K9FileLoadError(
                title: String(localized: "Couldn't open PDF."),
                message: "\(displayPath)\n\(error.localizedDescription)",
                isMissing: false
            ))
        }
    }

    private static func readPrefix(url: URL, maxBytes: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: maxBytes) ?? Data()
    }

    private static func isLikelyBinary(_ sample: Data, contentType: UTType?) -> Bool {
        if sample.isEmpty {
            return false
        }
        if sample.count >= 2 {
            let b0 = sample[sample.startIndex]
            let b1 = sample[sample.startIndex + 1]
            if (b0 == 0xFE && b1 == 0xFF) || (b0 == 0xFF && b1 == 0xFE) {
                return false
            }
        }
        if sample.contains(0x00) {
            return true
        }
        if let contentType, contentType.conforms(to: .text) || contentType.conforms(to: .sourceCode) || contentType.conforms(to: .json) || contentType.conforms(to: .xml) {
            return false
        }
        var nonTextCount = 0
        for byte in sample {
            if byte < 0x09 || (byte > 0x0D && byte < 0x20) {
                nonTextCount += 1
            }
        }
        return Double(nonTextCount) / Double(sample.count) > 0.30
    }

    private static func loadLargeTextFile(
        url: URL,
        byteSize: Int64,
        lineRange: K9FileLineRange?,
        kindLabel: String,
        linkifyBaseRoots: [URL]?
    ) throws -> K9LoadedTextFile {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let targetLine = lineRange?.startLine ?? 1
        let desiredStartLine = max(1, targetLine - lineWindowLeadingContext)
        var sliceOffset: UInt64 = 0
        var actualStartLine = 1

        if desiredStartLine > 1 {
            var currentLine = 1
            var scannedBytes: UInt64 = 0
            let chunkSize = 64 * 1024
            var found = false

            while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
                for (index, byte) in chunk.enumerated() {
                    if byte == 0x0A {
                        currentLine += 1
                        if currentLine == desiredStartLine {
                            sliceOffset = scannedBytes + UInt64(index) + 1
                            actualStartLine = desiredStartLine
                            found = true
                            break
                        }
                    }
                }
                if found {
                    break
                }
                scannedBytes += UInt64(chunk.count)
            }

            if !found {
                sliceOffset = 0
                actualStartLine = 1
            }
        }

        try handle.seek(toOffset: sliceOffset)
        var sliceData = try handle.read(upToCount: sliceByteLimit) ?? Data()
        let hitEOF = UInt64(sliceOffset) + UInt64(sliceData.count) >= UInt64(max(0, byteSize))
        if !hitEOF, let lastNewline = sliceData.lastIndex(of: 0x0A), lastNewline > 0 {
            sliceData = sliceData.prefix(lastNewline)
        }

        let text = normalizeLineEndings(decodeText(sliceData))
        let displayedLines = countLines(in: text)
        let linked = linkifyBaseRoots.map {
            K9AgentLinkResolver.linkifyMarkdown(text, baseRoots: $0, resolveTask: { _ in nil })
        }
        return K9LoadedTextFile(
            text: text,
            linkedMarkdown: linked,
            firstLineNumber: actualStartLine,
            displayedLineCount: displayedLines,
            totalLineCount: displayedLines,
            byteSize: byteSize,
            isTruncated: true,
            kindLabel: kindLabel
        )
    }

    private static func decodeText(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        if let trimmed = trimIncompleteUTF8Suffix(data), let utf8 = String(data: trimmed, encoding: .utf8) {
            return utf8
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func trimIncompleteUTF8Suffix(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        for dropCount in 1...min(4, data.count) {
            let candidate = data.dropLast(dropCount)
            if String(data: candidate, encoding: .utf8) != nil {
                return candidate
            }
        }
        return nil
    }

    private static func normalizeLineEndings(_ text: String) -> String {
        if text.contains("\r") {
            return text
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
        }
        return text
    }

    private static func countLines(in text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var count = 1
        for scalar in text.unicodeScalars where scalar == "\n" {
            count += 1
        }
        if text.hasSuffix("\n") {
            count -= 1
        }
        return max(1, count)
    }

    private static func resolvedKindLabel(url: URL, values: URLResourceValues?) -> String {
        let ext = url.pathExtension
        if !ext.isEmpty {
            if let type = values?.contentType, let desc = type.localizedDescription, !desc.isEmpty {
                return desc
            }
            if let desc = values?.localizedTypeDescription, !desc.isEmpty {
                return desc
            }
            return ext.uppercased()
        }
        if let desc = values?.localizedTypeDescription, !desc.isEmpty {
            return desc
        }
        return String(localized: "Plain Text")
    }
}

private struct K9DirectoryItemRow: View {
    let entry: K9DirectoryEntry
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: K9Layout.rowIconGap) {
                Image(nsImage: Self.icon(for: entry.url.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
                    .opacity(entry.isHidden ? 0.6 : 1)
                    .accessibilityHidden(true)

                Text(verbatim: entry.name)
                    .font(.k9(.caption, weight: entry.isDirectory ? .medium : .regular))
                    .foregroundStyle(entry.isHidden ? K9TextColor.secondary : K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 12)

                if let size = entry.fileSize {
                    Text(verbatim: K9Formatter.formatFileSize(size))
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .fixedSize()
                }

                Image(systemName: "chevron.right")
                    .font(.k9Icon(K9IconSize.link, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
                    .opacity(isHovered ? 1 : 0)
                    .k9IconSlot(12, height: 12)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(K9RowBackground(isSelected: false, isHovered: isHovered, colorScheme: colorScheme))
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(K9BareButtonStyle())
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(entry.url.path)
    }

    private static func icon(for path: String) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        let copy = (icon.copy() as? NSImage) ?? icon
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}

private struct K9PDFViewerView: NSViewRepresentable {
    let document: PDFDocument
    let colorScheme: ColorScheme

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = K9CodePalette.wellBackground(colorScheme)
        view.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        view.document = document
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        nsView.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        nsView.backgroundColor = K9CodePalette.wellBackground(colorScheme)
        if nsView.document !== document {
            nsView.document = document
        }
    }
}

private enum K9CodePalette {
    static func wellBackground(_ scheme: ColorScheme) -> NSColor {
        scheme == .dark
            ? NSColor(srgbRed: 22 / 255, green: 22 / 255, blue: 23 / 255, alpha: 1)
            : NSColor(srgbRed: 239 / 255, green: 239 / 255, blue: 240 / 255, alpha: 1)
    }

    static func gutterDivider(_ scheme: ColorScheme) -> NSColor {
        scheme == .dark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.08)
    }

    static func highlightFill(_ scheme: ColorScheme) -> NSColor {
        NSColor.systemBlue.withAlphaComponent(scheme == .dark ? 0.18 : 0.12)
    }

    static func highlightAccent(_ scheme: ColorScheme) -> NSColor {
        scheme == .dark ? .k9RGB(0x0A93FF) : .k9RGB(0x0072D8)
    }

    static var gutterNumberColor: NSColor {
        .k9Dynamic(dark: .k9Ink(1, alpha: 0.48), light: .k9Ink(0, alpha: 0.46))
    }
}

private struct K9CodeViewerView: NSViewRepresentable {
    let text: String
    let firstLineNumber: Int
    let highlightedLines: ClosedRange<Int>?
    let scrollTargetLine: Int?
    let scrollKey: String
    let wrapLines: Bool
    let textScalePercent: Int
    let colorScheme: ColorScheme

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> K9CodeContainerView {
        let scrollView = K9CodeScrollView()
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = K9CodePalette.wellBackground(colorScheme)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = !wrapLines
        scrollView.hasVerticalRuler = false
        scrollView.rulersVisible = false
        scrollView.autohidesScrollers = true
        scrollView.contentView.postsBoundsChangedNotifications = true

        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = false
        textStorage.addLayoutManager(layoutManager)
        let textContainer = NSTextContainer(
            size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.lineFragmentPadding = 4
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        let textView = K9CodeTextView(
            frame: NSRect(x: 0, y: 0, width: 600, height: 400),
            textContainer: textContainer
        )
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.drawsBackground = true
        textView.backgroundColor = K9CodePalette.wellBackground(colorScheme)
        textView.focusRingType = .none
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.autoresizingMask = []
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.postsFrameChangedNotifications = true
        textView.unregisterDraggedTypes()

        scrollView.documentView = textView
        scrollView.codeTextView = textView

        let gutterView = K9LineNumberGutterView(scrollView: scrollView, codeTextView: textView)
        scrollView.gutterView = gutterView

        let container = K9CodeContainerView(gutterView: gutterView, scrollView: scrollView)

        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.gutterView = gutterView

        applyState(to: container, coordinator: context.coordinator)
        return container
    }

    func updateNSView(_ nsView: K9CodeContainerView, context: Context) {
        applyState(to: nsView, coordinator: context.coordinator)
    }

    private func applyState(to container: K9CodeContainerView, coordinator: Coordinator) {
        guard let scrollView = coordinator.scrollView,
              let textView = coordinator.textView,
              let gutterView = coordinator.gutterView
        else {
            return
        }

        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        let wellBackground = K9CodePalette.wellBackground(colorScheme)
        container.appearance = appearance
        scrollView.appearance = appearance
        scrollView.backgroundColor = wellBackground
        scrollView.wrapLines = wrapLines
        textView.appearance = appearance
        textView.backgroundColor = wellBackground
        gutterView.appearance = appearance

        let fontSize = K9TextStyle.meta.pointSize
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let boldFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .semibold)

        textView.font = font
        textView.textColor = K9TextColor.primaryNSColor
        textView.firstLineNumber = firstLineNumber
        textView.highlightedLines = highlightedLines
        textView.highlightFillColor = K9CodePalette.highlightFill(colorScheme)
        textView.highlightAccentColor = K9CodePalette.highlightAccent(colorScheme)

        gutterView.gutterBackgroundColor = wellBackground
        gutterView.dividerColor = K9CodePalette.gutterDivider(colorScheme)
        gutterView.numberColor = K9CodePalette.gutterNumberColor
        gutterView.highlightedNumberColor = K9Hue.blue.textNSColor
        gutterView.highlightFillColor = K9CodePalette.highlightFill(colorScheme)
        gutterView.numberFont = font
        gutterView.highlightedNumberFont = boldFont

        let contentKey = ContentKey(
            text: text,
            firstLineNumber: firstLineNumber,
            textScalePercent: textScalePercent,
            colorScheme: colorScheme
        )

        if coordinator.lastContentKey != contentKey {
            coordinator.lastContentKey = contentKey
            let paragraphStyle = NSMutableParagraphStyle()
            paragraphStyle.lineSpacing = 3
            paragraphStyle.lineBreakMode = wrapLines ? .byWordWrapping : .byClipping

            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: K9TextColor.primaryNSColor,
                .paragraphStyle: paragraphStyle
            ]
            textView.typingAttributes = attributes
            textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
            textView.rebuildLineMetrics(font: font)
            container.updateGutterWidth(gutterView.preferredWidth())
        }

        if coordinator.lastWrapLines != wrapLines {
            coordinator.lastWrapLines = wrapLines
            scrollView.hasHorizontalScroller = !wrapLines
            if let textStorage = textView.textStorage, textStorage.length > 0 {
                let paragraphStyle = NSMutableParagraphStyle()
                paragraphStyle.lineSpacing = 3
                paragraphStyle.lineBreakMode = wrapLines ? .byWordWrapping : .byClipping
                textStorage.addAttribute(
                    .paragraphStyle,
                    value: paragraphStyle,
                    range: NSRange(location: 0, length: textStorage.length)
                )
            }
        }

        scrollView.syncDocumentMetrics()
        textView.needsDisplay = true
        gutterView.needsDisplay = true

        if let targetLine = scrollTargetLine, coordinator.lastScrolledKey != scrollKey {
            coordinator.lastScrolledKey = scrollKey
            scrollView.requestScroll(toLine: targetLine)
        }
    }

    fileprivate struct ContentKey: Equatable {
        let text: String
        let firstLineNumber: Int
        let textScalePercent: Int
        let colorScheme: ColorScheme
    }

    final class Coordinator {
        weak var scrollView: K9CodeScrollView?
        weak var textView: K9CodeTextView?
        weak var gutterView: K9LineNumberGutterView?
        var lastContentKey: ContentKey?
        var lastWrapLines: Bool?
        var lastScrolledKey: String?
    }
}

private final class K9CodeContainerView: NSView {
    let gutterView: K9LineNumberGutterView
    let scrollView: K9CodeScrollView
    private var gutterWidth: CGFloat = 44

    init(gutterView: K9LineNumberGutterView, scrollView: K9CodeScrollView) {
        self.gutterView = gutterView
        self.scrollView = scrollView
        super.init(frame: .zero)
        addSubview(gutterView)
        addSubview(scrollView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func updateGutterWidth(_ width: CGFloat) {
        if abs(gutterWidth - width) > 0.5 {
            gutterWidth = width
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let clampedGutter = min(gutterWidth, width)
        gutterView.frame = NSRect(x: 0, y: 0, width: clampedGutter, height: height)
        scrollView.frame = NSRect(
            x: clampedGutter,
            y: 0,
            width: max(0, width - clampedGutter),
            height: height
        )
        scrollView.syncDocumentMetrics()
        gutterView.needsDisplay = true
    }
}

private final class K9CodeScrollView: NSScrollView {
    weak var codeTextView: K9CodeTextView?
    weak var gutterView: K9LineNumberGutterView?
    var wrapLines: Bool = false
    private var pendingScrollLine: Int?

    func requestScroll(toLine line: Int) {
        pendingScrollLine = line
        needsLayout = true
        DispatchQueue.main.async { [weak self] in
            self?.performPendingScrollIfPossible()
        }
    }

    override func layout() {
        super.layout()
        syncDocumentMetrics()
        performPendingScrollIfPossible()
        gutterView?.needsDisplay = true
    }

    func syncDocumentMetrics() {
        guard let textView = codeTextView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer
        else {
            return
        }
        let content = contentSize
        guard content.width > 1, content.height > 1 else { return }

        let insetX = textView.textContainerInset.width * 2
        let insetY = textView.textContainerInset.height * 2
        let containerWidth: CGFloat
        if wrapLines {
            containerWidth = max(1, content.width - insetX)
        } else {
            let needed = ceil(textView.maxLineWidth) + textContainer.lineFragmentPadding * 2 + 16
            containerWidth = max(max(1, content.width - insetX), needed)
        }

        if abs(textContainer.containerSize.width - containerWidth) > 0.5
            || textContainer.containerSize.height != .greatestFiniteMagnitude
        {
            textContainer.containerSize = NSSize(
                width: containerWidth,
                height: .greatestFiniteMagnitude
            )
        }

        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        let extra = layoutManager.extraLineFragmentRect
        let contentHeight = max(used.maxY, extra.maxY) + insetY

        let targetWidth = wrapLines ? content.width : max(content.width, ceil(containerWidth + insetX))
        let targetHeight = max(content.height, ceil(contentHeight))

        if abs(textView.frame.size.width - targetWidth) > 0.5
            || abs(textView.frame.size.height - targetHeight) > 0.5
        {
            textView.setFrameSize(NSSize(width: targetWidth, height: targetHeight))
            textView.needsDisplay = true
        }
    }

    private func performPendingScrollIfPossible() {
        guard let line = pendingScrollLine,
              let textView = codeTextView,
              contentView.bounds.height > 1
        else {
            return
        }
        pendingScrollLine = nil
        textView.scrollToLine(line, in: self)
        gutterView?.needsDisplay = true
    }
}

private final class K9CodeTextView: NSTextView {
    var firstLineNumber: Int = 1
    var highlightedLines: ClosedRange<Int>?
    var highlightFillColor: NSColor = NSColor.systemBlue.withAlphaComponent(0.14)
    var highlightAccentColor: NSColor = .systemBlue
    private(set) var lineStartOffsets: [Int] = [0]
    private(set) var maxLineWidth: CGFloat = 0

    func rebuildLineMetrics(font: NSFont) {
        let source = string as NSString
        let length = source.length
        var offsets: [Int] = [0]
        var maxChars = 0
        var candidateRanges: [NSRange] = []
        var cursor = 0
        while cursor < length {
            let lineRange = source.lineRange(for: NSRange(location: cursor, length: 0))
            var contentLen = lineRange.length
            if contentLen > 0 && source.character(at: lineRange.location + contentLen - 1) == 0x0A {
                contentLen -= 1
            }
            if contentLen > maxChars {
                maxChars = contentLen
            }
            if contentLen > 0 {
                candidateRanges.append(NSRange(location: lineRange.location, length: contentLen))
            }
            let next = NSMaxRange(lineRange)
            if next <= cursor {
                break
            }
            if next < length {
                offsets.append(next)
            }
            cursor = next
        }
        lineStartOffsets = offsets

        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let threshold = max(1, maxChars / 2)
        var widest: CGFloat = 0
        for range in candidateRanges where range.length >= threshold {
            let line = source.substring(with: range) as NSString
            let width = line.size(withAttributes: attrs).width
            if width > widest {
                widest = width
            }
        }
        maxLineWidth = widest
    }

    func logicalLineIndex(forCharacterOffset offset: Int) -> Int {
        var low = 0
        var high = lineStartOffsets.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStartOffsets[mid] <= offset {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let highlightedLines,
              let layoutManager,
              let textStorage,
              !lineStartOffsets.isEmpty
        else {
            return
        }

        let relStart = max(0, highlightedLines.lowerBound - firstLineNumber)
        let relEnd = min(lineStartOffsets.count - 1, highlightedLines.upperBound - firstLineNumber)
        guard relStart <= relEnd else { return }

        let charStart = lineStartOffsets[relStart]
        let charEnd = relEnd + 1 < lineStartOffsets.count
            ? lineStartOffsets[relEnd + 1]
            : textStorage.length

        let originY = textContainerOrigin.y
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        if charStart >= textStorage.length {
            let extra = layoutManager.extraLineFragmentRect
            if extra.height > 0 {
                minY = extra.minY + originY
                maxY = extra.maxY + originY
            }
        } else {
            var spanLength = max(0, charEnd - charStart)
            let nsString = textStorage.string as NSString
            if spanLength > 1
                && nsString.character(at: charStart + spanLength - 1) == 0x0A
                && nsString.character(at: charStart + spanLength - 2) != 0x0A
            {
                spanLength -= 1
            }
            let safeLength = max(1, min(spanLength, textStorage.length - charStart))
            let charRange = NSRange(location: charStart, length: safeLength)
            let glyphRange = layoutManager.glyphRange(forCharacterRange: charRange, actualCharacterRange: nil)
            if glyphRange.length > 0 {
                layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, _, _ in
                    minY = min(minY, lineRect.minY + originY)
                    maxY = max(maxY, lineRect.maxY + originY)
                }
            }
        }

        guard minY < maxY else { return }
        let band = NSRect(x: rect.minX, y: minY, width: rect.width, height: maxY - minY)
        if band.intersects(rect) {
            highlightFillColor.setFill()
            band.fill()
            let accent = NSRect(x: 0, y: minY, width: 2, height: maxY - minY)
            if accent.intersects(rect) {
                highlightAccentColor.setFill()
                accent.fill()
            }
        }
    }

    func scrollToLine(_ lineNumber: Int, in scrollView: NSScrollView) {
        let relIndex = lineNumber - firstLineNumber
        guard relIndex >= 0,
              relIndex < lineStartOffsets.count,
              let layoutManager,
              let textContainer,
              let textStorage
        else {
            return
        }

        layoutManager.ensureLayout(for: textContainer)
        let charOffset = lineStartOffsets[relIndex]
        let lineRect: NSRect
        if charOffset < textStorage.length {
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: charOffset)
            lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        } else {
            lineRect = layoutManager.extraLineFragmentRect
        }

        let viewportHeight = scrollView.contentView.bounds.height
        guard viewportHeight > 0 else { return }
        let lineY = lineRect.minY + textContainerOrigin.y
        let desiredY = lineY - viewportHeight * 0.35
        let maxScrollY = max(0, bounds.height - viewportHeight)
        let clampedY = min(max(0, desiredY), maxScrollY)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: clampedY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

private final class K9LineNumberGutterView: NSView {
    weak var scrollView: NSScrollView?
    weak var codeTextView: K9CodeTextView?
    var gutterBackgroundColor: NSColor = NSColor.windowBackgroundColor
    var dividerColor: NSColor = NSColor.separatorColor
    var numberColor: NSColor = NSColor.secondaryLabelColor
    var highlightedNumberColor: NSColor = NSColor.systemBlue
    var highlightFillColor: NSColor = NSColor.systemBlue.withAlphaComponent(0.14)
    var numberFont: NSFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    var highlightedNumberFont: NSFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)

    private var observers: [NSObjectProtocol] = []

    init(scrollView: NSScrollView, codeTextView: K9CodeTextView) {
        self.scrollView = scrollView
        self.codeTextView = codeTextView
        super.init(frame: .zero)
        installObservers(scrollView: scrollView, textView: codeTextView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override var isFlipped: Bool { true }

    override func scrollWheel(with event: NSEvent) {
        scrollView?.scrollWheel(with: event)
    }

    private func installObservers(scrollView: NSScrollView, textView: NSTextView) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak self] _ in
            self?.needsDisplay = true
        })
        observers.append(center.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: textView,
            queue: .main
        ) { [weak self] _ in
            self?.needsDisplay = true
        })
    }

    func preferredWidth() -> CGFloat {
        guard let codeTextView else { return 44 }
        let maxLine = max(1, codeTextView.firstLineNumber + max(0, codeTextView.lineStartOffsets.count - 1))
        let digits = max(3, String(maxLine).count)
        let sample = String(repeating: "8", count: digits) as NSString
        let width = ceil(sample.size(withAttributes: [.font: numberFont]).width)
        return max(40, width + 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        gutterBackgroundColor.setFill()
        dirtyRect.fill()

        dividerColor.setFill()
        NSRect(x: bounds.width - 0.5, y: dirtyRect.minY, width: 0.5, height: dirtyRect.height).fill()

        guard let codeTextView,
              let layoutManager = codeTextView.layoutManager,
              let textContainer = codeTextView.textContainer,
              let scrollView
        else {
            return
        }

        let visibleBounds = scrollView.contentView.bounds
        let origin = codeTextView.textContainerOrigin
        let visibleContainerRect = NSRect(
            x: visibleBounds.minX - origin.x,
            y: visibleBounds.minY - origin.y,
            width: visibleBounds.width,
            height: visibleBounds.height
        )
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleContainerRect, in: textContainer)
        let highlighted = codeTextView.highlightedLines
        let regularAttrs: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: numberColor
        ]
        let highlightedAttrs: [NSAttributedString.Key: Any] = [
            .font: highlightedNumberFont,
            .foregroundColor: highlightedNumberColor
        ]

        if glyphRange.length > 0 {
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, _, fragmentGlyphRange, _ in
                let charRange = layoutManager.characterRange(forGlyphRange: fragmentGlyphRange, actualGlyphRange: nil)
                let logicalIndex = codeTextView.logicalLineIndex(forCharacterOffset: charRange.location)
                let isFirstVisualLine = charRange.location == codeTextView.lineStartOffsets[logicalIndex]
                let displayLine = codeTextView.firstLineNumber + logicalIndex
                let isHighlighted = highlighted?.contains(displayLine) == true

                let yInGutter = lineRect.minY + origin.y - visibleBounds.minY
                let rowRect = NSRect(x: 0, y: yInGutter, width: self.bounds.width - 0.5, height: lineRect.height)

                if isHighlighted {
                    self.highlightFillColor.setFill()
                    rowRect.fill()
                }

                guard isFirstVisualLine else { return }
                let label = String(displayLine) as NSString
                let attrs = isHighlighted ? highlightedAttrs : regularAttrs
                let labelSize = label.size(withAttributes: attrs)
                let drawPoint = NSPoint(
                    x: self.bounds.width - labelSize.width - 10,
                    y: rowRect.minY + (rowRect.height - labelSize.height) * 0.5
                )
                label.draw(at: drawPoint, withAttributes: attrs)
            }
        }
    }
}
