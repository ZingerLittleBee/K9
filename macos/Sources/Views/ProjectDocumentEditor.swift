import AppKit
import SwiftUI

enum ProjectDocumentFile {
    @MainActor
    static func show(_ document: ProjectDocumentPayload, in store: K9Store, reveal: Bool) {
        guard document.exists else {
            store.errorMessage = String(localized: "Shared document not found")
            return
        }
        let path = SettingsPath.expanded(document.path)
        if reveal {
            store.revealPathInFinder(path)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        }
    }
}

struct ProjectDocumentEditor: View {
    private enum Mode: Hashable {
        case edit
        case preview
    }

    @Bindable var store: K9Store
    let project: ProjectSummary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var document: ProjectDocumentPayload?
    @State private var text: String = ""
    @State private var mode: Mode = .edit
    @State private var loadGeneration: Int = 0
    @State private var isLoading: Bool = false
    @State private var isSaving: Bool = false
    @State private var errorText: String?
    @State private var showsConflict: Bool = false
    @State private var showsDiscardConfirmation: Bool = false

    private var isDirty: Bool {
        guard let document else { return false }
        return text != document.text
    }

    private var exceedsLimit: Bool {
        guard let document else { return false }
        return text.utf16.count > document.maxChars
    }

    private var canSave: Bool {
        store.connectionState.isConnected && isDirty && !exceedsLimit && !isSaving
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "doc.text",
                color: K9Hue.blue.symbolColor,
                title: String(localized: "Shared Document"),
                onClose: requestClose
            ) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: project.name)
                        .font(K9Type.subhead)
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                    if !project.instructionsPath.isEmpty {
                        Text(verbatim: project.instructionsPath)
                            .font(K9Type.code)
                            .foregroundStyle(K9TextColor.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Picker("", selection: $mode) {
                    Text("Edit")
                        .tag(Mode.edit)
                    Text("Preview")
                        .tag(Mode.preview)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 8)
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
                SettingsActionButton(
                    title: String(localized: "Open in Editor"),
                    symbolName: "arrow.up.forward.square",
                    isEnabled: store.connectionState.isConnected
                ) {
                    showFile(reveal: false)
                }
                SettingsActionButton(
                    title: String(localized: "Reveal"),
                    symbolName: "folder",
                    isEnabled: store.connectionState.isConnected
                ) {
                    showFile(reveal: true)
                }
            }

            editorArea
                .frame(height: 400)

            Text("HTML comments are not sent. The document is added to every agent prompt of this project, and a short excerpt goes to the model provider used for triage. Edits apply to new runs.")
                .font(.system(size: 11))
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            if let errorText {
                HStack(alignment: .center, spacing: 8) {
                    SettingsSheetError(message: errorText)
                    Spacer(minLength: 8)
                    if document == nil {
                        SettingsActionButton(
                            title: String(localized: "Reload"),
                            symbolName: "arrow.clockwise",
                            isEnabled: !isLoading
                        ) {
                            Task { await load(discardingEdits: false) }
                        }
                    }
                }
            }

            Divider()

            HStack(alignment: .center, spacing: 8) {
                statusLine
                    .font(.system(size: 11.5, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Cancel", action: requestClose)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button {
                    save(overwrite: false)
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Save"),
                        symbolName: "checkmark",
                        iconSize: 11.5,
                        fontSize: 12,
                        weight: .semibold,
                        isLoading: isSaving
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!canSave)
                .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(20)
        .frame(width: 720)
        .interactiveDismissDisabled(isDirty || isSaving)
        .task {
            await load(discardingEdits: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !isDirty, !isSaving, store.connectionState.isConnected else { return }
            Task { await load(discardingEdits: false) }
        }
        .alert(String(localized: "The document changed on disk."), isPresented: $showsConflict) {
            Button(String(localized: "Reload")) {
                Task { await load(discardingEdits: true) }
            }
            Button(String(localized: "Overwrite"), role: .destructive) {
                save(overwrite: true)
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(
            String(localized: "Discard unsaved changes?"),
            isPresented: $showsDiscardConfirmation
        ) {
            Button(String(localized: "Discard Changes"), role: .destructive) {
                dismiss()
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
    }

    private var editorArea: some View {
        Group {
            switch mode {
            case .edit:
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .disabled(document == nil)
            case .preview:
                ScrollView {
                    previewContent
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(K9Surface.inputFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private var previewContent: some View {
        let visible = text
            .replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if visible.isEmpty {
            Text("Not written yet")
                .font(.system(size: 12))
                .foregroundStyle(K9TextColor.tertiary)
        } else {
            K9MarkdownBody(markdown: text)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if let document {
            if exceedsLimit {
                Text(String(localized: "The document can be at most \(String(document.maxChars)) characters."))
                    .foregroundStyle(K9Hue.red.textColor)
            } else if document.truncated {
                Text(String(localized: "Agents receive the first \(String(document.inlineLimit)) characters inline and the file path for the rest."))
                    .foregroundStyle(K9Hue.amber.textColor)
            } else {
                Text(String(localized: "Agents receive \(String(document.inlineChars)) of \(String(document.inlineLimit)) characters"))
                    .foregroundStyle(K9TextColor.secondary)
            }
        }
    }

    private func requestClose() {
        if isDirty {
            showsDiscardConfirmation = true
        } else {
            dismiss()
        }
    }

    private func load(discardingEdits: Bool) async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        let loaded = await store.loadProjectDocument(projectId: project.id)
        let failure = loaded == nil
            ? settingsConsumeError(store, fallback: String(localized: "Failed to load the shared document"))
            : nil
        guard generation == loadGeneration else { return }
        isLoading = false
        guard let loaded else {
            errorText = failure
            return
        }
        guard discardingEdits || !isDirty else { return }
        errorText = nil
        document = loaded
        if text != loaded.text {
            text = loaded.text
        }
    }

    private func save(overwrite: Bool) {
        guard let current = document, isDirty, !exceedsLimit, !isSaving else { return }
        loadGeneration += 1
        isLoading = false
        errorText = nil
        isSaving = true
        let outgoing = text
        let baseRevision = overwrite ? nil : current.revision
        Task {
            let saved = await store.saveProjectDocument(
                projectId: project.id,
                text: outgoing,
                baseRevision: baseRevision
            )
            isSaving = false
            if let saved {
                document = saved
                if text == outgoing, text != saved.text {
                    text = saved.text
                }
            } else {
                let message = settingsConsumeError(store, fallback: String(localized: "Failed to save the shared document"))
                if message.hasPrefix("The project document changed on disk") {
                    showsConflict = true
                } else {
                    errorText = message
                }
            }
        }
    }

    private func showFile(reveal: Bool) {
        Task {
            if document == nil {
                await load(discardingEdits: false)
            }
            guard let document else { return }
            ProjectDocumentFile.show(document, in: store, reveal: reveal)
        }
    }
}
