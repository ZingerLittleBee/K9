import SwiftUI

struct ProviderEditorContext: Identifiable {
    let id = UUID()
    let provider: SettingsProvider?
}

struct EngineEditorContext: Identifiable {
    let id = UUID()
    let engine: SettingsEngine?
}

struct ProjectEditorContext: Identifiable {
    let id = UUID()
    let project: ProjectSummary?
}

struct RepoEditorContext: Identifiable {
    let id = UUID()
    let project: ProjectSummary
    let repo: RepoSummary?
}

enum SettingsNameRule {
    static func isValid(_ name: String) -> Bool {
        name.range(of: "^[a-z0-9_-]{1,32}$", options: .regularExpression) != nil
    }

    static func isValidEnvName(_ name: String) -> Bool {
        name.range(of: "^[A-Z_][A-Z0-9_]*$", options: .regularExpression) != nil
    }

    static var formatMessage: String {
        String(localized: "Use 1–32 lowercase letters, digits, hyphens or underscores.")
    }
}

enum SettingsSlugRule {
    static func isValid(_ slug: String) -> Bool {
        slug.range(of: "^[a-z0-9][a-z0-9-]{0,31}$", options: .regularExpression) != nil
    }

    static var formatMessage: String {
        String(localized: "Use 1–32 lowercase letters, digits or hyphens, starting with a letter or digit.")
    }

    static func slug(from text: String) -> String {
        let dashed = text.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
        return String(dashed.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(32))
    }
}

@MainActor
private func settingsFormHelp(_ store: K9Store, canSubmit: Bool) -> String? {
    store.offlineReason
        ?? (canSubmit ? nil : String(localized: "Fill in the required fields and fix the marked ones."))
}

struct SettingsSheetField<Content: View>: View {
    enum Arrangement {
        case row
        case block
    }

    let title: String?
    var hint: String? = nil
    var error: String? = nil
    var arrangement: Arrangement = .row
    var labelsContent = true
    @ViewBuilder let content: () -> Content

    private static var labelWidth: CGFloat {
        K9TextScale.shared.scaled(120)
    }

    var body: some View {
        switch arrangement {
        case .row:
            K9LabeledRowLayout(labelWidth: Self.labelWidth, gap: K9Layout.labelGap, stackingRatio: 3) {
                label
                value
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .block:
            VStack(alignment: .leading, spacing: 6) {
                label
                value
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var label: some View {
        if let title {
            Text(title)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Color.clear
                .frame(height: 0)
                .accessibilityHidden(true)
        }
    }

    private var value: some View {
        VStack(alignment: .leading, spacing: 5) {
            if labelsContent, let title {
                content()
                    .accessibilityLabel(Text(title))
            } else {
                content()
            }
            if let error, !error.isEmpty {
                Text(error)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9Hue.red.textColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsSheetForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsSheetNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.k9(.caption))
            .lineSpacing(2)
            .foregroundStyle(K9TextColor.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsSheetEditor: View {
    @Binding var text: String
    let minHeight: CGFloat
    let maxHeight: CGFloat
    var isMonospaced = false

    @Environment(\.isEnabled) private var isEnabled

    private static let topInset: CGFloat = 6
    private static let sideInset: CGFloat = 3

    var body: some View {
        TextEditor(text: $text)
            .font(isMonospaced ? .k9(.caption, design: .monospaced) : .k9(.body))
            .scrollContentBackground(.hidden)
            .frame(minHeight: K9TextScale.shared.scaled(minHeight), maxHeight: K9TextScale.shared.scaled(maxHeight))
            .padding(.vertical, Self.topInset)
            .padding(.horizontal, Self.sideInset)
            .k9InputSurface()
            .opacity(isEnabled ? 1 : K9Layout.disabledOpacity)
            .alignmentGuide(.firstTextBaseline) { _ in
                Self.topInset + (isMonospaced ? K9TextStyle.caption : .body).pointSize
            }
    }
}

struct SettingsSheetFields<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    private var maxHeight: CGFloat {
        let screenHeight = NSScreen.main?.visibleFrame.height ?? 800
        return max(240, screenHeight - 40 - K9TextScale.shared.scaled(180))
    }

    var body: some View {
        ScrollView {
            SettingsSheetForm(content: content)
                .padding(4)
        }
        .scrollBounceBehavior(.basedOnSize)
        .k9ScrollEdgeFade(K9Surface.panelBackground(colorScheme), top: 20, bottom: 28)
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .padding(-4)
    }
}

struct SettingsSheetStaticValue: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.k9(.caption, design: .monospaced))
            .foregroundStyle(K9TextColor.primary)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .frame(minHeight: K9TextScale.shared.scaled(26))
            .help(text)
    }
}

struct SettingsSheetCloneField: View {
    let path: String
    let isChooseDisabled: Bool
    let onChoose: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if !path.isEmpty {
                SettingsSheetStaticValue(text: path)
            }
            Button(action: onChoose) {
                Text("Choose…")
                    .font(.k9(.caption, weight: .medium))
            }
            .buttonStyle(.k9Filled)
            .controlSize(.small)
            .fixedSize()
            .disabled(isChooseDisabled)
        }
    }
}

struct SettingsCommandLine: View {
    let command: String

    @State private var isCopied = false

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Text(verbatim: command)
                .font(.k9(.caption, design: .monospaced))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(command)
            K9MessageCopyButton(
                text: command,
                compact: true,
                helpText: String(localized: "Copy Command"),
                isCopied: $isCopied
            )
        }
        .padding(.leading, K9Layout.wellInset)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .k9WellSurface()
    }
}

struct ProviderEditorSheet: View {
    @Bindable var store: K9Store
    let provider: SettingsProvider?
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var type: String
    @State private var model: String
    @State private var apiKeyEnv: String
    @State private var baseURL: String
    @State private var budget: String
    @State private var inputPrice: String
    @State private var outputPrice: String
    @State private var cacheReadPrice: String
    @State private var cacheWritePrice: String
    @State private var auth: String
    @State private var apiKeyValue: String = ""
    @State private var savedName: String?
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var showsDeleteConfirmation: Bool = false

    private static let providerTypes = ["anthropic", "gemini", "openai"]
    private static let subscriptionType = "openai"

    private enum AmountInput {
        case empty
        case value(Double)
        case invalid

        var number: Double? {
            if case .value(let amount) = self { return amount }
            return nil
        }
    }

    init(store: K9Store, provider: SettingsProvider?) {
        self.store = store
        self.provider = provider
        let initialType = provider?.type ?? "anthropic"
        _name = State(initialValue: provider?.name ?? "")
        _type = State(initialValue: initialType)
        _model = State(initialValue: provider?.model ?? "")
        let initialKeyEnv = provider?.apiKeyEnv.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        _apiKeyEnv = State(initialValue: initialKeyEnv.isEmpty ? Self.defaultKeyEnv(for: initialType) : initialKeyEnv)
        _baseURL = State(initialValue: provider?.baseUrl ?? "")
        _budget = State(initialValue: Self.editableAmount(provider?.monthlyBudgetUsd))
        _inputPrice = State(initialValue: Self.editableAmount(provider?.inputUsdPerMtok))
        _outputPrice = State(initialValue: Self.editableAmount(provider?.outputUsdPerMtok))
        _cacheReadPrice = State(initialValue: Self.editableAmount(provider?.cacheReadUsdPerMtok))
        _cacheWritePrice = State(initialValue: Self.editableAmount(provider?.cacheWriteUsdPerMtok))
        _auth = State(initialValue: provider?.auth ?? ProviderAuth.apiKey)
    }

    private static func editableAmount(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return value.formatted(
            .number
                .grouping(.never)
                .precision(.fractionLength(0...10))
                .locale(Locale(identifier: "en_US_POSIX"))
        )
    }

    private static func amount(_ text: String) -> AmountInput {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("$") {
            trimmed = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmed.isEmpty else { return .empty }
        guard let value = Double(trimmed), value.isFinite else { return .invalid }
        return .value(value)
    }

    static func defaultKeyEnv(for type: String) -> String {
        switch type {
        case "gemini": return "GEMINI_API_KEY"
        case "openai": return "OPENAI_API_KEY"
        default: return "ANTHROPIC_API_KEY"
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedModel: String {
        model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedKeyEnv: String {
        apiKeyEnv.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedKeyValue: String {
        apiKeyValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSubscription: Bool {
        type == Self.subscriptionType && auth == ProviderAuth.subscription
    }

    private var subscriptionDefaultModel: String? {
        let model = store.settings?.subscriptions.first { $0.providerType == Self.subscriptionType }?.defaultModel
        return model?.isEmpty == false ? model : nil
    }

    private var modelPlaceholder: String {
        if isSubscription {
            return subscriptionDefaultModel ?? "gpt-6.1-sol"
        }
        return "claude-opus-5-5"
    }

    private var apiKeyValueHint: String {
        let envPath = SettingsPath.collapsed(store.settings?.envPath ?? "~/.k9/.env")
        return String(localized: "Paste a key to save it to \(envPath). Leave empty to keep the current value.")
    }

    private var isActive: Bool {
        guard let provider else { return false }
        return store.settings?.values.activeProvider == provider.name
    }

    private var originalName: String? {
        savedName ?? provider?.name
    }

    private var nameError: String? {
        guard !trimmedName.isEmpty else { return nil }
        guard SettingsNameRule.isValid(trimmedName) else { return SettingsNameRule.formatMessage }
        let others = (store.settings?.providers ?? []).filter { $0.name != originalName }
        if others.contains(where: { $0.name == trimmedName }) {
            return String(localized: "A provider named \(trimmedName) already exists.")
        }
        return nil
    }

    private var nameHint: String? {
        guard let provider, trimmedName != provider.name, !trimmedName.isEmpty else { return nil }
        return String(localized: "The active provider and fallback order are updated to the new name.")
    }

    private var keyEnvError: String? {
        guard !trimmedKeyEnv.isEmpty, !SettingsNameRule.isValidEnvName(trimmedKeyEnv) else { return nil }
        return String(localized: "Use uppercase letters, digits and underscores, and don't start with a digit.")
    }

    private var keyEnvHint: String {
        let envPath = SettingsPath.collapsed(store.settings?.envPath ?? "~/.k9/.env")
        if let provider, provider.auth == ProviderAuth.apiKey, !provider.apiKeyEnv.isEmpty, trimmedKeyEnv == provider.apiKeyEnv {
            return provider.keyConfigured
                ? String(localized: "\(provider.apiKeyEnv) is configured. K9 only checks whether it is set.")
                : String(localized: "\(provider.apiKeyEnv) isn't set. Add it to \(envPath) or the server's environment.")
        }
        return String(localized: "Add the key to \(envPath) or the server's environment. K9 only checks whether it is set.")
    }

    private var baseURLError: String? {
        guard !trimmedBaseURL.isEmpty,
              trimmedBaseURL.range(of: #"^https?://\S+$"#, options: [.regularExpression, .caseInsensitive]) == nil
        else { return nil }
        return String(localized: "Base URL must start with http:// or https://.")
    }

    private var budgetError: String? {
        switch Self.amount(budget) {
        case .empty:
            return nil
        case .value(let value) where value > 0:
            return nil
        default:
            return String(localized: "Enter a number greater than 0.")
        }
    }

    private func priceError(_ text: String) -> String? {
        switch Self.amount(text) {
        case .empty:
            return nil
        case .value(let value) where value >= 0:
            return nil
        default:
            return String(localized: "Enter a number of 0 or more.")
        }
    }

    private var hasPriceError: Bool {
        [inputPrice, outputPrice, cacheReadPrice, cacheWritePrice].contains { priceError($0) != nil }
    }

    private var deletionMessage: String {
        guard let provider, !provider.isSubscription, provider.keyConfigured else {
            return String(localized: "The provider is removed from config.toml and from the fallback order.")
        }
        let envPath = SettingsPath.collapsed(store.settings?.envPath ?? "~/.k9/.env")
        return String(localized: "The provider is removed from config.toml and from the fallback order. Its API key stays in \(envPath).")
    }

    private var savedPricing: ApiChannelPricing? {
        guard let provider, trimmedModel == provider.model, type == provider.type else { return nil }
        return store.settings?.apiUsage?.channel(named: provider.name)?.pricing
    }

    private var catalogRates: ApiPriceRates? {
        savedPricing?.catalog
    }

    private var priceHint: String {
        if let pricing = savedPricing, pricing.catalog == nil {
            return String(localized: "K9 has no built-in price for this model. Set Input and Output to estimate its cost.")
        }
        return String(localized: "Leave empty to use the built-in price list.")
    }

    private var billing: ProviderBilling {
        ProviderBilling(
            monthlyBudgetUsd: Self.amount(budget).number,
            inputUsdPerMtok: Self.amount(inputPrice).number,
            outputUsdPerMtok: Self.amount(outputPrice).number,
            cacheReadUsdPerMtok: Self.amount(cacheReadPrice).number,
            cacheWriteUsdPerMtok: Self.amount(cacheWritePrice).number
        )
    }

    private var canSave: Bool {
        guard store.connectionState.isConnected,
              !trimmedName.isEmpty,
              nameError == nil,
              !trimmedModel.isEmpty
        else { return false }
        if isSubscription {
            return true
        }
        return !trimmedKeyEnv.isEmpty
            && keyEnvError == nil
            && !trimmedKeyValue.contains(where: \.isNewline)
            && baseURLError == nil
            && budgetError == nil
            && !hasPriceError
    }

    var body: some View {
        VStack(alignment: .leading, spacing: K9Layout.sectionGap) {
            K9SheetHeader(
                title: provider.map { String(localized: "Edit \(K9HarnessMark.displayTitle(for: $0.name))") }
                    ?? String(localized: "Add API Provider"),
                onClose: { dismiss() }
            ) {
                Text("Saved to config.toml. Only the variable name is stored, never the key.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsSheetFields {
                SettingsSheetField(title: String(localized: "Name"), hint: nameHint, error: nameError) {
                    TextField("", text: $name, prompt: Text(verbatim: "claude").foregroundStyle(K9TextColor.tertiary))
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body, design: .monospaced))
                }

                SettingsSheetField(title: String(localized: "Type")) {
                    K9SegmentedPicker("", selection: $type) {
                        ForEach(Self.providerTypes, id: \.self) { option in
                            Text(verbatim: SettingsProvider.typeLabel(option))
                                .tag(option)
                        }
                    }
                }

                if type == Self.subscriptionType {
                    SettingsSheetField(title: String(localized: "Authentication")) {
                        K9SegmentedPicker("", selection: $auth) {
                            Text("API Key")
                                .tag(ProviderAuth.apiKey)
                            Text("ChatGPT Sign-In")
                                .tag(ProviderAuth.subscription)
                        }
                    }
                }

                SettingsSheetField(title: String(localized: "Model")) {
                    TextField("", text: $model, prompt: Text(verbatim: modelPlaceholder).foregroundStyle(K9TextColor.tertiary))
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body, design: .monospaced))
                }

                if isSubscription {
                    SettingsSheetNote(text: String(localized: "Uses your ChatGPT sign-in. Calls draw on your ChatGPT plan and are not billed per token."))
                } else {
                    SettingsSheetField(title: String(localized: "API Key Environment Variable"), hint: keyEnvHint, error: keyEnvError) {
                        TextField("", text: $apiKeyEnv, prompt: Text(verbatim: ProviderEditorSheet.defaultKeyEnv(for: type)).foregroundStyle(K9TextColor.tertiary))
                            .textFieldStyle(K9FieldStyle())
                            .font(.k9(.body, design: .monospaced))
                    }

                    SettingsSheetField(title: String(localized: "API Key"), hint: apiKeyValueHint) {
                        SecureField("", text: $apiKeyValue)
                            .textFieldStyle(K9FieldStyle())
                            .font(.k9(.body, design: .monospaced))
                    }

                    SettingsSheetField(
                        title: String(localized: "Base URL (Optional)"),
                        hint: String(localized: "Leave empty to use the provider's default endpoint."),
                        error: baseURLError
                    ) {
                        TextField("", text: $baseURL, prompt: Text(verbatim: "https://").foregroundStyle(K9TextColor.tertiary))
                            .textFieldStyle(K9FieldStyle())
                            .font(.k9(.body, design: .monospaced))
                    }

                    billingSection
                }
            }

            if let submitError {
                K9InlineError(message: submitError)
            }

            K9SheetFooter(
                primaryTitle: provider == nil ? String(localized: "Add Provider") : String(localized: "Save"),
                isSubmitting: isSubmitting,
                isPrimaryEnabled: canSave,
                primaryHelp: settingsFormHelp(store, canSubmit: canSave),
                deleteTitle: provider != nil && !isActive ? String(localized: "Delete Provider…") : nil,
                onDelete: provider != nil && !isActive ? { showsDeleteConfirmation = true } : nil,
                onCancel: { dismiss() },
                onPrimary: save
            )
        }
        .k9SheetFrame(.standard)
        .onChange(of: type) { oldValue, newValue in
            if trimmedKeyEnv.isEmpty || trimmedKeyEnv == Self.defaultKeyEnv(for: oldValue) {
                apiKeyEnv = Self.defaultKeyEnv(for: newValue)
            }
            if newValue != Self.subscriptionType {
                auth = ProviderAuth.apiKey
            }
        }
        .onChange(of: auth) { _, newValue in
            if newValue == ProviderAuth.subscription, trimmedModel.isEmpty, let subscriptionDefaultModel {
                model = subscriptionDefaultModel
            }
        }
        .confirmationDialog(
            String(localized: "Delete \(provider?.name ?? "")?"),
            isPresented: $showsDeleteConfirmation
        ) {
            Button(String(localized: "Delete"), role: .destructive) {
                delete()
            }
        } message: {
            Text(deletionMessage)
        }
    }

    private var billingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Billing")
                .font(.k9(.headline, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 12)

            SettingsSheetField(
                title: String(localized: "Monthly Budget (USD)"),
                hint: String(localized: "Optional. Once this month's spend reaches the budget, K9 skips this provider until next month."),
                error: budgetError
            ) {
                TextField("", text: $budget, prompt: Text("No limit").foregroundStyle(K9TextColor.tertiary))
                    .textFieldStyle(K9FieldStyle())
                    .font(.k9(.body, design: .monospaced))
            }

            SettingsSheetField(
                title: String(localized: "Prices (USD per Million Tokens)"),
                hint: priceHint,
                labelsContent: false
            ) {
                Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        priceField(String(localized: "Input"), text: $inputPrice, catalog: catalogRates?.input)
                        priceField(String(localized: "Output"), text: $outputPrice, catalog: catalogRates?.output)
                    }
                    GridRow {
                        priceField(String(localized: "Cache Read"), text: $cacheReadPrice, catalog: catalogRates?.cacheRead)
                        priceField(String(localized: "Cache Write"), text: $cacheWritePrice, catalog: catalogRates?.cacheWrite)
                    }
                }
            }
        }
    }

    private func priceField(_ title: String, text: Binding<String>, catalog: Double?) -> some View {
        SettingsSheetField(title: title, error: priceError(text.wrappedValue), arrangement: .block) {
            TextField("", text: text, prompt: Text(verbatim: catalog.map { Self.editableAmount($0) } ?? "—").foregroundStyle(K9TextColor.tertiary))
                .textFieldStyle(K9FieldStyle())
                .font(.k9(.body, design: .monospaced))
        }
    }

    private func save() {
        guard canSave, !isSubmitting else { return }
        submitError = nil
        isSubmitting = true
        let subscription = isSubscription
        let keyValue = trimmedKeyValue
        let name = trimmedName
        Task {
            let ok = await store.upsertProvider(
                originalName: originalName,
                name: name,
                type: type,
                model: trimmedModel,
                auth: subscription ? ProviderAuth.subscription : ProviderAuth.apiKey,
                apiKeyEnv: trimmedKeyEnv,
                baseURL: trimmedBaseURL,
                billing: billing
            )
            guard ok else {
                isSubmitting = false
                submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't save the provider."))
                return
            }
            savedName = name
            if !subscription, !keyValue.isEmpty {
                let saved = await store.saveSecret(name: trimmedKeyEnv, value: keyValue)
                guard saved else {
                    isSubmitting = false
                    submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't save the API key."))
                    return
                }
            }
            isSubmitting = false
            dismiss()
        }
    }

    private func delete() {
        guard let provider, !isSubmitting else { return }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.removeProvider(provider.name)
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't delete the provider."))
            }
        }
    }
}

struct EngineEditorSheet: View {
    @Bindable var store: K9Store
    let engine: SettingsEngine?
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var command: String
    @State private var argsText: String
    @State private var promptMode: String
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var showsDeleteConfirmation: Bool = false

    init(store: K9Store, engine: SettingsEngine?) {
        self.store = store
        self.engine = engine
        let args = engine?.args ?? []
        let usesLines = args.contains { $0.contains(where: \.isWhitespace) }
        _name = State(initialValue: engine?.name ?? "")
        _command = State(initialValue: engine?.command ?? "")
        _argsText = State(initialValue: usesLines ? args.joined(separator: "\n") + "\n" : args.joined(separator: " "))
        _promptMode = State(initialValue: engine?.promptMode ?? "flag_i")
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedCommand: String {
        command.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedArgs: [String] {
        if argsText.contains(where: \.isNewline) {
            return argsText
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        return argsText
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    private var isActive: Bool {
        guard let engine else { return false }
        return store.settings?.values.activeEngine == engine.name
    }

    private var nameError: String? {
        guard !trimmedName.isEmpty else { return nil }
        guard SettingsNameRule.isValid(trimmedName) else { return SettingsNameRule.formatMessage }
        let others = (store.settings?.engines ?? []).filter { $0.name != engine?.name }
        if others.contains(where: { $0.name == trimmedName }) {
            return String(localized: "An engine named \(trimmedName) already exists.")
        }
        return nil
    }

    private var nameHint: String? {
        guard let engine, trimmedName != engine.name, !trimmedName.isEmpty else { return nil }
        return String(localized: "The default engine, fallback order and verifier engine are updated to the new name.")
    }

    private var commandHint: String? {
        guard let engine, trimmedCommand == engine.command else { return nil }
        if engine.installed {
            return engine.commandPath.map { String(localized: "Found at \($0)") }
        }
        return String(localized: "\(engine.command) wasn't found on the server's PATH.")
    }

    private var promptModeHint: String {
        promptMode == "flag_i"
            ? String(localized: "The instruction is passed after -i.")
            : String(localized: "The instruction is passed as the last argument.")
    }

    private var preview: String {
        SettingsCommandPreview.line(
            command: trimmedCommand.isEmpty ? String(localized: "<command>") : trimmedCommand,
            args: parsedArgs,
            promptMode: promptMode,
            effort: store.settings?.values.engineEffort ?? ""
        )
    }

    private var canSave: Bool {
        store.connectionState.isConnected
            && !trimmedName.isEmpty
            && nameError == nil
            && !trimmedCommand.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: K9Layout.sectionGap) {
            K9SheetHeader(
                title: engine.map { String(localized: "Edit \(K9HarnessMark.displayTitle(for: $0.name))") }
                    ?? String(localized: "Add Engine"),
                onClose: { dismiss() }
            ) {
                Text("The command K9 runs in a Rex tab to write code.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsSheetForm {
                SettingsSheetField(title: String(localized: "Name"), hint: nameHint, error: nameError) {
                    TextField("", text: $name, prompt: Text(verbatim: "claude").foregroundStyle(K9TextColor.tertiary))
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body, design: .monospaced))
                }

                SettingsSheetField(title: String(localized: "Command"), hint: commandHint) {
                    TextField("", text: $command, prompt: Text(verbatim: "claude").foregroundStyle(K9TextColor.tertiary))
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body, design: .monospaced))
                }

                SettingsSheetField(
                    title: String(localized: "Arguments"),
                    hint: String(localized: "One per line, or separated by spaces.")
                ) {
                    SettingsSheetEditor(text: $argsText, minHeight: 56, maxHeight: 110, isMonospaced: true)
                }

                SettingsSheetField(title: String(localized: "Prompt Mode"), hint: promptModeHint) {
                    K9SegmentedPicker("", selection: $promptMode) {
                        Text("Flag (-i)")
                            .tag("flag_i")
                        Text("Positional")
                            .tag("positional")
                    }
                }

                SettingsSheetField(title: String(localized: "Preview"), labelsContent: false) {
                    Text(preview)
                        .font(.k9(.caption, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(K9Layout.wellInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .k9WellSurface()
                }
            }

            if let submitError {
                K9InlineError(message: submitError)
            }

            K9SheetFooter(
                primaryTitle: engine == nil ? String(localized: "Add Engine") : String(localized: "Save"),
                isSubmitting: isSubmitting,
                isPrimaryEnabled: canSave,
                primaryHelp: settingsFormHelp(store, canSubmit: canSave),
                deleteTitle: engine != nil && !isActive ? String(localized: "Delete Engine…") : nil,
                onDelete: engine != nil && !isActive ? { showsDeleteConfirmation = true } : nil,
                onCancel: { dismiss() },
                onPrimary: save
            )
        }
        .k9SheetFrame(.standard)
        .confirmationDialog(
            String(localized: "Delete \(engine?.name ?? "")?"),
            isPresented: $showsDeleteConfirmation
        ) {
            Button(String(localized: "Delete"), role: .destructive) {
                delete()
            }
        } message: {
            Text("The engine is removed from config.toml and from the fallback order. The program itself stays installed.")
        }
    }

    private func save() {
        guard canSave, !isSubmitting else { return }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.upsertEngine(
                originalName: engine?.name,
                name: trimmedName,
                command: trimmedCommand,
                args: parsedArgs,
                promptMode: promptMode
            )
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't save the engine."))
            }
        }
    }

    private func delete() {
        guard let engine, !isSubmitting else { return }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.removeEngine(engine.name)
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't delete the engine."))
            }
        }
    }
}

struct NewSimulatorSheet: View {
    @Bindable var store: K9Store
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var autoName: String
    @State private var deviceType: String
    @State private var runtime: String
    @State private var addToPool: Bool = true
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?

    init(store: K9Store) {
        self.store = store
        let settings = store.settings
        let types = settings?.simulatorDeviceTypes ?? []
        let runtimes = settings?.simulatorRuntimes ?? []
        let pooledModels = (settings?.simulators ?? []).filter { $0.inPool && $0.family == "iphone" }.map(\.model)
        let preferred = types.first { $0.family == "iphone" && pooledModels.contains($0.name) }
            ?? types.last { $0.family == "iphone" }
            ?? types.first
        let initialRuntime = preferred.flatMap { device in runtimes.first { $0.supports(device.identifier) } }
            ?? runtimes.first
        let initialDevice = preferred.flatMap { device in
            initialRuntime?.supports(device.identifier) == false ? nil : device
        } ?? initialRuntime.flatMap { Self.preferredDevice(in: types, for: $0) }
        let initialName = Self.suggestedName(repo: settings?.values.repo ?? "", device: initialDevice?.name ?? "")
        _deviceType = State(initialValue: initialDevice?.identifier ?? "")
        _runtime = State(initialValue: initialRuntime?.identifier ?? "")
        _name = State(initialValue: initialName)
        _autoName = State(initialValue: initialName)
    }

    static func suggestedName(repo: String, device: String) -> String {
        let short = repo.split(separator: "/").last.map(String.init) ?? ""
        let prefix = short.prefix(1).uppercased() + short.dropFirst()
        return [prefix, device].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func preferredDevice(in types: [SettingsDeviceType], for runtime: SettingsRuntime) -> SettingsDeviceType? {
        let supported = types.filter { runtime.supports($0.identifier) }
        return supported.last { $0.family == "iphone" } ?? supported.first
    }

    private var deviceTypes: [SettingsDeviceType] {
        store.settings?.simulatorDeviceTypes ?? []
    }

    private var runtimes: [SettingsRuntime] {
        store.settings?.simulatorRuntimes ?? []
    }

    private var compatibleRuntimes: [SettingsRuntime] {
        runtimes.filter { $0.supports(deviceType) }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var nameHint: String? {
        let exists = (store.settings?.simulators ?? []).contains { $0.name == trimmedName }
        guard exists, addToPool else { return nil }
        return String(localized: "A simulator with this name already exists, so the new one is added to the pool by UDID.")
    }

    private var unavailableMessage: String? {
        if runtimes.isEmpty {
            return String(localized: "No iOS runtimes are installed. Install one in Xcode › Settings › Components.")
        }
        if deviceTypes.isEmpty {
            return String(localized: "No iPhone or iPad device types were found.")
        }
        return nil
    }

    private var canCreate: Bool {
        store.connectionState.isConnected
            && unavailableMessage == nil
            && !trimmedName.isEmpty
            && !deviceType.isEmpty
            && compatibleRuntimes.contains { $0.identifier == runtime }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: K9Layout.sectionGap) {
            K9SheetHeader(
                title: String(localized: "Create Simulator"),
                onClose: { dismiss() }
            ) {
                Text("Creates an iOS simulator on this Mac.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let unavailableMessage {
                K9Callout(hue: .amber, symbolName: "exclamationmark.triangle.fill", message: unavailableMessage)
            }

            SettingsSheetForm {
                SettingsSheetField(title: String(localized: "Name"), hint: nameHint) {
                    TextField("", text: $name)
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body))
                }

                SettingsSheetField(title: String(localized: "Device Type")) {
                    K9MenuPicker(
                        String(localized: "Device Type"),
                        value: deviceTypes.first { $0.identifier == deviceType }?.name ?? "",
                        selection: $deviceType
                    ) {
                        deviceSection(family: "iphone", title: "iPhone")
                        deviceSection(family: "ipad", title: "iPad")
                    }
                    .disabled(deviceTypes.isEmpty)
                }

                SettingsSheetField(title: String(localized: "iOS Runtime")) {
                    K9MenuPicker(
                        String(localized: "iOS Runtime"),
                        value: compatibleRuntimes.first { $0.identifier == runtime }?.name ?? "",
                        selection: $runtime
                    ) {
                        ForEach(compatibleRuntimes) { item in
                            Text(item.name)
                                .tag(item.identifier)
                        }
                    }
                    .disabled(compatibleRuntimes.isEmpty)
                }

                SettingsSheetField(title: nil) {
                    K9CheckboxRow(title: String(localized: "Add to the simulator pool"), isOn: $addToPool, isDisabled: isSubmitting)
                }
            }

            if let submitError {
                K9InlineError(message: submitError)
            }

            K9SheetFooter(
                primaryTitle: String(localized: "Create Simulator"),
                isSubmitting: isSubmitting,
                isPrimaryEnabled: canCreate,
                primaryHelp: store.offlineReason ?? unavailableMessage ?? settingsFormHelp(store, canSubmit: canCreate),
                onCancel: { dismiss() },
                onPrimary: create
            )
        }
        .k9SheetFrame(.compact)
        .onChange(of: compatibleRuntimes) { _, compatible in
            if !compatible.contains(where: { $0.identifier == runtime }) {
                runtime = compatible.first?.identifier ?? ""
            }
        }
        .onChange(of: deviceType) { _, newValue in
            guard name == autoName else { return }
            let device = deviceTypes.first { $0.identifier == newValue }?.name ?? ""
            let suggestion = Self.suggestedName(repo: store.settings?.values.repo ?? "", device: device)
            name = suggestion
            autoName = suggestion
        }
    }

    @ViewBuilder
    private func deviceSection(family: String, title: String) -> some View {
        let items = deviceTypes.filter { $0.family == family }
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    Text(item.name)
                        .tag(item.identifier)
                }
            } header: {
                Text(verbatim: title)
            }
        }
    }

    private func create() {
        guard canCreate, !isSubmitting else { return }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.createSimulator(
                name: trimmedName,
                deviceType: deviceType,
                runtime: runtime,
                addToPool: addToPool
            )
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't create the simulator."))
            }
        }
    }
}

struct SettingsPolicyPicker: View {
    let title: String
    var hint: String? = nil
    let inheritTitle: String
    let options: [SettingsOption]
    @Binding var selection: String

    static var autonomyOptions: [SettingsOption] {
        AutonomyLevel.allCases.map { SettingsOption(value: $0.rawValue, title: $0.displayLabel) }
    }

    static func engineOptions(_ engines: [String]) -> [SettingsOption] {
        engines.map { SettingsOption(value: $0, title: K9HarnessMark.displayTitle(for: $0)) }
    }

    static var cloudTestOptions: [SettingsOption] {
        CloudTestSetting.allCases.map { SettingsOption(value: $0.rawValue, title: $0.displayLabel) }
    }

    var body: some View {
        SettingsSheetField(title: title, hint: hint) {
            K9MenuPicker(
                title,
                value: options.first { $0.value == selection }?.title ?? inheritTitle,
                selection: $selection
            ) {
                Text(inheritTitle).tag("")
                ForEach(options) { option in
                    Text(option.title).tag(option.value)
                }
            }
        }
    }
}

struct ProjectEditorSheet: View {
    @Bindable var store: K9Store
    let project: ProjectSummary?
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var projectId: String
    @State private var autoId: String = ""
    @State private var summary: String
    @State private var autonomyLevel: String
    @State private var autoShip: String
    @State private var engine: String
    @State private var cloudTest: String
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?

    init(store: K9Store, project: ProjectSummary?) {
        self.store = store
        self.project = project
        _name = State(initialValue: project?.name ?? "")
        _projectId = State(initialValue: project?.id ?? "")
        _summary = State(initialValue: project?.description ?? "")
        _autonomyLevel = State(initialValue: project?.autonomyLevel?.rawValue ?? "")
        _autoShip = State(initialValue: project?.autoShipAfterGates.map { String($0) } ?? "")
        _engine = State(initialValue: project?.engine ?? "")
        _cloudTest = State(initialValue: project?.cloudTest?.rawValue ?? "")
    }

    private var fields: [String: JSONValue] {
        var changed: [String: JSONValue] = [:]
        if project == nil || trimmedName != project?.name {
            changed["name"] = .string(trimmedName)
        }
        if project == nil || trimmedSummary != project?.description {
            changed["description"] = .string(trimmedSummary)
        }
        if autonomyLevel != project?.autonomyLevel?.rawValue ?? "" {
            changed["autonomy_level"] = .string(autonomyLevel)
        }
        if autoShip != project?.autoShipAfterGates.map({ String($0) }) ?? "" {
            changed["auto_ship_after_gates"] = autoShip.isEmpty ? .null : .bool(autoShip == "true")
        }
        if engine != project?.engine ?? "" {
            changed["engine"] = .string(engine)
        }
        if cloudTest != project?.cloudTest?.rawValue ?? "" {
            changed["cloud_test"] = cloudTest.isEmpty ? .null : .string(cloudTest)
        }
        return changed
    }

    private func switchLabel(_ isOn: Bool) -> String {
        isOn ? String(localized: "On") : String(localized: "Off")
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedId: String {
        projectId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedSummary: String {
        summary.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var idError: String? {
        guard project == nil, !trimmedId.isEmpty, !SettingsSlugRule.isValid(trimmedId) else { return nil }
        return SettingsSlugRule.formatMessage
    }

    private var canSave: Bool {
        store.connectionState.isConnected
            && !trimmedName.isEmpty
            && (project != nil || SettingsSlugRule.isValid(trimmedId))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: K9Layout.sectionGap) {
            K9SheetHeader(
                title: project.map { String(localized: "Edit \($0.name)") } ?? String(localized: "Add Project"),
                onClose: { dismiss() }
            ) {
                Text("Projects group the repositories K9 watches and share one document with their agents.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsSheetForm {
                SettingsSheetField(title: String(localized: "Name")) {
                    TextField("", text: $name)
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body))
                }

                if let project {
                    SettingsSheetField(title: String(localized: "Project ID"), labelsContent: false) {
                        SettingsSheetStaticValue(text: project.id)
                    }
                } else {
                    SettingsSheetField(title: String(localized: "Project ID"), error: idError) {
                        TextField("", text: $projectId)
                            .textFieldStyle(K9FieldStyle())
                            .font(.k9(.body, design: .monospaced))
                    }
                }

                SettingsSheetField(
                    title: String(localized: "Description"),
                    hint: String(localized: "Agents and triage read this line.")
                ) {
                    TextField("", text: $summary)
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body))
                }

                SettingsPolicyPicker(
                    title: String(localized: "Autonomy Level"),
                    inheritTitle: PolicySource.global.label(store.autonomyConfig.defaultLevel.displayLabel),
                    options: SettingsPolicyPicker.autonomyOptions,
                    selection: $autonomyLevel
                )
                SettingsPolicyPicker(
                    title: String(localized: "Engine"),
                    inheritTitle: PolicySource.global.label(K9HarnessMark.displayTitle(for: store.activeEngine)),
                    options: SettingsPolicyPicker.engineOptions(store.availableEngines),
                    selection: $engine
                )

                SettingsPolicyPicker(
                    title: String(localized: "Auto-Ship After Gates"),
                    hint: String(localized: "Applies to every repository of this project instead of the K9-wide settings."),
                    inheritTitle: PolicySource.global.label(switchLabel(store.autonomyConfig.autoShipAfterGates)),
                    options: [true, false].map { SettingsOption(value: String($0), title: switchLabel($0)) },
                    selection: $autoShip
                )

                SettingsPolicyPicker(
                    title: String(localized: "Cloud Tests"),
                    hint: String(localized: "Default runs tests in the cloud for iOS repositories and leaves them off for others."),
                    inheritTitle: String(localized: "Default"),
                    options: SettingsPolicyPicker.cloudTestOptions,
                    selection: $cloudTest
                )
            }

            if let submitError {
                K9InlineError(message: submitError)
            }

            K9SheetFooter(
                primaryTitle: project == nil ? String(localized: "Add Project") : String(localized: "Save"),
                isSubmitting: isSubmitting,
                isPrimaryEnabled: canSave,
                primaryHelp: settingsFormHelp(store, canSubmit: canSave),
                onCancel: { dismiss() },
                onPrimary: save
            )
        }
        .k9SheetFrame(.standard)
        .onChange(of: name) { _, newValue in
            guard project == nil, projectId == autoId else { return }
            let suggestion = SettingsSlugRule.slug(from: newValue)
            projectId = suggestion
            autoId = suggestion
        }
    }

    private func save() {
        guard canSave, !isSubmitting else { return }
        let outgoing = fields
        if project != nil, outgoing.isEmpty {
            dismiss()
            return
        }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.upsertProject(
                id: project?.id ?? trimmedId,
                create: project == nil,
                fields: outgoing
            )
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't save the project."))
            }
        }
    }
}

enum SettingsGitOriginHelper {
    static func inferGitHubSync(repoPath: String) -> Bool {
        guard let url = readOriginURL(repoPath: repoPath) else { return true }
        return isGitHubOriginURL(url)
    }

    static func isGitHubOriginURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return true }
        if let parsed = URL(string: trimmed), let host = parsed.host, !host.isEmpty {
            return host == "github.com" || host.hasSuffix(".github.com")
        }
        if let atIndex = trimmed.firstIndex(of: "@"), let colonIndex = trimmed.firstIndex(of: ":"), atIndex < colonIndex {
            let host = String(trimmed[trimmed.index(after: atIndex)..<colonIndex])
            return host == "github.com" || host.hasSuffix(".github.com")
        }
        return !trimmed.contains("gitlab")
    }

    static func inferGitHubSync(slug: String) -> Bool? {
        let trimmed = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let first = parts[0]
        if first.contains(".") {
            return first == "github.com" || first.hasSuffix(".github.com")
        }
        return true
    }

    private static func readOriginURL(repoPath: String) -> String? {
        let expanded = SettingsPath.expanded(repoPath)
        let dotGit = (expanded as NSString).appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDir) else { return nil }
        let configPath: String
        if isDir.boolValue {
            configPath = (dotGit as NSString).appendingPathComponent("config")
        } else if let content = try? String(contentsOfFile: dotGit, encoding: .utf8),
                  let line = content.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("gitdir:") }) {
            let rel = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved = rel.hasPrefix("/") ? rel : (expanded as NSString).appendingPathComponent(rel)
            configPath = (resolved as NSString).appendingPathComponent("config")
        } else {
            return nil
        }
        guard let content = try? String(contentsOfFile: configPath, encoding: .utf8) else { return nil }
        var inOrigin = false
        for rawLine in content.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inOrigin = line.lowercased() == "[remote \"origin\"]"
                continue
            }
            if inOrigin {
                let parts = line.split(separator: "=", maxSplits: 1)
                if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "url" {
                    return parts[1].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return nil
    }
}

struct RepoEditorSheet: View {
    private static let deviceDerivedPathToken = "{{DEVICE_DERIVED_PATH}}"
    private static let previewPortToken = "{{PORT}}"

    @Bindable var store: K9Store
    let project: ProjectSummary
    let repo: RepoSummary?
    @Environment(\.dismiss) private var dismiss

    @State private var repoPath: String
    @State private var pathError: String?
    @State private var key: String
    @State private var autoKey: String = ""
    @State private var slug: String
    @State private var platform: String
    @State private var githubSync: Bool
    @State private var didUserEditWorkflow: Bool = false
    @State private var role: String
    @State private var summary: String
    @State private var baseBranch: String
    @State private var worktreeRoot: String
    @State private var deviceInstallCommand: String
    @State private var previewCommand: String
    @State private var autonomyLevel: String
    @State private var engine: String
    @State private var cloudTest: String
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?

    init(store: K9Store, project: ProjectSummary, repo: RepoSummary?) {
        self.store = store
        self.project = project
        self.repo = repo
        _repoPath = State(initialValue: repo?.repoPath ?? "")
        _key = State(initialValue: repo?.key ?? "")
        _slug = State(initialValue: repo?.repo ?? "")
        _platform = State(initialValue: repo?.platform ?? "generic")
        _githubSync = State(initialValue: repo?.githubSync ?? true)
        _role = State(initialValue: repo?.role ?? "")
        _summary = State(initialValue: repo?.description ?? "")
        _baseBranch = State(initialValue: repo?.baseBranch ?? "")
        _worktreeRoot = State(initialValue: repo?.worktreeRoot ?? "")
        _deviceInstallCommand = State(initialValue: repo?.deviceInstallCommand ?? "")
        _previewCommand = State(initialValue: repo?.previewCommand ?? "")
        _autonomyLevel = State(initialValue: repo?.autonomyLevel?.rawValue ?? "")
        _engine = State(initialValue: repo?.engine ?? "")
        _cloudTest = State(initialValue: repo?.cloudTest?.rawValue ?? "")
    }

    private var inheritedAutonomyTitle: String {
        guard let level = project.autonomyLevel else {
            return PolicySource.global.label(store.autonomyConfig.defaultLevel.displayLabel)
        }
        return PolicySource.project.label(level.displayLabel)
    }

    private var inheritedEngineTitle: String {
        guard let engine = project.engine else {
            return PolicySource.global.label(K9HarnessMark.displayTitle(for: store.activeEngine))
        }
        return PolicySource.project.label(K9HarnessMark.displayTitle(for: engine))
    }

    private var inheritedCloudTestTitle: String {
        if let setting = project.cloudTest {
            return PolicySource.project.label(setting.displayLabel)
        }
        let effective: EffectiveCloudTest = platform == "ios" ? .cloud : .off
        return PolicySource.default.label(effective.displayLabel)
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedKey: String {
        trimmed(key)
    }

    private var keyError: String? {
        guard repo == nil, !trimmedKey.isEmpty, !SettingsSlugRule.isValid(trimmedKey) else { return nil }
        return SettingsSlugRule.formatMessage
    }

    private var platformHint: String {
        switch platform {
        case "ios":
            return String(localized: "Uses K9's iOS prompts: Simulator builds, UI checks and screenshots, with the build and test commands the repository documents.")
        case "web":
            return String(localized: "Uses K9's web prompts: each task gets its own port, a live preview inside K9, and browser checks with screenshots.")
        default:
            return String(localized: "Command-line builds and tests. No simulator.")
        }
    }

    private var worktreeHint: String? {
        guard repo == nil, !trimmedKey.isEmpty else { return nil }
        let home = store.settings?.k9Home ?? "~/.k9"
        let path = SettingsPath.collapsed("\(home)/worktrees/\(trimmedKey)")
        return String(localized: "Leave empty to use \(path).")
    }

    private var workflowHint: String {
        githubSync
            ? String(localized: "Polls GitHub pull requests and issues, and supports creating and merging PRs.")
            : String(localized: "Disables GitHub polling. Dispatch local tasks, branch reviews, and standalone evaluations, then merge locally.")
    }

    private var workflowBinding: Binding<Bool> {
        Binding(
            get: { githubSync },
            set: { newValue in
                githubSync = newValue
                didUserEditWorkflow = true
            }
        )
    }

    private var fields: [String: JSONValue] {
        let slugText = trimmed(slug)
        let roleText = trimmed(role)
        let summaryText = trimmed(summary)
        let baseText = trimmed(baseBranch)
        let worktreeText = trimmed(worktreeRoot)
        let installText = trimmed(deviceInstallCommand)
        let previewText = trimmed(previewCommand)
        guard let repo else {
            var created: [String: JSONValue] = [
                "repo_path": .string(repoPath),
                "repo": .string(slugText),
                "platform": .string(platform),
                "github_sync": .bool(githubSync),
                "role": .string(roleText),
                "description": .string(summaryText),
                "base_branch": .string(baseText),
                "worktree_root": .string(worktreeText)
            ]
            if platform == "ios" {
                created["device_install_command"] = .string(installText)
            }
            if platform == "web" {
                created["preview_command"] = .string(previewText)
            }
            if !autonomyLevel.isEmpty {
                created["autonomy_level"] = .string(autonomyLevel)
            }
            if !engine.isEmpty {
                created["engine"] = .string(engine)
            }
            if !cloudTest.isEmpty {
                created["cloud_test"] = .string(cloudTest)
            }
            return created
        }
        var changed: [String: JSONValue] = [:]
        if repoPath != repo.repoPath {
            changed["repo_path"] = .string(repoPath)
        }
        if !slugText.isEmpty, slugText != repo.repo {
            changed["repo"] = .string(slugText)
        }
        if platform != repo.platform {
            changed["platform"] = .string(platform)
        }
        if githubSync != repo.githubSync {
            changed["github_sync"] = .bool(githubSync)
        }
        if roleText != repo.role {
            changed["role"] = .string(roleText)
        }
        if summaryText != repo.description {
            changed["description"] = .string(summaryText)
        }
        if baseText != repo.baseBranch {
            changed["base_branch"] = .string(baseText)
        }
        if worktreeText != repo.worktreeRoot {
            changed["worktree_root"] = .string(worktreeText)
        }
        if platform == "ios", installText != repo.deviceInstallCommand {
            changed["device_install_command"] = .string(installText)
        }
        if platform == "web", previewText != repo.previewCommand {
            changed["preview_command"] = .string(previewText)
        }
        if autonomyLevel != repo.autonomyLevel?.rawValue ?? "" {
            changed["autonomy_level"] = .string(autonomyLevel)
        }
        if engine != repo.engine ?? "" {
            changed["engine"] = .string(engine)
        }
        if cloudTest != repo.cloudTest?.rawValue ?? "" {
            changed["cloud_test"] = cloudTest.isEmpty ? .null : .string(cloudTest)
        }
        return changed
    }

    private var canSave: Bool {
        guard store.connectionState.isConnected else { return false }
        if repo == nil {
            return !repoPath.isEmpty && SettingsSlugRule.isValid(trimmedKey)
        }
        return !trimmed(baseBranch).isEmpty && !trimmed(worktreeRoot).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: K9Layout.sectionGap) {
            K9SheetHeader(
                title: repo.map { String(localized: "Edit \($0.repo.isEmpty ? $0.key : $0.shortName)") } ?? String(localized: "Add Repository"),
                onClose: { dismiss() }
            ) {
                Text(verbatim: project.name)
                    .lineLimit(1)
            }

            SettingsSheetFields {
                SettingsSheetField(title: String(localized: "Local Clone"), error: pathError, labelsContent: false) {
                    SettingsSheetCloneField(path: repoPath, isChooseDisabled: isSubmitting, onChoose: chooseClone)
                }

                if let repo {
                    SettingsSheetField(title: String(localized: "Repository Key"), labelsContent: false) {
                        SettingsSheetStaticValue(text: repo.key)
                    }
                } else {
                    SettingsSheetField(title: String(localized: "Repository Key"), error: keyError) {
                        TextField("", text: $key)
                            .textFieldStyle(K9FieldStyle())
                            .font(.k9(.body, design: .monospaced))
                    }
                }
                SettingsSheetField(
                    title: githubSync ? String(localized: "GitHub Repository") : String(localized: "Remote Repository"),
                    hint: repo == nil ? String(localized: "Leave empty to use the clone's origin remote.") : nil
                ) {
                    TextField("", text: $slug)
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body, design: .monospaced))
                        .onChange(of: slug) { _, newValue in
                            guard repo == nil, !didUserEditWorkflow,
                                  let inferred = SettingsGitOriginHelper.inferGitHubSync(slug: newValue) else { return }
                            githubSync = inferred
                        }
                }

                SettingsSheetField(title: String(localized: "Workflow"), hint: workflowHint) {
                    K9SegmentedPicker("", selection: workflowBinding) {
                        Text("GitHub Sync")
                            .tag(true)
                        Text("Local Workflow")
                            .tag(false)
                    }
                    .disabled(isSubmitting)
                }

                SettingsSheetField(title: String(localized: "Platform"), hint: platformHint) {
                    K9SegmentedPicker("", selection: $platform) {
                        Text("Generic")
                            .tag("generic")
                        Text("Web")
                            .tag("web")
                        Text(verbatim: "iOS")
                            .tag("ios")
                    }
                }

                if platform == "ios" {
                    SettingsSheetField(
                        title: String(localized: "Device Install Command"),
                        hint: String(localized: "Runs in the task's worktree when you choose Install on iPhone. \(Self.deviceDerivedPathToken) is replaced with the device build directory. Leave empty to turn Install on iPhone off.")
                    ) {
                        TextField("", text: $deviceInstallCommand)
                            .textFieldStyle(K9FieldStyle())
                            .font(.k9(.body, design: .monospaced))
                    }
                }

                if platform == "web" {
                    SettingsSheetField(
                        title: String(localized: "Preview Command"),
                        hint: String(localized: "Starts the dev server in the task's worktree for the live preview. \(Self.previewPortToken) is replaced with the task's port, which is also set as PORT. Leave empty to let agents start the server themselves.")
                    ) {
                        TextField("", text: $previewCommand, prompt: Text(verbatim: "npm run dev -- --port {{PORT}}").foregroundStyle(K9TextColor.tertiary))
                            .textFieldStyle(K9FieldStyle())
                            .font(.k9(.body, design: .monospaced))
                    }
                }

                SettingsSheetField(title: String(localized: "Role")) {
                    TextField("", text: $role)
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body))
                }
                SettingsSheetField(
                    title: String(localized: "Description"),
                    hint: String(localized: "Agents see this in the project's repository table.")
                ) {
                    TextField("", text: $summary)
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body))
                }

                SettingsSheetField(
                    title: String(localized: "Base Branch"),
                    hint: repo == nil ? String(localized: "Leave empty to detect the default branch from origin.") : nil
                ) {
                    TextField("", text: $baseBranch)
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body, design: .monospaced))
                }
                SettingsSheetField(title: String(localized: "Worktree Directory"), hint: worktreeHint) {
                    TextField("", text: $worktreeRoot)
                        .textFieldStyle(K9FieldStyle())
                        .font(.k9(.body, design: .monospaced))
                }

                SettingsPolicyPicker(
                    title: String(localized: "Autonomy Level"),
                    hint: String(localized: "Applies to this repository instead of the project's or the K9-wide setting."),
                    inheritTitle: inheritedAutonomyTitle,
                    options: SettingsPolicyPicker.autonomyOptions,
                    selection: $autonomyLevel
                )
                SettingsPolicyPicker(
                    title: String(localized: "Engine"),
                    inheritTitle: inheritedEngineTitle,
                    options: SettingsPolicyPicker.engineOptions(store.availableEngines),
                    selection: $engine
                )
                SettingsPolicyPicker(
                    title: String(localized: "Cloud Tests"),
                    inheritTitle: inheritedCloudTestTitle,
                    options: SettingsPolicyPicker.cloudTestOptions,
                    selection: $cloudTest
                )

                Text(
                    repo == nil
                        ? (githubSync
                            ? String(localized: "K9 checks the clone and its origin when you save, then polls the repository right away. It handles pull requests and issues opened from then on. Add older ones yourself.")
                            : String(localized: "K9 checks the clone and its origin when you save without polling GitHub. Dispatch tasks locally with ⌘N or Workbench."))
                        : String(localized: "K9 checks the clone and its origin when you save.")
                )
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let submitError {
                K9InlineError(message: submitError)
            }

            K9SheetFooter(
                primaryTitle: repo == nil ? String(localized: "Add Repository") : String(localized: "Save"),
                isSubmitting: isSubmitting,
                isPrimaryEnabled: canSave,
                primaryHelp: settingsFormHelp(store, canSubmit: canSave),
                onCancel: { dismiss() },
                onPrimary: save
            )
        }
        .k9SheetFrame(.standard)
    }

    private func chooseClone() {
        guard let chosen = store.chooseDirectory(
            title: String(localized: "Choose Local Clone"),
            message: String(localized: "Choose the repository directory K9 uses to fetch code and create worktrees."),
            current: repoPath
        ) else { return }
        let gitPath = (SettingsPath.expanded(chosen) as NSString).appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitPath) else {
            pathError = String(localized: "\(chosen) isn't a Git repository.")
            return
        }
        pathError = nil
        repoPath = chosen
        if repo == nil, !didUserEditWorkflow {
            githubSync = SettingsGitOriginHelper.inferGitHubSync(repoPath: chosen)
        }
        if repo == nil, key == autoKey {
            let suggestion = SettingsSlugRule.slug(from: (chosen as NSString).lastPathComponent)
            key = suggestion
            autoKey = suggestion
        }
    }

    private func save() {
        guard canSave, !isSubmitting else { return }
        let outgoing = fields
        if repo != nil, outgoing.isEmpty {
            dismiss()
            return
        }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.upsertRepo(
                projectId: project.id,
                key: repo?.key ?? trimmedKey,
                create: repo == nil,
                fields: outgoing
            )
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't save the repository."))
            }
        }
    }
}
