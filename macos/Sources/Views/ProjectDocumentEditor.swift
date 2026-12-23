import Accessibility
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
        case changes
    }

    private struct LandedDraft: Equatable {
        let draft: ProjectDocumentDraft
        let reviewNotes: [String]
        var diskChanged: Bool
        var saved: Bool = false
    }

    @Bindable var store: K9Store
    let project: ProjectSummary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var document: ProjectDocumentPayload?
    @State private var text: String = ""
    @State private var mode: Mode = .edit
    @State private var loadGeneration: Int = 0
    @State private var isLoading: Bool = false
    @State private var isSaving: Bool = false
    @State private var errorText: String?
    @State private var showsConflict: Bool = false
    @State private var showsDiscardConfirmation: Bool = false
    @State private var showsDraftPanel: Bool = false
    @State private var isStartingDraft: Bool = false
    @State private var draftError: String?
    @State private var textBeforeDraft: String?
    @State private var draftText: String?
    @State private var landed: LandedDraft?
    @State private var landedJobId: String?
    @State private var showingOriginal: Bool = false
    @State private var didLoadOnce: Bool = false

    private var draftCenter: ProjectDraftCenter {
        store.projectDraftCenter
    }

    private var activeDraft: ProjectDocumentDraft? {
        store.projectDraft(for: project.id)
    }

    private var isDrafting: Bool {
        isStartingDraft || activeDraft?.isRunning == true
    }

    private var isDraftPanelVisible: Bool {
        showsDraftPanel || isDrafting
    }

    private var currentProject: ProjectSummary {
        store.settings?.projects?.first(where: { $0.id == project.id }) ?? project
    }

    private var readableRepos: [RepoSummary] {
        currentProject.repos.filter { $0.repoPathOk != false }
    }

    private var missingRepos: [RepoSummary] {
        currentProject.repos.filter { $0.repoPathOk == false }
    }

    private var draftNotes: Binding<String> {
        Binding(
            get: { draftCenter.notes(for: project.id) },
            set: { draftCenter.setNotes($0, for: project.id) }
        )
    }

    private var canStartDraft: Bool {
        store.connectionState.isConnected
            && document != nil
            && store.projectDraftProvider != nil
            && !readableRepos.isEmpty
            && !isDrafting
            && !ProjectDraftCenter.notesTooLong(draftCenter.notes(for: project.id))
    }

    private var draftModeLine: String {
        if draftText != nil, !showingOriginal {
            return String(localized: "The agent revises the current draft.")
        }
        if ProjectDraftCenter.isScaffoldOnly(text) {
            return String(localized: "The document is empty. The agent writes it from scratch.")
        }
        return String(localized: "The agent revises the current text, including unsaved edits.")
    }

    private var editorHeight: CGFloat {
        if isDraftPanelVisible {
            return isDrafting ? 300 : 210
        }
        return landed == nil ? 400 : 340
    }

    private var liveInlineChars: Int {
        Self.visibleText(text).utf16.count
    }

    private var isDirty: Bool {
        guard let document else { return false }
        return text != document.text
    }

    private var hasUnsavedChanges: Bool {
        guard let document else { return false }
        if text != document.text {
            return true
        }
        guard showingOriginal, let draftText else { return false }
        return draftText != document.text
    }

    private var exceedsLimit: Bool {
        guard let document else { return false }
        return text.utf16.count > document.maxChars
    }

    private var canSave: Bool {
        store.connectionState.isConnected && isDirty && !exceedsLimit && !isSaving && !isDrafting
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
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                    if !project.instructionsPath.isEmpty {
                        Text(verbatim: project.instructionsPath)
                            .font(.k9(.meta, weight: .medium, design: .monospaced))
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
                    if textBeforeDraft != nil {
                        Text("Changes")
                            .tag(Mode.changes)
                    }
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
                    title: String(localized: "Draft with Agent"),
                    symbolName: "sparkles",
                    isEnabled: store.connectionState.isConnected && document != nil && !isDrafting
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsDraftPanel.toggle()
                    }
                }
                .help(String(localized: "Draft the document with K9 Agent"))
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

            if isDraftPanelVisible {
                ProjectDocumentDraftPanel(
                    notes: draftNotes,
                    provider: store.projectDraftProvider,
                    missingProviderText: store.agentModelMissingText,
                    missingProviderHelp: store.agentModelMissingHelp,
                    readableRepos: readableRepos,
                    missingRepos: missingRepos,
                    modeLine: draftModeLine,
                    runningDraft: activeDraft?.isRunning == true ? activeDraft : nil,
                    isDrafting: isDrafting,
                    isStarting: isStartingDraft,
                    canStart: canStartDraft,
                    isStopped: activeDraft?.isStopped == true,
                    errorMessage: draftError,
                    onStart: startDraft,
                    onStop: stopDraft
                )
                .transition(.opacity)
            } else if let landed {
                ProjectDocumentDraftBanner(
                    draft: landed.draft,
                    reviewNotes: landed.reviewNotes,
                    diskChanged: landed.diskChanged,
                    isSaved: landed.saved && !hasUnsavedChanges,
                    showingOriginal: showingOriginal,
                    onToggleOriginal: toggleOriginal,
                    onDiscard: discardDraft
                )
                .transition(.opacity)
            }

            editorArea
                .frame(height: editorHeight)

            Text("HTML comments are left out of prompts, but an agent that opens or edits the document sees them. The document is added to every agent prompt of this project, and goes to the model provider used for triage (a short excerpt), the K9 Agent and agent memory. Edits apply to new runs.")
                .font(.k9(.meta))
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
                    .font(.k9(.caption, weight: .medium))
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
        .interactiveDismissDisabled(hasUnsavedChanges || isSaving)
        .onAppear {
            draftCenter.openEditorProjectId = project.id
            if draftCenter.openPanelRequest == project.id {
                draftCenter.openPanelRequest = nil
                showsDraftPanel = true
            }
            handleLostDraft()
        }
        .onDisappear {
            if draftCenter.openEditorProjectId == project.id {
                draftCenter.openEditorProjectId = nil
            }
            if let draft = activeDraft, draft.isFailed || draft.isStopped {
                store.dismissProjectDraft(projectId: project.id, jobId: draft.jobId)
            }
        }
        .onChange(of: activeDraft) {
            Task { await handleDraftUpdate() }
        }
        .onChange(of: draftCenter.lostProjectIds) {
            handleLostDraft()
        }
        .task {
            await load(discardingEdits: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !hasUnsavedChanges, !isSaving, store.connectionState.isConnected else { return }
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
                    .font(.k9(.caption, design: .monospaced))
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .disabled(document == nil || isDrafting)
            case .preview:
                ScrollView {
                    previewContent
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .changes:
                ProjectDocumentChangesView(
                    old: showingOriginal ? text : (textBeforeDraft ?? text),
                    new: showingOriginal ? (draftText ?? text) : text
                )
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
        if Self.visibleText(text).isEmpty {
            Text("Not written yet")
                .font(.k9(.caption))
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
            } else if isDirty ? liveInlineChars > document.inlineLimit : document.truncated {
                Text(String(localized: "Agents receive the first \(String(document.inlineLimit)) characters inline and the file path for the rest."))
                    .foregroundStyle(K9Hue.amber.textColor)
            } else {
                Text(String(localized: "Agents receive \(String(isDirty ? liveInlineChars : document.inlineChars)) of \(String(document.inlineLimit)) characters"))
                    .foregroundStyle(K9TextColor.secondary)
            }
        }
    }

    private func requestClose() {
        if hasUnsavedChanges {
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
        guard discardingEdits || !hasUnsavedChanges else {
            await handleDraftUpdate()
            return
        }
        errorText = nil
        document = loaded
        if discardingEdits {
            landed = nil
            draftText = nil
            textBeforeDraft = nil
            showingOriginal = false
            if mode == .changes {
                mode = .edit
            }
        }
        if text != loaded.text {
            text = loaded.text
        }
        if !didLoadOnce {
            didLoadOnce = true
            if Self.visibleText(loaded.text).isEmpty {
                showsDraftPanel = true
            }
        }
        await handleDraftUpdate()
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
                if let jobId = landedJobId {
                    draftCenter.clearNotes(for: project.id)
                    landed?.diskChanged = false
                    landed?.saved = true
                    store.dismissProjectDraft(projectId: project.id, jobId: jobId)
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

    private func startDraft() {
        guard canStartDraft else { return }
        draftError = nil
        isStartingDraft = true
        let outgoing = text
        let notes = draftCenter.notes(for: project.id)
        Task {
            let started = await store.startProjectDraft(projectId: project.id, notes: notes, currentText: outgoing)
            if let started {
                var attempts = 0
                while attempts < 50, store.projectDraft(for: project.id)?.jobId != started.jobId {
                    try? await Task.sleep(for: .milliseconds(100))
                    attempts += 1
                }
            } else {
                draftError = settingsConsumeError(store, fallback: String(localized: "Failed to start the draft"))
            }
            isStartingDraft = false
            if let started, activeDraft?.jobId == started.jobId {
                await handleDraftUpdate()
            }
        }
    }

    private func stopDraft() {
        Task { await store.stopProjectDraft(projectId: project.id) }
    }

    private func handleDraftUpdate() async {
        guard let draft = activeDraft else { return }
        if draft.isRunning {
            if draftError != nil {
                draftError = nil
            }
            if !showsDraftPanel {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    showsDraftPanel = true
                }
            }
        } else if draft.isFailed {
            let message = Self.failureMessage(draft)
            guard !isStartingDraft, draftError != message else { return }
            draftError = message
            showsDraftPanel = true
            AccessibilityNotification.Announcement(message).post()
        } else if draft.isReady {
            await land(draft)
        }
    }

    private func land(_ draft: ProjectDocumentDraft) async {
        guard document != nil,
              draft.jobId != landedJobId,
              !draftCenter.pendingDismissals.contains(draft.jobId) else { return }
        let previousJobId = landedJobId
        landedJobId = draft.jobId
        guard let result = await store.loadProjectDraftResult(projectId: project.id, jobId: draft.jobId),
              let fetched = result.text else {
            if landedJobId == draft.jobId {
                landedJobId = previousJobId
            }
            draftError = settingsConsumeError(store, fallback: String(localized: "Failed to load the draft"))
            showsDraftPanel = true
            return
        }
        guard landedJobId == draft.jobId else { return }
        if textBeforeDraft == nil || showingOriginal {
            textBeforeDraft = text
        }
        draftText = fetched
        text = fetched
        landed = LandedDraft(
            draft: result.draft,
            reviewNotes: result.reviewNotes ?? [],
            diskChanged: result.draft.baseRevision != document?.revision
        )
        showingOriginal = false
        showsDraftPanel = false
        draftError = nil
        mode = result.draft.mode == "revise" ? .changes : .preview
        AccessibilityNotification.Announcement(String(localized: "Draft ready for review")).post()
    }

    private func handleLostDraft() {
        guard draftCenter.lostProjectIds.contains(project.id) else { return }
        draftCenter.clearLost(project.id)
        draftError = String(localized: "The K9 server restarted before the draft finished. Start again.")
        showsDraftPanel = true
    }

    private func toggleOriginal() {
        if showingOriginal {
            textBeforeDraft = text
            text = draftText ?? text
            showingOriginal = false
        } else {
            draftText = text
            text = textBeforeDraft ?? text
            showingOriginal = true
        }
    }

    private func discardDraft() {
        if !showingOriginal, let original = textBeforeDraft {
            text = original
        }
        let jobId = landedJobId
        landed = nil
        draftText = nil
        textBeforeDraft = nil
        landedJobId = nil
        showingOriginal = false
        mode = .edit
        if let jobId {
            store.dismissProjectDraft(projectId: project.id, jobId: jobId)
        }
    }

    private static func failureMessage(_ draft: ProjectDocumentDraft) -> String {
        switch draft.errorCode {
        case "timeout":
            return String(localized: "The draft took longer than 10 minutes and was stopped.")
        case "budget":
            return String(localized: "The agent did not finish the document within its reading budget.")
        case "refused":
            return String(localized: "The model declined to draft this document.")
        case "empty":
            return String(localized: "The agent returned an empty draft.")
        case "not_a_document":
            return String(localized: "The agent did not return a document.")
        case "too_long":
            return String(localized: "The draft is too long to save.")
        default:
            return draft.error ?? String(localized: "Document draft failed")
        }
    }

    private static func visibleText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
