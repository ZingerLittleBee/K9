import SwiftUI

struct SettingsSubscriptionsCard: View {
    @Bindable var store: K9Store
    let settings: SettingsPayload
    let filter: SettingsFilter
    @Binding var rowErrors: [String: String]
    let onSignIn: (String) -> Void

    @State private var signingOut: Set<String> = []
    @State private var switching: Set<String> = []

    static func rowID(_ id: String) -> String {
        "subscription:\(id)"
    }

    var body: some View {
        let visible = settings.subscriptions.filter { filter.row(Self.rowID($0.id)) }
        SettingsGroup(kind: .subscriptions) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, subscription in
                if index > 0 {
                    K9RowDivider()
                }
                row(subscription)
            }
        }
    }

    private func detail(_ subscription: SettingsSubscription) -> String {
        var parts: [String] = []
        if !subscription.localizedPlan.isEmpty {
            parts.append(subscription.localizedPlan)
        }
        if subscription.signedIn, let account = subscription.account, !account.isEmpty {
            parts.append(String(localized: "Signed in as \(account)"))
        }
        return parts.joined(separator: " · ")
    }

    private func row(_ subscription: SettingsSubscription) -> some View {
        let rowID = Self.rowID(subscription.id)
        let detailText = detail(subscription)
        let canWrite = store.offlineReason == nil
        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
            K9HarnessBadge(
                name: SubscriptionLoginCopy.markName(for: subscription.id, providerType: subscription.providerType),
                size: 24,
                fallbackSymbol: "cpu"
            )
            VStack(alignment: .leading, spacing: 2) {
                SettingsHighlightedText(text: subscription.localizedLabel)
                    .font(.k9(.body))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                if !detailText.isEmpty {
                    Text(verbatim: detailText)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let problem = subscription.problem {
                    Text(problem)
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let error = rowErrors[rowID], !error.isEmpty {
                    Text(error)
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            K9StatusBadge(
                text: subscription.signedIn ? String(localized: "Signed In") : String(localized: "Not Signed In"),
                tone: subscription.signedIn ? .green : (subscription.problem == nil ? .gray : .red)
            )
            .fixedSize()
            if settings.canUseSubscription(subscription) {
                SettingsActionButton(
                    title: String(localized: "Use ChatGPT"),
                    isEnabled: canWrite,
                    isLoading: switching.contains(subscription.id)
                ) {
                    use(subscription)
                }
                .help(
                    store.offlineReason
                        ?? String(localized: "Make ChatGPT the active provider. The current one moves to the fallback order.")
                )
            }
            if subscription.signedIn {
                SettingsActionButton(
                    title: String(localized: "Sign Out"),
                    isEnabled: canWrite,
                    isLoading: signingOut.contains(subscription.id),
                    disabledReason: store.offlineReason
                ) {
                    signOut(subscription)
                }
            } else {
                SettingsActionButton(
                    title: String(localized: "Sign In…"),
                    isEnabled: canWrite,
                    disabledReason: store.offlineReason
                ) {
                    rowErrors[rowID] = nil
                    onSignIn(subscription.id)
                }
            }
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
    }

    private func use(_ subscription: SettingsSubscription) {
        let rowID = Self.rowID(subscription.id)
        rowErrors[rowID] = nil
        switching.insert(subscription.id)
        Task {
            let ok = await store.useSubscription(subscription.id)
            switching.remove(subscription.id)
            if !ok {
                rowErrors[rowID] = settingsConsumeError(store, fallback: String(localized: "Couldn't switch to ChatGPT."))
            }
        }
    }

    private func signOut(_ subscription: SettingsSubscription) {
        let rowID = Self.rowID(subscription.id)
        rowErrors[rowID] = nil
        signingOut.insert(subscription.id)
        Task {
            let ok = await store.signOutSubscription(subscription.id)
            signingOut.remove(subscription.id)
            if !ok {
                rowErrors[rowID] = settingsConsumeError(store, fallback: String(localized: "Couldn't sign out."))
            }
        }
    }
}
