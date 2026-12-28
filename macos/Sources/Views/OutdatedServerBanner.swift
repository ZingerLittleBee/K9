import SwiftUI

struct OutdatedServerBanner: View {
    let store: K9Store
    let outdated: K9OutdatedServer

    private var message: String {
        if outdated.stillOutdatedAfterRestart, let executable = outdated.executable {
            let path = (executable as NSString).abbreviatingWithTildeInPath
            return String(localized: "The K9 server started from \(path) is still older than this app. Update that copy of k9 or put a newer one first on your PATH, then restart.")
        }
        return String(localized: "The K9 server is older than this app, so some actions fail. Restart it to load the current version.")
    }

    var body: some View {
        K9StatusStrip(
            hue: .amber,
            symbolName: "exclamationmark.arrow.circlepath",
            message: message
        ) {
            Button {
                Task { await store.restartOutdatedServer() }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Restart K9 Server"),
                    symbolName: "arrow.clockwise",
                    weight: .semibold
                )
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isPerformingAction)
        }
    }
}
