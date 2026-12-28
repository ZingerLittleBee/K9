import SwiftUI

struct ProjectDocumentDraftPanel: View {
    @Binding var notes: String
    let provider: String?
    let missingProviderText: String
    let missingProviderHelp: String
    let readableRepos: [RepoSummary]
    let missingRepos: [RepoSummary]
    let modeLine: String
    let runningDraft: ProjectDocumentDraft?
    let isDrafting: Bool
    let isStarting: Bool
    let canStart: Bool
    let startBlockedReason: String?
    let offlineReason: String?
    let isStopped: Bool
    let errorMessage: String?
    let onStart: () -> Void
    let onStop: () -> Void

    @State private var isNotesFocused = false

    private var notesTooLong: Bool {
        ProjectDraftCenter.notesTooLong(notes)
    }

    private var providerTarget: String {
        provider ?? String(localized: "the configured model provider")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isDrafting, readableRepos.isEmpty {
                K9Callout(
                    hue: .amber,
                    symbolName: "exclamationmark.triangle.fill",
                    message: String(localized: "None of this project's repositories has a local clone. Fix the local paths in Settings › Projects.")
                )
            }
            VStack(alignment: .leading, spacing: 10) {
                header
                if isDrafting {
                    runningContent
                } else {
                    inputContent
                }
            }
            .padding(K9Layout.wellInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .k9WellSurface()
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            WorkbenchAgentGlyph(size: 14, isActive: isDrafting)
            Text(String(localized: "K9 Agent"))
                .font(.k9(.caption, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
            if let label = isDrafting ? (runningDraft?.provider ?? provider) : provider {
                K9MetaTag(text: label, symbolName: "cpu")
                    .help(String(localized: "Runs on the first ready Anthropic, Gemini or ChatGPT provider."))
            } else {
                K9StatusBadge(
                    text: missingProviderText,
                    tone: .amber,
                    symbolName: "exclamationmark.triangle.fill"
                )
                .help(missingProviderHelp)
            }
            Spacer(minLength: 0)
        }
    }

    private var inputContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSheetField(
                title: String(localized: "Notes for the Agent (Optional)"),
                error: notesTooLong ? String(localized: "Notes can be at most 8,000 characters.") : nil,
                labelsContent: false
            ) {
                notesEditor
            }
            repositories
            Text(modeLine)
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let errorMessage {
                K9InlineError(message: errorMessage)
            } else if isStopped {
                Text("Draft stopped.")
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            footer
        }
        .task {
            isNotesFocused = true
        }
    }

    private var notesEditor: some View {
        K9GrowingTextEditor(
            text: $notes,
            placeholder: String(localized: "What should the agent know? What the product does, who uses it, how the repositories work together, anything the code does not show"),
            accessibilityLabel: String(localized: "Notes for the Agent"),
            minHeight: 96,
            maxHeight: 160,
            isFocused: isNotesFocused,
            onFocusChange: { isNotesFocused = $0 }
        )
    }

    @ViewBuilder
    private var repositories: some View {
        if !readableRepos.isEmpty || !missingRepos.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !readableRepos.isEmpty {
                    repoRow(title: String(localized: "Will Read"), repos: readableRepos, isMissing: false)
                }
                if !missingRepos.isEmpty {
                    repoRow(
                        title: String(localized: "No local clone, described from your notes only"),
                        repos: missingRepos,
                        isMissing: true
                    )
                }
            }
        }
    }

    private func repoRow(title: String, repos: [RepoSummary], isMissing: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.k9(.meta, weight: isMissing ? .regular : .semibold))
                .foregroundStyle(isMissing ? K9Hue.amber.textColor : K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
                .layoutPriority(1)
            K9FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(repos) { repo in
                    K9MetaTag(
                        text: repo.repo.isEmpty ? repo.key : repo.shortName,
                        symbolName: isMissing ? "exclamationmark.triangle.fill" : "shippingbox",
                        monospaced: true,
                        hue: isMissing ? .amber : nil
                    )
                    .help(isMissing ? String(localized: "Couldn't find the local clone.") : repo.repo)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Your notes, the current text, and the source and config files the agent reads from these repositories are sent to \(providerTarget). Secret files such as .env and private keys are not read. Nothing is written until you save."))
                Text("A draft usually takes 2 to 5 minutes (at most 10) and reads a few dozen files, which uses a few hundred thousand tokens.")
            }
            .font(.k9(.meta))
            .foregroundStyle(K9TextColor.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onStart) {
                K9ActionButtonLabel(
                    title: String(localized: "Start Draft"),
                    symbolName: "sparkles",
                    isLoading: isStarting
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .keyboardShortcut(.return, modifiers: .command)
            .k9Disabled(startBlockedReason, when: !canStart, help: String(localized: "Start Draft (⌘⏎)"))
        }
    }

    private var runningContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                WorkbenchActivityRow(activity: runningDraft?.activity)
                Button(action: onStop) {
                    K9ActionButtonLabel(title: String(localized: "Stop"), symbolName: "stop.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .keyboardShortcut(".", modifiers: [.command])
                .k9Disabled(
                    offlineReason,
                    when: runningDraft?.isRunning != true,
                    help: "\(String(localized: "Stop K9 Agent")) (⌘.)"
                )
            }
            if let draft = runningDraft {
                Text(String(localized: "Step \(String(draft.steps)) of \(String(draft.maxSteps)) · \(String(draft.toolCalls)) reads"))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            Text("You can close this window. The draft keeps running, and K9 tells you when it is ready.")
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ProjectDocumentDraftBanner: View {
    let draft: ProjectDocumentDraft
    let reviewNotes: [String]
    let diskChanged: Bool
    let isSaved: Bool
    let showingOriginal: Bool
    let onToggleOriginal: () -> Void
    let onDiscard: () -> Void

    @State private var notesHeight: CGFloat = 0
    @State private var asksToDiscard = false

    private var warnings: [String] {
        var lines: [String] = []
        if draft.warnings.contains("truncated_output") {
            lines.append(String(localized: "The model hit its output limit. The end of the draft may be missing."))
        }
        if draft.warnings.contains("budget_reached") {
            lines.append(String(localized: "The agent ran out of reading budget. Some repositories may be covered thinly."))
        }
        if draft.warnings.contains("redacted_secrets") {
            lines.append(String(localized: "K9 replaced text that looked like a secret with [REDACTED]. Check those places before saving."))
        }
        if diskChanged {
            lines.append(String(localized: "The document changed on disk after the draft started. The draft does not include those changes, and saving replaces them."))
        }
        return lines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !warnings.isEmpty {
                K9Callout(
                    hue: .amber,
                    symbolName: "exclamationmark.triangle.fill",
                    message: warnings.joined(separator: "\n")
                )
            }
            draftWell
        }
        .confirmationDialog(
            String(localized: "Discard this draft?"),
            isPresented: $asksToDiscard
        ) {
            Button(String(localized: "Discard Draft"), role: .destructive, action: onDiscard)
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("The text the agent wrote and your edits to it are lost. The file on disk stays as it is.")
        }
    }

    private var draftWell: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                WorkbenchAgentGlyph(size: 14)
                Text(isSaved ? String(localized: "Draft from K9 Agent. Saved.") : String(localized: "Draft from K9 Agent. Review it, then save."))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(action: onToggleOriginal) {
                    K9ActionButtonLabel(
                        title: showingOriginal ? String(localized: "Back to Draft") : String(localized: "Show Original"),
                        symbolName: showingOriginal ? "sparkles" : "doc.plaintext"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                Button(role: isSaved ? nil : .destructive) {
                    if isSaved {
                        onDiscard()
                    } else {
                        asksToDiscard = true
                    }
                } label: {
                    K9ActionButtonLabel(
                        title: isSaved
                            ? String(localized: "Discard Draft")
                            : String(localized: "Discard Draft…"),
                        symbolName: "trash"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
            }
            if !reviewNotes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Check These")
                        .font(.k9(.meta, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ScrollView {
                        notesList
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { height in
                                notesHeight = height
                            }
                    }
                    .frame(height: min(notesHeight, 96))
                }
            }
            if let usage = draft.usage {
                Text(String(localized: "\(String(draft.steps)) steps · \(String(draft.toolCalls)) reads · \(usage.inputTokens.formatted()) input tokens (\(usage.cachedInputTokens.formatted()) cached) · \(usage.outputTokens.formatted()) output tokens"))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(K9Layout.wellInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .k9WellSurface()
    }

    private static func inlineMarkdown(_ note: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: note, options: options)) ?? AttributedString(note)
    }

    private var notesList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(reviewNotes.enumerated()), id: \.offset) { _, note in
                HStack(alignment: .top, spacing: 6) {
                    Text(verbatim: "•")
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .k9IconSlot(10)
                    Text(Self.inlineMarkdown(note))
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
