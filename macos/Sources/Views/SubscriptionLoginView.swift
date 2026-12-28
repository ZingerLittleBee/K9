import AppKit
import SwiftUI

struct SubscriptionSignInContext: Identifiable {
    let id = UUID()
    let subscriptionId: String
}

enum SubscriptionLoginCopy {
    static func successMessage(_ flow: SubscriptionLoginFlow) -> String {
        let account = flow.account.flatMap { $0.isEmpty ? nil : $0 }
        guard let channel = flow.channel, !channel.isEmpty else {
            return account.map { String(localized: "Signed in as \($0)") } ?? String(localized: "Signed In")
        }
        switch (account, flow.activated) {
        case (let account?, true):
            return String(localized: "Signed in as \(account). The provider “\(channel)” is active.")
        case (nil, true):
            return String(localized: "Signed in. The provider “\(channel)” is active.")
        case (let account?, false):
            return String(localized: "Signed in as \(account). The provider “\(channel)” is ready.")
        case (nil, false):
            return String(localized: "Signed in. The provider “\(channel)” is ready.")
        }
    }

    static func markName(for subscriptionId: String, providerType: String?) -> String {
        K9HarnessMark.artwork(for: subscriptionId) != nil ? subscriptionId : (providerType ?? "openai")
    }
}

struct SubscriptionLoginPanel: View {
    @Bindable var store: K9Store
    let subscriptionId: String
    let activate: Bool
    @Binding var flowId: String?
    var isPrimarySurface: Bool = false
    var startsAutomatically: Bool = false
    var showsIntro: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isStarting = false
    @State private var isCancelling = false
    @State private var isAnswering = false
    @State private var isSwitching = false
    @State private var actionError: String?
    @State private var switchError: String?
    @State private var promptError: String?
    @State private var showsManualEntry = false
    @State private var answer = ""
    @State private var copiedCode = false

    private enum Phase: Equatable {
        case idle
        case signedIn(String?)
        case running(SubscriptionLoginFlow)
        case succeeded(SubscriptionLoginFlow)
        case failed(String)
    }

    private var subscription: SettingsSubscription? {
        store.settings?.subscriptions.first { $0.id == subscriptionId }
    }

    private var flow: SubscriptionLoginFlow? {
        if let flowId, let tracked = store.setupCenter.login(id: flowId) {
            return tracked
        }
        return store.setupCenter.runningLogin(for: subscriptionId)
    }

    private var phase: Phase {
        if let actionError {
            return .failed(actionError)
        }
        if let flow {
            if flow.isRunning {
                return .running(flow)
            }
            if flow.isSucceeded {
                return .succeeded(flow)
            }
            if flow.isFailed {
                return .failed(flow.error ?? String(localized: "Couldn't sign in."))
            }
        }
        if let subscription, subscription.signedIn {
            return .signedIn(subscription.account)
        }
        return .idle
    }

    private var canStart: Bool {
        store.offlineReason == nil && !isStarting
    }

    private var canSwitch: Bool {
        guard let subscription, let settings = store.settings else { return false }
        return settings.canUseSubscription(subscription)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsIntro {
                intro
            } else if phase == .idle {
                startButton
            }
            phaseContent
        }
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: phase)
        .onAppear {
            if flowId == nil, let running = store.setupCenter.runningLogin(for: subscriptionId) {
                flowId = running.flowId
            }
            if startsAutomatically, flow == nil, subscription?.signedIn != true {
                start()
            }
        }
        .onChange(of: flow?.prompt?.promptId) { _, _ in
            answer = ""
            promptError = nil
        }
    }

    private var intro: some View {
        HStack(alignment: .center, spacing: 12) {
            K9HarnessBadge(name: SubscriptionLoginCopy.markName(for: subscriptionId, providerType: subscription?.providerType), size: 30, fallbackSymbol: "cpu")
            VStack(alignment: .leading, spacing: 2) {
                Text("Use Your ChatGPT Plan")
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .accessibilityAddTraits(.isHeader)
                Text("Uses your ChatGPT Plus or Pro plan. No API key and no per-call charges.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if phase == .idle {
                startButton
            }
        }
    }

    private var startButton: some View {
        panelButton(
            title: String(localized: "Sign In with ChatGPT"),
            symbolName: "person.crop.circle",
            isLoading: isStarting,
            action: start
        )
        .k9Disabled(store.offlineReason, when: isStarting)
    }

    @ViewBuilder
    private func panelButton(
        title: String,
        symbolName: String,
        isLoading: Bool,
        action: @escaping () -> Void
    ) -> some View {
        if isPrimarySurface {
            Button(action: action) {
                K9ActionButtonLabel(title: title, symbolName: symbolName, weight: .semibold, isLoading: isLoading)
            }
            .buttonStyle(.borderedProminent)
            .fixedSize()
        } else {
            Button(action: action) {
                K9ActionButtonLabel(title: title, symbolName: symbolName, isLoading: isLoading)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch phase {
        case .idle:
            if let problem = subscription?.problem {
                K9Callout(hue: .amber, symbolName: "exclamationmark.triangle.fill", message: problem)
            }
        case .signedIn(let account):
            signedInView(account)
        case .running(let flow):
            runningView(flow)
        case .succeeded(let flow):
            K9Callout(
                hue: .green,
                symbolName: "checkmark.circle.fill",
                message: SubscriptionLoginCopy.successMessage(flow)
            )
        case .failed(let message):
            K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: message) {
                SettingsActionButton(
                    title: String(localized: "Retry"),
                    symbolName: "arrow.clockwise",
                    isEnabled: canStart,
                    isLoading: isStarting,
                    disabledReason: store.offlineReason,
                    action: retry
                )
            }
        }
    }

    private func signedInView(_ account: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            K9Callout(
                hue: .green,
                symbolName: "checkmark.circle.fill",
                message: account.map { String(localized: "Signed in as \($0)") } ?? String(localized: "Signed In")
            ) {
                if canSwitch {
                    panelButton(
                        title: String(localized: "Use ChatGPT"),
                        symbolName: "checkmark.circle",
                        isLoading: isSwitching,
                        action: useSubscription
                    )
                    .k9Disabled(
                        store.offlineReason,
                        when: isSwitching,
                        help: String(localized: "Make the ChatGPT provider active. The current provider moves to the fallback order.")
                    )
                }
            }
            if canSwitch, let switchError {
                K9InlineError(message: switchError)
            }
        }
    }

    private func runningView(_ flow: SubscriptionLoginFlow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                K9LoadingRow(message: String(localized: "Finish signing in in your browser…"))
            } trailing: {
                if let target = flow.authUrl ?? flow.deviceCode?.verificationUri, let url = K9SetupCenter.browserURL(target) {
                    SettingsActionButton(title: String(localized: "Open Browser Again"), symbolName: "arrow.up.right.square") {
                        NSWorkspace.shared.open(url)
                    }
                }
                SettingsActionButton(
                    title: String(localized: "Cancel"),
                    isEnabled: store.offlineReason == nil && !isCancelling,
                    isLoading: isCancelling,
                    disabledReason: store.offlineReason
                ) {
                    cancel(flow)
                }
            }
            if let progress = flow.progress, !progress.isEmpty {
                Text(verbatim: progress)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let device = flow.deviceCode {
                deviceCodeRow(device)
            }
            if let prompt = flow.prompt {
                promptView(prompt, flow: flow)
            }
        }
        .padding(K9Layout.wellInset)
        .k9WellSurface()
    }

    private func deviceCodeRow(_ device: SubscriptionLoginDeviceCode) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(verbatim: device.userCode)
                .font(.k9(.title, weight: .semibold, design: .monospaced))
                .foregroundStyle(K9TextColor.primary)
                .textSelection(.enabled)
            K9MessageCopyButton(text: device.userCode, compact: true, isCopied: $copiedCode)
        }
    }

    @ViewBuilder
    private func promptView(_ prompt: SubscriptionLoginPrompt, flow: SubscriptionLoginFlow) -> some View {
        switch prompt.type {
        case "manual_code":
            VStack(alignment: .leading, spacing: 8) {
                K9DisclosureButton(
                    title: String(localized: "Browser can't reach this Mac?"),
                    isExpanded: showsManualEntry
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsManualEntry.toggle()
                    }
                }
                if showsManualEntry {
                    answerField(
                        title: String(localized: "Final Redirect URL"),
                        hint: String(localized: "Copy it from the browser's address bar and paste it here."),
                        placeholder: prompt.placeholder,
                        isSecret: false,
                        prompt: prompt,
                        flow: flow
                    )
                }
            }
        case "select":
            VStack(alignment: .leading, spacing: 8) {
                if !prompt.message.isEmpty {
                    Text(verbatim: prompt.message)
                        .font(.k9(.caption, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                K9FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(prompt.options) { option in
                        SettingsActionButton(
                            title: option.label,
                            isEnabled: store.offlineReason == nil && !isAnswering,
                            disabledReason: store.offlineReason
                        ) {
                            submit(option.id, prompt: prompt, flow: flow)
                        }
                        .k9Help(option.description)
                    }
                }
                if let promptError {
                    K9InlineError(message: promptError)
                }
            }
        default:
            answerField(
                title: prompt.message,
                placeholder: prompt.placeholder,
                isSecret: prompt.type == "secret",
                prompt: prompt,
                flow: flow
            )
        }
    }

    @ViewBuilder
    private func answerField(
        title: String,
        hint: String? = nil,
        placeholder: String?,
        isSecret: Bool,
        prompt: SubscriptionLoginPrompt,
        flow: SubscriptionLoginFlow
    ) -> some View {
        if title.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                answerRow(title: title, placeholder: placeholder, isSecret: isSecret, prompt: prompt, flow: flow)
                if let promptError {
                    K9InlineError(message: promptError)
                }
            }
        } else {
            SettingsSheetField(title: title, hint: hint, error: promptError, labelsContent: false) {
                answerRow(title: title, placeholder: placeholder, isSecret: isSecret, prompt: prompt, flow: flow)
            }
        }
    }

    private func answerRow(
        title: String,
        placeholder: String?,
        isSecret: Bool,
        prompt: SubscriptionLoginPrompt,
        flow: SubscriptionLoginFlow
    ) -> some View {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .center, spacing: 8) {
            Group {
                if isSecret {
                    SecureField("", text: $answer, prompt: placeholder.map { Text(verbatim: $0) })
                } else {
                    TextField("", text: $answer, prompt: placeholder.map { Text(verbatim: $0) })
                }
            }
            .textFieldStyle(.roundedBorder)
            .font(.k9(.caption, design: .monospaced))
            .accessibilityLabel(Text(verbatim: title))
            .onSubmit {
                submit(trimmed, prompt: prompt, flow: flow)
            }
            SettingsActionButton(
                title: String(localized: "Submit"),
                symbolName: "arrow.right",
                isEnabled: store.offlineReason == nil && !trimmed.isEmpty && !isAnswering,
                isLoading: isAnswering,
                disabledReason: store.offlineReason
            ) {
                submit(trimmed, prompt: prompt, flow: flow)
            }
        }
    }

    private func start() {
        guard canStart else { return }
        actionError = nil
        promptError = nil
        showsManualEntry = false
        answer = ""
        isStarting = true
        Task {
            let started = await store.startSubscriptionLogin(subscriptionId, activate: activate)
            isStarting = false
            if let started {
                flowId = started.flowId
            } else {
                actionError = settingsConsumeError(store, fallback: String(localized: "Couldn't start the sign-in."))
            }
        }
    }

    private func useSubscription() {
        guard store.offlineReason == nil, !isSwitching else { return }
        switchError = nil
        isSwitching = true
        Task {
            let ok = await store.useSubscription(subscriptionId)
            isSwitching = false
            if !ok {
                switchError = settingsConsumeError(store, fallback: String(localized: "Couldn't switch to ChatGPT."))
            }
        }
    }

    private func retry() {
        flowId = nil
        actionError = nil
        start()
    }

    private func cancel(_ flow: SubscriptionLoginFlow) {
        guard !isCancelling else { return }
        isCancelling = true
        Task {
            let ok = await store.cancelSubscriptionLogin(flowId: flow.flowId)
            isCancelling = false
            if !ok {
                actionError = settingsConsumeError(store, fallback: String(localized: "Couldn't cancel the sign-in."))
            }
        }
    }

    private func submit(_ value: String, prompt: SubscriptionLoginPrompt, flow: SubscriptionLoginFlow) {
        guard store.offlineReason == nil, !value.isEmpty, !isAnswering else { return }
        promptError = nil
        isAnswering = true
        Task {
            let ok = await store.respondSubscriptionLogin(flowId: flow.flowId, promptId: prompt.promptId, value: value)
            isAnswering = false
            if ok {
                answer = ""
            } else {
                promptError = settingsConsumeError(store, fallback: String(localized: "Couldn't send your answer to the sign-in."))
            }
        }
    }
}

struct SubscriptionLoginSheet: View {
    @Bindable var store: K9Store
    let subscriptionId: String
    @Environment(\.dismiss) private var dismiss
    @State private var flowId: String?
    @State private var isCancelling = false

    private var flow: SubscriptionLoginFlow? {
        flowId.flatMap { store.setupCenter.login(id: $0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "person.crop.circle.badge.checkmark",
                title: String(localized: "Sign In with ChatGPT"),
                onClose: { dismiss() }
            ) {
                Text("Uses your ChatGPT Plus or Pro plan. No API key and no per-call charges.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            SubscriptionLoginPanel(
                store: store,
                subscriptionId: subscriptionId,
                activate: false,
                flowId: $flowId,
                isPrimarySurface: true,
                startsAutomatically: true,
                showsIntro: false
            )

            Divider()

            footer
        }
        .k9SheetFrame(.compact)
        .k9PreventInitialAutoFocus()
    }

    @ViewBuilder
    private var footer: some View {
        if let flow, flow.isSucceeded {
            K9SheetFooter(
                primaryTitle: String(localized: "Done"),
                primarySymbol: "checkmark",
                cancelTitle: nil,
                onPrimary: { dismiss() }
            )
        } else if let flow, flow.isRunning {
            K9SheetFooter(
                primaryTitle: nil,
                isCancelEnabled: !isCancelling,
                onCancel: { cancelAndDismiss(flow) }
            )
        } else {
            K9SheetFooter(
                primaryTitle: nil,
                cancelTitle: String(localized: "Close"),
                onCancel: { dismiss() }
            )
        }
    }

    private func cancelAndDismiss(_ flow: SubscriptionLoginFlow) {
        isCancelling = true
        Task {
            await store.cancelSubscriptionLogin(flowId: flow.flowId)
            store.clearError()
            isCancelling = false
            dismiss()
        }
    }
}
