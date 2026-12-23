import Foundation

extension K9Store {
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
