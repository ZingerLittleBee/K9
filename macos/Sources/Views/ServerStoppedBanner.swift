import SwiftUI

struct ServerStoppedBanner: View {
    let store: K9Store

    var body: some View {
        K9StatusStrip(
            hue: .amber,
            symbolName: "server.rack",
            message: String(localized: "K9 server is stopped. Start it to resume syncing, Rex monitoring, and actions.")
        ) {
            Button {
                Task { await store.startServer() }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Start K9 Server"),
                    symbolName: "play.fill",
                    weight: .semibold
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isPerformingAction)
        }
    }
}
