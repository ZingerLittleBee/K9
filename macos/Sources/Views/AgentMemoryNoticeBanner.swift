import SwiftUI

struct AgentMemoryNoticeBanner: View {
    let store: K9Store
    let notice: AgentMemoryNotice

    private var cost: String {
        if notice.usesSubscription {
            return String(localized: "This uses the K9 Agent's model and counts toward your ChatGPT plan, up to a daily limit. You can change the limit or turn agent memory off in Settings.")
        }
        return String(localized: "This uses the K9 Agent's model and is billed to your API key, with a daily spending limit of \(K9Formatter.usd(Double(notice.dailyLimitUsd))). You can change the limit or turn agent memory off in Settings.")
    }

    var body: some View {
        K9StatusStrip(
            hue: .blue,
            symbolName: SettingsCardKind.memory.symbolName,
            message: String(localized: "Agent memory is on. K9 learns from your messages and from failed commands, so that later runs repeat fewer mistakes."),
            detail: cost
        ) {
            Button {
                setSeen()
                store.openSettings(at: .card(.memory))
            } label: {
                K9ActionButtonLabel(
                    title: String(localized: "Open Settings"),
                    symbolName: K9Tab.settings.symbolName
                )
            }
            .buttonStyle(.bordered)
            K9RowHoverButton(symbolName: "xmark", help: String(localized: "Dismiss Notice"), action: setSeen)
        }
    }

    private func setSeen() {
        store.setupCenter.markMemoryNoticeSeen()
    }
}
