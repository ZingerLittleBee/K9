import SwiftUI

struct ProviderEditorContext: Identifiable {
    let id = UUID()
    let provider: SettingsProvider?
}

struct EngineEditorContext: Identifiable {
    let id = UUID()
    let engine: SettingsEngine?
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

struct SettingsSheetField<Content: View>: View {
    let title: String
    var hint: String? = nil
    var error: String? = nil
    var labelsContent = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(K9Type.subhead)
            if labelsContent {
                content()
                    .accessibilityLabel(Text(title))
            } else {
                content()
            }
            if let error, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(K9Hue.red.textColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsSheetError: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            K9LineAlignedIcon(
                symbolName: "exclamationmark.triangle.fill",
                color: K9Hue.red.symbolColor,
                iconSize: 12,
                boxWidth: 15,
                lineHeight: 16
            )
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(K9Hue.red.textColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingsSheetFooter: View {
    let primaryTitle: String
    let primarySymbol: String
    let isSubmitting: Bool
    let isPrimaryEnabled: Bool
    var deleteTitle: String? = nil
    var onDelete: (() -> Void)? = nil
    let onCancel: () -> Void
    let onPrimary: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let deleteTitle, let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Text(deleteTitle)
                }
                .disabled(isSubmitting)
            }
            Spacer()
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)
            Button(action: onPrimary) {
                K9ActionButtonLabel(
                    title: primaryTitle,
                    symbolName: primarySymbol,
                    iconSize: 11.5,
                    fontSize: 12,
                    weight: .semibold,
                    isLoading: isSubmitting
                )
            }
            .buttonStyle(.borderedProminent)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(!isPrimaryEnabled || isSubmitting)
            .keyboardShortcut(.defaultAction)
        }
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
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var showsDeleteConfirmation: Bool = false

    private static let providerTypes = ["anthropic", "gemini", "openai"]

    init(store: K9Store, provider: SettingsProvider?) {
        self.store = store
        self.provider = provider
        let initialType = provider?.type ?? "anthropic"
        _name = State(initialValue: provider?.name ?? "")
        _type = State(initialValue: initialType)
        _model = State(initialValue: provider?.model ?? "")
        _apiKeyEnv = State(initialValue: provider?.apiKeyEnv ?? Self.defaultKeyEnv(for: initialType))
        _baseURL = State(initialValue: provider?.baseUrl ?? "")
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

    private var isActive: Bool {
        guard let provider else { return false }
        return store.settings?.values.activeProvider == provider.name
    }

    private var nameError: String? {
        guard !trimmedName.isEmpty else { return nil }
        guard SettingsNameRule.isValid(trimmedName) else { return SettingsNameRule.formatMessage }
        let others = (store.settings?.providers ?? []).filter { $0.name != provider?.name }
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
        if let provider, trimmedKeyEnv == provider.apiKeyEnv {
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

    private var canSave: Bool {
        store.connectionState.isConnected
            && !trimmedName.isEmpty
            && nameError == nil
            && !trimmedModel.isEmpty
            && !trimmedKeyEnv.isEmpty
            && keyEnvError == nil
            && baseURLError == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "cpu",
                color: K9Hue.blue.symbolColor,
                title: provider.map { String(localized: "Edit \(K9HarnessMark.displayTitle(for: $0.name))") }
                    ?? String(localized: "Add API Provider"),
                onClose: { dismiss() }
            ) {
                Text("Saved to config.toml. Only the variable name is stored, never the key.")
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsSheetField(title: String(localized: "Name"), hint: nameHint, error: nameError) {
                TextField("", text: $name, prompt: Text(verbatim: "claude"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
            }

            SettingsSheetField(title: String(localized: "Type")) {
                Picker("", selection: $type) {
                    ForEach(Self.providerTypes, id: \.self) { option in
                        Text(verbatim: option)
                            .tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            SettingsSheetField(title: String(localized: "Model")) {
                TextField("", text: $model, prompt: Text(verbatim: "claude-opus-5-5"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
            }

            SettingsSheetField(title: String(localized: "API Key Environment Variable"), hint: keyEnvHint, error: keyEnvError) {
                TextField("", text: $apiKeyEnv, prompt: Text(verbatim: ProviderEditorSheet.defaultKeyEnv(for: type)))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
            }

            SettingsSheetField(
                title: String(localized: "Base URL (Optional)"),
                hint: String(localized: "Leave empty to use the provider's default endpoint."),
                error: baseURLError
            ) {
                TextField("", text: $baseURL, prompt: Text(verbatim: "https://"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
            }

            if let submitError {
                SettingsSheetError(message: submitError)
            }

            Divider()

            SettingsSheetFooter(
                primaryTitle: provider == nil ? String(localized: "Add Provider") : String(localized: "Save"),
                primarySymbol: provider == nil ? "plus" : "checkmark",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: canSave,
                deleteTitle: provider != nil && !isActive ? String(localized: "Delete Provider") : nil,
                onDelete: provider != nil && !isActive ? { showsDeleteConfirmation = true } : nil,
                onCancel: { dismiss() },
                onPrimary: save
            )
        }
        .padding(20)
        .frame(width: 480)
        .onChange(of: type) { oldValue, newValue in
            if trimmedKeyEnv.isEmpty || trimmedKeyEnv == Self.defaultKeyEnv(for: oldValue) {
                apiKeyEnv = Self.defaultKeyEnv(for: newValue)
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
            Text("The provider is removed from config.toml and from the fallback order.")
        }
    }

    private func save() {
        guard canSave, !isSubmitting else { return }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.upsertProvider(
                originalName: provider?.name,
                name: trimmedName,
                type: type,
                model: trimmedModel,
                apiKeyEnv: trimmedKeyEnv,
                baseURL: trimmedBaseURL
            )
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = settingsConsumeError(store, fallback: String(localized: "Couldn't save the provider."))
            }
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
    @Environment(\.colorScheme) private var colorScheme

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
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "terminal",
                color: K9Hue.purple.symbolColor,
                title: engine.map { String(localized: "Edit \(K9HarnessMark.displayTitle(for: $0.name))") }
                    ?? String(localized: "Add Rex Engine"),
                onClose: { dismiss() }
            ) {
                Text("The command K9 runs in a Rex tab to write code.")
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsSheetField(title: String(localized: "Name"), hint: nameHint, error: nameError) {
                TextField("", text: $name, prompt: Text(verbatim: "claude"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
            }

            SettingsSheetField(title: String(localized: "Command"), hint: commandHint) {
                TextField("", text: $command, prompt: Text(verbatim: "claude"))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5, design: .monospaced))
            }

            SettingsSheetField(
                title: String(localized: "Arguments"),
                hint: String(localized: "One per line, or separated by spaces.")
            ) {
                TextEditor(text: $argsText)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 56, maxHeight: 110)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .background(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .fill(K9Surface.inputFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                    )
            }

            SettingsSheetField(title: String(localized: "Prompt Mode"), hint: promptModeHint) {
                Picker("", selection: $promptMode) {
                    Text("Flag (-i)")
                        .tag("flag_i")
                    Text("Positional")
                        .tag("positional")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            SettingsSheetField(title: String(localized: "Preview"), labelsContent: false) {
                Text(preview)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
            }

            if let submitError {
                SettingsSheetError(message: submitError)
            }

            Divider()

            SettingsSheetFooter(
                primaryTitle: engine == nil ? String(localized: "Add Engine") : String(localized: "Save"),
                primarySymbol: engine == nil ? "plus" : "checkmark",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: canSave,
                deleteTitle: engine != nil && !isActive ? String(localized: "Delete Engine") : nil,
                onDelete: engine != nil && !isActive ? { showsDeleteConfirmation = true } : nil,
                onCancel: { dismiss() },
                onPrimary: save
            )
        }
        .padding(20)
        .frame(width: 500)
        .confirmationDialog(
            String(localized: "Delete \(engine?.name ?? "")?"),
            isPresented: $showsDeleteConfirmation
        ) {
            Button(String(localized: "Delete"), role: .destructive) {
                delete()
            }
        } message: {
            Text("The engine is removed from config.toml and from the fallback order.")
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
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "iphone",
                color: K9Hue.blue.symbolColor,
                title: String(localized: "New Simulator"),
                onClose: { dismiss() }
            ) {
                Text("Creates an iOS simulator with simctl on this Mac.")
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let unavailableMessage {
                HStack(alignment: .top, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.amber.symbolColor,
                        iconSize: 12,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(unavailableMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            SettingsSheetField(title: String(localized: "Name"), hint: nameHint) {
                TextField(String(localized: "Simulator Name"), text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            SettingsSheetField(title: String(localized: "Device Type")) {
                Picker("", selection: $deviceType) {
                    deviceSection(family: "iphone", title: "iPhone")
                    deviceSection(family: "ipad", title: "iPad")
                }
                .labelsHidden()
                .frame(maxWidth: 280, alignment: .leading)
                .disabled(deviceTypes.isEmpty)
            }

            SettingsSheetField(title: String(localized: "iOS Runtime")) {
                Picker("", selection: $runtime) {
                    ForEach(compatibleRuntimes) { item in
                        Text(item.name)
                            .tag(item.identifier)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 280, alignment: .leading)
                .disabled(compatibleRuntimes.isEmpty)
            }

            HStack(alignment: .center, spacing: 8) {
                K9Checkbox(isOn: $addToPool, accessibilityTitle: String(localized: "Add to the simulator pool"))
                Text("Add to the simulator pool")
                    .font(.system(size: 12.5))
                    .onTapGesture {
                        addToPool.toggle()
                    }
            }

            if let submitError {
                SettingsSheetError(message: submitError)
            }

            Divider()

            SettingsSheetFooter(
                primaryTitle: isSubmitting ? String(localized: "Creating…") : String(localized: "Create"),
                primarySymbol: "plus",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: canCreate,
                onCancel: { dismiss() },
                onPrimary: create
            )
        }
        .padding(20)
        .frame(width: 460)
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
