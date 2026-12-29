import AppKit
import Foundation

struct K9FileLineRange: Equatable, Hashable, Sendable {
    let startLine: Int
    let endLine: Int?
    let column: Int?

    init(startLine: Int, endLine: Int? = nil, column: Int? = nil) {
        let normalizedStart = max(1, startLine)
        self.startLine = normalizedStart
        if let endLine, endLine > normalizedStart {
            self.endLine = endLine
        } else {
            self.endLine = nil
        }
        if let column, column > 0 {
            self.column = column
        } else {
            self.column = nil
        }
    }

    var displayLabel: String {
        if let endLine, endLine > startLine {
            return "L\(startLine)–\(endLine)"
        }
        if let column, column > 0 {
            return "L\(startLine):\(column)"
        }
        return "L\(startLine)"
    }
}

struct K9FilePreviewTarget: Identifiable, Equatable, Hashable, Sendable {
    let url: URL
    let displayPath: String
    let lineRange: K9FileLineRange?
    let baseRoots: [URL]

    init(
        url: URL,
        displayPath: String,
        lineRange: K9FileLineRange? = nil,
        baseRoots: [URL] = []
    ) {
        self.url = url
        self.displayPath = displayPath
        self.lineRange = lineRange
        self.baseRoots = baseRoots
    }

    var id: String {
        if let lineRange {
            return "\(url.path)#\(lineRange.displayLabel)"
        }
        return url.path
    }

    var isDirectory: Bool {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
            return isDir.boolValue
        }
        return url.hasDirectoryPath
    }
}

enum K9OpenableTarget: Equatable, Sendable {
    case file(K9FilePreviewTarget)
    case externalURL(URL)
    case task(String)
    case view(String)
}

struct K9ExternalApp: Identifiable, Equatable, Hashable, Sendable {
    let url: URL
    let name: String
    let isDefault: Bool

    var id: String { url.path }
}

enum K9ExternalOpener {
    @discardableResult
    static func openExternally(_ fileURL: URL) -> Bool {
        if NSWorkspace.shared.open(fileURL) {
            return true
        }
        guard isReadableTextFile(fileURL),
              let textEditURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
        else {
            return false
        }
        NSWorkspace.shared.open(
            [fileURL],
            withApplicationAt: textEditURL,
            configuration: NSWorkspace.OpenConfiguration(),
            completionHandler: nil
        )
        return true
    }

    static func open(_ fileURL: URL, withApplication appURL: URL) {
        NSWorkspace.shared.open(
            [fileURL],
            withApplicationAt: appURL,
            configuration: NSWorkspace.OpenConfiguration(),
            completionHandler: nil
        )
    }

    static func installedApps(for fileURL: URL) -> [K9ExternalApp] {
        let workspace = NSWorkspace.shared
        let selfBundleURL = Bundle.main.bundleURL.standardizedFileURL
        let selfBundlePath = selfBundleURL.path
        let selfBundleID = Bundle.main.bundleIdentifier?.lowercased()

        let defaultAppURL = workspace.urlForApplication(toOpen: fileURL)?.standardizedFileURL
        let candidateURLs = workspace.urlsForApplications(toOpen: fileURL).map(\.standardizedFileURL)

        var seenPaths: Set<String> = []
        var seenNames: Set<String> = []
        var defaultEntry: K9ExternalApp?
        var otherEntries: [K9ExternalApp] = []

        func isSelfApp(_ appURL: URL) -> Bool {
            if appURL.path == selfBundlePath {
                return true
            }
            if let selfBundleID,
               let candidateID = Bundle(url: appURL)?.bundleIdentifier?.lowercased(),
               candidateID == selfBundleID
            {
                return true
            }
            return false
        }

        func displayName(for appURL: URL) -> String {
            let raw = FileManager.default.displayName(atPath: appURL.path)
            if raw.lowercased().hasSuffix(".app") {
                return String(raw.dropLast(4))
            }
            return raw
        }

        if let defaultAppURL, !isSelfApp(defaultAppURL) {
            let name = displayName(for: defaultAppURL)
            seenPaths.insert(defaultAppURL.path)
            seenNames.insert(name.lowercased())
            defaultEntry = K9ExternalApp(url: defaultAppURL, name: name, isDefault: true)
        }

        for appURL in candidateURLs {
            if isSelfApp(appURL) { continue }
            if seenPaths.contains(appURL.path) { continue }
            let name = displayName(for: appURL)
            let lowerName = name.lowercased()
            if seenNames.contains(lowerName) { continue }
            seenPaths.insert(appURL.path)
            seenNames.insert(lowerName)
            otherEntries.append(K9ExternalApp(url: appURL, name: name, isDefault: false))
        }

        otherEntries.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        if let defaultEntry {
            return [defaultEntry] + otherEntries
        }
        return otherEntries
    }

    static func revealInFinder(_ fileURL: URL) {
        let fileManager = FileManager.default
        var candidate = fileURL.standardizedFileURL
        while !fileManager.fileExists(atPath: candidate.path) {
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path {
                break
            }
            candidate = parent
        }
        guard fileManager.fileExists(atPath: candidate.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([candidate])
    }

    @discardableResult
    static func openExternalURL(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    private static func isReadableTextFile(_ fileURL: URL) -> Bool {
        let fileManager = FileManager.default
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDir),
              !isDir.boolValue,
              fileManager.isReadableFile(atPath: fileURL.path),
              let handle = try? FileHandle(forReadingFrom: fileURL)
        else {
            return false
        }
        defer { try? handle.close() }
        guard let sample = try? handle.read(upToCount: 4096) else {
            return false
        }
        return !sample.contains(0)
    }
}

enum K9AgentLinkResolver {
    static let fileLinkScheme = "k9file"

    private static let taskLinkScheme = "k9task"
    private static let viewLinkScheme = "k9view"
    private static let maxPathLength = 2048
    private static let maxLineNumber = 10_000_000

    private static let queryPathAllowedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/"
    )

    private static let knownOpaqueSchemes: Set<String> = [
        "mailto", "tel", "sms", "facetime", "callto",
        "x-apple.systempreferences", "maps", "itms-apps", "macappstore"
    ]

    private static let disallowedSchemes: Set<String> = [
        "javascript", "vbscript", "data", "about"
    ]

    private static let bareSchemePrefixes: [String] = [
        "https://", "http://", "file://", "mailto:", "tel:",
        "vscode://", "vscode-insiders://", "cursor://", "zed://",
        "ssh://", "sftp://", "ftp://", "ftps://",
        "slack://", "linear://", "notion://", "figma://",
        "obsidian://", "raycast://", "itms-apps://", "macappstore://",
        "x-apple.systempreferences:"
    ]

    private static let nonEmailFileExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "bmp", "ico", "icns", "tiff",
        "pdf", "swift", "tsx", "jsx", "json", "yaml", "yml", "toml", "lock",
        "xcodeproj", "xcworkspace", "xcstrings", "plist", "dylib", "framework", "bundle",
        "dmg", "pkg", "zip", "tar", "gz"
    ]

    private static let trailingStripCharacters: Set<Character> = [
        ".", ",", ";", ":", "!", "?", "'", "\"", "*", "_",
        "。", "，", "；", "：", "）", "】", "》", "、", "！", "？", "」", "』", "”", "’"
    ]

    private static let hardDelimiterCharacters: Set<Character> = [
        "<", ">", "\"", "'", "`", "|",
        "。", "，", "；", "：", "（", "）", "【", "】", "「", "」", "『", "』",
        "《", "》", "、", "！", "？", "“", "”", "‘", "’"
    ]

    private static let hashLineRangeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"#(?:L|l)(\d+)(?:-(?:L|l)?(\d+)|(?:C|c|:)(\d+))?$"#
    )

    private static let colonLineRangeRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #":(\d+)(?::(\d+)|-(\d+))?$"#
    )

    private static let standaloneLineSuffixRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^\d+(?::\d+|-\d+)?$"#
    )

    private static let emailLocalAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._%+-"
    )

    private static let domainAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-"
    )

    private static let domainLabelAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-"
    )

    private static let asciiPathWordChars = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._~/-"
    )

    private struct NormalizedRoot {
        let original: URL
        let standardized: URL
        let standardizedPath: String
        let resolvedPath: String
    }

    private final class ResolutionContext {
        let baseRoots: [URL]
        let normalizedRoots: [NormalizedRoot]
        let homePath: String
        private var existsCache: [String: Bool] = [:]
        private var dirCache: [String: Bool] = [:]

        init(baseRoots: [URL]) {
            var deduped: [URL] = []
            var roots: [NormalizedRoot] = []
            var seen: Set<String> = []
            for root in baseRoots {
                let standardized = root.standardizedFileURL
                let path = standardized.path
                guard !path.isEmpty, seen.insert(path).inserted else { continue }
                deduped.append(standardized)
                roots.append(
                    NormalizedRoot(
                        original: standardized,
                        standardized: standardized,
                        standardizedPath: path,
                        resolvedPath: standardized.resolvingSymlinksInPath().path
                    )
                )
            }
            self.baseRoots = deduped
            self.normalizedRoots = roots
            self.homePath = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        }

        func fileExists(atPath path: String) -> Bool {
            if let cached = existsCache[path] {
                return cached
            }
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
            existsCache[path] = exists
            dirCache[path] = exists && isDir.boolValue
            return exists
        }

        func isDirectory(atPath path: String) -> Bool {
            if let cached = dirCache[path] {
                return cached
            }
            _ = fileExists(atPath: path)
            return dirCache[path] ?? false
        }

        func formatDisplayPath(for fileURL: URL) -> String {
            let standardized = fileURL.standardizedFileURL
            let filePath = standardized.path
            let resolvedFilePath = standardized.resolvingSymlinksInPath().path

            for root in normalizedRoots {
                let prefix = root.standardizedPath.hasSuffix("/")
                    ? root.standardizedPath
                    : root.standardizedPath + "/"
                if filePath.hasPrefix(prefix), filePath.count > prefix.count {
                    return String(filePath.dropFirst(prefix.count))
                }
                let resolvedPrefix = root.resolvedPath.hasSuffix("/")
                    ? root.resolvedPath
                    : root.resolvedPath + "/"
                if resolvedFilePath.hasPrefix(resolvedPrefix), resolvedFilePath.count > resolvedPrefix.count {
                    return String(resolvedFilePath.dropFirst(resolvedPrefix.count))
                }
            }

            if filePath == homePath {
                return "~"
            }
            let homePrefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
            if filePath.hasPrefix(homePrefix) {
                return "~/" + filePath.dropFirst(homePrefix.count)
            }
            return filePath
        }
    }

    static func makeFileLinkURL(path: String, lineRange: K9FileLineRange? = nil) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalizedPath: String
        if trimmed == "~" || trimmed.hasPrefix("~/") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            normalizedPath = URL(fileURLWithPath: expanded).standardizedFileURL.path
        } else if trimmed.hasPrefix("/") {
            normalizedPath = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        } else {
            normalizedPath = trimmed
        }

        guard let encodedPath = normalizedPath.addingPercentEncoding(withAllowedCharacters: queryPathAllowedCharacters) else {
            return nil
        }

        var queryItems = ["path=\(encodedPath)"]
        if let lineRange {
            queryItems.append("line=\(lineRange.startLine)")
            if let endLine = lineRange.endLine {
                queryItems.append("endLine=\(endLine)")
            }
            if let column = lineRange.column {
                queryItems.append("col=\(column)")
            }
        }

        var components = URLComponents()
        components.scheme = fileLinkScheme
        components.host = "open"
        components.percentEncodedQuery = queryItems.joined(separator: "&")
        return components.url
    }

    static func parseFileLinkURL(_ url: URL, baseRoots: [URL] = []) -> K9FilePreviewTarget? {
        let context = ResolutionContext(baseRoots: baseRoots)
        return parseFileLinkURL(url, context: context)
    }

    private static func parseFileLinkURL(_ url: URL, context: ResolutionContext) -> K9FilePreviewTarget? {
        guard url.scheme?.lowercased() == fileLinkScheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let queryItems = components.queryItems,
              let rawPath = queryItems.first(where: { $0.name == "path" })?.value,
              !rawPath.isEmpty
        else {
            return nil
        }

        let startLine = queryItems.first(where: { $0.name == "line" })?.value.flatMap(Int.init)
        let endLine = queryItems.first(where: { $0.name == "endLine" })?.value.flatMap(Int.init)
        let column = queryItems.first(where: { $0.name == "col" })?.value.flatMap(Int.init)

        let lineRange: K9FileLineRange?
        if let startLine, startLine > 0, startLine <= maxLineNumber {
            let validEnd = endLine.flatMap { $0 > startLine && $0 <= maxLineNumber ? $0 : nil }
            let validCol = column.flatMap { $0 > 0 && $0 <= maxLineNumber ? $0 : nil }
            lineRange = K9FileLineRange(startLine: startLine, endLine: validEnd, column: validCol)
        } else {
            lineRange = nil
        }

        let expandedPath: String
        if rawPath == "~" || rawPath.hasPrefix("~/") {
            expandedPath = (rawPath as NSString).expandingTildeInPath
        } else {
            expandedPath = rawPath
        }

        let resolvedURL: URL
        let displayPath: String
        if expandedPath.hasPrefix("/") {
            resolvedURL = URL(fileURLWithPath: expandedPath).standardizedFileURL
            displayPath = context.formatDisplayPath(for: resolvedURL)
        } else if let existing = firstExistingURL(relativePath: expandedPath, context: context) {
            resolvedURL = existing
            displayPath = context.formatDisplayPath(for: resolvedURL)
        } else if let primaryRoot = context.normalizedRoots.first {
            resolvedURL = primaryRoot.standardized.appendingPathComponent(expandedPath).standardizedFileURL
            displayPath = context.formatDisplayPath(for: resolvedURL)
        } else {
            resolvedURL = URL(fileURLWithPath: expandedPath).standardizedFileURL
            displayPath = expandedPath
        }

        return K9FilePreviewTarget(
            url: resolvedURL,
            displayPath: displayPath,
            lineRange: lineRange,
            baseRoots: context.baseRoots
        )
    }

    static func resolveURL(_ url: URL, baseRoots: [URL]) -> K9OpenableTarget? {
        let context = ResolutionContext(baseRoots: baseRoots)
        return resolveURL(url, context: context)
    }

    private static func resolveURL(_ url: URL, context: ResolutionContext) -> K9OpenableTarget? {
        if let scheme = url.scheme?.lowercased(), !scheme.isEmpty {
            switch scheme {
            case taskLinkScheme:
                let id = extractOpaqueValue(from: url, scheme: scheme)
                return id.isEmpty ? nil : .task(id)
            case viewLinkScheme:
                let view = extractOpaqueValue(from: url, scheme: scheme)
                return view.isEmpty ? nil : .view(view)
            case fileLinkScheme:
                return parseFileLinkURL(url, context: context).map { .file($0) }
            case "file":
                return resolvePathString(url.absoluteString, context: context, requireExisting: false).map { .file($0) }
            default:
                if disallowedSchemes.contains(scheme) {
                    return nil
                }
                let raw = url.absoluteString
                if raw.contains("://") {
                    let hasHost = !(url.host?.isEmpty ?? true)
                    let hasPath = !url.path.isEmpty
                    if hasHost || hasPath {
                        return .externalURL(url)
                    }
                    return nil
                }
                let opaque = extractOpaqueValue(from: url, scheme: scheme)
                guard !opaque.isEmpty else { return nil }
                if knownOpaqueSchemes.contains(scheme) {
                    return .externalURL(url)
                }
                if isLocalhostPort(scheme: scheme, opaque: opaque) {
                    return URL(string: "http://\(raw)").map { .externalURL($0) }
                }
                if isStandaloneLineSuffix(opaque) {
                    if !scheme.contains(".") {
                        return resolvePathString(raw, context: context, requireExisting: true).map { .file($0) }
                    }
                    return resolvePathString(raw, context: context, requireExisting: false).map { .file($0) }
                }
                if !scheme.contains(".") {
                    return .externalURL(url)
                }
                return resolvePathString(raw, context: context, requireExisting: false).map { .file($0) }
            }
        }

        let raw = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !raw.hasPrefix("#") else { return nil }

        if raw.lowercased().hasPrefix("www.") {
            if let httpsURL = URL(string: "https://\(raw)") {
                return .externalURL(httpsURL)
            }
            return nil
        }

        if isIPv4HostPort(raw) {
            return URL(string: "http://\(raw)").map { .externalURL($0) }
        }

        if looksLikeFilePath(raw) {
            return resolvePathString(raw, context: context, requireExisting: false).map { .file($0) }
        }
        return nil
    }

    static func resolvePathString(
        _ raw: String,
        baseRoots: [URL],
        requireExisting: Bool = true
    ) -> K9FilePreviewTarget? {
        let context = ResolutionContext(baseRoots: baseRoots)
        return resolvePathString(raw, context: context, requireExisting: requireExisting)
    }

    private static func resolvePathString(
        _ raw: String,
        context: ResolutionContext,
        requireExisting: Bool
    ) -> K9FilePreviewTarget? {
        let cleaned = stripWrappingDelimiters(raw)
        guard !cleaned.isEmpty,
              cleaned.count <= maxPathLength,
              !cleaned.contains("\n"),
              !cleaned.contains("\r"),
              !cleaned.contains("\0")
        else {
            return nil
        }

        var workingPath = cleaned
        var preExtractedLineRange: K9FileLineRange?

        if workingPath.lowercased().hasPrefix("file://") {
            guard let parsed = parseFileURLString(workingPath) else {
                return nil
            }
            workingPath = parsed.path
            preExtractedLineRange = parsed.lineRange
        } else {
            if workingPath.contains("://") {
                return nil
            }
            if let colonIndex = workingPath.firstIndex(of: ":") {
                let prefix = String(workingPath[..<colonIndex]).lowercased()
                if prefix == taskLinkScheme
                    || prefix == viewLinkScheme
                    || prefix == fileLinkScheme
                    || knownOpaqueSchemes.contains(prefix)
                    || disallowedSchemes.contains(prefix)
                {
                    return nil
                }
            }
        }

        guard !workingPath.isEmpty else { return nil }

        if let existing = resolveExistingPathVariants(
            workingPath,
            preExtractedLineRange: preExtractedLineRange,
            context: context
        ) {
            return existing
        }

        guard !requireExisting else { return nil }

        let fallback = normalizeMissingPathCandidate(workingPath, preExtractedLineRange: preExtractedLineRange)
        let effectivePath = fallback.path
        let effectiveLineRange = fallback.lineRange
        guard !effectivePath.isEmpty else { return nil }

        if effectivePath.hasPrefix("/") {
            let candidateURL = URL(fileURLWithPath: effectivePath).standardizedFileURL
            return K9FilePreviewTarget(
                url: candidateURL,
                displayPath: context.formatDisplayPath(for: candidateURL),
                lineRange: effectiveLineRange,
                baseRoots: context.baseRoots
            )
        }

        if let primaryRoot = context.normalizedRoots.first {
            let candidateURL = primaryRoot.standardized.appendingPathComponent(effectivePath).standardizedFileURL
            return K9FilePreviewTarget(
                url: candidateURL,
                displayPath: context.formatDisplayPath(for: candidateURL),
                lineRange: effectiveLineRange,
                baseRoots: context.baseRoots
            )
        }

        let fallbackURL = URL(fileURLWithPath: effectivePath).standardizedFileURL
        return K9FilePreviewTarget(
            url: fallbackURL,
            displayPath: effectivePath,
            lineRange: effectiveLineRange,
            baseRoots: context.baseRoots
        )
    }

    private static func resolveExistingPathVariants(
        _ rawPath: String,
        preExtractedLineRange: K9FileLineRange?,
        context: ResolutionContext
    ) -> K9FilePreviewTarget? {
        if let found = resolveExistingPath(
            rawPath,
            preExtractedLineRange: preExtractedLineRange,
            context: context
        ) {
            return found
        }

        guard rawPath.contains("%") else { return nil }

        let split: (path: String, lineRange: K9FileLineRange?) = preExtractedLineRange == nil
            ? splitPathAndLineRange(rawPath)
            : (path: rawPath, lineRange: nil)
        let effectiveLineRange = preExtractedLineRange ?? split.lineRange

        if let decodedDirect = split.path.removingPercentEncoding, decodedDirect != split.path {
            if let found = resolveExistingPath(
                decodedDirect,
                preExtractedLineRange: effectiveLineRange,
                context: context
            ) {
                return found
            }
        }

        let strippedBeforeDecode = stripNonLineFragmentAndQuery(split.path)
        if strippedBeforeDecode != split.path,
           let decodedStripped = strippedBeforeDecode.removingPercentEncoding,
           decodedStripped != strippedBeforeDecode
        {
            if let found = resolveExistingPath(
                decodedStripped,
                preExtractedLineRange: effectiveLineRange,
                context: context
            ) {
                return found
            }
        }

        return nil
    }

    private static func resolveExistingPath(
        _ rawPath: String,
        preExtractedLineRange: K9FileLineRange?,
        context: ResolutionContext
    ) -> K9FilePreviewTarget? {
        let expandedPath = expandTildeIfNeeded(rawPath)
        guard !expandedPath.isEmpty else { return nil }

        if preExtractedLineRange == nil {
            if let literalTarget = findExistingFileTarget(path: expandedPath, lineRange: nil, context: context) {
                return literalTarget
            }
        }

        let split: (path: String, lineRange: K9FileLineRange?) = preExtractedLineRange == nil
            ? splitPathAndLineRange(expandedPath)
            : (path: expandedPath, lineRange: nil)
        let effectiveLineRange = preExtractedLineRange ?? split.lineRange

        if effectiveLineRange != nil {
            if let target = findExistingFileTarget(path: split.path, lineRange: effectiveLineRange, context: context) {
                return target
            }
            let stripped = stripNonLineFragmentAndQuery(split.path)
            if stripped != split.path,
               let target = findExistingFileTarget(path: stripped, lineRange: effectiveLineRange, context: context)
            {
                return target
            }
            return nil
        }

        let stripped = stripNonLineFragmentAndQuery(expandedPath)
        guard stripped != expandedPath, !stripped.isEmpty else { return nil }

        if let target = findExistingFileTarget(path: stripped, lineRange: nil, context: context) {
            return target
        }

        let strippedSplit = splitPathAndLineRange(stripped)
        if let lineRange = strippedSplit.lineRange,
           let target = findExistingFileTarget(path: strippedSplit.path, lineRange: lineRange, context: context)
        {
            return target
        }

        return nil
    }

    private static func findExistingFileTarget(
        path: String,
        lineRange: K9FileLineRange?,
        context: ResolutionContext
    ) -> K9FilePreviewTarget? {
        let candidatePath = expandTildeIfNeeded(path)
        guard !candidatePath.isEmpty else { return nil }

        if candidatePath.hasPrefix("/") {
            let candidateURL = URL(fileURLWithPath: candidatePath).standardizedFileURL
            guard context.fileExists(atPath: candidateURL.path) else { return nil }
            return K9FilePreviewTarget(
                url: candidateURL,
                displayPath: context.formatDisplayPath(for: candidateURL),
                lineRange: lineRange,
                baseRoots: context.baseRoots
            )
        }

        for root in context.normalizedRoots {
            let candidateURL = root.standardized.appendingPathComponent(candidatePath).standardizedFileURL
            if context.fileExists(atPath: candidateURL.path) {
                return K9FilePreviewTarget(
                    url: candidateURL,
                    displayPath: context.formatDisplayPath(for: candidateURL),
                    lineRange: lineRange,
                    baseRoots: context.baseRoots
                )
            }
        }
        return nil
    }

    private static func normalizeMissingPathCandidate(
        _ rawPath: String,
        preExtractedLineRange: K9FileLineRange?
    ) -> (path: String, lineRange: K9FileLineRange?) {
        let split: (path: String, lineRange: K9FileLineRange?) = preExtractedLineRange == nil
            ? splitPathAndLineRange(rawPath)
            : (path: rawPath, lineRange: nil)
        var effectiveLineRange = preExtractedLineRange ?? split.lineRange
        var candidate = stripNonLineFragmentAndQuery(split.path)

        if effectiveLineRange == nil {
            let afterStripSplit = splitPathAndLineRange(candidate)
            if afterStripSplit.lineRange != nil {
                candidate = afterStripSplit.path
                effectiveLineRange = afterStripSplit.lineRange
            }
        }

        if candidate.contains("%"), let decoded = candidate.removingPercentEncoding {
            candidate = decoded
        }

        candidate = expandTildeIfNeeded(candidate)
        return (path: candidate, lineRange: effectiveLineRange)
    }

    private static func expandTildeIfNeeded(_ path: String) -> String {
        if path == "~" || path.hasPrefix("~/") {
            return (path as NSString).expandingTildeInPath
        }
        return path
    }

    private static func stripNonLineFragmentAndQuery(_ rawPath: String) -> String {
        var result = rawPath
        if let hashIndex = result.firstIndex(of: "#"), hashIndex > result.startIndex {
            result = String(result[..<hashIndex])
        }
        if let queryIndex = result.firstIndex(of: "?"), queryIndex > result.startIndex {
            result = String(result[..<queryIndex])
        }
        return result
    }

    static func linkifyMarkdown(
        _ text: String,
        baseRoots: [URL],
        resolveTask: (String) -> String? = { _ in nil }
    ) -> String {
        guard !text.isEmpty else { return text }

        let context = ResolutionContext(baseRoots: baseRoots)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var outputLines: [String] = []
        outputLines.reserveCapacity(lines.count)

        var activeFenceChar: Character?
        var activeFenceLength = 0

        for lineSub in lines {
            let line = String(lineSub)
            if let fence = parseFenceMarker(line) {
                if let activeChar = activeFenceChar {
                    if fence.char == activeChar && fence.length >= activeFenceLength && fence.isClosing {
                        activeFenceChar = nil
                        activeFenceLength = 0
                    }
                } else {
                    activeFenceChar = fence.char
                    activeFenceLength = fence.length
                }
                outputLines.append(line)
                continue
            }

            if activeFenceChar != nil {
                outputLines.append(line)
                continue
            }

            outputLines.append(linkifyLine(line, context: context, resolveTask: resolveTask))
        }

        return outputLines.joined(separator: "\n")
    }

    static func extractFilePaths(in text: String, baseRoots: [URL]) -> [K9FilePreviewTarget] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let context = ResolutionContext(baseRoots: baseRoots)
        var results: [K9FilePreviewTarget] = []
        var seenIds: Set<String> = []

        func appendIfNew(_ target: K9FilePreviewTarget?) {
            guard let target,
                  context.fileExists(atPath: target.url.path),
                  seenIds.insert(target.id).inserted
            else {
                return
            }
            results.append(target)
        }

        if !trimmed.contains("\n"),
           let direct = resolvePathString(trimmed, context: context, requireExisting: true),
           !isDegeneratePath(trimmed)
        {
            appendIfNew(direct)
            return results
        }

        var index = text.startIndex
        while index < text.endIndex {
            let ch = text[index]

            if ch == "`" {
                if let span = parseCodeSpan(in: text, from: index) {
                    let inner = span.inner.trimmingCharacters(in: .whitespaces)
                    if !inner.isEmpty,
                       !isDegeneratePath(inner),
                       let target = resolveExtractedToken(inner, allowBareFilename: true, context: context)
                    {
                        appendIfNew(target)
                    }
                    index = span.endIndex
                    continue
                }
                index = text.index(after: index)
                continue
            }

            if ch == "\"" || ch == "'" {
                if let endQuote = findClosingQuote(ch, in: text, after: index) {
                    let quoted = String(text[text.index(after: index)..<endQuote]).trimmingCharacters(in: .whitespaces)
                    if !quoted.isEmpty,
                       !isDegeneratePath(quoted),
                       let target = resolveExtractedToken(quoted, allowBareFilename: true, context: context)
                    {
                        appendIfNew(target)
                        index = text.index(after: endQuote)
                        continue
                    }
                }
                index = text.index(after: index)
                continue
            }

            if isTokenBoundaryBefore(index, in: text) {
                if let schemeMatch = matchSchemeToken(in: text, from: index, prefixes: ["k9file://", "file://"]) {
                    if schemeMatch.raw.lowercased().hasPrefix("k9file://"),
                       let url = URL(string: schemeMatch.raw),
                       let target = parseFileLinkURL(url, context: context)
                    {
                        appendIfNew(target)
                    } else if let target = resolvePathString(schemeMatch.raw, context: context, requireExisting: true) {
                        appendIfNew(target)
                    }
                    index = schemeMatch.endIndex
                    continue
                }

                if let barePath = matchBarePathToken(in: text, from: index, context: context) {
                    appendIfNew(barePath.target)
                    index = barePath.endIndex
                    continue
                }
            }

            index = text.index(after: index)
        }

        return results
    }

    private static func resolveExtractedToken(
        _ token: String,
        allowBareFilename: Bool,
        context: ResolutionContext
    ) -> K9FilePreviewTarget? {
        if token.lowercased().hasPrefix("k9file://"),
           let url = URL(string: token)
        {
            return parseFileLinkURL(url, context: context)
        }
        guard let target = resolvePathString(token, context: context, requireExisting: true) else {
            return nil
        }
        if token.contains("/") || token.hasPrefix("~") || token.lowercased().hasPrefix("file://") {
            return target
        }
        if allowBareFilename {
            if !context.isDirectory(atPath: target.url.path) || target.lineRange != nil {
                return target
            }
        }
        return nil
    }

    private static func findClosingQuote(
        _ quote: Character,
        in text: String,
        after openIndex: String.Index
    ) -> String.Index? {
        var cursor = text.index(after: openIndex)
        var steps = 0
        while cursor < text.endIndex && steps < maxPathLength {
            let ch = text[cursor]
            if ch == "\n" || ch == "\r" {
                return nil
            }
            if ch == "\\" {
                let next = text.index(after: cursor)
                if next < text.endIndex {
                    cursor = text.index(after: next)
                    steps += 2
                    continue
                }
            }
            if ch == quote {
                return cursor
            }
            cursor = text.index(after: cursor)
            steps += 1
        }
        return nil
    }

    private struct FenceMarker {
        let char: Character
        let length: Int
        let isClosing: Bool
    }

    private static func parseFenceMarker(_ line: String) -> FenceMarker? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, first == "`" || first == "~" else {
            return nil
        }
        var count = 0
        var cursor = trimmed.startIndex
        while cursor < trimmed.endIndex && trimmed[cursor] == first {
            count += 1
            cursor = trimmed.index(after: cursor)
        }
        guard count >= 3 else { return nil }
        let rest = trimmed[cursor...]
        if first == "`" && rest.contains("`") {
            return nil
        }
        let isClosing = rest.trimmingCharacters(in: .whitespaces).isEmpty
        return FenceMarker(char: first, length: count, isClosing: isClosing)
    }

    private static func linkifyLine(
        _ line: String,
        context: ResolutionContext,
        resolveTask: (String) -> String?
    ) -> String {
        guard !line.isEmpty else { return line }

        var result = ""
        result.reserveCapacity(line.count)
        var index = line.startIndex

        while index < line.endIndex {
            let ch = line[index]

            if ch == "\\" {
                let next = line.index(after: index)
                if next < line.endIndex {
                    result.append(ch)
                    result.append(line[next])
                    index = line.index(after: next)
                    continue
                }
                result.append(ch)
                index = next
                continue
            }

            if ch == "`" {
                if let span = parseCodeSpan(in: line, from: index) {
                    let inner = span.inner.trimmingCharacters(in: .whitespaces)
                    if !inner.isEmpty, let taskReplacement = resolveTask(inner) {
                        if taskReplacement.hasPrefix("[") && taskReplacement.contains("](") && taskReplacement.hasSuffix(")") {
                            result += taskReplacement
                        } else if !taskReplacement.isEmpty {
                            result += "[\(inner)](\(taskLinkScheme):\(taskReplacement))"
                        } else {
                            result += span.raw
                        }
                    } else if !inner.isEmpty,
                              !isDegeneratePath(inner),
                              let target = resolvePathString(inner, context: context, requireExisting: true),
                              let linkURL = makeFileLinkURL(path: target.url.path, lineRange: target.lineRange)
                    {
                        result += "[\(span.raw)](\(linkURL.absoluteString))"
                    } else {
                        result += span.raw
                    }
                    index = span.endIndex
                    continue
                }
                result.append(ch)
                index = line.index(after: index)
                continue
            }

            if ch == "!" {
                let next = line.index(after: index)
                if next < line.endIndex, line[next] == "[",
                   let mdLink = parseMarkdownLink(in: line, from: next)
                {
                    result.append("!")
                    result += line[next..<mdLink.endIndex]
                    index = mdLink.endIndex
                    continue
                }
                result.append(ch)
                index = next
                continue
            }

            if ch == "[" {
                if let mdLink = parseMarkdownLink(in: line, from: index) {
                    result += rewriteMarkdownLink(mdLink, context: context)
                    index = mdLink.endIndex
                    continue
                }
                result.append(ch)
                index = line.index(after: index)
                continue
            }

            if ch == "<" {
                if let autolink = parseAutolink(in: line, from: index, context: context) {
                    result += autolink.replacement
                    index = autolink.endIndex
                    continue
                }
                result.append(ch)
                index = line.index(after: index)
                continue
            }

            if isTokenBoundaryBefore(index, in: line) {
                if let bareURL = matchBareURL(in: line, from: index, context: context) {
                    result += bareURL.replacement
                    index = bareURL.endIndex
                    continue
                }

                if let bareWWW = matchBareWWW(in: line, from: index) {
                    result += bareWWW.replacement
                    index = bareWWW.endIndex
                    continue
                }

                if let bareEmail = matchBareEmail(in: line, from: index, context: context) {
                    result += bareEmail.replacement
                    index = bareEmail.endIndex
                    continue
                }

                if let barePath = matchBarePathToken(in: line, from: index, context: context),
                   let linkURL = makeFileLinkURL(path: barePath.target.url.path, lineRange: barePath.target.lineRange)
                {
                    let escapedLabel = escapeMarkdownLinkLabel(barePath.matchedText)
                    result += "[\(escapedLabel)](\(linkURL.absoluteString))"
                    index = barePath.endIndex
                    continue
                }
            }

            result.append(ch)
            index = line.index(after: index)
        }

        return result
    }

    private struct CodeSpanMatch {
        let raw: String
        let inner: String
        let endIndex: String.Index
    }

    private static func parseCodeSpan(in text: String, from start: String.Index) -> CodeSpanMatch? {
        var tickEnd = start
        var tickCount = 0
        while tickEnd < text.endIndex && text[tickEnd] == "`" {
            tickCount += 1
            tickEnd = text.index(after: tickEnd)
        }
        guard tickCount > 0 else { return nil }

        var cursor = tickEnd
        while cursor < text.endIndex {
            if text[cursor] == "`" {
                let closeStart = cursor
                var closeCount = 0
                while cursor < text.endIndex && text[cursor] == "`" {
                    closeCount += 1
                    cursor = text.index(after: cursor)
                }
                if closeCount == tickCount {
                    let raw = String(text[start..<cursor])
                    let inner = String(text[tickEnd..<closeStart])
                    return CodeSpanMatch(raw: raw, inner: inner, endIndex: cursor)
                }
            } else {
                cursor = text.index(after: cursor)
            }
        }
        return nil
    }

    private struct MarkdownLinkMatch {
        let raw: String
        let label: String
        let destination: String
        let titleSuffix: String
        let endIndex: String.Index
    }

    private static func parseMarkdownLink(in line: String, from start: String.Index) -> MarkdownLinkMatch? {
        guard start < line.endIndex && line[start] == "[" else { return nil }

        var cursor = line.index(after: start)
        var bracketDepth = 1
        var labelEnd: String.Index?

        while cursor < line.endIndex {
            let ch = line[cursor]
            if ch == "\\" {
                let next = line.index(after: cursor)
                cursor = next < line.endIndex ? line.index(after: next) : next
                continue
            }
            if ch == "`" {
                if let span = parseCodeSpan(in: line, from: cursor) {
                    cursor = span.endIndex
                    continue
                }
            }
            if ch == "[" {
                bracketDepth += 1
            } else if ch == "]" {
                bracketDepth -= 1
                if bracketDepth == 0 {
                    labelEnd = cursor
                    break
                }
            }
            cursor = line.index(after: cursor)
        }

        guard let labelEnd else { return nil }
        let afterLabel = line.index(after: labelEnd)
        guard afterLabel < line.endIndex && line[afterLabel] == "(" else { return nil }

        var destCursor = line.index(after: afterLabel)
        while destCursor < line.endIndex && (line[destCursor] == " " || line[destCursor] == "\t") {
            destCursor = line.index(after: destCursor)
        }
        guard destCursor < line.endIndex else { return nil }

        let destination: String
        var afterDest: String.Index

        if line[destCursor] == "<" {
            let innerStart = line.index(after: destCursor)
            var scan = innerStart
            var foundClose: String.Index?
            while scan < line.endIndex {
                if line[scan] == "\\" {
                    let next = line.index(after: scan)
                    scan = next < line.endIndex ? line.index(after: next) : next
                    continue
                }
                if line[scan] == ">" {
                    foundClose = scan
                    break
                }
                if line[scan] == "<" {
                    return nil
                }
                scan = line.index(after: scan)
            }
            guard let foundClose else { return nil }
            destination = String(line[innerStart..<foundClose])
            afterDest = line.index(after: foundClose)
        } else {
            var scan = destCursor
            var parenDepth = 0
            while scan < line.endIndex {
                let ch = line[scan]
                if ch == "\\" {
                    let next = line.index(after: scan)
                    scan = next < line.endIndex ? line.index(after: next) : next
                    continue
                }
                if ch == "(" {
                    parenDepth += 1
                } else if ch == ")" {
                    if parenDepth == 0 {
                        break
                    }
                    parenDepth -= 1
                } else if ch == " " || ch == "\t" {
                    break
                }
                scan = line.index(after: scan)
            }
            destination = String(line[destCursor..<scan])
            afterDest = scan
        }

        var closeCursor = afterDest
        var titleSuffix = ""
        while closeCursor < line.endIndex && (line[closeCursor] == " " || line[closeCursor] == "\t") {
            closeCursor = line.index(after: closeCursor)
        }

        if closeCursor < line.endIndex && line[closeCursor] != ")" {
            let titleStart = afterDest
            let opener = line[closeCursor]
            let closer: Character?
            if opener == "\"" {
                closer = "\""
            } else if opener == "'" {
                closer = "'"
            } else if opener == "(" {
                closer = ")"
            } else {
                closer = nil
            }
            guard let closer else { return nil }
            closeCursor = line.index(after: closeCursor)
            var foundTitleClose = false
            while closeCursor < line.endIndex {
                if line[closeCursor] == "\\" {
                    let next = line.index(after: closeCursor)
                    closeCursor = next < line.endIndex ? line.index(after: next) : next
                    continue
                }
                if line[closeCursor] == closer {
                    closeCursor = line.index(after: closeCursor)
                    foundTitleClose = true
                    break
                }
                closeCursor = line.index(after: closeCursor)
            }
            guard foundTitleClose else { return nil }
            titleSuffix = String(line[titleStart..<closeCursor])
            while closeCursor < line.endIndex && (line[closeCursor] == " " || line[closeCursor] == "\t") {
                closeCursor = line.index(after: closeCursor)
            }
        }

        guard closeCursor < line.endIndex && line[closeCursor] == ")" else { return nil }
        let endIndex = line.index(after: closeCursor)
        let label = String(line[line.index(after: start)..<labelEnd])
        let raw = String(line[start..<endIndex])

        return MarkdownLinkMatch(
            raw: raw,
            label: label,
            destination: destination,
            titleSuffix: titleSuffix,
            endIndex: endIndex
        )
    }

    private static func rewriteMarkdownLink(
        _ match: MarkdownLinkMatch,
        context: ResolutionContext
    ) -> String {
        let dest = match.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dest.isEmpty, !dest.hasPrefix("#") else {
            return match.raw
        }

        let lower = dest.lowercased()
        if lower.hasPrefix("www.") {
            let updatedDest = "https://\(dest)"
            return formatMarkdownLink(label: match.label, destination: updatedDest, titleSuffix: match.titleSuffix)
        }

        if lower.hasPrefix("file://") {
            if let target = resolvePathString(dest, context: context, requireExisting: false),
               let linkURL = makeFileLinkURL(path: target.url.path, lineRange: target.lineRange)
            {
                return formatMarkdownLink(label: match.label, destination: linkURL.absoluteString, titleSuffix: match.titleSuffix)
            }
            return match.raw
        }

        if hasNonFileURLScheme(dest) || isSchemelessHostPort(dest) {
            return match.raw
        }

        if let existing = resolvePathString(dest, context: context, requireExisting: true),
           let linkURL = makeFileLinkURL(path: existing.url.path, lineRange: existing.lineRange)
        {
            return formatMarkdownLink(label: match.label, destination: linkURL.absoluteString, titleSuffix: match.titleSuffix)
        }

        if isUnresolvedSingleSegmentColonToken(dest) {
            return match.raw
        }

        if !context.normalizedRoots.isEmpty,
           let resolved = resolvePathString(dest, context: context, requireExisting: false),
           let linkURL = makeFileLinkURL(path: resolved.url.path, lineRange: resolved.lineRange)
        {
            return formatMarkdownLink(label: match.label, destination: linkURL.absoluteString, titleSuffix: match.titleSuffix)
        }

        let normalized = normalizeMissingPathCandidate(dest, preExtractedLineRange: nil)
        if !normalized.path.isEmpty,
           let linkURL = makeFileLinkURL(path: normalized.path, lineRange: normalized.lineRange)
        {
            return formatMarkdownLink(label: match.label, destination: linkURL.absoluteString, titleSuffix: match.titleSuffix)
        }

        return match.raw
    }

    private static func isSchemelessHostPort(_ raw: String) -> Bool {
        if isIPv4HostPort(raw) {
            return true
        }
        guard let colonIdx = raw.firstIndex(of: ":") else { return false }
        let host = String(raw[..<colonIdx]).lowercased()
        let remainder = String(raw[raw.index(after: colonIdx)...])
        return isLocalhostPort(scheme: host, opaque: remainder)
    }

    private static func isLocalhostPort(scheme: String, opaque: String) -> Bool {
        guard scheme == "localhost", !opaque.isEmpty else { return false }
        let portSegment = opaque.split(whereSeparator: { $0 == "/" || $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
        guard !portSegment.isEmpty, portSegment.count <= 5, portSegment.allSatisfy(\.isNumber) else {
            return false
        }
        return true
    }

    private static func isIPv4HostPort(_ raw: String) -> Bool {
        guard let colonIdx = raw.firstIndex(of: ":") else { return false }
        let host = raw[..<colonIdx]
        let remainder = raw[raw.index(after: colonIdx)...]
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4,
              octets.allSatisfy({ octet in
                  guard !octet.isEmpty, octet.count <= 3, octet.allSatisfy(\.isNumber), let val = Int(octet) else {
                      return false
                  }
                  return val >= 0 && val <= 255
              })
        else {
            return false
        }
        let portSegment = remainder.split(whereSeparator: { $0 == "/" || $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
        return !portSegment.isEmpty && portSegment.count <= 5 && portSegment.allSatisfy(\.isNumber)
    }

    private static func isUnresolvedSingleSegmentColonToken(_ raw: String) -> Bool {
        guard !raw.contains("/"), let colonIdx = raw.firstIndex(of: ":") else { return false }
        let prefix = raw[..<colonIdx]
        guard let first = prefix.first, !prefix.contains(".") else { return false }
        return first.isASCII && first.isLetter
            && prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-") })
    }

    private static func hasNonFileURLScheme(_ raw: String) -> Bool {
        if raw.contains("://") {
            return !raw.lowercased().hasPrefix("file://")
        }
        guard let colonIdx = raw.firstIndex(of: ":") else { return false }
        let prefix = String(raw[..<colonIdx]).lowercased()
        guard !prefix.isEmpty,
              let first = prefix.first,
              first.isASCII && first.isLetter,
              prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".") })
        else {
            return false
        }
        if prefix == taskLinkScheme
            || prefix == viewLinkScheme
            || prefix == fileLinkScheme
            || knownOpaqueSchemes.contains(prefix)
            || disallowedSchemes.contains(prefix)
        {
            return true
        }
        let remainder = String(raw[raw.index(after: colonIdx)...])
        if isStandaloneLineSuffix(remainder) {
            return false
        }
        return !prefix.contains(".")
    }

    private static func formatMarkdownLink(
        label: String,
        destination: String,
        titleSuffix: String
    ) -> String {
        let needsAngles = destination.contains("(") || destination.contains(")") || destination.contains(" ")
        let formattedDest = needsAngles ? "<\(destination)>" : destination
        return "[\(label)](\(formattedDest)\(titleSuffix))"
    }

    private struct ReplacementMatch {
        let replacement: String
        let endIndex: String.Index
    }

    private static func parseAutolink(
        in line: String,
        from start: String.Index,
        context: ResolutionContext
    ) -> ReplacementMatch? {
        var cursor = line.index(after: start)
        while cursor < line.endIndex {
            let ch = line[cursor]
            if ch == ">" {
                let inner = String(line[line.index(after: start)..<cursor])
                guard !inner.isEmpty else { return nil }
                let end = line.index(after: cursor)
                let lower = inner.lowercased()

                if lower.hasPrefix("file://") {
                    if let target = resolvePathString(inner, context: context, requireExisting: false),
                       let linkURL = makeFileLinkURL(path: target.url.path, lineRange: target.lineRange)
                    {
                        return ReplacementMatch(
                            replacement: "[\(escapeMarkdownLinkLabel(inner))](\(linkURL.absoluteString))",
                            endIndex: end
                        )
                    }
                    return ReplacementMatch(replacement: String(line[start..<end]), endIndex: end)
                }

                if lower.hasPrefix("www.") && isValidWWWHostAndPath(inner) {
                    return ReplacementMatch(
                        replacement: formatMarkdownLink(label: escapeMarkdownLinkLabel(inner), destination: "https://\(inner)", titleSuffix: ""),
                        endIndex: end
                    )
                }

                if hasNonFileURLScheme(inner) || isValidBareEmail(inner) {
                    return ReplacementMatch(replacement: String(line[start..<end]), endIndex: end)
                }

                if !isDegeneratePath(inner),
                   inner.contains("/") || inner.hasPrefix("~"),
                   let target = resolvePathString(inner, context: context, requireExisting: true),
                   let linkURL = makeFileLinkURL(path: target.url.path, lineRange: target.lineRange)
                {
                    return ReplacementMatch(
                        replacement: "[\(escapeMarkdownLinkLabel(inner))](\(linkURL.absoluteString))",
                        endIndex: end
                    )
                }

                return nil
            }
            if ch.isWhitespace || ch == "<" {
                return nil
            }
            cursor = line.index(after: cursor)
        }
        return nil
    }

    private struct SchemeTokenMatch {
        let raw: String
        let endIndex: String.Index
    }

    private static func matchSchemeToken(
        in text: String,
        from start: String.Index,
        prefixes: [String]
    ) -> SchemeTokenMatch? {
        let slice = text[start...]
        var matchedPrefix: String?
        for prefix in prefixes {
            if slice.count >= prefix.count {
                let prefixEnd = text.index(start, offsetBy: prefix.count)
                if text[start..<prefixEnd].lowercased() == prefix {
                    matchedPrefix = prefix
                    break
                }
            }
        }
        guard let prefix = matchedPrefix else { return nil }

        let scanEnd = scanRawTokenEnd(in: text, from: start)
        let rawToken = String(text[start..<scanEnd])
        let trimmedToken = trimTrailingPunctuation(rawToken)
        guard trimmedToken.count > prefix.count else { return nil }

        let remainder = String(trimmedToken.dropFirst(prefix.count))
        if prefix == "mailto:" {
            guard isValidBareEmail(remainder) else { return nil }
        } else if prefix == "tel:" {
            guard let first = remainder.first, first == "+" || first.isNumber, remainder.contains(where: \.isNumber) else {
                return nil
            }
        } else if prefix.hasSuffix("://") {
            guard !remainder.isEmpty, remainder.contains(where: { $0.isLetter || $0.isNumber || $0 == "/" || $0 == "~" }) else {
                return nil
            }
        }

        let endIndex = text.index(start, offsetBy: trimmedToken.count)
        return SchemeTokenMatch(raw: trimmedToken, endIndex: endIndex)
    }

    private static func matchBareURL(
        in line: String,
        from start: String.Index,
        context: ResolutionContext
    ) -> ReplacementMatch? {
        guard let match = matchSchemeToken(in: line, from: start, prefixes: bareSchemePrefixes) else {
            return nil
        }

        if match.raw.lowercased().hasPrefix("file://") {
            if let target = resolvePathString(match.raw, context: context, requireExisting: false),
               let linkURL = makeFileLinkURL(path: target.url.path, lineRange: target.lineRange)
            {
                return ReplacementMatch(
                    replacement: "[\(escapeMarkdownLinkLabel(match.raw))](\(linkURL.absoluteString))",
                    endIndex: match.endIndex
                )
            }
        }

        let label = escapeMarkdownLinkLabel(match.raw)
        let replacement = formatMarkdownLink(label: label, destination: match.raw, titleSuffix: "")
        return ReplacementMatch(replacement: replacement, endIndex: match.endIndex)
    }

    private static func matchBareWWW(in line: String, from start: String.Index) -> ReplacementMatch? {
        let slice = line[start...]
        guard slice.count > 6 else { return nil }
        let prefixEnd = line.index(start, offsetBy: 4)
        guard line[start..<prefixEnd].lowercased() == "www." else { return nil }

        if start > line.startIndex {
            let prev = line[line.index(before: start)]
            if prev == "." || prev == "/" || prev == "@" || prev == ":" {
                return nil
            }
        }

        let scanEnd = scanRawTokenEnd(in: line, from: start)
        let rawToken = String(line[start..<scanEnd])
        let trimmed = trimTrailingPunctuation(rawToken)
        guard isValidWWWHostAndPath(trimmed) else { return nil }

        let endIndex = line.index(start, offsetBy: trimmed.count)
        let label = escapeMarkdownLinkLabel(trimmed)
        let replacement = formatMarkdownLink(label: label, destination: "https://\(trimmed)", titleSuffix: "")
        return ReplacementMatch(replacement: replacement, endIndex: endIndex)
    }

    private static func isValidWWWHostAndPath(_ candidate: String) -> Bool {
        guard candidate.lowercased().hasPrefix("www.") else { return false }
        let hostPart: Substring
        if let slashIdx = candidate.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            hostPart = candidate[..<slashIdx]
        } else {
            hostPart = candidate[...]
        }
        let hostWithoutPort: Substring
        if let colonIdx = hostPart.firstIndex(of: ":") {
            let portPart = hostPart[hostPart.index(after: colonIdx)...]
            guard !portPart.isEmpty, portPart.allSatisfy(\.isNumber) else { return false }
            hostWithoutPort = hostPart[..<colonIdx]
        } else {
            hostWithoutPort = hostPart
        }
        let labels = hostWithoutPort.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 3 else { return false }
        for label in labels {
            guard !label.isEmpty,
                  label.first != "-",
                  label.last != "-",
                  label.unicodeScalars.allSatisfy({ domainLabelAllowed.contains($0) })
            else {
                return false
            }
        }
        guard let tld = labels.last,
              tld.count >= 2,
              tld.count <= 24,
              tld.allSatisfy({ $0.isASCII && $0.isLetter })
        else {
            return false
        }
        return true
    }

    private static func matchBareEmail(
        in line: String,
        from start: String.Index,
        context: ResolutionContext
    ) -> ReplacementMatch? {
        guard let firstScalar = line[start].unicodeScalars.first,
              emailLocalAllowed.contains(firstScalar),
              line[start] != "."
        else {
            return nil
        }

        if start > line.startIndex {
            let prev = line[line.index(before: start)]
            if prev == "/" || prev == "@" || prev == ":" {
                return nil
            }
        }

        let scanEnd = scanRawTokenEnd(in: line, from: start)
        let rawToken = String(line[start..<scanEnd])
        guard rawToken.contains("@") else { return nil }

        let trimmed = trimTrailingPunctuation(rawToken)
        guard isValidBareEmail(trimmed) else { return nil }

        let endIndex = line.index(start, offsetBy: trimmed.count)
        if endIndex < line.endIndex && line[endIndex] == ":" {
            let afterColon = line.index(after: endIndex)
            if afterColon < line.endIndex && !line[afterColon].isWhitespace {
                return nil
            }
        }

        if resolvePathString(trimmed, context: context, requireExisting: true) != nil {
            return nil
        }

        let label = escapeMarkdownLinkLabel(trimmed)
        return ReplacementMatch(replacement: "[\(label)](mailto:\(trimmed))", endIndex: endIndex)
    }

    private static func isValidBareEmail(_ candidate: String) -> Bool {
        guard candidate.count >= 5, candidate.count <= 254 else { return false }
        let parts = candidate.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }

        let local = parts[0]
        let domain = parts[1]
        guard !local.isEmpty, local.count <= 64,
              local.first != ".", local.last != ".",
              !local.contains(".."),
              local.unicodeScalars.allSatisfy({ emailLocalAllowed.contains($0) })
        else {
            return false
        }

        guard !domain.isEmpty, domain.count <= 253,
              domain.contains("."),
              !domain.contains(".."),
              domain.unicodeScalars.allSatisfy({ domainAllowed.contains($0) })
        else {
            return false
        }

        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        if let firstLabel = labels.first,
           firstLabel.count >= 2,
           firstLabel.last == "x" || firstLabel.last == "X",
           firstLabel.dropLast().allSatisfy(\.isNumber)
        {
            return false
        }

        for label in labels {
            guard !label.isEmpty, label.first != "-", label.last != "-" else {
                return false
            }
        }

        guard let tld = labels.last,
              tld.count >= 2,
              tld.count <= 24,
              tld.allSatisfy({ $0.isASCII && $0.isLetter }),
              !nonEmailFileExtensions.contains(tld.lowercased())
        else {
            return false
        }
        return true
    }

    private struct BarePathMatch {
        let matchedText: String
        let target: K9FilePreviewTarget
        let endIndex: String.Index
    }

    private static func matchBarePathToken(
        in text: String,
        from start: String.Index,
        context: ResolutionContext
    ) -> BarePathMatch? {
        let first = text[start]
        guard first == "/" || first == "~" || first == "." || first.isLetter || first.isNumber || first == "_" else {
            return nil
        }

        let scanEnd = scanRawTokenEnd(in: text, from: start)
        guard scanEnd > start else { return nil }

        let rawToken = String(text[start..<scanEnd])
        guard rawToken.contains("/"), !rawToken.hasPrefix("//"), !rawToken.contains("://") else {
            return nil
        }

        let candidate = trimTrailingPunctuation(rawToken)
        if !isDegeneratePath(candidate),
           candidate.contains("/"),
           let target = resolvePathString(candidate, context: context, requireExisting: true)
        {
            let endIndex = text.index(start, offsetBy: candidate.count)
            return BarePathMatch(matchedText: candidate, target: target, endIndex: endIndex)
        }

        if let asciiPrefixEnd = candidate.firstIndex(where: { !$0.isASCII }),
           asciiPrefixEnd > candidate.startIndex
        {
            let asciiCandidate = trimTrailingPunctuation(String(candidate[..<asciiPrefixEnd]))
            if !isDegeneratePath(asciiCandidate),
               asciiCandidate.contains("/"),
               let target = resolvePathString(asciiCandidate, context: context, requireExisting: true)
            {
                let endIndex = text.index(start, offsetBy: asciiCandidate.count)
                return BarePathMatch(matchedText: asciiCandidate, target: target, endIndex: endIndex)
            }
        }

        return nil
    }

    private static func scanRawTokenEnd(in text: String, from start: String.Index) -> String.Index {
        var cursor = start
        var steps = 0
        while cursor < text.endIndex && steps < maxPathLength {
            let ch = text[cursor]
            if ch.isWhitespace || hardDelimiterCharacters.contains(ch) {
                break
            }
            cursor = text.index(after: cursor)
            steps += 1
        }
        return cursor
    }

    private static func trimTrailingPunctuation(_ token: String) -> String {
        var result = token
        while let last = result.last {
            if trailingStripCharacters.contains(last) {
                result.removeLast()
                continue
            }
            if last == ")" {
                let openCount = result.filter { $0 == "(" }.count
                let closeCount = result.filter { $0 == ")" }.count
                if closeCount > openCount {
                    result.removeLast()
                    continue
                }
            }
            if last == "]" {
                let openCount = result.filter { $0 == "[" }.count
                let closeCount = result.filter { $0 == "]" }.count
                if closeCount > openCount {
                    result.removeLast()
                    continue
                }
            }
            if last == "}" {
                let openCount = result.filter { $0 == "{" }.count
                let closeCount = result.filter { $0 == "}" }.count
                if closeCount > openCount {
                    result.removeLast()
                    continue
                }
            }
            break
        }
        return result
    }

    private static func isTokenBoundaryBefore(_ index: String.Index, in text: String) -> Bool {
        guard index > text.startIndex else { return true }
        let prev = text[text.index(before: index)]
        guard prev.isASCII else { return true }
        guard let scalar = prev.unicodeScalars.first else { return true }
        return !asciiPathWordChars.contains(scalar)
    }

    private static func isDegeneratePath(_ raw: String) -> Bool {
        raw.isEmpty || raw == "/" || raw == "." || raw == ".." || raw == "./" || raw == "../" || raw == "~/"
    }

    private static func escapeMarkdownLinkLabel(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        for ch in text {
            switch ch {
            case "\\", "[", "]", "*", "_", "`", "~":
                output.append("\\")
                output.append(ch)
            default:
                output.append(ch)
            }
        }
        return output
    }

    private static func stripWrappingDelimiters(_ raw: String) -> String {
        var current = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [(Character, Character)] = [
            ("\"", "\""),
            ("'", "'"),
            ("`", "`"),
            ("<", ">"),
            ("(", ")"),
            ("[", "]")
        ]
        var changed = true
        while changed && current.count >= 2 {
            changed = false
            for (open, close) in pairs {
                if current.first == open && current.last == close {
                    current = String(current.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                    changed = true
                    break
                }
            }
        }
        return current
    }

    private static func parseFileURLString(_ raw: String) -> (path: String, lineRange: K9FileLineRange?)? {
        guard raw.lowercased().hasPrefix("file://") else { return nil }
        var body = String(raw.dropFirst(7))
        var fragmentLineRange: K9FileLineRange?

        if let hashIndex = body.lastIndex(of: "#") {
            let fragmentSuffix = String(body[hashIndex...])
            if let parsedRange = parseHashLineRange(fragmentSuffix) {
                fragmentLineRange = parsedRange
                body = String(body[..<hashIndex])
            }
        }

        let pathWithEncoding: String
        if body.hasPrefix("/") {
            pathWithEncoding = body
        } else if body.hasPrefix("~/") || body == "~" {
            pathWithEncoding = body
        } else if let slashIndex = body.firstIndex(of: "/") {
            let host = String(body[..<slashIndex])
            guard isLocalHostName(host) else { return nil }
            pathWithEncoding = String(body[slashIndex...])
        } else {
            return nil
        }

        let decodedPath = pathWithEncoding.removingPercentEncoding ?? pathWithEncoding
        return (decodedPath, fragmentLineRange)
    }

    private static func isLocalHostName(_ host: String) -> Bool {
        let normalized = host.lowercased()
        if normalized.isEmpty || normalized == "localhost" {
            return true
        }
        let localFull = ProcessInfo.processInfo.hostName.lowercased()
        if normalized == localFull {
            return true
        }
        let localShort = localFull.split(separator: ".").first.map(String.init) ?? localFull
        return normalized == localShort || normalized == "\(localShort).local"
    }

    private static func splitPathAndLineRange(_ rawPath: String) -> (path: String, lineRange: K9FileLineRange?) {
        let fullRange = NSRange(rawPath.startIndex..<rawPath.endIndex, in: rawPath)

        if let regex = hashLineRangeRegex,
           let match = regex.firstMatch(in: rawPath, range: fullRange),
           let wholeRange = Range(match.range, in: rawPath),
           wholeRange.lowerBound > rawPath.startIndex,
           let startStrRange = Range(match.range(at: 1), in: rawPath),
           let startLine = Int(rawPath[startStrRange]),
           startLine > 0, startLine <= maxLineNumber
        {
            let endLine = Range(match.range(at: 2), in: rawPath)
                .flatMap { Int(rawPath[$0]) }
                .flatMap { $0 > startLine && $0 <= maxLineNumber ? $0 : nil }
            let column = Range(match.range(at: 3), in: rawPath)
                .flatMap { Int(rawPath[$0]) }
                .flatMap { $0 > 0 && $0 <= maxLineNumber ? $0 : nil }
            return (
                String(rawPath[..<wholeRange.lowerBound]),
                K9FileLineRange(startLine: startLine, endLine: endLine, column: column)
            )
        }

        if let regex = colonLineRangeRegex,
           let match = regex.firstMatch(in: rawPath, range: fullRange),
           let wholeRange = Range(match.range, in: rawPath),
           wholeRange.lowerBound > rawPath.startIndex,
           let startStrRange = Range(match.range(at: 1), in: rawPath),
           let startLine = Int(rawPath[startStrRange]),
           startLine > 0, startLine <= maxLineNumber
        {
            let column = Range(match.range(at: 2), in: rawPath)
                .flatMap { Int(rawPath[$0]) }
                .flatMap { $0 > 0 && $0 <= maxLineNumber ? $0 : nil }
            let endLine = Range(match.range(at: 3), in: rawPath)
                .flatMap { Int(rawPath[$0]) }
                .flatMap { $0 > startLine && $0 <= maxLineNumber ? $0 : nil }
            return (
                String(rawPath[..<wholeRange.lowerBound]),
                K9FileLineRange(startLine: startLine, endLine: endLine, column: column)
            )
        }

        return (rawPath, nil)
    }

    private static func parseHashLineRange(_ suffix: String) -> K9FileLineRange? {
        let fullRange = NSRange(suffix.startIndex..<suffix.endIndex, in: suffix)
        guard let regex = hashLineRangeRegex,
              let match = regex.firstMatch(in: suffix, range: fullRange),
              match.range.location == 0,
              match.range.length == fullRange.length,
              let startStrRange = Range(match.range(at: 1), in: suffix),
              let startLine = Int(suffix[startStrRange]),
              startLine > 0, startLine <= maxLineNumber
        else {
            return nil
        }
        let endLine = Range(match.range(at: 2), in: suffix)
            .flatMap { Int(suffix[$0]) }
            .flatMap { $0 > startLine && $0 <= maxLineNumber ? $0 : nil }
        let column = Range(match.range(at: 3), in: suffix)
            .flatMap { Int(suffix[$0]) }
            .flatMap { $0 > 0 && $0 <= maxLineNumber ? $0 : nil }
        return K9FileLineRange(startLine: startLine, endLine: endLine, column: column)
    }

    private static func isStandaloneLineSuffix(_ value: String) -> Bool {
        guard let regex = standaloneLineSuffixRegex else { return false }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }

    private static func extractOpaqueValue(from url: URL, scheme: String) -> String {
        let raw = url.absoluteString
        let prefixLength = scheme.count + 1
        guard raw.count > prefixLength else { return "" }
        let remainder = String(raw.dropFirst(prefixLength))
        if remainder.hasPrefix("//") {
            return String(remainder.dropFirst(2))
        }
        return remainder
    }

    private static func looksLikeFilePath(_ raw: String) -> Bool {
        if raw.contains("/") || raw.hasPrefix("~") || raw.hasPrefix(".") {
            return true
        }
        if splitPathAndLineRange(raw).lineRange != nil {
            return true
        }
        if let dotIndex = raw.lastIndex(of: "."),
           dotIndex > raw.startIndex,
           dotIndex < raw.index(before: raw.endIndex)
        {
            let ext = raw[raw.index(after: dotIndex)...]
            return ext.count <= 16 && ext.allSatisfy({ $0.isLetter || $0.isNumber })
        }
        return false
    }

    private static func firstExistingURL(relativePath: String, context: ResolutionContext) -> URL? {
        for root in context.normalizedRoots {
            let candidate = root.standardized.appendingPathComponent(relativePath).standardizedFileURL
            if context.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}
