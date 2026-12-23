import SwiftUI

struct AgentMemoryNoticeBanner: View {
    let store: K9Store
    let notice: AgentMemoryNotice

    private var cost: String {
        if notice.usesSubscription {
            return String(localized: "This uses the K9 Agent's model and counts toward your ChatGPT plan, up to a daily limit. You can change the limit or turn agent memory off in Settings.")
        }
        return String(localized: "This uses the K9 Agent's model and is billed to your API key, with a daily spending limit of $\(String(notice.dailyLimitUsd)). You can change the limit or turn agent memory off in Settings.")
    }

    var body: some View {
        K9AdaptiveRow(alignment: .center, horizontalSpacing: 10, verticalSpacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                K9LineAlignedIcon(
                    symbolName: SettingsCardKind.memory.symbolName,
                    color: K9Hue.blue.symbolColor,
                    iconSize: 14,
                    boxWidth: 16,
                    lineHeight: 16
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Agent memory is on. K9 learns from your messages and from failed commands, so that later runs repeat fewer mistakes.")
                        .font(.k9(.caption, weight: .medium))
                    Text(cost)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        } trailing: {
            Button {
                setSeen()
                store.openSettings(at: .card(.memory))
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Open Settings"),
                    symbolName: K9Tab.settings.symbolName,
                    iconSize: 10,
                    weight: .semibold
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            K9RowHoverButton(symbolName: "xmark", help: String(localized: "Dismiss notice"), action: setSeen)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(K9Hue.blue.baseColor.opacity(0.1))
    }

    private func setSeen() {
        store.setupCenter.markMemoryNoticeSeen()
    }
}
