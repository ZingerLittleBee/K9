import Foundation

extension K9Store {
    var githubLanguageCode: String {
        K9GitHubLanguage.code(settings?.values.githubLanguage)
    }

    func githubCommentDraft(for taskId: String) -> K9GitHubCommentDraft {
        githubCommentDrafts[taskId] ?? K9GitHubCommentDraft()
    }

    func updateGitHubCommentDraft(_ taskId: String, _ change: (inout K9GitHubCommentDraft) -> Void) {
        var draft = githubCommentDraft(for: taskId)
        change(&draft)
        if draft.isEmpty {
            githubCommentDrafts.removeValue(forKey: taskId)
        } else if githubCommentDrafts[taskId] != draft {
            githubCommentDrafts[taskId] = draft
        }
    }

    func discardGitHubComment(_ taskId: String) {
        githubCommentDrafts.removeValue(forKey: taskId)
    }

    func composeGitHubComment(taskId: String) async {
        let draft = githubCommentDraft(for: taskId)
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty, !draft.isComposing, !draft.isPosting, connectionState.isConnected else { return }
        updateGitHubCommentDraft(taskId) { draft in
            draft.isComposing = true
            draft.error = nil
        }
        let sentence = String(localized: "Couldn't translate your notes.")
        let failure: String
        do {
            let response = try await client.send(
                action: .composeGitHubComment,
                payload: ["task_id": .string(taskId), "notes": .string(notes)],
                timeoutSeconds: 180.0,
                decoding: GitHubCommentComposeResponse.self
            )
            if response.ok == true, let data = response.data {
                updateGitHubCommentDraft(taskId) { draft in
                    draft.isComposing = false
                    draft.body = data.body
                    draft.bodyLanguage = data.language
                }
                return
            }
            failure = K9Failure.message(sentence, reason: response.error)
        } catch {
            failure = K9Failure.message(sentence, reason: error.localizedDescription)
        }
        updateGitHubCommentDraft(taskId) { draft in
            draft.isComposing = false
            draft.error = failure
        }
    }

    func postGitHubComment(task: TaskRecord) async {
        let draft = githubCommentDraft(for: task.id)
        let body = (draft.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !draft.isPosting, !draft.isComposing, connectionState.isConnected else { return }
        updateGitHubCommentDraft(task.id) { draft in
            draft.isPosting = true
            draft.error = nil
        }
        let sentence = String(localized: "Couldn't post the comment.")
        let failure: String
        do {
            let response = try await client.send(
                action: .postGitHubComment,
                payload: ["task_id": .string(task.id), "body": .string(body)],
                timeoutSeconds: 60.0,
                decoding: GitHubCommentPostResponse.self
            )
            if response.ok == true {
                if let comments = response.data?.comments {
                    taskCommentsByTaskId[task.id] = comments
                }
                if let snapshot = response.snapshot {
                    applySnapshot(snapshot)
                }
                githubCommentDrafts.removeValue(forKey: task.id)
                noticeMessage = task.isPR
                    ? String(localized: "Posted your comment on PR #\(String(task.number))")
                    : String(localized: "Posted your comment on Issue #\(String(task.number))")
                return
            }
            failure = K9Failure.message(sentence, reason: response.error)
        } catch {
            failure = K9Failure.message(sentence, reason: error.localizedDescription)
        }
        updateGitHubCommentDraft(task.id) { draft in
            draft.isPosting = false
            draft.error = failure
        }
    }
}
