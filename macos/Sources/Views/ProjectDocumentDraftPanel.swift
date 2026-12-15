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
    let isStopped: Bool
    let errorMessage: String?
    let onStart: () -> Void
    let onStop: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isNotesFocused: Bool
    @State private var measuredNotesHeight: CGFloat = 0

    private var notesTooLong: Bool {
        ProjectDraftCenter.notesTooLong(notes)
    }

    private var notesHeight: CGFloat {
        min(max(measuredNotesHeight, 96), 160)
    }

    private var providerTarget: String {
        provider ?? String(localized: "the configured model channel")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if isDrafting {
                runningContent
            } else {
                inputContent
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Hue.purple.softFillColor.opacity(0.35))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Hue.purple.borderColor.opacity(0.5), lineWidth: 0.5)
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 6) {
            WorkbenchAgentGlyph(size: 14, isActive: isDrafting)
            Text(String(localized: "K9 Agent"))
                .font(.system(size: 12, weight: .semibold))
            if let label = isDrafting ? (runningDraft?.provider ?? provider) : provider {
                Image(systemName: "cpu")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(verbatim: label)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(String(localized: "Runs on the first ready Anthropic, Gemini or ChatGPT channel"))
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(K9Hue.amber.symbolColor)
                Text(missingProviderText)
                    .font(.system(size: 11))
                    .foregroundStyle(K9Hue.amber.textColor)
                    .lineLimit(1)
                    .help(missingProviderHelp)
            }
            Spacer(minLength: 0)
        }
    }

    private var inputContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Notes for the agent (optional)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                notesEditor
                if notesTooLong {
                    SettingsSheetError(message: String(localized: "Notes can be at most 8,000 characters."))
                }
            }
            repositories
            Text(modeLine)
                .font(.system(size: 11))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            footer
            if let errorMessage {
                SettingsSheetError(message: errorMessage)
            } else if isStopped {
                Text("Draft stopped.")
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .task {
            isNotesFocused = true
        }
    }

    private var notesEditor: some View {
        TextEditor(text: $notes)
            .font(.system(size: 12.5))
            .scrollContentBackground(.hidden)
            .focused($isNotesFocused)
            .padding(8)
            .accessibilityLabel(String(localized: "Notes for the agent"))
            .frame(height: notesHeight)
            .background(alignment: .topLeading) {
                Text(verbatim: notes + " ")
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        measuredNotesHeight = height
                    }
            }
            .overlay(alignment: .topLeading) {
                if notes.isEmpty {
                    Text("What should the agent know? What the product does, who uses it, how the repositories work together, anything the code does not show…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(K9TextColor.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(K9Surface.inputFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .strokeBorder(
                        isNotesFocused ? Color.accentColor.opacity(0.85) : K9Surface.strongBorder(colorScheme),
                        lineWidth: isNotesFocused ? 1 : 0.5
                    )
            )
    }

    private var repositories: some View {
        VStack(alignment: .leading, spacing: 6) {
            if readableRepos.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.amber.symbolColor,
                        iconSize: 11,
                        boxWidth: 14,
                        lineHeight: 15
                    )
                    Text("None of this project's repositories has a local clone. Fix the local paths in Settings › Projects.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(K9Hue.amber.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                repoRow(
                    title: String(localized: "Will read"),
                    titleColor: K9TextColor.tertiary,
                    repos: readableRepos,
                    isMissing: false
                )
            }
            if !missingRepos.isEmpty {
                repoRow(
                    title: String(localized: "No local clone, described from your notes only"),
                    titleColor: K9Hue.amber.textColor,
                    repos: missingRepos,
                    isMissing: true
                )
            }
        }
    }

    private func repoRow(title: String, titleColor: Color, repos: [RepoSummary], isMissing: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(titleColor)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
                .layoutPriority(1)
            K9FlowLayout(spacing: 5, lineSpacing: 5) {
                ForEach(repos) { repo in
                    K9MetaTag(
                        text: repo.key,
                        symbolName: isMissing ? "exclamationmark.triangle.fill" : "folder",
                        monospaced: true,
                        hue: isMissing ? .amber : nil
                    )
                    .help(isMissing ? String(localized: "Local clone not found") : repo.repo)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "Your notes, the current text, and the source and config files the agent reads from these repositories are sent to \(providerTarget). Secret files such as .env and private keys are not read. Nothing is written until you save."))
                Text("A draft usually takes 2 to 5 minutes (at most 10) and reads a few dozen files, which uses a few hundred thousand tokens.")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(K9TextColor.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onStart) {
                K9ActionButtonLabel(
                    title: String(localized: "Start Draft"),
                    symbolName: "sparkles",
                    iconSize: 11,
                    fontSize: 12,
                    weight: .semibold,
                    isLoading: isStarting
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .fixedSize()
            .disabled(!canStart)
            .keyboardShortcut(.return, modifiers: .command)
            .help(String(localized: "Start drafting (⌘↩)"))
        }
    }

    private var runningContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                WorkbenchActivityRow(activity: runningDraft?.activity)
                Button(action: onStop) {
                    K9ActionButtonLabel(
                        title: String(localized: "Stop"),
                        symbolName: "stop.fill",
                        iconSize: 10,
                        fontSize: 11.5
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(runningDraft?.isRunning != true)
                .keyboardShortcut(".", modifiers: [.command])
                .help(String(localized: "Stop the agent (⌘.)"))
            }
            if let draft = runningDraft {
                Text(String(localized: "Step \(String(draft.steps)) of \(String(draft.maxSteps)) · \(String(draft.toolCalls)) reads"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            Text("You can close this window. The draft keeps running, and K9 tells you when it is ready.")
                .font(.system(size: 10.5))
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
            HStack(alignment: .center, spacing: 8) {
                WorkbenchAgentGlyph(size: 14)
                Text(isSaved ? String(localized: "Draft from K9 Agent. Saved.") : String(localized: "Draft from K9 Agent. Review it, then save."))
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(action: onToggleOriginal) {
                    K9ActionButtonLabel(
                        title: showingOriginal ? String(localized: "Back to Draft") : String(localized: "Show Original"),
                        symbolName: showingOriginal ? "sparkles" : "doc.plaintext",
                        iconSize: 10.5,
                        fontSize: 11.5
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                Button(action: onDiscard) {
                    K9ActionButtonLabel(
                        title: String(localized: "Discard Draft"),
                        symbolName: "arrow.uturn.backward",
                        iconSize: 10.5,
                        fontSize: 11.5
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
            }
            if !reviewNotes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Check these")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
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
            ForEach(warnings, id: \.self) { warning in
                HStack(alignment: .top, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.amber.symbolColor,
                        iconSize: 11,
                        boxWidth: 14,
                        lineHeight: 15
                    )
                    Text(warning)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(K9Hue.amber.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let usage = draft.usage {
                Text(String(localized: "\(String(draft.steps)) steps · \(String(draft.toolCalls)) reads · \(usage.inputTokens.formatted()) input tokens (\(usage.cachedInputTokens.formatted()) cached) · \(usage.outputTokens.formatted()) output tokens"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(K9TextColor.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Hue.purple.softFillColor.opacity(0.35))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Hue.purple.borderColor.opacity(0.5), lineWidth: 0.5)
        )
    }

    private static func inlineMarkdown(_ note: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: note, options: options)) ?? AttributedString(note)
    }

    private var notesList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(reviewNotes.enumerated()), id: \.offset) { _, note in
                HStack(alignment: .top, spacing: 7) {
                    Circle()
                        .fill(K9Hue.amber.symbolColor)
                        .frame(width: 5, height: 5)
                        .frame(width: 10, height: 15, alignment: .center)
                    Text(Self.inlineMarkdown(note))
                        .font(.system(size: 11.5))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
