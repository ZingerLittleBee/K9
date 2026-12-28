import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

public struct K9ComposerAttachment: Identifiable, Hashable {
    public enum State: Equatable, Hashable, Sendable {
        case preparing
        case ready
        case failed(String)
    }

    public let id: UUID
    public var url: URL
    public var filename: String
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var byteSize: Int64?
    public var thumbnail: NSImage?
    public var state: State
    public var screenshotReference: String?
    public var displayTitle: String?

    public init(
        id: UUID = UUID(),
        url: URL,
        filename: String,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        byteSize: Int64? = nil,
        thumbnail: NSImage? = nil,
        state: State = .preparing,
        screenshotReference: String? = nil,
        displayTitle: String? = nil
    ) {
        self.id = id
        self.url = url
        self.filename = filename
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteSize = byteSize
        self.thumbnail = thumbnail
        self.state = state
        self.screenshotReference = screenshotReference
        self.displayTitle = displayTitle
    }

    public var isReady: Bool {
        if case .ready = state {
            return true
        }
        return false
    }

    public var isPreparing: Bool {
        if case .preparing = state {
            return true
        }
        return false
    }

    public var failureMessage: String? {
        if case .failed(let message) = state {
            return message
        }
        return nil
    }

    public var formattedMetadata: String {
        switch state {
        case .preparing:
            return String(localized: "Preparing…")
        case .failed(let message):
            return message
        case .ready:
            var parts: [String] = []
            if let pixelWidth, let pixelHeight, pixelWidth > 0, pixelHeight > 0 {
                parts.append("\(pixelWidth)×\(pixelHeight)")
            }
            if let byteSize, byteSize > 0 {
                parts.append(ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file))
            }
            return parts.isEmpty ? String(localized: "Ready") : parts.joined(separator: " · ")
        }
    }

    public static func == (lhs: K9ComposerAttachment, rhs: K9ComposerAttachment) -> Bool {
        lhs.id == rhs.id
            && lhs.url == rhs.url
            && lhs.filename == rhs.filename
            && lhs.pixelWidth == rhs.pixelWidth
            && lhs.pixelHeight == rhs.pixelHeight
            && lhs.byteSize == rhs.byteSize
            && lhs.state == rhs.state
            && lhs.screenshotReference == rhs.screenshotReference
            && lhs.displayTitle == rhs.displayTitle
            && lhs.thumbnail === rhs.thumbnail
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(url)
        hasher.combine(filename)
        hasher.combine(pixelWidth)
        hasher.combine(pixelHeight)
        hasher.combine(byteSize)
        hasher.combine(state)
        hasher.combine(screenshotReference)
        hasher.combine(displayTitle)
        hasher.combine(thumbnail.map(ObjectIdentifier.init))
    }

    public static func fromExistingFile(url: URL, filename: String? = nil) async -> K9ComposerAttachment {
        let resolvedName = filename?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = (resolvedName?.isEmpty == false) ? resolvedName! : url.lastPathComponent
        let result = await Task.detached(priority: .userInitiated) { () -> (NSImage?, (Int, Int, Int64)?, Bool) in
            let exists = FileManager.default.isReadableFile(atPath: url.path)
            guard exists else { return (nil, nil, false) }
            let thumb = K9ChatImagePreparer.decodeThumbnail(from: url, maxPixelSize: 96)
            let meta = K9ChatImagePreparer.imageMetadata(for: url)
            return (thumb, meta, true)
        }.value

        if !result.2 {
            return K9ComposerAttachment(
                url: url,
                filename: displayName,
                state: .failed(String(localized: "Couldn't read the image file."))
            )
        }
        return K9ComposerAttachment(
            url: url,
            filename: displayName,
            pixelWidth: result.1?.0,
            pixelHeight: result.1?.1,
            byteSize: result.1?.2,
            thumbnail: result.0,
            state: .ready
        )
    }
}

public actor K9ChatImagePreparer {
    public enum ImageInput: Sendable {
        case fileURL(URL)
        case data(Data, suggestedName: String?)
    }

    public struct PreparedResult: Sendable, Equatable {
        public let url: URL
        public let filename: String
        public let pixelWidth: Int
        public let pixelHeight: Int
        public let byteSize: Int64
        public let fileExtension: String

        public init(
            url: URL,
            filename: String,
            pixelWidth: Int,
            pixelHeight: Int,
            byteSize: Int64,
            fileExtension: String
        ) {
            self.url = url
            self.filename = filename
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.byteSize = byteSize
            self.fileExtension = fileExtension
        }
    }

    public enum PreparationError: LocalizedError, Sendable, Equatable {
        case emptyInput
        case unreadableFile
        case invalidImage
        case sourceTooLarge
        case unableToEncodeWithinLimit
        case storageFailed

        public var errorDescription: String? {
            switch self {
            case .emptyInput:
                return String(localized: "Empty image data")
            case .unreadableFile:
                return String(localized: "Couldn't read the image file.")
            case .invalidImage:
                return String(localized: "Unsupported or corrupted image")
            case .sourceTooLarge:
                return String(localized: "Image dimensions exceed safety limit")
            case .unableToEncodeWithinLimit:
                return String(localized: "Image exceeds 16 MB limit")
            case .storageFailed:
                return String(localized: "Couldn't save the prepared image.")
            }
        }
    }

    private enum OutputFormat {
        case png
        case jpeg

        var fileExtension: String {
            switch self {
            case .png: return "png"
            case .jpeg: return "jpg"
            }
        }

        var uti: CFString {
            switch self {
            case .png: return UTType.png.identifier as CFString
            case .jpeg: return UTType.jpeg.identifier as CFString
            }
        }
    }

    private struct EncodedOutput {
        let image: CGImage
        let data: Data
    }

    public static let shared = K9ChatImagePreparer()
    public static let maxLongEdge: Int = 4_096
    public static let maxEncodedByteCount: Int = 16 * 1_024 * 1_024
    public static let maxSourcePixelCount: Int = 200_000_000
    public static let maxSourceEdge: Int = 65_535
    public static let staleFileTTL: TimeInterval = 24 * 60 * 60
    public static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp"
    ]
    public static let supportedContentTypes: [UTType] = [
        .png, .jpeg, .heic, .heif, .gif, .webP, .tiff, .bmp, .image
    ]

    public static var defaultDirectory: URL {
        K9SocketClient.resolveK9HomeURL().appendingPathComponent("tmp-attachments", isDirectory: true)
    }

    private static let jpegQualities: [CGFloat] = [
        0.90, 0.82, 0.74, 0.66, 0.58, 0.50, 0.42, 0.35
    ]
    private static let minimumDimension: Int = 16

    private let directory: URL
    private let maxLongEdge: Int
    private let maxEncodedByteCount: Int
    private let maxSourcePixelCount: Int
    private let maxSourceEdge: Int
    private var lastCleanupAt: Date?

    public init(
        directory: URL = K9ChatImagePreparer.defaultDirectory,
        maxLongEdge: Int = K9ChatImagePreparer.maxLongEdge,
        maxEncodedByteCount: Int = K9ChatImagePreparer.maxEncodedByteCount,
        maxSourcePixelCount: Int = K9ChatImagePreparer.maxSourcePixelCount,
        maxSourceEdge: Int = K9ChatImagePreparer.maxSourceEdge
    ) {
        self.directory = directory
        self.maxLongEdge = maxLongEdge
        self.maxEncodedByteCount = maxEncodedByteCount
        self.maxSourcePixelCount = maxSourcePixelCount
        self.maxSourceEdge = maxSourceEdge
    }

    public func prepare(input: ImageInput) async throws -> PreparedResult {
        switch input {
        case .fileURL(let url):
            return try await prepare(url: url)
        case .data(let data, let suggestedName):
            return try await prepare(data: data, suggestedName: suggestedName)
        }
    }

    public func prepare(url: URL) async throws -> PreparedResult {
        try Task.checkCancellation()
        maybeCleanupStaleFiles()
        try ensureDirectoryExists()

        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw PreparationError.unreadableFile
        }

        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
            CGImageSourceGetCount(source) > 0
        else {
            throw PreparationError.invalidImage
        }

        return try processImageSource(source, suggestedName: url.lastPathComponent)
    }

    public func prepare(data: Data, suggestedName: String? = nil) async throws -> PreparedResult {
        try Task.checkCancellation()
        guard !data.isEmpty else {
            throw PreparationError.emptyInput
        }
        maybeCleanupStaleFiles()
        try ensureDirectoryExists()

        let tempSourceURL = directory.appendingPathComponent("\(UUID().uuidString.lowercased()).source")
        do {
            try data.write(to: tempSourceURL, options: .atomic)
        } catch {
            throw PreparationError.storageFailed
        }
        defer {
            try? FileManager.default.removeItem(at: tempSourceURL)
        }

        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithURL(tempSourceURL as CFURL, sourceOptions),
            CGImageSourceGetCount(source) > 0
        else {
            throw PreparationError.invalidImage
        }

        return try processImageSource(source, suggestedName: suggestedName)
    }

    public func prepare(image: NSImage, suggestedName: String? = nil) async throws -> PreparedResult {
        guard let data = Self.extractImageData(from: image) else {
            throw PreparationError.invalidImage
        }
        return try await prepare(data: data, suggestedName: suggestedName)
    }

    public func cleanupStaleFiles(olderThan ttl: TimeInterval = K9ChatImagePreparer.staleFileTTL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return }
        let cutoff = Date().addingTimeInterval(-ttl)
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for fileURL in entries {
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let timestamp = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
            if timestamp < cutoff {
                try? fm.removeItem(at: fileURL)
            }
        }
        lastCleanupAt = Date()
    }

    public static func isSupportedImageURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        if supportedImageExtensions.contains(ext) {
            return true
        }
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext), utType.conforms(to: .image) {
            return true
        }
        return false
    }

    public static func extractImageData(from image: NSImage) -> Data? {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let png = rep.representation(using: .png, properties: [:]) {
                return png
            }
        }
        return image.tiffRepresentation
    }

    public static func decodeThumbnail(from url: URL, maxPixelSize: CGFloat = 128) -> NSImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
            CGImageSourceGetCount(source) > 0
        else {
            return nil
        }
        guard let dims = readDimensions(source), isWithinSafetyBounds(dims) else {
            return nil
        }
        let targetMax = min(max(16, Int(ceil(maxPixelSize))), max(dims.0, dims.1))
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMax
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    public static func decodeImage(from url: URL, maxPixelSize: CGFloat = 4_096) -> NSImage? {
        decodeThumbnail(from: url, maxPixelSize: maxPixelSize)
    }

    public static func imageMetadata(for url: URL) -> (width: Int, height: Int, byteSize: Int64)? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
            let dims = readDimensions(source)
        else {
            return nil
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return (dims.0, dims.1, size)
    }

    private func maybeCleanupStaleFiles() {
        if let lastCleanupAt, Date().timeIntervalSince(lastCleanupAt) < 3_600 {
            return
        }
        cleanupStaleFiles(olderThan: Self.staleFileTTL)
    }

    private func ensureDirectoryExists() throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableDir = directory
            try? mutableDir.setResourceValues(values)
        } catch {
            throw PreparationError.storageFailed
        }
    }

    private func processImageSource(_ source: CGImageSource, suggestedName: String?) throws -> PreparedResult {
        try Task.checkCancellation()
        guard let dimensions = Self.readDimensions(source) else {
            throw PreparationError.invalidImage
        }
        guard Self.isWithinSafetyBounds(
            dimensions,
            maxPixelCount: maxSourcePixelCount,
            maxEdge: maxSourceEdge
        ) else {
            throw PreparationError.sourceTooLarge
        }

        let targetLongEdge = min(maxLongEdge, max(dimensions.0, dimensions.1))
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, targetLongEdge)
        ]
        guard let orientedImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw PreparationError.invalidImage
        }

        try Task.checkCancellation()
        let format: OutputFormat = Self.hasAlpha(orientedImage) ? .png : .jpeg
        let encoded = try Self.encodeBounded(
            orientedImage,
            format: format,
            maxByteCount: maxEncodedByteCount
        )
        try Task.checkCancellation()

        let stem = Self.sanitizedStem(from: suggestedName)
        let shortId = String(UUID().uuidString.lowercased().prefix(8))
        let outputName = "\(stem)-\(shortId).\(format.fileExtension)"
        let outputURL = directory.appendingPathComponent(outputName)

        do {
            try encoded.data.write(to: outputURL, options: .atomic)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableURL = outputURL
            try? mutableURL.setResourceValues(values)
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw PreparationError.storageFailed
        }

        let displayFilename = Self.displayFilename(from: suggestedName, fallbackExtension: format.fileExtension)
        return PreparedResult(
            url: outputURL,
            filename: displayFilename,
            pixelWidth: encoded.image.width,
            pixelHeight: encoded.image.height,
            byteSize: Int64(encoded.data.count),
            fileExtension: format.fileExtension
        )
    }

    private static func readDimensions(_ source: CGImageSource) -> (Int, Int)? {
        guard
            let properties = CGImageSourceCopyPropertiesAtIndex(
                source,
                0,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ) as? [CFString: Any],
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
            width > 0,
            height > 0
        else {
            return nil
        }
        return (width, height)
    }

    private static func isWithinSafetyBounds(
        _ dimensions: (Int, Int),
        maxPixelCount: Int = K9ChatImagePreparer.maxSourcePixelCount,
        maxEdge: Int = K9ChatImagePreparer.maxSourceEdge
    ) -> Bool {
        let (pixelCount, overflow) = dimensions.0.multipliedReportingOverflow(by: dimensions.1)
        return !overflow
            && pixelCount <= maxPixelCount
            && dimensions.0 <= maxEdge
            && dimensions.1 <= maxEdge
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            return true
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        @unknown default:
            return true
        }
    }

    private static func encodeBounded(
        _ image: CGImage,
        format: OutputFormat,
        maxByteCount: Int
    ) throws -> EncodedOutput {
        guard maxByteCount > 0 else {
            throw PreparationError.unableToEncodeWithinLimit
        }
        var candidate = image
        while true {
            try Task.checkCancellation()
            let currentByteCount: Int
            switch format {
            case .jpeg:
                var smallest: Data?
                for quality in jpegQualities {
                    try Task.checkCancellation()
                    let data = try encode(candidate, format: format, quality: quality)
                    if data.count <= maxByteCount {
                        return EncodedOutput(image: candidate, data: data)
                    }
                    smallest = data
                }
                guard let smallest else {
                    throw PreparationError.unableToEncodeWithinLimit
                }
                currentByteCount = smallest.count
            case .png:
                let data = try encode(candidate, format: format, quality: nil)
                if data.count <= maxByteCount {
                    return EncodedOutput(image: candidate, data: data)
                }
                currentByteCount = data.count
            }
            guard candidate.width > minimumDimension || candidate.height > minimumDimension else {
                throw PreparationError.unableToEncodeWithinLimit
            }
            candidate = try scaleDown(
                candidate,
                currentByteCount: currentByteCount,
                maxByteCount: maxByteCount,
                preservesAlpha: format == .png
            )
        }
    }

    private static func encode(_ image: CGImage, format: OutputFormat, quality: CGFloat?) throws -> Data {
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer, format.uti, 1, nil) else {
            throw PreparationError.unableToEncodeWithinLimit
        }
        let properties: CFDictionary?
        if let quality {
            properties = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        } else {
            properties = nil
        }
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else {
            throw PreparationError.unableToEncodeWithinLimit
        }
        return buffer as Data
    }

    private static func scaleDown(
        _ image: CGImage,
        currentByteCount: Int,
        maxByteCount: Int,
        preservesAlpha: Bool
    ) throws -> CGImage {
        let estimated = sqrt(Double(maxByteCount) / Double(max(1, currentByteCount))) * 0.9
        let scale = min(0.8, max(0.25, estimated))
        let minWidth = min(image.width, minimumDimension)
        let minHeight = min(image.height, minimumDimension)
        let width = max(minWidth, Int((Double(image.width) * scale).rounded(.down)))
        let height = max(minHeight, Int((Double(image.height) * scale).rounded(.down)))
        guard width < image.width || height < image.height else {
            throw PreparationError.unableToEncodeWithinLimit
        }

        let alphaInfo: CGImageAlphaInfo = preservesAlpha ? .premultipliedLast : .noneSkipLast
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: alphaInfo.rawValue).rawValue
        ) else {
            throw PreparationError.unableToEncodeWithinLimit
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let resized = context.makeImage() else {
            throw PreparationError.unableToEncodeWithinLimit
        }
        return resized
    }

    private static func sanitizedStem(from suggestedName: String?) -> String {
        guard let suggestedName, !suggestedName.isEmpty else {
            return "image"
        }
        let base = URL(fileURLWithPath: suggestedName).deletingPathExtension().lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = base.unicodeScalars
            .map { allowed.contains($0) ? Character($0) : "-" }
            .reduce(into: "") { result, char in
                if char == "-", result.last == "-" {
                    return
                }
                result.append(char)
            }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        if cleaned.isEmpty {
            return "image"
        }
        return String(cleaned.prefix(32)).lowercased()
    }

    private static func displayFilename(from suggestedName: String?, fallbackExtension: String) -> String {
        if let suggestedName {
            let trimmed = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let name = URL(fileURLWithPath: trimmed).lastPathComponent
                if !name.isEmpty, name != "/" {
                    return name
                }
            }
        }
        return "image.\(fallbackExtension)"
    }
}

public struct K9ImageLightboxItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let urls: [URL]
    public let initialIndex: Int
    public let title: String?
    public let titles: [String]?

    public init(id: UUID = UUID(), url: URL, title: String? = nil) {
        self.id = id
        self.urls = [url]
        self.initialIndex = 0
        self.title = title
        self.titles = nil
    }

    public init(id: UUID = UUID(), urls: [URL], initialIndex: Int = 0, title: String? = nil, titles: [String]? = nil) {
        self.id = id
        self.urls = urls
        self.initialIndex = max(0, min(initialIndex, max(0, urls.count - 1)))
        self.title = title
        self.titles = titles
    }
}

public struct K9ComposerImageStrip: View {
    public let attachments: [K9ComposerAttachment]
    public var onRemove: (UUID) -> Void
    public var onPreview: ((K9ComposerAttachment) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var internalLightboxItem: K9ImageLightboxItem?

    private static let trailingAnchorId = "k9.composer.image-strip.trailing"

    public init(
        attachments: [K9ComposerAttachment],
        onRemove: @escaping (UUID) -> Void,
        onPreview: ((K9ComposerAttachment) -> Void)? = nil
    ) {
        self.attachments = attachments
        self.onRemove = onRemove
        self.onPreview = onPreview
    }

    private var latestFailureMessage: String? {
        for attachment in attachments.reversed() {
            if case .failed(let message) = attachment.state {
                return message
            }
        }
        return nil
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachments) { attachment in
                            K9ComposerImagePill(
                                attachment: attachment,
                                onPreview: {
                                    guard attachment.isReady else { return }
                                    if let onPreview {
                                        onPreview(attachment)
                                    } else {
                                        internalLightboxItem = K9ImageLightboxItem(
                                            url: attachment.url,
                                            title: attachment.filename
                                        )
                                    }
                                },
                                onRemove: {
                                    onRemove(attachment.id)
                                }
                            )
                            .id(attachment.id)
                        }
                        Color.clear
                            .frame(width: 1, height: 1)
                            .id(Self.trailingAnchorId)
                    }
                    .padding(.vertical, 1)
                }
                .onChange(of: attachments.count) { oldCount, newCount in
                    if newCount > oldCount {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(Self.trailingAnchorId, anchor: .trailing)
                        }
                    }
                }
            }

            if let latestFailureMessage {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.k9Icon(10, weight: .semibold))
                    Text(latestFailureMessage)
                        .font(.k9(.meta, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(K9Hue.red.textColor)
            }
        }
        .sheet(item: $internalLightboxItem) { item in
            K9ImageLightboxSheet(urls: item.urls, initialIndex: item.initialIndex, title: item.title)
                .focusEffectDisabled()
        }
    }
}

private struct K9ComposerImagePill: View {
    let attachment: K9ComposerAttachment
    let onPreview: () -> Void
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    private static let pillHeight: CGFloat = 42
    private static let pillWidth: CGFloat = 196
    private static let thumbnailSize: CGFloat = 34

    private var isFailed: Bool {
        attachment.failureMessage != nil
    }

    private var subtitle: String {
        if attachment.displayTitle != nil, attachment.isReady {
            return attachment.filename
        }
        return attachment.formattedMetadata
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onPreview) {
                HStack(spacing: 8) {
                    thumbnailView
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(attachment.displayTitle ?? attachment.filename)
                            .font(.k9(.caption, weight: .medium))
                            .foregroundStyle(isFailed ? K9Hue.red.textColor : Color.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(subtitle)
                            .font(.k9(.micro))
                            .monospacedDigit()
                            .foregroundStyle(isFailed ? K9Hue.red.textColor : K9TextColor.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!attachment.isReady)
            .help(attachment.isReady ? String(localized: "Click to preview image") : attachment.formattedMetadata)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.k9Icon(8.5, weight: .bold))
                    .foregroundStyle(isHovered ? Color.primary : K9TextColor.tertiary)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(K9Surface.hoverFill(colorScheme)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Remove image"))
            .accessibilityLabel(String(localized: "Remove image"))
        }
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .frame(width: Self.pillWidth, height: Self.pillHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isFailed ? K9Hue.red.softFillColor : K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isFailed ? K9Hue.red.borderColor : K9Surface.hairlineBorder(colorScheme),
                    lineWidth: isFailed ? 0.75 : 0.5
                )
        )
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private var thumbnailView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
            if let thumbnail = attachment.thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else if attachment.isPreparing {
                ProgressView()
                    .controlSize(.mini)
            } else if isFailed {
                Image(systemName: "exclamationmark.triangle")
                    .font(.k9Icon(12, weight: .semibold))
                    .foregroundStyle(K9Hue.red.symbolColor)
            } else {
                Image(systemName: "photo")
                    .font(.k9Icon(12, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }
}

private final class K9LocalImageThumbnailCache {
    static let shared = K9LocalImageThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 96
    }

    func image(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func setImage(_ image: NSImage, for key: String) {
        cache.setObject(image, forKey: key as NSString)
    }
}

public struct K9LocalImageThumbnail: View {
    public static let defaultHeight: CGFloat = 180
    public static let defaultMaxWidth: CGFloat = 420

    public let url: URL
    public var title: String?
    public var height: CGFloat
    public var maxWidth: CGFloat
    public var onOpenLightbox: ((URL) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var phase: LoadPhase = .loading
    @State private var reloadToken: Int = 0
    @State private var isHovered: Bool = false
    @State private var internalLightboxItem: K9ImageLightboxItem?

    private enum LoadPhase {
        case loading
        case loaded(NSImage)
        case failed
    }

    public init(
        url: URL,
        title: String? = nil,
        height: CGFloat = K9LocalImageThumbnail.defaultHeight,
        maxWidth: CGFloat = K9LocalImageThumbnail.defaultMaxWidth,
        onOpenLightbox: ((URL) -> Void)? = nil
    ) {
        self.url = url
        self.title = title
        self.height = height
        self.maxWidth = maxWidth
        self.onOpenLightbox = onOpenLightbox
        let key = "\(url.path)|\(Int(maxWidth))x\(Int(height))"
        if let cached = K9LocalImageThumbnailCache.shared.image(for: key) {
            _phase = State(initialValue: .loaded(cached))
        } else {
            _phase = State(initialValue: .loading)
        }
    }

    private var cacheKey: String {
        "\(url.path)|\(Int(maxWidth))x\(Int(height))"
    }

    private var displayTitle: String {
        title ?? url.lastPathComponent
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            switch phase {
            case .loaded(let image):
                Button {
                    openLightbox()
                } label: {
                    let size = fittedSize(of: image)
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: size.width, height: size.height)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    isHovered ? Color.accentColor.opacity(0.6) : K9Surface.hairlineBorder(colorScheme),
                                    lineWidth: isHovered ? 1 : 0.5
                                )
                        )
                        .overlay(alignment: .bottomTrailing) {
                            if isHovered {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.k9Icon(10, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                    .padding(5)
                                    .background(Circle().fill(Color.black.opacity(0.55)))
                                    .padding(6)
                            }
                        }
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(K9Motion.hoverEase) {
                        isHovered = hovering
                    }
                }
                .help(String(localized: "Click to inspect \(displayTitle)"))
                .accessibilityLabel(displayTitle)
            case .loading:
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(K9Surface.subtleFill(colorScheme))
                    .frame(width: min(220, maxWidth), height: height)
                    .overlay {
                        ProgressView()
                            .controlSize(.small)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                    )
            case .failed:
                Button {
                    reloadToken &+= 1
                } label: {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(K9Surface.subtleFill(colorScheme))
                        .frame(width: min(220, maxWidth), height: height)
                        .overlay {
                            VStack(spacing: 6) {
                                Image(systemName: "photo.badge.exclamationmark")
                                    .font(.k9Icon(18, weight: .medium))
                                    .foregroundStyle(K9TextColor.tertiary)
                                Text(displayTitle)
                                    .font(.k9(.meta, weight: .medium))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(String(localized: "Image unavailable · Click to retry"))
                                    .font(.k9(.micro))
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .padding(12)
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: maxWidth, alignment: .leading)
        .frame(height: height, alignment: .leading)
        .task(id: "\(cacheKey)|\(reloadToken)") {
            await loadThumbnail()
        }
        .sheet(item: $internalLightboxItem) { item in
            K9ImageLightboxSheet(urls: item.urls, initialIndex: item.initialIndex, title: item.title)
                .focusEffectDisabled()
        }
    }

    private func fittedSize(of image: NSImage) -> CGSize {
        guard image.size.width > 0, image.size.height > 0 else {
            return CGSize(width: min(220, maxWidth), height: height)
        }
        let scale = min(maxWidth / image.size.width, height / image.size.height)
        return CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
    }

    private func openLightbox() {
        if let onOpenLightbox {
            onOpenLightbox(url)
        } else {
            internalLightboxItem = K9ImageLightboxItem(url: url, title: displayTitle)
        }
    }

    private func loadThumbnail() async {
        let key = cacheKey
        if let cached = K9LocalImageThumbnailCache.shared.image(for: key) {
            phase = .loaded(cached)
            return
        }
        phase = .loading
        let targetURL = url
        let maxPixels = max(maxWidth, height) * 2
        let decoded = await Task.detached(priority: .userInitiated) {
            K9ChatImagePreparer.decodeThumbnail(from: targetURL, maxPixelSize: maxPixels)
        }.value
        guard !Task.isCancelled else { return }
        if let decoded {
            K9LocalImageThumbnailCache.shared.setImage(decoded, for: key)
            phase = .loaded(decoded)
        } else {
            phase = .failed
        }
    }
}

public struct K9ImageLightboxSheet: View {
    public let urls: [URL]
    public let title: String?
    public let titles: [String]?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var currentIndex: Int
    @State private var loadedImage: NSImage?
    @State private var loadFailed: Bool = false
    @State private var pixelDimensions: (Int, Int)?
    @State private var byteSize: Int64?
    @State private var zoomScale: CGFloat = 1.0
    @State private var activeMagnification: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var dragStartOffset: CGSize?

    private static let minZoom: CGFloat = 1.0
    private static let maxZoom: CGFloat = 6.0
    private static let doubleClickZoom: CGFloat = 2.5

    public init(url: URL, title: String? = nil) {
        self.urls = [url]
        self.title = title
        self.titles = nil
        _currentIndex = State(initialValue: 0)
    }

    public init(urls: [URL], initialIndex: Int = 0, title: String? = nil, titles: [String]? = nil) {
        self.urls = urls
        self.title = title
        self.titles = titles
        let clamped = max(0, min(initialIndex, max(0, urls.count - 1)))
        _currentIndex = State(initialValue: clamped)
    }

    private var currentURL: URL? {
        guard urls.indices.contains(currentIndex) else { return nil }
        return urls[currentIndex]
    }

    private var effectiveZoom: CGFloat {
        Self.clampedZoom(zoomScale * activeMagnification)
    }

    private var headerTitle: String {
        if let titles, titles.indices.contains(currentIndex), !titles[currentIndex].isEmpty {
            return titles[currentIndex]
        }
        if urls.count == 1, let title, !title.isEmpty {
            return title
        }
        return currentURL?.lastPathComponent ?? title ?? String(localized: "Image Preview")
    }

    private var metadataLabel: String? {
        var parts: [String] = []
        if urls.count > 1 {
            parts.append("\(currentIndex + 1) / \(urls.count)")
        }
        if let pixelDimensions {
            parts.append("\(pixelDimensions.0)×\(pixelDimensions.1)")
        }
        if let byteSize, byteSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            viewport
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            footerBar
        }
        .frame(minWidth: 720, idealWidth: 940, minHeight: 540, idealHeight: 680)
        .background(K9Surface.canvasBackground(colorScheme))
        .task(id: currentURL) {
            await loadCurrentImage()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            K9SheetHeaderIcon(symbolName: "photo", color: .accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle)
                    .font(.k9(.body, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let metadataLabel {
                    Text(metadataLabel)
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            if urls.count > 1 {
                HStack(spacing: 4) {
                    Button {
                        stepIndex(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.k9Icon(11, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(currentIndex <= 0)
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .help(String(localized: "Previous image"))

                    Button {
                        stepIndex(1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.k9Icon(11, weight: .semibold))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(currentIndex >= urls.count - 1)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .help(String(localized: "Next image"))
                }
            }
            K9SheetCloseButton(action: { dismiss() })
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var viewport: some View {
        GeometryReader { proxy in
            ZStack {
                (colorScheme == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.05))

                if let loadedImage {
                    Image(nsImage: loadedImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(
                            maxWidth: max(1, proxy.size.width - 32),
                            maxHeight: max(1, proxy.size.height - 32)
                        )
                        .scaleEffect(effectiveZoom)
                        .offset(offset)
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
                                        withAnimation(.easeOut(duration: 0.16)) {
                                            offset = .zero
                                        }
                                    }
                                }
                        )
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { value in
                                    guard effectiveZoom > 1.01 else { return }
                                    let base = dragStartOffset ?? offset
                                    if dragStartOffset == nil {
                                        dragStartOffset = base
                                    }
                                    offset = CGSize(
                                        width: base.width + value.translation.width,
                                        height: base.height + value.translation.height
                                    )
                                }
                                .onEnded { _ in
                                    dragStartOffset = nil
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                if zoomScale > 1.05 {
                                    zoomScale = 1.0
                                    offset = .zero
                                } else {
                                    zoomScale = Self.doubleClickZoom
                                }
                            }
                        }
                } else if loadFailed {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.k9Icon(28, weight: .regular))
                            .foregroundStyle(K9TextColor.tertiary)
                        Text(String(localized: "Couldn't load the image."))
                            .font(.k9(.body, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                        if let currentURL {
                            Text(currentURL.path)
                                .font(.k9(.micro, weight: .medium, design: .monospaced))
                                .foregroundStyle(K9TextColor.tertiary)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 460)
                        }
                    }
                    .padding(24)
                } else {
                    ProgressView()
                        .controlSize(.regular)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Button {
                    adjustZoom(by: 1 / 1.35)
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(effectiveZoom <= Self.minZoom + 0.01)
                .keyboardShortcut("-", modifiers: .command)
                .help(String(localized: "Zoom out"))

                Text("\(Int((effectiveZoom * 100).rounded()))%")
                    .font(.k9(.meta, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(width: 46)

                Button {
                    adjustZoom(by: 1.35)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(effectiveZoom >= Self.maxZoom - 0.01)
                .keyboardShortcut("+", modifiers: .command)
                .help(String(localized: "Zoom in"))

                Button(String(localized: "Reset")) {
                    resetZoom()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(effectiveZoom <= Self.minZoom + 0.01 && offset == .zero)
                .keyboardShortcut("0", modifiers: .command)
            }

            Spacer(minLength: 12)

            if let currentURL {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([currentURL])
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Reveal in Finder"),
                        symbolName: "folder",
                        iconSize: 11
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    openInPreview(currentURL)
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Open in Preview"),
                        symbolName: "arrow.up.forward.app",
                        iconSize: 11
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func stepIndex(_ delta: Int) {
        let next = currentIndex + delta
        guard urls.indices.contains(next) else { return }
        currentIndex = next
        resetZoom(animated: false)
    }

    private func adjustZoom(by factor: CGFloat) {
        let next = Self.clampedZoom(zoomScale * factor)
        withAnimation(.easeOut(duration: 0.16)) {
            zoomScale = next
            if next <= 1.01 {
                offset = .zero
            }
        }
    }

    private func resetZoom(animated: Bool = true) {
        let apply = {
            zoomScale = 1.0
            activeMagnification = 1.0
            offset = .zero
        }
        if animated {
            withAnimation(.easeOut(duration: 0.16)) {
                apply()
            }
        } else {
            apply()
        }
    }

    private func openInPreview(_ url: URL) {
        let previewApp = URL(fileURLWithPath: "/System/Applications/Preview.app")
        if FileManager.default.fileExists(atPath: previewApp.path) {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([url], withApplicationAt: previewApp, configuration: config) { _, error in
                if error != nil {
                    DispatchQueue.main.async {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func loadCurrentImage() async {
        guard let targetURL = currentURL else {
            loadedImage = nil
            loadFailed = true
            return
        }
        loadedImage = nil
        loadFailed = false
        pixelDimensions = nil
        byteSize = nil
        resetZoom(animated: false)

        let result = await Task.detached(priority: .userInitiated) { () -> (NSImage?, (Int, Int, Int64)?) in
            let image = K9ChatImagePreparer.decodeImage(from: targetURL, maxPixelSize: 4_096)
            let meta = K9ChatImagePreparer.imageMetadata(for: targetURL)
            return (image, meta)
        }.value

        guard !Task.isCancelled else { return }
        if let meta = result.1 {
            pixelDimensions = (meta.0, meta.1)
            byteSize = meta.2
        }
        if let image = result.0 {
            loadedImage = image
            loadFailed = false
        } else {
            loadedImage = nil
            loadFailed = true
        }
    }

    private static func clampedZoom(_ value: CGFloat) -> CGFloat {
        min(max(value, minZoom), maxZoom)
    }
}
