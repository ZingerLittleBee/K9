import AppKit
import SwiftUI

struct K9AvatarView: View {
    let login: String
    let size: CGFloat
    var inverted: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var loadedImage: NSImage?

    var body: some View {
        let side = K9TextScale.shared.scaled(size)
        ZStack {
            Circle()
                .fill(inverted ? Color.white.opacity(0.22) : K9Surface.subtleFill(colorScheme))
            if let image = loadedImage ?? K9AvatarCache.shared.cachedImage(for: login) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Text(initial)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundStyle(inverted ? Color.white : K9TextColor.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(inverted ? Color.white.opacity(0.25) : K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .task(id: login) {
            loadedImage = await K9AvatarCache.shared.image(for: login)
        }
        .onReceive(NotificationCenter.default.publisher(for: .k9AvatarDidChange)) { note in
            guard (note.object as? String) == K9AvatarCache.key(for: login) else { return }
            loadedImage = K9AvatarCache.shared.cachedImage(for: login)
        }
        .accessibilityHidden(true)
    }

    private var initial: String {
        login.first.map { String($0).uppercased() } ?? "?"
    }
}
