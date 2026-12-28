import AppKit
import Foundation
import Observation

public enum SetupGuideStep: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case welcome
    case checkMac
    case connectModel
    case addRepository
    case ready

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .welcome: return String(localized: "Welcome")
        case .checkMac: return String(localized: "Check This Mac")
        case .connectModel: return String(localized: "Connect a Model")
        case .addRepository: return String(localized: "Add a Repository")
        case .ready: return String(localized: "Ready")
        }
    }
}

@Observable
@MainActor
public final class K9SetupCenter {
    public private(set) var completed = false
    public private(set) var memoryNoticeSeen = false
    public private(set) var environment: SetupEnvironment?
    public internal(set) var isCheckingEnvironment = false
    public private(set) var logins: [SubscriptionLoginFlow] = []
    public private(set) var apiChannelReady = true

    @ObservationIgnored private let homePath: String
    @ObservationIgnored private var didEvaluateAutoPresentation = false
    @ObservationIgnored private var startedFlowIds: Set<String> = []
    @ObservationIgnored private var openedFlowIds: Set<String> = []
    @ObservationIgnored private var snapshotFlowIds: Set<String> = []
    @ObservationIgnored private var observedServer: String?

    private static let completedDefaultsKey = "k9.setupGuide.completed.v1"
    private static let memoryNoticeDefaultsKey = "k9.memoryNotice.seen.v1"

    init(homePath: String) {
        self.homePath = homePath
        guard !K9DemoMode.isEnabled else { return }
        completed = storedFlag(Self.completedDefaultsKey)
        memoryNoticeSeen = storedFlag(Self.memoryNoticeDefaultsKey)
    }

    func markCompleted() {
        if !completed {
            completed = true
        }
        storeFlag(Self.completedDefaultsKey)
    }

    func markMemoryNoticeSeen() {
        guard !memoryNoticeSeen else { return }
        memoryNoticeSeen = true
        storeFlag(Self.memoryNoticeDefaultsKey)
    }

    private func storedFlag(_ key: String) -> Bool {
        let map = UserDefaults.standard.dictionary(forKey: key) as? [String: Bool]
        return map?[homePath] ?? false
    }

    private func storeFlag(_ key: String) {
        guard !K9DemoMode.isEnabled else { return }
        var map = (UserDefaults.standard.dictionary(forKey: key) as? [String: Bool]) ?? [:]
        guard map[homePath] != true else { return }
        map[homePath] = true
        UserDefaults.standard.set(map, forKey: key)
    }

    func shouldAutoPresent(after settings: SettingsPayload) -> Bool {
        guard !didEvaluateAutoPresentation else { return false }
        didEvaluateAutoPresentation = true
        guard !K9DemoMode.isEnabled, !completed else { return false }
        return !settings.hasRepository || !settings.hasReadyChannel
    }

    func adoptEnvironment(_ next: SetupEnvironment) {
        if environment != next {
            environment = next
        }
    }

    public func login(id: String) -> SubscriptionLoginFlow? {
        logins.first { $0.flowId == id }
    }

    public func runningLogin(for subscription: String) -> SubscriptionLoginFlow? {
        logins.last { $0.subscription == subscription && $0.isRunning }
    }

    func record(_ flow: SubscriptionLoginFlow, started: Bool) {
        if started {
            startedFlowIds.insert(flow.flowId)
        }
        var next = logins
        if let index = next.firstIndex(where: { $0.flowId == flow.flowId }) {
            guard next[index].isRunning || !flow.isRunning else {
                openBrowserIfNeeded(next[index])
                return
            }
            next[index] = flow
        } else {
            next.append(flow)
        }
        openBrowserIfNeeded(flow)
        if logins != next {
            logins = next
        }
    }

    func observe(_ incoming: ServerSnapshot) {
        let server = "\(incoming.pid)|\(incoming.startedAt)"
        let restarted = observedServer != nil && observedServer != server
        observedServer = server
        if apiChannelReady != incoming.apiChannelReady {
            apiChannelReady = incoming.apiChannelReady
        }
        let incomingIds = Set(incoming.subscriptionLogins.map(\.flowId))
        var next = incoming.subscriptionLogins
        for flow in logins where !incomingIds.contains(flow.flowId) {
            if flow.isRunning, restarted || snapshotFlowIds.contains(flow.flowId) {
                next.append(SubscriptionLoginFlow(
                    failing: flow,
                    error: String(localized: "The K9 server restarted during sign-in.")
                ))
            } else {
                next.append(flow)
            }
        }
        snapshotFlowIds.formUnion(incomingIds)
        for flow in next {
            openBrowserIfNeeded(flow)
        }
        if logins != next {
            logins = next
        }
    }

    private func openBrowserIfNeeded(_ flow: SubscriptionLoginFlow) {
        guard flow.isRunning,
              startedFlowIds.contains(flow.flowId),
              !openedFlowIds.contains(flow.flowId),
              let target = flow.authUrl ?? flow.deviceCode?.verificationUri,
              let url = K9SetupCenter.browserURL(target)
        else { return }
        openedFlowIds.insert(flow.flowId)
        NSWorkspace.shared.open(url)
    }

    static func browserURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http"
        else { return nil }
        return url
    }
}

extension K9Store {
    public var setupEnvironment: SetupEnvironment? {
        let live = setupCenter.environment
        guard let cached = settings?.environment else { return live }
        guard let live else { return cached }
        return cached.checkedAt > live.checkedAt ? cached : live
    }

    public var setupHasReadyChannel: Bool {
        settings?.hasReadyChannel ?? setupCenter.apiChannelReady
    }

    public var agentModelMissingText: String {
        if workbench.providerBudgetBlocked == true || (workbench.provider != nil && settings?.agentModelBudgetBlocked == true) {
            return String(localized: "Every K9 Agent provider reached its monthly budget")
        }
        if settings?.agentModelProblem != nil {
            return String(localized: "K9 Agent can't use its provider's model")
        }
        if setupHasReadyChannel {
            return String(localized: "K9 Agent needs Anthropic, Gemini or ChatGPT")
        }
        return String(localized: "No model connected")
    }

    public var agentModelMissingHelp: String {
        guard workbench.providerBudgetBlocked != true, let problem = settings?.agentModelProblem else {
            return String(localized: "\(agentModelMissingText).")
        }
        return String(localized: "\(problem). Change the model in Settings › API Providers.")
    }

    public var setupHasRepository: Bool {
        if let settings {
            return settings.hasRepository
        }
        return isProjectAware ? !allRepos.isEmpty : !repoName.isEmpty
    }

    public var isSetupIncomplete: Bool {
        settings != nil && (!setupHasReadyChannel || !setupHasRepository)
    }

    public var showsFinishSetup: Bool {
        setupCenter.completed && !setupGuidePresented && isSetupIncomplete
    }

    public var firstIncompleteSetupStep: SetupGuideStep {
        if let environment = setupEnvironment, environment.hasMissingRequired {
            return .checkMac
        }
        if !setupHasReadyChannel {
            return .connectModel
        }
        if !setupHasRepository {
            return .addRepository
        }
        return .ready
    }

    public func openSetupGuide(at step: SetupGuideStep = .welcome) {
        setupGuideStep = step
        setupGuidePresented = true
    }

    public func finishSetupGuide() {
        setupCenter.markCompleted()
        setupGuidePresented = false
    }

    func evaluateSetupGuideAutoPresentation(_ loaded: SettingsPayload) {
        guard setupCenter.shouldAutoPresent(after: loaded), !setupGuidePresented else { return }
        openSetupGuide()
    }

    @discardableResult
    public func saveSecret(name: String, value: String) async -> Bool {
        await sendSettingsMutation(
            action: .settingsSetSecret,
            payload: [
                "name": .string(name),
                "value": .string(value.trimmingCharacters(in: .whitespacesAndNewlines))
            ],
            failureMessage: String(localized: "Couldn't save the API key.")
        )
    }

    public func startSubscriptionLogin(_ id: String, activate: Bool) async -> SubscriptionLoginFlow? {
        await sendSubscriptionLoginRequest(
            action: .subscriptionLoginStart,
            payload: ["subscription": .string(id), "activate": .bool(activate)],
            started: true,
            failureMessage: String(localized: "Couldn't start the sign-in.")
        )
    }

    @discardableResult
    public func respondSubscriptionLogin(flowId: String, promptId: String, value: String) async -> Bool {
        await sendSubscriptionLoginRequest(
            action: .subscriptionLoginRespond,
            payload: ["flow_id": .string(flowId), "prompt_id": .string(promptId), "value": .string(value)],
            started: false,
            failureMessage: String(localized: "Couldn't send your answer to the sign-in.")
        ) != nil
    }

    @discardableResult
    public func cancelSubscriptionLogin(flowId: String) async -> Bool {
        await sendSubscriptionLoginRequest(
            action: .subscriptionLoginCancel,
            payload: ["flow_id": .string(flowId)],
            started: false,
            failureMessage: String(localized: "Couldn't cancel the sign-in.")
        ) != nil
    }

    @discardableResult
    public func signOutSubscription(_ id: String) async -> Bool {
        await sendSettingsMutation(
            action: .subscriptionLogout,
            payload: ["subscription": .string(id)],
            failureMessage: String(localized: "Couldn't sign out.")
        )
    }

    @discardableResult
    public func useSubscription(_ id: String) async -> Bool {
        await sendSettingsMutation(
            action: .subscriptionUse,
            payload: ["subscription": .string(id)],
            failureMessage: String(localized: "Couldn't switch to ChatGPT.")
        )
    }

    public func testProvider(_ name: String) async -> ProviderTestResult? {
        let failure = String(localized: "Couldn't test the connection.")
        do {
            let response = try await client.send(action: .providerTest, payload: ["name": .string(name)])
            if response.ok == true, let result = response.data?.decoded(as: ProviderTestResult.self) {
                return result
            }
            errorMessage = K9Failure.message(failure, reason: response.error)
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
        return nil
    }

    @discardableResult
    public func checkEnvironment() async -> SetupEnvironment? {
        guard !setupCenter.isCheckingEnvironment else { return setupEnvironment }
        setupCenter.isCheckingEnvironment = true
        defer { setupCenter.isCheckingEnvironment = false }
        let failure = String(localized: "Couldn't check this Mac.")
        do {
            let response = try await client.send(action: .environmentCheck, payload: [:])
            if response.ok == true, let environment = response.data?.decoded(as: SetupEnvironment.self) {
                setupCenter.adoptEnvironment(environment)
                return environment
            }
            errorMessage = K9Failure.message(failure, reason: response.error)
        } catch {
            errorMessage = K9Failure.message(failure, reason: error.localizedDescription)
        }
        return nil
    }

    private func sendSubscriptionLoginRequest(
        action: IpcAction,
        payload: [String: JSONValue],
        started: Bool,
        failureMessage: String
    ) async -> SubscriptionLoginFlow? {
        do {
            let response = try await client.send(action: action, payload: payload, timeoutSeconds: 20.0)
            if response.ok == true,
               let flow = response.data?.decoded(as: SubscriptionLoginFlow.self)
                ?? response.data?["flow"]?.decoded(as: SubscriptionLoginFlow.self) {
                setupCenter.record(flow, started: started)
                return flow
            }
            errorMessage = K9Failure.message(failureMessage, reason: response.error)
        } catch {
            errorMessage = K9Failure.message(failureMessage, reason: error.localizedDescription)
        }
        return nil
    }
}
