import Foundation

extension K9Store {
    func followupDraftScreenshotPaths(for taskId: String) -> [String] {
        (followupDraftAttachments[taskId] ?? []).compactMap(\.screenshotReference)
    }

    func isScreenshotInFollowupDraft(_ shot: TaskScreenshot, taskId: String) -> Bool {
        (followupDraftAttachments[taskId] ?? []).contains { $0.screenshotReference == shot.path }
    }

    func addScreenshotsToFollowupDraft(_ items: [(shot: TaskScreenshot, title: String)], taskId: String) {
        var attachments = followupDraftAttachments[taskId] ?? []
        var added: [K9ComposerAttachment] = []
        for item in items where !attachments.contains(where: { $0.screenshotReference == item.shot.path }) {
            let size = K9ImageCache.shared.pixelSize(for: item.shot.url)
            let attachment = K9ComposerAttachment(
                url: item.shot.url,
                filename: item.shot.filename,
                pixelWidth: size.map { Int($0.width) },
                pixelHeight: size.map { Int($0.height) },
                state: .ready,
                screenshotReference: item.shot.path,
                displayTitle: item.title
            )
            attachments.append(attachment)
            added.append(attachment)
        }
        guard !added.isEmpty else { return }
        followupDraftAttachments[taskId] = attachments
        for attachment in added {
            Task {
                let loaded = await K9ComposerAttachment.fromExistingFile(url: attachment.url, filename: attachment.filename)
                guard var current = followupDraftAttachments[taskId],
                      let index = current.firstIndex(where: { $0.id == attachment.id }) else { return }
                current[index].thumbnail = loaded.thumbnail
                current[index].byteSize = loaded.byteSize
                current[index].pixelWidth = loaded.pixelWidth ?? current[index].pixelWidth
                current[index].pixelHeight = loaded.pixelHeight ?? current[index].pixelHeight
                current[index].state = loaded.state
                followupDraftAttachments[taskId] = current
            }
        }
    }

    func removeScreenshotsFromFollowupDraft(paths: Set<String>, taskId: String) {
        guard var attachments = followupDraftAttachments[taskId] else { return }
        attachments.removeAll { attachment in
            attachment.screenshotReference.map(paths.contains) ?? false
        }
        if attachments.isEmpty {
            followupDraftAttachments.removeValue(forKey: taskId)
        } else {
            followupDraftAttachments[taskId] = attachments
        }
    }

    func clearFollowupDraftScreenshots(taskId: String) {
        removeScreenshotsFromFollowupDraft(paths: Set(followupDraftScreenshotPaths(for: taskId)), taskId: taskId)
    }

    func requestFollowupComposer(taskId: String, workbenchSessionId: String?) {
        if workbenchSessionId == nil {
            inspectorTab = .agent
        }
        followupComposerFocusRequestTaskId = taskId
    }
}
