import AppKit
import SwiftUI

struct WorkbenchImageTiles: View {
    let images: [WorkbenchMessageImage]
    let onOpen: (Int) -> Void

    private static let singleBox = CGSize(width: 300, height: 220)
    private static let gridSide: CGFloat = 112
    private static let columns = 4

    var body: some View {
        if images.count == 1, let image = images.first {
            WorkbenchImageTile(image: image, size: Self.singleSize(image), contentMode: .fit) {
                onOpen(0)
            }
        } else {
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(Array(stride(from: 0, to: images.count, by: Self.columns)), id: \.self) { start in
                    HStack(spacing: 6) {
                        ForEach(start..<min(start + Self.columns, images.count), id: \.self) { index in
                            WorkbenchImageTile(
                                image: images[index],
                                size: CGSize(width: Self.gridSide, height: Self.gridSide),
                                contentMode: .fill
                            ) {
                                onOpen(index)
                            }
                        }
                    }
                }
            }
        }
    }

    private static func singleSize(_ image: WorkbenchMessageImage) -> CGSize {
        guard let width = image.width, let height = image.height, width > 0, height > 0 else {
            return CGSize(width: 200, height: 150)
        }
        let scale = min(singleBox.width / CGFloat(width), singleBox.height / CGFloat(height), 1)
        return CGSize(
            width: max(48, (CGFloat(width) * scale).rounded()),
            height: max(48, (CGFloat(height) * scale).rounded())
        )
    }
}

private struct WorkbenchImageTile: View {
    let image: WorkbenchMessageImage
    let size: CGSize
    let contentMode: ContentMode
    let onOpen: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var thumbnail: NSImage?
    @State private var failed = false
    @State private var isHovered = false

    private static let cache = NSCache<NSString, NSImage>()

    private var cacheKey: String {
        "\(image.path)|\(Int(size.width))x\(Int(size.height))"
    }

    var body: some View {
        Button(action: onOpen) {
            ZStack {
                RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
                    .fill(K9Surface.subtleFill(colorScheme))
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: contentMode)
                        .frame(width: size.width, height: size.height)
                } else if failed {
                    VStack(spacing: 4) {
                        Image(systemName: "photo")
                            .font(.k9Icon(K9IconSize.standard, weight: .medium))
                        Text(String(localized: "Couldn't load the image."))
                            .font(.k9(.micro))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(8)
                } else {
                    K9Spinner(size: .area)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
                    .strokeBorder(
                        isHovered ? K9Surface.strongBorder(colorScheme) : K9Surface.hairlineBorder(colorScheme),
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(image.name)
        .accessibilityLabel(image.name)
        .task(id: cacheKey) {
            await load()
        }
    }

    private func load() async {
        let key = cacheKey as NSString
        if let cached = Self.cache.object(forKey: key) {
            thumbnail = cached
            return
        }
        let url = image.url
        let pixelSize = max(size.width, size.height) * 2
        let decoded = await Task.detached(priority: .userInitiated) {
            K9ChatImagePreparer.decodeThumbnail(from: url, maxPixelSize: pixelSize)
        }.value
        guard !Task.isCancelled else { return }
        if let decoded {
            Self.cache.setObject(decoded, forKey: key)
            thumbnail = decoded
            failed = false
        } else {
            failed = true
        }
    }
}
