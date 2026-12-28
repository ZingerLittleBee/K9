import AppKit
import SwiftUI

struct SetupStepScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: K9Layout.cardGap) {
                content()
            }
            .padding(K9Layout.sheetPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SetupStepHeader: View {
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.k9(.title, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
            }
        }
    }
}

struct SetupWelcomeStep: View {
    var body: some View {
        SetupStepScroll {
            VStack(alignment: .center, spacing: 12) {
                K9BrandGlyph(size: 56)
                Text("Welcome to K9")
                    .font(.k9(.title, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .accessibilityAddTraits(.isHeader)
                Text("K9 watches the GitHub repositories you add and runs coding agents on their pull requests and issues, each in its own git worktree inside a Rex tab. Nothing reaches GitHub until you approve it.")
                    .font(.k9(.body))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 480)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)

            VStack(alignment: .leading, spacing: 14) {
                feature(
                    title: String(localized: "Reviews Pull Requests"),
                    detail: String(localized: "Screens each new PR, runs QA in a worktree, and pushes small fixes once the quality gates pass.")
                ) {
                    K9Octicon(name: TaskKind.pr.octiconName, size: 16)
                }
                feature(
                    title: String(localized: "Works on Issues"),
                    detail: String(localized: "Triages each issue, reproduces bugs with evidence, and opens the fix as a PR.")
                ) {
                    K9Octicon(name: TaskKind.issueBug.octiconName, size: 16)
                }
                feature(
                    title: String(localized: "Stays Under Your Control"),
                    detail: String(localized: "Comments wait as drafts, merges need your go-ahead, and every API call is metered.")
                ) {
                    Image(systemName: "hand.raised")
                        .font(.k9Icon(K9IconSize.standard, weight: .medium))
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: 440, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
        }
    }

    private func feature(title: String, detail: String, @ViewBuilder icon: () -> some View) -> some View {
        HStack(alignment: .top, spacing: K9Layout.rowIconGap) {
            icon()
                .foregroundStyle(K9TextColor.secondary)
                .k9IconSlot(18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                Text(detail)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SetupCheckStep: View {
    @Bindable var store: K9Store
    @Bindable var model: SetupGuideModel

    var body: some View {
        let environment = store.setupEnvironment
        let checking = store.setupCenter.isCheckingEnvironment
        SetupStepScroll {
            SetupStepHeader(
                title: String(localized: "Check This Mac"),
                message: String(localized: "K9 relies on a few command-line tools. The server looks for them on your login shell's PATH.")
            )
            if let environment, environment.hasMissingRequired, !checking {
                K9Callout(
                    hue: .amber,
                    symbolName: "exclamationmark.triangle.fill",
                    message: String(localized: "Some required tools are missing. K9 can't run agents until they're installed.")
                )
            }
            if let error = model.checkError, !checking, store.offlineReason == nil {
                K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: error) {
                    SettingsActionButton(title: String(localized: "Retry"), symbolName: "arrow.clockwise") {
                        Task { await model.runEnvironmentCheck(store) }
                    }
                }
            }
            if let environment, !environment.checks.isEmpty {
                K9Card(padding: 0) {
                    ForEach(Array(environment.checks.enumerated()), id: \.element.id) { index, check in
                        if index > 0 {
                            K9RowDivider(followsIcon: true)
                        }
                        SetupCheckRow(check: check, isChecking: checking)
                    }
                }
            } else if checking {
                K9Card {
                    K9LoadingRow(message: String(localized: "Checking…"))
                }
            } else if store.connectionState == .serverStopped {
                K9Card(padding: 0) {
                    K9EmptyRow(String(localized: "The checks run once the K9 server is running."))
                }
            } else if let offlineReason = store.offlineReason {
                K9Card {
                    K9LoadingRow(message: offlineReason)
                }
            }
        }
        .task {
            await model.runEnvironmentCheck(store)
        }
        .onChange(of: store.connectionState.isConnected) { _, isConnected in
            guard isConnected, store.setupEnvironment == nil else { return }
            Task { await model.runEnvironmentCheck(store) }
        }
    }
}

private struct SetupCheckRow: View {
    let check: SetupCheck
    let isChecking: Bool

    @State private var copied = false

    private var title: String {
        switch check.id {
        case "git": return String(localized: "Git")
        case "gh": return String(localized: "GitHub CLI")
        case "gh_auth": return String(localized: "GitHub Sign-In")
        case "rex": return String(localized: "Rex")
        case "engine": return String(localized: "Coding Agent")
        case "ripgrep": return String(localized: "ripgrep")
        case "xcode": return String(localized: "Xcode")
        default: return check.title
        }
    }

    private var detail: String? {
        guard let detail = check.detail, !detail.isEmpty else { return nil }
        switch detail {
        case "Install GitHub CLI first": return String(localized: "Install GitHub CLI first")
        case "Install Rex and open it once.": return String(localized: "Install Rex and open it once.")
        case "The K9 Agent uses it to search repositories.": return String(localized: "The K9 Agent uses it to search repositories.")
        case "Only needed for iOS repositories.": return String(localized: "Only needed for iOS repositories.")
        default: break
        }
        let signedInPrefix = "Signed in as "
        if detail.hasPrefix(signedInPrefix) {
            let login = String(detail.dropFirst(signedInPrefix.count))
            return String(localized: "Signed in as \(login)")
        }
        return detail
    }

    var body: some View {
        HStack(alignment: .top, spacing: K9Layout.rowIconGap) {
            statusIcon
                .k9IconSlot(18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 6) {
                    Text(title)
                        .font(.k9(.body, weight: .medium))
                        .foregroundStyle(K9TextColor.primary)
                    K9MetaTag(text: check.required ? String(localized: "Required") : String(localized: "Optional"))
                }
                if let detail {
                    Text(verbatim: detail)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let fix = check.fix, !fix.isEmpty, !check.isOk {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Run in Terminal:")
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                        HStack(alignment: .center, spacing: 6) {
                            SettingsSheetStaticValue(text: fix)
                            K9MessageCopyButton(text: fix, compact: true, isCopied: $copied)
                        }
                    }
                    .padding(.top, 4)
                }
                if let link = check.link, !check.isOk, let url = K9SetupCenter.browserURL(link) {
                    K9TextButton(title: String(localized: "Open Guide"), symbolName: "arrow.up.right.square") {
                        NSWorkspace.shared.open(url)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var statusIcon: some View {
        if isChecking {
            K9Spinner()
        } else {
            Image(systemName: check.symbolName)
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(check.tone.symbolColor)
                .help(check.displayLabel)
                .accessibilityLabel(check.displayLabel)
        }
    }
}

struct SetupConnectStep: View {
    @Bindable var store: K9Store
    @Bindable var model: SetupGuideModel

    private static let keyTypes = ["anthropic", "gemini"]

    private var subscriptionId: String? {
        store.settings?.subscriptions.first?.id
    }

    private var connectedChannel: SettingsProvider? {
        store.settings?.readyChannel
    }

    private var keyChannel: SettingsProvider? {
        store.settings?.providers.first { $0.type == model.keyProvider && !$0.isSubscription }
    }

    private var agentModelUnavailable: Bool {
        guard let settings = store.settings, settings.hasReadyChannel else { return false }
        return (settings.agentModel ?? "").isEmpty && settings.agentModelBudgetBlocked != true
    }

    private var keyEnvName: String {
        keyChannel?.apiKeyEnv ?? ProviderEditorSheet.defaultKeyEnv(for: model.keyProvider)
    }

    private var keyURL: URL? {
        URL(string: model.keyProvider == "gemini" ? "https://aistudio.google.com/apikey" : "https://console.anthropic.com/settings/keys")
    }

    private var trimmedKey: String {
        model.keyValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        SetupStepScroll {
            SetupStepHeader(
                title: String(localized: "Connect a Model"),
                message: String(localized: "K9 calls a model to screen PRs, triage issues, write summaries, keep notes for later agent runs, and run the K9 Agent chat. Coding agents keep their own sign-in.")
            )
            if let channel = connectedChannel {
                VStack(alignment: .leading, spacing: 8) {
                    if agentModelUnavailable {
                        K9Callout(
                            hue: .amber,
                            symbolName: "exclamationmark.triangle.fill",
                            message: agentModelMessage
                        )
                    }
                    connectedCard(channel)
                }
            }
            if let subscriptionId {
                K9Card {
                    SubscriptionLoginPanel(
                        store: store,
                        subscriptionId: subscriptionId,
                        activate: true,
                        flowId: $model.loginFlowId
                    )
                }
            }
            apiKeyCard
            if !store.setupHasReadyChannel {
                Text("Without a model, new PRs wait for your decision instead of running, issues aren't triaged, K9 learns nothing from its runs, and the K9 Agent is unavailable.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func connectedCard(_ channel: SettingsProvider) -> some View {
        let outcome = model.testOutcome?.channel == channel.name ? model.testOutcome : nil
        let markName = K9HarnessMark.artwork(for: channel.name) != nil ? channel.name : channel.type
        return K9Card {
            HStack(alignment: .center, spacing: K9Layout.rowIconGap) {
                K9HarnessBadge(name: markName, size: 26, fallbackSymbol: "cpu")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(verbatim: K9HarnessMark.displayTitle(for: channel.name))
                            .font(.k9(.body, weight: .medium))
                            .foregroundStyle(K9TextColor.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        K9StatusBadge(text: String(localized: "Connected"), tone: .green)
                            .fixedSize()
                    }
                    Text(verbatim: channel.model)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let outcome {
                        if outcome.ok {
                            Text(String(localized: "Works · \(Self.latencyText(outcome.latencyMs))"))
                                .font(.k9(.meta, weight: .medium))
                                .foregroundStyle(K9Hue.green.textColor)
                        } else {
                            Text(verbatim: outcome.error ?? String(localized: "Couldn't test the connection."))
                                .font(.k9(.meta, weight: .medium))
                                .foregroundStyle(K9Hue.red.textColor)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
                Spacer(minLength: 8)
                SettingsActionButton(
                    title: String(localized: "Test Connection"),
                    symbolName: "bolt.horizontal",
                    isEnabled: store.offlineReason == nil,
                    isLoading: model.isTesting,
                    disabledReason: store.offlineReason
                ) {
                    test(channel)
                }
            }
        }
    }

    private var agentModelMessage: String {
        guard let problem = store.settings?.agentModelProblem else {
            return String(localized: "The K9 Agent and agent memory run only on an Anthropic or Gemini API key or a ChatGPT sign-in. Add one below to use them.")
        }
        let explanation = String(localized: "The K9 Agent can't run on its provider's current model. Change the model in Settings › API Providers.")
        return "\(explanation)\n\(problem)"
    }

    private var apiKeyCard: some View {
        K9SectionCard(title: String(localized: "Use an API Key"), symbolName: "key") {
            Picker("", selection: $model.keyProvider) {
                Text("Anthropic")
                    .tag(Self.keyTypes[0])
                Text("Gemini")
                    .tag(Self.keyTypes[1])
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(model.isSavingKey)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                SettingsSheetField(title: String(localized: "API Key"), error: model.keyError, labelsContent: false) {
                    HStack(alignment: .center, spacing: 8) {
                        SecureField("", text: $model.keyValue, prompt: Text(verbatim: keyEnvName))
                            .textFieldStyle(.roundedBorder)
                            .font(.k9(.body, design: .monospaced))
                            .accessibilityLabel(Text("API Key"))
                            .onSubmit(saveKey)
                        Button(action: saveKey) {
                            K9ActionButtonLabel(title: String(localized: "Save Key"), symbolName: "key", isLoading: model.isSavingKey)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .k9Disabled(
                            store.offlineReason,
                            when: trimmedKey.isEmpty || model.isSavingKey,
                            help: trimmedKey.isEmpty ? String(localized: "Enter a key first.") : nil
                        )
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(String(localized: "Saved to \(SettingsPath.collapsed(store.settings?.envPath ?? "~/.k9/.env")), readable only by you."))
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let keyURL {
                        K9TextButton(title: String(localized: "Get an API Key"), symbolName: "arrow.up.right.square") {
                            NSWorkspace.shared.open(keyURL)
                        }
                        .fixedSize()
                    }
                }
            }
            .padding(K9Layout.cardInset)
        }
        .onChange(of: model.keyProvider) { _, _ in
            model.keyError = nil
        }
    }

    static func latencyText(_ milliseconds: Int) -> String {
        let seconds = Double(max(0, milliseconds)) / 1000
        return "\(seconds.formatted(.number.precision(.fractionLength(1)))) s"
    }

    private func test(_ channel: SettingsProvider) {
        guard !model.isTesting else { return }
        model.isTesting = true
        model.testOutcome = nil
        Task {
            let result = await store.testProvider(channel.name)
            model.isTesting = false
            if let result {
                model.testOutcome = SetupConnectionTest(channel: channel.name, ok: result.ok, latencyMs: result.latencyMs, error: result.error)
            } else {
                model.testOutcome = SetupConnectionTest(
                    channel: channel.name,
                    ok: false,
                    latencyMs: 0,
                    error: settingsConsumeError(store, fallback: String(localized: "Couldn't test the connection."))
                )
            }
        }
    }

    private func uniqueChannelName(_ base: String) -> String {
        let taken = Set((store.settings?.providers ?? []).map(\.name))
        guard taken.contains(base) else { return base }
        var index = 2
        while taken.contains("\(base)-\(index)") {
            index += 1
        }
        return "\(base)-\(index)"
    }

    private func saveKey() {
        let value = trimmedKey
        guard !value.isEmpty, !model.isSavingKey, store.offlineReason == nil else { return }
        let type = model.keyProvider
        model.keyError = nil
        model.isSavingKey = true
        Task {
            var channel = keyChannel
            if channel == nil {
                let name = uniqueChannelName(type == "gemini" ? "gemini" : "claude")
                let created = await store.upsertProvider(
                    originalName: nil,
                    name: name,
                    type: type,
                    model: type == "gemini" ? "gemini-4-neon" : "claude-opus-5-5",
                    auth: ProviderAuth.apiKey,
                    apiKeyEnv: ProviderEditorSheet.defaultKeyEnv(for: type),
                    baseURL: nil,
                    billing: ProviderBilling()
                )
                guard created else {
                    model.isSavingKey = false
                    model.keyError = settingsConsumeError(store, fallback: String(localized: "Couldn't save the provider."))
                    return
                }
                channel = store.settings?.providers.first { $0.name == name }
            }
            let envName = channel?.apiKeyEnv ?? ProviderEditorSheet.defaultKeyEnv(for: type)
            let saved = await store.saveSecret(name: envName, value: value)
            model.isSavingKey = false
            if saved {
                model.keyValue = ""
            } else {
                model.keyError = settingsConsumeError(store, fallback: String(localized: "Couldn't save the API key."))
            }
        }
    }
}

struct SetupRepositoryStep: View {
    @Bindable var store: K9Store
    @Bindable var model: SetupGuideModel

    var body: some View {
        let repos = store.allRepos
        let showsForm = repos.isEmpty || model.showsRepositoryForm
        SetupStepScroll {
            SetupStepHeader(
                title: repos.isEmpty ? String(localized: "Add Your First Repository") : String(localized: "Add a Repository"),
                message: String(localized: "Pick a local clone. K9 reads its GitHub origin and starts watching it right away. It handles pull requests and issues opened from now on. Add older ones with ⌘N.")
            )
            if !repos.isEmpty {
                K9SectionCard(title: String(localized: "Already Watching"), symbolName: "shippingbox") {
                    if !showsForm {
                        SettingsActionButton(
                            title: String(localized: "Add Another Repository"),
                            symbolName: "plus",
                            isEnabled: store.offlineReason == nil,
                            disabledReason: store.offlineReason
                        ) {
                            prefillProjectName()
                            model.showsRepositoryForm = true
                        }
                    }
                } content: {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(repos.enumerated()), id: \.element.id) { index, repo in
                            if index > 0 {
                                K9RowDivider(followsIcon: true)
                            }
                            repositoryRow(repo)
                        }
                    }
                }
            }
            if showsForm {
                K9Card {
                    form
                }
            }
        }
        .onAppear {
            if showsForm {
                prefillProjectName()
            }
        }
    }

    private func repositoryRow(_ repo: RepoSummary) -> some View {
        HStack(alignment: .center, spacing: K9Layout.rowIconGap) {
            Image(systemName: "shippingbox")
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .k9IconSlot(18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: repo.repo.isEmpty ? repo.key : repo.shortName)
                    .font(.k9(.body, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                Text(verbatim: SettingsPath.collapsed(repo.repoPath))
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if repo.isIOS || repo.isWeb {
                K9MetaTag(text: repo.isIOS ? "iOS" : String(localized: "Web"))
                    .fixedSize()
            }
            K9StatusBadge(text: String(localized: "Already Watching"), tone: .green, style: .subtleDot)
                .fixedSize()
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 8)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSheetField(title: String(localized: "Local Clone"), error: model.repoPathError, labelsContent: false) {
                HStack(alignment: .center, spacing: 8) {
                    SettingsSheetStaticValue(text: model.repoPath)
                    Button(action: chooseClone) {
                        Text("Choose…")
                            .font(.k9(.caption, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isAddingRepository)
                }
            }
            SettingsSheetField(title: String(localized: "Project Name"), error: model.projectNameError(in: knownProjects)) {
                TextField("", text: $model.projectName)
                    .textFieldStyle(.roundedBorder)
                    .font(.k9(.body))
                    .disabled(model.isAddingRepository)
            }
            SettingsSheetField(title: String(localized: "Platform")) {
                Picker("", selection: $model.platform) {
                    Text("Generic")
                        .tag("generic")
                    Text("Web")
                        .tag("web")
                    Text("iOS")
                        .tag("ios")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.isAddingRepository)
            }
            SettingsSheetField(
                title: String(localized: "Workflow"),
                hint: model.githubSync
                    ? String(localized: "Polls GitHub pull requests and issues.")
                    : String(localized: "Local workflow only. No GitHub polling; dispatch tasks with ⌘N or Workbench.")
            ) {
                Picker("", selection: Binding(
                    get: { model.githubSync },
                    set: { newValue in
                        model.githubSync = newValue
                        model.didUserEditWorkflow = true
                    }
                )) {
                    Text("GitHub Sync")
                        .tag(true)
                    Text("Local Workflow")
                        .tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.isAddingRepository)
            }
            if let error = model.repositoryError {
                K9InlineError(message: error)
            }
        }
    }

    private var knownProjects: [ProjectSummary] {
        store.settings?.projects ?? store.projects
    }

    private func prefillProjectName() {
        guard model.projectName.isEmpty, let existing = knownProjects.first else { return }
        model.projectName = existing.name
        model.autoProjectName = ""
    }

    private func chooseClone() {
        guard let chosen = store.chooseDirectory(
            title: String(localized: "Choose Local Clone"),
            message: String(localized: "Choose the repository directory K9 uses to fetch code and create worktrees."),
            current: model.repoPath
        ) else { return }
        let gitPath = (SettingsPath.expanded(chosen) as NSString).appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitPath) else {
            model.repoPathError = String(localized: "\(chosen) isn't a Git repository.")
            return
        }
        model.repoPathError = nil
        model.repositoryError = nil
        model.repoPath = chosen
        if !model.didUserEditWorkflow {
            model.githubSync = SettingsGitOriginHelper.inferGitHubSync(repoPath: chosen)
        }
        let folder = (SettingsPath.expanded(chosen) as NSString).lastPathComponent
        if model.projectName.isEmpty || model.projectName == model.autoProjectName {
            model.projectName = folder
            model.autoProjectName = folder
        }
    }
}

struct SetupReadyStep: View {
    @Bindable var store: K9Store
    @Bindable var model: SetupGuideModel
    let onGo: (SetupGuideStep) -> Void

    private var missingSteps: [SetupGuideStep] {
        var steps: [SetupGuideStep] = []
        if let environment = store.setupEnvironment, environment.hasMissingRequired {
            steps.append(.checkMac)
        }
        if !store.setupHasReadyChannel {
            steps.append(.connectModel)
        }
        if !store.setupHasRepository {
            steps.append(.addRepository)
        }
        return steps
    }

    private var currentLevel: String {
        model.pendingLevel
            ?? store.settings?.values.autonomy.defaultLevel.rawValue
            ?? store.autonomyConfig.defaultLevel.rawValue
    }

    var body: some View {
        let missing = missingSteps
        SetupStepScroll {
            SetupStepHeader(title: missing.isEmpty ? String(localized: "K9 Is Ready") : String(localized: "Almost There"))

            if !missing.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("These steps are still open:")
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9TextColor.secondary)
                    ForEach(missing) { step in
                        K9Callout(hue: .amber, symbolName: "exclamationmark.triangle.fill", message: step.title) {
                            SettingsActionButton(title: String(localized: "Go"), symbolName: "arrow.right.circle") {
                                onGo(step)
                            }
                        }
                    }
                }
            }

            K9SectionCard(title: String(localized: "What Happens Next"), symbolName: "list.bullet") {
                EmptyView()
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    bullet(String(localized: "New pull requests are screened first. Those that pass get a QA run in their own worktree, and an independent verifier re-checks the result.")) {
                        K9Octicon(name: TaskKind.pr.octiconName)
                    }
                    bullet(String(localized: "New issues are triaged. Bugs get reproduced with evidence before any fix starts.")) {
                        K9Octicon(name: TaskKind.issueBug.octiconName)
                    }
                    bullet(String(localized: "Comments and closes wait as drafts until you approve them.")) {
                        Image(systemName: "bubble.left.and.bubble.right")
                    }
                    bullet(String(localized: "K9 keeps short notes on failed commands and on what you tell agents, and gives them to later runs. You can turn this off in Settings › General.")) {
                        Image(systemName: "brain")
                    }
                    bullet(String(localized: "Pull requests and issues opened before you added the repository are left alone. Add them with ⌘N.")) {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                }
                .padding(K9Layout.cardInset)
            }

            K9SectionCard(title: String(localized: "How much should K9 do on its own?"), symbolName: "slider.horizontal.3") {
                EmptyView()
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("", selection: Binding(get: { currentLevel }, set: applyLevel)) {
                        ForEach(AutonomyLevel.allCases) { level in
                            Label(level.displayLabel, systemImage: level.symbolName)
                                .tag(level.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .k9Disabled(store.offlineReason, when: store.settings == nil)
                    Text(levelDescription(currentLevel))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: K9Layout.readingWidth, alignment: .leading)
                    if let error = model.levelError {
                        K9InlineError(message: error)
                    }
                    Text("You can change this any time in Settings › Autonomy.")
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .padding(K9Layout.cardInset)
            }
        }
    }

    private func bullet(_ text: String, @ViewBuilder icon: () -> some View) -> some View {
        HStack(alignment: .top, spacing: K9Layout.rowIconGap) {
            icon()
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .k9IconSlot(18, height: 17)
                .accessibilityHidden(true)
            Text(text)
                .font(.k9(.body))
                .foregroundStyle(K9TextColor.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func levelDescription(_ level: String) -> String {
        switch level {
        case AutonomyLevel.manual.rawValue:
            return String(localized: "Nothing advances on its own: K9 screens and reports, and you start each next step.")
        case AutonomyLevel.autopilot.rawValue:
            return String(localized: "Also starts the fix as soon as a bug is reproduced and always follows up on new comments.")
        default:
            return String(localized: "Fixes failing checks and merge conflicts and triages review threads on the pull requests it tracks.")
        }
    }

    private func applyLevel(_ level: String) {
        guard level != currentLevel else { return }
        model.levelError = nil
        model.pendingLevel = level
        Task {
            let ok = await store.applySettings(["autonomy.default_level": .string(level)])
            if model.pendingLevel == level {
                model.pendingLevel = nil
            }
            if !ok {
                model.levelError = settingsConsumeError(store, fallback: String(localized: "Couldn't save this setting."))
            }
        }
    }
}
