import SwiftUI

extension TaskRecord {
    var acceptsGitHubComments: Bool {
        hasGitHubItem && repoGitHubSync && status != .archived
    }
}

struct K9GitHubCommentComposer: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case notes
        case body
    }

    private var draft: K9GitHubCommentDraft {
        store.githubCommentDraft(for: task.id)
    }

    private var languageTitle: String {
        K9GitHubLanguage.title(for: draft.bodyLanguage ?? store.githubLanguageCode)
    }

    private var isConnected: Bool {
        store.connectionState.isConnected
    }

    private var isBusy: Bool {
        draft.isComposing || draft.isPosting
    }

    private var notesBinding: Binding<String> {
        Binding(
            get: { store.githubCommentDraft(for: task.id).notes },
            set: { newValue in
                store.updateGitHubCommentDraft(task.id) { $0.notes = newValue }
            }
        )
    }

    private var bodyBinding: Binding<String> {
        Binding(
            get: { store.githubCommentDraft(for: task.id).body ?? "" },
            set: { newValue in
                store.updateGitHubCommentDraft(task.id) { $0.body = newValue }
            }
        )
    }

    private var trimmedNotes: String {
        draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedBody: String {
        (draft.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if draft.body != nil {
                reviewStage
            } else {
                writingStage
            }
            if let error = draft.error {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.k9Icon(11))
                        .foregroundStyle(K9Hue.red.symbolColor)
                    Text(error)
                        .font(.k9(.caption))
                        .foregroundStyle(K9Hue.red.textColor)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: draft.body != nil) { _, hasBody in
            if hasBody {
                focusedField = .body
            }
        }
        .task {
            if store.settings == nil {
                await store.loadSettings()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "text.bubble")
                .font(.k9Icon(11, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
            Text(draft.body != nil ? String(localized: "Comment in \(languageTitle)") : String(localized: "Comment on GitHub"))
                .font(.k9(.caption, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(draft.body != nil ? String(localized: "Edit it before posting if you like") : String(localized: "Posted in \(languageTitle)"))
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
        }
    }

    private var writingStage: some View {
        VStack(alignment: .leading, spacing: 8) {
            K9GrowingTextEditor(
                text: notesBinding,
                placeholder: String(localized: "Write what you want to say, in any language. K9 translates it into \(languageTitle) for you to check before posting."),
                minHeight: 64,
                maxHeight: 200,
                isDisabled: isBusy || !isConnected
            )
            .focused($focusedField, equals: .notes)
            .accessibilityLabel(String(localized: "What you want to say"))

            HStack(alignment: .center, spacing: 8) {
                Spacer(minLength: 0)
                Button {
                    Task { await store.composeGitHubComment(taskId: task.id) }
                } label: {
                    K9ActionButtonLabel(
                        title: draft.isComposing ? String(localized: "Translating…") : String(localized: "Translate to \(languageTitle)"),
                        symbolName: "character.bubble",
                        iconSize: 10.5,
                        textStyle: .caption,
                        weight: .semibold,
                        isLoading: draft.isComposing
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
                .keyboardShortcut(focusedField == .notes ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .disabled(trimmedNotes.isEmpty || isBusy || !isConnected)
                .help(String(localized: "Translate (⌘Return)"))
            }
        }
    }

    private var reviewStage: some View {
        VStack(alignment: .leading, spacing: 8) {
            K9GrowingTextEditor(
                text: bodyBinding,
                placeholder: "",
                minHeight: 64,
                maxHeight: 260,
                isDisabled: isBusy || !isConnected
            )
            .focused($focusedField, equals: .body)
            .accessibilityLabel(String(localized: "Comment in \(languageTitle)"))

            if !trimmedNotes.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(localized: "Your notes"))
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                        .fixedSize()
                    Text(verbatim: trimmedNotes)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .help(trimmedNotes)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Button {
                    store.updateGitHubCommentDraft(task.id) { draft in
                        draft.body = nil
                        draft.bodyLanguage = nil
                        draft.error = nil
                    }
                    focusedField = .notes
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Edit Notes"),
                        symbolName: "pencil",
                        iconSize: 10.5,
                        textStyle: .caption
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(isBusy)

                Button {
                    Task { await store.composeGitHubComment(taskId: task.id) }
                } label: {
                    K9ActionButtonLabel(
                        title: draft.isComposing ? String(localized: "Translating…") : String(localized: "Translate Again"),
                        symbolName: "arrow.clockwise",
                        iconSize: 10.5,
                        textStyle: .caption,
                        isLoading: draft.isComposing
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(trimmedNotes.isEmpty || isBusy || !isConnected)

                Spacer(minLength: 0)

                Button {
                    Task { await store.postGitHubComment(task: task) }
                } label: {
                    K9ActionButtonLabel(
                        title: draft.isPosting ? String(localized: "Posting…") : String(localized: "Post to GitHub"),
                        symbolName: "paperplane.fill",
                        iconSize: 10.5,
                        textStyle: .caption,
                        weight: .semibold,
                        isLoading: draft.isPosting
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
                .keyboardShortcut(focusedField == .body ? KeyboardShortcut(.return, modifiers: .command) : nil)
                .disabled(trimmedBody.isEmpty || isBusy || !isConnected)
                .help(String(localized: "Posts publicly on GitHub as you (⌘Return). K9 can't undo it."))
            }
        }
    }
}

private struct K9GrowingTextEditor: View {
    @Binding var text: String
    let placeholder: String
    let minHeight: CGFloat
    let maxHeight: CGFloat
    var isDisabled = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var measuredHeight: CGFloat = 0

    var body: some View {
        TextEditor(text: $text)
            .font(.k9(.body))
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(height: min(max(measuredHeight, minHeight), maxHeight))
            .background(alignment: .topLeading) {
                Text(verbatim: text + " ")
                    .font(.k9(.body))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        measuredHeight = height
                    }
            }
            .overlay(alignment: .topLeading) {
                if text.isEmpty, !placeholder.isEmpty {
                    Text(placeholder)
                        .font(.k9(.body))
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
                    .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
            )
            .disabled(isDisabled)
            .opacity(isDisabled ? 0.7 : 1)
    }
}
