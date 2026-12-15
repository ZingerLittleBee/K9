import SwiftUI

struct SettingsSubscriptionsCard: View {
    @Bindable var store: K9Store
    let settings: SettingsPayload
    let filter: SettingsFilter
    @Binding var rowErrors: [String: String]
    let canWrite: Bool
    let onSignIn: (String) -> Void

    @State private var signingOut: Set<String> = []
    @State private var switching: Set<String> = []

    static func rowID(_ id: String) -> String {
        "subscription:\(id)"
    }

    var body: some View {
        let visible = settings.subscriptions.filter { filter.row(Self.rowID($0.id)) }
        SettingsCard(kind: .subscriptions) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, subscription in
                if index > 0 {
                    SettingsRowDivider()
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
        if subscription.signedIn {
            if let account = subscription.account, !account.isEmpty {
                parts.append(String(localized: "Signed in as \(account)"))
            }
        } else if subscription.problem == nil {
            parts.append(String(localized: "Not signed in"))
        }
        return parts.joined(separator: " · ")
    }

    private func row(_ subscription: SettingsSubscription) -> some View {
        let rowID = Self.rowID(subscription.id)
        return HStack(alignment: .center, spacing: 10) {
            K9HarnessBadge(
                name: SubscriptionLoginCopy.markName(for: subscription.id, providerType: subscription.providerType),
                size: 24
            )
            VStack(alignment: .leading, spacing: 2) {
                SettingsHighlightedText(text: subscription.localizedLabel)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Text(verbatim: detail(subscription))
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let problem = subscription.problem {
                    Text(problem)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let error = rowErrors[rowID], !error.isEmpty {
                    Text(error)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            K9StatusBadge(
                text: subscription.signedIn ? String(localized: "Signed In") : String(localized: "Not Signed In"),
                tone: subscription.signedIn ? .green : (subscription.problem == nil ? .gray : .red)
            )
            .fixedSize()
            if settings.canUseSubscription(subscription) {
                SettingsActionButton(
                    title: String(localized: "Use ChatGPT"),
                    isEnabled: canWrite && !switching.contains(subscription.id)
                ) {
                    use(subscription)
                }
                .help(String(localized: "Make the ChatGPT channel active. The current channel moves to the fallback order."))
            }
            if subscription.signedIn {
                SettingsActionButton(
                    title: String(localized: "Sign Out"),
                    isEnabled: canWrite && !signingOut.contains(subscription.id)
                ) {
                    signOut(subscription)
                }
            } else {
                SettingsActionButton(title: String(localized: "Sign In…"), isEnabled: canWrite) {
                    rowErrors[rowID] = nil
                    onSignIn(subscription.id)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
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
