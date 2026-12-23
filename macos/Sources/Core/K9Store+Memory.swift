import Foundation

struct AgentMemoryNotice: Equatable {
    let dailyLimitUsd: Int
    let usesSubscription: Bool
}

extension K9Store {
    var memoryNotice: AgentMemoryNotice? {
        guard !K9DemoMode.isEnabled,
              !setupCenter.memoryNoticeSeen,
              !setupGuidePresented,
              let settings,
              settings.values.memoryEnabled == true,
              let limit = settings.values.memoryDailyLimitUsd,
              let channel = workbench.provider,
              let provider = settings.providers.first(where: { channel.hasPrefix("\($0.name) · ") })
        else { return nil }
        return AgentMemoryNotice(dailyLimitUsd: limit, usesSubscription: provider.isSubscription)
    }

    func loadAgentMemory() async {
        guard connectionState.isConnected else { return }
        let response = try? await client.send(
            action: .memoryList,
            timeoutSeconds: 15.0,
            decoding: AgentMemoryResponse.self
        )
        if let report = response?.data?.report, report != agentMemory {
            agentMemory = report
        }
    }
}
