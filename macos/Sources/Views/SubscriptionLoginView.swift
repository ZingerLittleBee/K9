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
            return String(localized: "Signed in as \(account). Channel “\(channel)” is active.")
        case (nil, true):
            return String(localized: "Signed in. Channel “\(channel)” is active.")
        case (let account?, false):
            return String(localized: "Signed in as \(account). Channel “\(channel)” is ready.")
        case (nil, false):
            return String(localized: "Signed in. Channel “\(channel)” is ready.")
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
    var startsAutomatically: Bool = false
    var showsIntro: Bool = true

    @Environment(\.colorScheme) private var colorScheme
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
                return .failed(flow.error ?? String(localized: "The sign-in failed."))
            }
        }
        if let subscription, subscription.signedIn {
            return .signedIn(subscription.account)
        }
        return .idle
    }

    private var canStart: Bool {
        store.connectionState.isConnected && !isStarting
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
            K9HarnessBadge(name: SubscriptionLoginCopy.markName(for: subscriptionId, providerType: subscription?.providerType), size: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text("Use Your ChatGPT Plan")
                    .font(.system(size: 13, weight: .semibold))
                Text("Uses your ChatGPT Plus or Pro plan. No API key and no per-call charges.")
                    .font(.system(size: 12))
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
        Button(action: start) {
            K9ActionButtonLabel(
                title: String(localized: "Sign In with ChatGPT"),
                symbolName: "person.crop.circle",
                iconSize: 11.5,
                fontSize: 12,
                weight: .semibold,
                isLoading: isStarting
            )
        }
        .buttonStyle(.borderedProminent)
        .fixedSize()
        .disabled(!canStart)
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch phase {
        case .idle:
            if let problem = subscription?.problem {
                SettingsSheetError(message: problem)
            }
        case .signedIn(let account):
            signedInView(account)
        case .running(let flow):
            runningView(flow)
        case .succeeded(let flow):
            statusLine(symbolName: "checkmark.circle.fill", hue: .green, text: SubscriptionLoginCopy.successMessage(flow))
        case .failed(let message):
            HStack(alignment: .top, spacing: 10) {
                SettingsSheetError(message: message)
                Spacer(minLength: 8)
                SettingsActionButton(title: String(localized: "Try Again"), symbolName: "arrow.clockwise", isEnabled: canStart) {
                    retry()
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(K9Hue.red.baseColor.opacity(0.08))
            )
        }
    }

    private func signedInView(_ account: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                statusLine(
                    symbolName: "checkmark.circle.fill",
                    hue: .green,
                    text: account.map { String(localized: "Signed in as \($0)") } ?? String(localized: "Signed In")
                )
                if canSwitch {
                    Spacer(minLength: 8)
                    Button(action: useSubscription) {
                        K9ActionButtonLabel(
                            title: String(localized: "Use ChatGPT"),
                            symbolName: "checkmark.circle",
                            iconSize: 11.5,
                            fontSize: 12,
                            weight: .semibold,
                            isLoading: isSwitching
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
                    .disabled(!store.connectionState.isConnected || isSwitching)
                    .help(String(localized: "Make the ChatGPT channel active. The current channel moves to the fallback order."))
                }
            }
            if canSwitch, let switchError {
                SettingsSheetError(message: switchError)
            }
        }
    }

    private func statusLine(symbolName: String, hue: K9Hue, text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            K9LineAlignedIcon(symbolName: symbolName, color: hue.symbolColor, iconSize: 13, boxWidth: 16, lineHeight: 17)
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }

    private func runningView(_ flow: SubscriptionLoginFlow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.8)
                    .frame(width: 16, height: 16)
                Text("Finish signing in in your browser…")
                    .font(.system(size: 12.5, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let target = flow.authUrl ?? flow.deviceCode?.verificationUri, let url = K9SetupCenter.browserURL(target) {
                    SettingsActionButton(title: String(localized: "Open Browser Again"), symbolName: "safari") {
                        NSWorkspace.shared.open(url)
                    }
                }
                SettingsActionButton(title: String(localized: "Cancel"), isEnabled: !isCancelling) {
                    cancel(flow)
                }
            }
            if let progress = flow.progress, !progress.isEmpty {
                Text(verbatim: progress)
                    .font(.system(size: 11))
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
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
    }

    private func deviceCodeRow(_ device: SubscriptionLoginDeviceCode) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(verbatim: device.userCode)
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .textSelection(.enabled)
            K9MessageCopyButton(text: device.userCode, compact: true, isCopied: $copiedCode)
        }
    }

    @ViewBuilder
    private func promptView(_ prompt: SubscriptionLoginPrompt, flow: SubscriptionLoginFlow) -> some View {
        switch prompt.type {
        case "manual_code":
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsManualEntry.toggle()
                    }
                } label: {
                    HStack(alignment: .center, spacing: 4) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(showsManualEntry ? 90 : 0))
                        Text("Browser can't reach this Mac?")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showsManualEntry {
                    answerField(
                        title: String(localized: "Paste the final redirect URL"),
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
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                K9FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(prompt.options) { option in
                        SettingsActionButton(title: option.label, isEnabled: !isAnswering) {
                            submit(option.id, prompt: prompt, flow: flow)
                        }
                        .help(option.description ?? "")
                    }
                }
                if let promptError {
                    SettingsSheetError(message: promptError)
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

    private func answerField(
        title: String,
        placeholder: String?,
        isSecret: Bool,
        prompt: SubscriptionLoginPrompt,
        flow: SubscriptionLoginFlow
    ) -> some View {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty {
                Text(verbatim: title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .center, spacing: 8) {
                Group {
                    if isSecret {
                        SecureField("", text: $answer, prompt: placeholder.map { Text(verbatim: $0) })
                    } else {
                        TextField("", text: $answer, prompt: placeholder.map { Text(verbatim: $0) })
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .accessibilityLabel(Text(verbatim: title))
                .onSubmit {
                    if !trimmed.isEmpty {
                        submit(trimmed, prompt: prompt, flow: flow)
                    }
                }
                Button {
                    submit(trimmed, prompt: prompt, flow: flow)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Submit"), symbolName: "arrow.right", isLoading: isAnswering)
                }
                .fixedSize()
                .disabled(trimmed.isEmpty || isAnswering)
            }
            if let promptError {
                SettingsSheetError(message: promptError)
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
        guard store.connectionState.isConnected, !isSwitching else { return }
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
        guard !value.isEmpty, !isAnswering else { return }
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
                color: K9Hue.green.symbolColor,
                title: String(localized: "Sign in with ChatGPT"),
                onClose: { dismiss() }
            ) {
                Text("Uses your ChatGPT Plus or Pro plan. No API key and no per-call charges.")
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SubscriptionLoginPanel(
                store: store,
                subscriptionId: subscriptionId,
                activate: false,
                flowId: $flowId,
                startsAutomatically: true,
                showsIntro: false
            )

            Divider()

            HStack(alignment: .center, spacing: 8) {
                Spacer()
                if let flow, flow.isSucceeded {
                    Button(String(localized: "Done")) {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                } else if let flow, flow.isRunning {
                    Button(String(localized: "Cancel")) {
                        cancelAndDismiss(flow)
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isCancelling)
                } else {
                    Button(String(localized: "Close")) {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
        .k9PreventInitialAutoFocus()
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
