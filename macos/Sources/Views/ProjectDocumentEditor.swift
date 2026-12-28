import Accessibility
import AppKit
import SwiftUI

enum ProjectDocumentFile {
    @MainActor
    static func show(_ document: ProjectDocumentPayload, in store: K9Store, reveal: Bool) {
        guard document.exists else {
            store.errorMessage = String(localized: "Couldn't find the shared document.")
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
    private enum Mode: String {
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var document: ProjectDocumentPayload?
    @State private var text: String = ""
    @State private var mode: Mode = .edit
    @State private var loadGeneration: Int = 0
    @State private var isLoading: Bool = false
    @State private var isSaving: Bool = false
    @State private var loadError: String?
    @State private var saveError: String?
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

    private var draftBlockedReason: String? {
        if let offlineReason = store.offlineReason {
            return offlineReason
        }
        if store.projectDraftProvider == nil {
            return store.agentModelMissingHelp
        }
        if readableRepos.isEmpty {
            return String(localized: "None of this project's repositories has a local clone. Fix the local paths in Settings › Projects.")
        }
        if ProjectDraftCenter.notesTooLong(draftCenter.notes(for: project.id)) {
            return String(localized: "Notes can be at most 8,000 characters.")
        }
        return nil
    }

    private var canStartDraft: Bool {
        draftBlockedReason == nil && document != nil && !isDrafting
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
        store.offlineReason == nil && isDirty && !exceedsLimit && !isSaving && !isDrafting
    }

    private var saveBlockedReason: String? {
        if let offlineReason = store.offlineReason {
            return offlineReason
        }
        guard let document else { return nil }
        if isDrafting {
            return String(localized: "The agent is drafting.")
        }
        if exceedsLimit {
            return limitText(document)
        }
        return isDirty ? nil : String(localized: "There are no changes to save.")
    }

    private var draftPanelButtonHelp: String {
        if let offlineReason = store.offlineReason {
            return offlineReason
        }
        if isDrafting {
            return String(localized: "The agent is drafting.")
        }
        return isDraftPanelVisible ? "" : String(localized: "Draft the document with the K9 Agent.")
    }

    private var modeOptions: [K9SegmentOption] {
        var options = [
            K9SegmentOption(id: Mode.edit.rawValue, title: String(localized: "Edit")),
            K9SegmentOption(id: Mode.preview.rawValue, title: String(localized: "Preview"))
        ]
        if textBeforeDraft != nil {
            options.append(K9SegmentOption(id: Mode.changes.rawValue, title: String(localized: "Changes")))
        }
        return options
    }

    private func limitText(_ document: ProjectDocumentPayload) -> String {
        String(localized: "The document can be at most \(String(document.maxChars)) characters.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            K9SheetHeader(
                title: String(localized: "Shared Document"),
                onClose: requestClose
            ) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: project.name)
                        .lineLimit(1)
                    if !project.instructionsPath.isEmpty {
                        Text(verbatim: project.instructionsPath)
                            .font(.k9(.meta, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }

            K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
                K9SegmentedControl(options: modeOptions, selection: mode.rawValue) { id in
                    mode = Mode(rawValue: id) ?? .edit
                }
                .padding(.leading, -K9SegmentedControl.inset)
                if isLoading, document != nil {
                    K9Spinner()
                }
            } trailing: {
                SettingsActionButton(
                    title: isDraftPanelVisible
                        ? String(localized: "Hide Draft Panel")
                        : String(localized: "Draft with Agent"),
                    symbolName: "sparkles",
                    isEnabled: store.offlineReason == nil && document != nil && !isDrafting
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        showsDraftPanel.toggle()
                    }
                }
                .help(draftPanelButtonHelp)
                .accessibilityValue(isDraftPanelVisible ? String(localized: "Expanded") : String(localized: "Collapsed"))
                SettingsActionButton(
                    title: String(localized: "Open in Editor"),
                    symbolName: "arrow.up.forward.app",
                    isQuiet: true,
                    isEnabled: store.offlineReason == nil,
                    disabledReason: store.offlineReason
                ) {
                    showFile(reveal: false)
                }
                SettingsActionButton(
                    title: String(localized: "Reveal in Finder"),
                    symbolName: "folder",
                    isQuiet: true,
                    isEnabled: store.offlineReason == nil,
                    disabledReason: store.offlineReason
                ) {
                    showFile(reveal: true)
                }
                .padding(.trailing, -K9QuietButtonStyle.inset)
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
                    startBlockedReason: draftBlockedReason,
                    offlineReason: store.offlineReason,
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

            if document != nil, let loadError {
                loadErrorCallout(loadError)
            }

            editorArea
                .frame(height: editorHeight)

            Text("HTML comments are left out of prompts, but an agent that opens or edits the document sees them. The document is added to every agent prompt of this project, and goes to the model provider used for triage (a short excerpt), the K9 Agent and agent memory. Edits apply to new runs.")
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            if let saveError {
                K9InlineError(message: saveError)
            }

            K9SheetFooter(
                primaryTitle: String(localized: "Save"),
                isSubmitting: isSaving,
                isPrimaryEnabled: canSave,
                primaryHelp: saveBlockedReason,
                primaryShortcut: KeyboardShortcut("s"),
                onCancel: requestClose,
                onPrimary: { save(overwrite: false) },
                leading: {
                    statusLine
                        .font(.k9(.caption, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            )
        }
        .k9SheetFrame(.wide)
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
        .onChange(of: store.connectionState.isConnected) { _, isConnected in
            guard isConnected, document == nil else { return }
            Task { await load(discardingEdits: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !hasUnsavedChanges, !isSaving, store.connectionState.isConnected else { return }
            Task { await load(discardingEdits: false) }
        }
        .confirmationDialog(
            String(localized: "Overwrite the shared document?"),
            isPresented: $showsConflict
        ) {
            Button(String(localized: "Overwrite"), role: .destructive) {
                save(overwrite: true)
            }
            Button(String(localized: "Reload"), role: .destructive) {
                Task { await load(discardingEdits: true) }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("It changed on disk since you opened it. Overwriting loses those changes. Reloading loses your edits.")
        }
        .confirmationDialog(
            String(localized: "Discard unsaved changes?"),
            isPresented: $showsDiscardConfirmation
        ) {
            Button(String(localized: "Discard Changes"), role: .destructive) {
                dismiss()
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("Your edits are lost. The file on disk stays as it is.")
        }
    }

    private var editorArea: some View {
        Group {
            if document == nil {
                loadState
            } else {
                switch mode {
                case .edit:
                    textEditor
                case .preview:
                    preview
                        .k9ScrollEdgeFade(K9Surface.wellBackground(colorScheme))
                case .changes:
                    ProjectDocumentChangesView(
                        old: showingOriginal ? text : (textBeforeDraft ?? text),
                        new: showingOriginal ? (draftText ?? text) : text
                    )
                    .k9ScrollEdgeFade(K9Surface.wellBackground(colorScheme))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        .k9InputSurface(radius: K9Radius.block)
    }

    private var textEditor: some View {
        let color = K9Surface.wellBackground(colorScheme)
        let bottomHeight = K9TextScale.shared.scaled(28)
        return TextEditor(text: $text)
            .font(.k9(.caption, design: .monospaced))
            .contentMargins(.bottom, bottomHeight, for: .scrollContent)
            .padding(.horizontal, 6)
            .padding(.top, 10)
            .scrollContentBackground(.hidden)
            .disabled(isDrafting)
            .overlay(alignment: .bottom) {
                K9EdgeFade(color: color, side: .bottom, height: bottomHeight, solidFraction: 0)
            }
    }

    @ViewBuilder
    private var loadState: some View {
        if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "doc.text",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "The document loads once the K9 server is running.")
            )
        } else if store.offlineReason == nil, let loadError {
            loadErrorCallout(loadError)
                .padding(12)
        } else {
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func loadErrorCallout(_ message: String) -> some View {
        K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: message) {
            SettingsActionButton(
                title: String(localized: "Retry"),
                symbolName: "arrow.clockwise",
                isEnabled: store.offlineReason == nil && !isLoading,
                isLoading: isLoading,
                disabledReason: store.offlineReason
            ) {
                Task { await load(discardingEdits: false) }
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if Self.visibleText(text).isEmpty {
            K9EmptyState(
                symbolName: "doc.text",
                title: String(localized: "Nothing to Preview"),
                message: String(localized: "The text you write in Edit shows up here.")
            )
        } else {
            ScrollView {
                K9MarkdownBody(markdown: text)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if let document {
            if exceedsLimit {
                Text(limitText(document))
                    .foregroundStyle(K9Hue.red.textColor)
            } else if isDirty ? liveInlineChars > document.inlineLimit : document.truncated {
                Text(String(localized: "Agents receive the first \(String(document.inlineLimit)) characters inline and the file path for the rest."))
                    .foregroundStyle(K9TextColor.secondary)
            } else {
                Text(String(localized: "Agents receive \(String(isDirty ? liveInlineChars : document.inlineChars)) of \(String(document.inlineLimit)) characters."))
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
            ? settingsConsumeError(store, fallback: String(localized: "Couldn't load the shared document."))
            : nil
        guard generation == loadGeneration else { return }
        isLoading = false
        loadError = failure
        guard let loaded else { return }
        guard discardingEdits || !hasUnsavedChanges else {
            await handleDraftUpdate()
            return
        }
        saveError = nil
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
        saveError = nil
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
                loadError = nil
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
                let message = settingsConsumeError(store, fallback: String(localized: "Couldn't save the shared document."))
                if message.contains("The project document changed on disk") {
                    showsConflict = true
                } else {
                    saveError = message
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
                draftError = settingsConsumeError(store, fallback: String(localized: "Couldn't start the draft."))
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
            draftError = settingsConsumeError(store, fallback: String(localized: "Couldn't load the draft."))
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
            return draft.error ?? String(localized: "Couldn't draft the document.")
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
