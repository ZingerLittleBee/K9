import Foundation
import NaturalLanguage

enum K9CommentLanguage {
    static var target: String {
        K9InterfaceLanguage.runningLocalization
    }

    static func needsTranslation(_ markdown: String, to target: String) -> Bool {
        let text = prose(markdown)
        guard text.count >= 2 else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return false }
        return baseCode(language.rawValue) != baseCode(target)
    }

    private static func baseCode(_ code: String) -> String {
        String(code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
    }

    private static func prose(_ markdown: String) -> String {
        var text = markdown
        let rules: [(String, String)] = [
            ("(?s)<!--.*?-->", " "),
            ("(?s)```.*?```", " "),
            ("`[^`\\n]*`", " "),
            ("!\\[[^\\]]*\\]\\([^)]*\\)", " "),
            ("\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),
            ("https?://\\S+", " "),
            ("<[^>]+>", " "),
            ("[@#][\\w./-]+", " "),
            ("\\s+", " ")
        ]
        for (pattern, template) in rules {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension K9Store {
    static func commentTranslationKey(_ entry: TaskCommentEntry) -> String {
        "\(entry.id)|\(entry.body.hashValue)"
    }

    func translationState(for entry: TaskCommentEntry) -> K9CommentTranslationState? {
        commentTranslations[Self.commentTranslationKey(entry)]
    }

    func translatedText(for entry: TaskCommentEntry) -> String? {
        guard !originalCommentIds.contains(entry.id),
              case .translated(let text) = translationState(for: entry)
        else {
            return nil
        }
        return text
    }

    func toggleCommentOriginal(_ entry: TaskCommentEntry) {
        if originalCommentIds.contains(entry.id) {
            originalCommentIds.remove(entry.id)
        } else {
            originalCommentIds.insert(entry.id)
        }
    }

    private func needsTranslation(_ entry: TaskCommentEntry, language: String) -> Bool {
        let key = "\(language)|\(Self.commentTranslationKey(entry))"
        if let cached = commentNeedsTranslation[key] {
            return cached
        }
        let result = K9CommentLanguage.needsTranslation(entry.body, to: language)
        commentNeedsTranslation[key] = result
        return result
    }

    func ensureCommentTranslations(taskId: String, entries: [TaskCommentEntry]) async {
        guard connectionState.isConnected, !K9DemoMode.isEnabled else { return }
        let language = K9CommentLanguage.target
        let pending = entries.filter { entry in
            commentTranslations[Self.commentTranslationKey(entry)] == nil && needsTranslation(entry, language: language)
        }
        guard !pending.isEmpty else { return }
        for entry in pending {
            commentTranslations[Self.commentTranslationKey(entry)] = .translating
        }
        let failure: String
        do {
            let response = try await client.send(
                action: .translateComments,
                payload: [
                    "task_id": .string(taskId),
                    "language": .string(language),
                    "comment_ids": .array(pending.map { .string($0.id) })
                ],
                timeoutSeconds: 180.0,
                decoding: CommentTranslationsResponse.self
            )
            if response.ok == true, let data = response.data {
                let byId = Dictionary(data.translations.map { ($0.commentId, $0) }, uniquingKeysWith: { first, _ in first })
                for entry in pending {
                    let key = Self.commentTranslationKey(entry)
                    if let translation = byId[entry.id] {
                        commentTranslations[key] = translation.sameLanguage ? .sameLanguage : .translated(translation.text)
                    } else {
                        commentTranslations[key] = .failed(String(localized: "The model returned no translation for this comment."))
                    }
                }
                return
            }
            failure = response.error ?? String(localized: "The K9 server didn't return a translation.")
        } catch {
            failure = error.localizedDescription
        }
        for entry in pending {
            commentTranslations[Self.commentTranslationKey(entry)] = .failed(failure)
        }
    }

    func retryCommentTranslation(taskId: String, entry: TaskCommentEntry) {
        commentTranslations[Self.commentTranslationKey(entry)] = nil
        Task { await ensureCommentTranslations(taskId: taskId, entries: [entry]) }
    }

    func commentSummaryKey(_ task: TaskRecord) -> String {
        let newestOwn = taskCommentsByTaskId[task.id]?.comments.filter(\.mine).map(\.createdAt).max() ?? ""
        return "\(K9CommentLanguage.target)|\(task.latestCommentAt ?? "")|\(newestOwn)"
    }

    func ensureCommentSummary(task: TaskRecord, force: Bool = false) async {
        guard connectionState.isConnected, !K9DemoMode.isEnabled, task.latestCommentAt != nil else { return }
        let sourceKey = commentSummaryKey(task)
        let existing = commentSummaries[task.id]
        if !force, let existing, existing.sourceKey == sourceKey {
            return
        }
        commentSummaries[task.id] = K9CommentSummaryState(
            sourceKey: sourceKey,
            summary: existing?.summary,
            isLoading: true,
            error: nil
        )
        var state = K9CommentSummaryState(sourceKey: sourceKey, summary: existing?.summary, isLoading: false, error: nil)
        do {
            let response = try await client.send(
                action: .summarizeComments,
                payload: [
                    "task_id": .string(task.id),
                    "language": .string(K9CommentLanguage.target)
                ],
                timeoutSeconds: 180.0,
                decoding: CommentSummaryResponse.self
            )
            if response.ok == true {
                state.summary = response.data?.summary
            } else {
                state.error = response.error ?? String(localized: "The K9 server didn't return a summary.")
            }
        } catch {
            state.error = error.localizedDescription
        }
        if commentSummaries[task.id]?.sourceKey == sourceKey {
            commentSummaries[task.id] = state
        }
    }
}
