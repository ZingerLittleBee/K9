import SwiftUI

struct K9CommentBodyView: View {
    @Bindable var store: K9Store
    let taskId: String
    let entry: TaskCommentEntry

    var body: some View {
        let state = store.translationState(for: entry)
        let translated = store.translatedText(for: entry)
        VStack(alignment: .leading, spacing: 6) {
            K9MarkdownBody(markdown: translated ?? entry.body)
                .equatable()
                .opacity(entry.mine ? 0.72 : 1)
            translationFooter(state: state, showsTranslation: translated != nil)
        }
    }

    @ViewBuilder
    private func translationFooter(state: K9CommentTranslationState?, showsTranslation: Bool) -> some View {
        switch state {
        case .translating:
            HStack(alignment: .center, spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text(String(localized: "Translating…"))
            }
            .font(.k9(.meta))
            .foregroundStyle(K9TextColor.tertiary)
        case .translated:
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: "translate")
                    .font(.k9Icon(10, weight: .medium))
                Text(showsTranslation ? String(localized: "Translated by K9") : String(localized: "Original"))
                Text(verbatim: "·")
                Button(showsTranslation ? String(localized: "Show Original") : String(localized: "Show Translation")) {
                    store.toggleCommentOriginal(entry)
                }
                .buttonStyle(.plain)
                .foregroundStyle(K9Hue.blue.textColor)
            }
            .font(.k9(.meta))
            .foregroundStyle(K9TextColor.tertiary)
        case .failed(let message):
            HStack(alignment: .center, spacing: 5) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.k9Icon(10, weight: .medium))
                Text(String(localized: "Couldn't translate"))
                    .help(message)
                Text(verbatim: "·")
                Button(String(localized: "Retry")) {
                    store.retryCommentTranslation(taskId: taskId, entry: entry)
                }
                .buttonStyle(.plain)
                .foregroundStyle(K9Hue.blue.textColor)
            }
            .font(.k9(.meta))
            .foregroundStyle(K9TextColor.tertiary)
        case .sameLanguage, nil:
            EmptyView()
        }
    }
}

struct K9CommentSummaryView: View {
    @Bindable var store: K9Store
    let task: TaskRecord

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let state = store.commentSummaries[task.id], state.summary != nil || state.isLoading || state.error != nil {
            card(state)
        }
    }

    private func card(_ state: K9CommentSummaryState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.k9Icon(11, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                Text(String(localized: "Discussion Summary"))
                    .font(.k9(.caption, weight: .semibold))
                if state.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                }
                Spacer(minLength: 8)
                if let summary = state.summary {
                    Text(
                        summary.commentCount == 1
                            ? String(localized: "Summarized by K9 from 1 comment")
                            : String(localized: "Summarized by K9 from \(String(summary.commentCount)) comments")
                    )
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                }
            }

            if let summary = state.summary {
                if !summary.summary.isEmpty {
                    Text(K9MarkdownBlock.inline(summary.summary))
                        .font(.k9(.body))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !summary.points.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(summary.points.enumerated()), id: \.offset) { _, point in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text(verbatim: "•")
                                    .foregroundStyle(K9TextColor.tertiary)
                                Text(K9MarkdownBlock.inline(point))
                                    .lineSpacing(2)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .font(.k9(.caption))
                        }
                    }
                }
            } else if state.isLoading {
                Text(String(localized: "Summarizing the discussion…"))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
            }

            if let error = state.error {
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.k9Icon(10, weight: .medium))
                    Text(String(localized: "Couldn't summarize the discussion"))
                        .help(error)
                    Text(verbatim: "·")
                    Button(String(localized: "Retry")) {
                        Task { await store.ensureCommentSummary(task: task, force: true) }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(K9Hue.blue.textColor)
                }
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }
}

extension View {
    func k9LoadsCommentSummary(store: K9Store, task: TaskRecord) -> some View {
        self.task(id: "\(task.id)|\(K9Store.commentSummaryKey(task))|\(store.connectionState.isConnected)") {
            await store.ensureCommentSummary(task: task)
        }
    }
}
