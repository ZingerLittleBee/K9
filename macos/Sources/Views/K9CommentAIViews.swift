import AppKit
import SwiftUI

struct K9CommentEntryCard: View {
    @Bindable var store: K9Store
    let taskId: String
    let entry: TaskCommentEntry
    let isFocused: Bool
    var showsK9State: Bool = false
    var isOnPage: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var link: URL? {
        entry.url.flatMap(URL.init(string:))
    }

    private var hasBody: Bool {
        !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isOnPage ? K9Radius.card : K9Radius.block, style: .continuous)
        let restingFill = isOnPage ? K9Surface.cardFill(colorScheme) : K9Surface.subtleFill(colorScheme)
        VStack(alignment: .leading, spacing: 8) {
            header
            if hasBody {
                K9CommentBodyView(store: store, taskId: taskId, entry: entry)
            }
        }
        .padding(isOnPage ? K9Layout.cardInset : K9Layout.wellInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(isFocused ? K9Hue.blue.calloutFillColor : restingFill))
        .overlay(
            shape.strokeBorder(
                isFocused ? K9Hue.blue.borderColor : K9Surface.hairlineBorder(colorScheme),
                lineWidth: isFocused ? 1 : 0.5
            )
        )
        .contextMenu {
            if let link {
                Button(String(localized: "Open on GitHub")) {
                    NSWorkspace.shared.open(link)
                }
                Button(String(localized: "Copy Link")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.absoluteString, forType: .string)
                }
            }
        }
    }

    private var header: some View {
        K9AdaptiveRow(alignment: .center, horizontalSpacing: 6, verticalSpacing: 4) {
            K9FlowLayout(spacing: 6, lineSpacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    K9AvatarView(login: entry.author, size: 22)
                    Text(verbatim: entry.author)
                        .font(.k9(.caption, weight: .semibold))
                        .foregroundStyle(entry.mine ? K9TextColor.secondary : K9TextColor.primary)
                        .lineLimit(1)
                    if entry.mine {
                        K9MetaTag(text: String(localized: "You"))
                            .fixedSize()
                    }
                }
                HStack(alignment: .center, spacing: 6) {
                    entry.kindText
                        .font(.k9(.caption))
                        .foregroundStyle(entry.kindColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let source = entry.sourceLabel {
                        Text(source)
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Text(verbatim: "· \(K9Formatter.formatAge(entry.createdAtDate))")
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if entry.unread {
                    K9StatusBadge(text: String(localized: "New"), tone: .blue)
                        .fixedSize()
                }
            }
        } trailing: {
            if showsK9State, let state = entry.k9State {
                K9StatusBadge(
                    text: state.displayLabel,
                    tone: state.tone,
                    symbolName: state.symbolName,
                    style: .subtleDot
                )
                .fixedSize()
                .help(state.help(reason: entry.k9Reason))
            }
            if let link {
                K9RowHoverButton(
                    symbolName: "arrow.up.right.square",
                    help: String(localized: "Open on GitHub"),
                    iconSize: K9IconSize.compact
                ) {
                    NSWorkspace.shared.open(link)
                }
            }
        }
    }
}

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
            translationFooter(state: state, showsTranslation: translated != nil)
        }
    }

    @ViewBuilder
    private func translationFooter(state: K9CommentTranslationState?, showsTranslation: Bool) -> some View {
        switch state {
        case .translating:
            HStack(alignment: .center, spacing: 6) {
                K9Spinner()
                Text(String(localized: "Translating…"))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .accessibilityElement(children: .combine)
        case .translated:
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "translate")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .accessibilityHidden(true)
                Text(showsTranslation ? String(localized: "Translated by K9") : String(localized: "Original"))
                Text(verbatim: "·")
                    .accessibilityHidden(true)
                K9TextButton(
                    title: showsTranslation ? String(localized: "Show Original") : String(localized: "Show Translation"),
                    style: .meta
                ) {
                    store.toggleCommentOriginal(entry)
                }
            }
            .font(.k9(.meta))
            .foregroundStyle(K9TextColor.tertiary)
        case .failed(let message):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                K9InlineError(message: String(localized: "Couldn't translate this comment."))
                    .help(message)
                K9TextButton(title: String(localized: "Retry"), disabledReason: store.offlineReason) {
                    store.retryCommentTranslation(taskId: taskId, entry: entry)
                }
            }
        case .sameLanguage, nil:
            EmptyView()
        }
    }
}

struct K9CommentSummaryView: View {
    @Bindable var store: K9Store
    let task: TaskRecord
    var isOnPage: Bool = false

    var body: some View {
        if let state = store.commentSummaries[task.id], state.summary != nil || state.isLoading || state.error != nil {
            if isOnPage {
                content(state)
                    .padding(K9Layout.cardInset)
                    .k9CardSurface()
            } else {
                content(state)
                    .padding(K9Layout.wellInset)
                    .k9WellSurface()
            }
        }
    }

    private func content(_ state: K9CommentSummaryState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.k9Icon(isOnPage ? K9IconSize.standard : K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .accessibilityHidden(true)
                Text(String(localized: "Discussion Summary"))
                    .font(.k9(isOnPage ? .body : .meta, weight: .semibold))
                    .foregroundStyle(isOnPage ? K9TextColor.primary : K9TextColor.secondary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if state.isLoading, state.summary != nil {
                    K9Spinner()
                        .accessibilityLabel(String(localized: "Summarizing the discussion…"))
                }
                Spacer(minLength: 8)
                if let summary = state.summary {
                    Text(String(localized: "Summarized by K9 from \(summary.commentCount) comments"))
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
            }

            if let summary = state.summary {
                if !summary.summary.isEmpty {
                    Text(K9MarkdownBlock.inline(summary.summary))
                        .font(.k9(.body))
                        .foregroundStyle(K9TextColor.primary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !summary.points.isEmpty {
                    IssueBulletList(items: summary.points)
                }
            } else if state.isLoading {
                K9LoadingRow(message: String(localized: "Summarizing the discussion…"))
            }

            if let error = state.error {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    K9InlineError(
                        message: K9Failure.message(String(localized: "Couldn't summarize the discussion."), reason: error)
                    )
                    K9TextButton(title: String(localized: "Retry"), disabledReason: store.offlineReason) {
                        Task { await store.ensureCommentSummary(task: task, force: true) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func k9LoadsCommentSummary(store: K9Store, task: TaskRecord) -> some View {
        self.task(id: "\(task.id)|\(store.commentSummaryKey(task))|\(store.connectionState.isConnected)") {
            await store.ensureCommentSummary(task: task)
        }
    }
}
