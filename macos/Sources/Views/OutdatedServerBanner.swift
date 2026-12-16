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
        K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                K9LineAlignedIcon(
                    symbolName: "exclamationmark.arrow.circlepath",
                    color: K9Hue.amber.symbolColor,
                    iconSize: 14,
                    boxWidth: 16,
                    lineHeight: 16
                )
                Text(message)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        } trailing: {
            Button {
                Task { await store.restartOutdatedServer() }
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Restart K9 Server"),
                    symbolName: "arrow.clockwise",
                    iconSize: 10,
                    fontSize: 11.5,
                    weight: .semibold
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(store.isPerformingAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .systemOrange).opacity(0.14))
    }
}
