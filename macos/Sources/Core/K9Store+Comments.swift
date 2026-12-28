import Foundation

extension K9Store {
    static let commentFeedLimit = 300

    var scopedCommentFeed: [CommentFeedItem] {
        commentFeed.filter { scopedTasksById[$0.taskId] != nil }
    }

    var unreadCommentDisplayCount: Int {
        guard hasLoadedCommentFeed else { return unreadCommentTotal }
        return scopedCommentFeed.reduce(0) { $0 + ($1.entry.unread ? 1 : 0) }
    }

    var visibleCommentFeed: [CommentFeedItem] {
        let query = commentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let numberQuery = query.hasPrefix("#") ? String(query.dropFirst()) : query
        return commentFeed.filter { item in
            guard let task = scopedTasksById[item.taskId] else { return false }
            switch commentFilter {
            case .all:
                break
            case .unread:
                if !item.entry.unread && !keptUnreadCommentIds.contains(item.id) {
                    return false
                }
            case .prs:
                if !task.isPR {
                    return false
                }
            case .issues:
                if task.isPR || task.isLocal {
                    return false
                }
            }
            guard !query.isEmpty else { return true }
            if !numberQuery.isEmpty, String(task.number) == numberQuery {
                return true
            }
            return item.entry.author.lowercased().contains(query)
                || item.entry.body.lowercased().contains(query)
                || task.title.lowercased().contains(query)
        }
    }

    var selectedCommentItem: CommentFeedItem? {
        guard let selectedCommentId else { return nil }
        return commentFeed.first { $0.id == selectedCommentId }
    }

    func fetchCommentFeed() async {
        guard connectionState.isConnected, !isFetchingCommentFeed else { return }
        isFetchingCommentFeed = true
        commentFeedLoadError = nil
        defer { isFetchingCommentFeed = false }
        while connectionState.isConnected {
            let signature = commentFeedSignature
            if hasLoadedCommentFeed, commentFeedLoadedSignature == signature {
                return
            }
            do {
                let response = try await client.send(
                    action: .getCommentFeed,
                    payload: ["limit": .int(Self.commentFeedLimit)],
                    timeoutSeconds: 15.0,
                    decoding: CommentFeedResponse.self
                )
                guard response.ok == true, let feed = response.data else {
                    commentFeedLoadError = response.error ?? String(localized: "The K9 server sent an unexpected reply.")
                    return
                }
                if commentFeed != feed.entries {
                    commentFeed = feed.entries
                }
                hasLoadedCommentFeed = true
                commentFeedLoadedSignature = signature
            } catch {
                commentFeedLoadError = error.localizedDescription
                return
            }
        }
    }

    func selectComment(_ item: CommentFeedItem?) {
        performNavigationTransaction {
            selectedCommentId = item?.id
        }
        guard let item, item.entry.unread, let task = task(for: item.taskId) else { return }
        keptUnreadCommentIds.insert(item.id)
        Task { await markCommentsRead(task, through: item.entry.createdAt) }
    }

    func stepCommentSelection(delta: Int) {
        let items = visibleCommentFeed
        guard !items.isEmpty else { return }
        let next: Int
        if let current = items.firstIndex(where: { $0.id == selectedCommentId }) {
            next = max(0, min(items.count - 1, current + delta))
        } else {
            next = delta > 0 ? 0 : items.count - 1
        }
        selectComment(items[next])
    }

    func markAllCommentsReadInScope() async {
        keptUnreadCommentIds.removeAll()
        for task in tasks where task.hasUnreadComments {
            await markAllCommentsRead(task)
        }
    }

    func openCommentTask(_ item: CommentFeedItem) {
        guard let task = task(for: item.taskId) else { return }
        inspectorTab = .overview
        performNavigationTransaction {
            if turnGroup(for: task) != nil {
                selectTab(.overview)
                selectTask(task.id)
            } else {
                jumpToTaskDetail(task)
            }
        }
        commentFocusRequestCounter += 1
        commentFocus = K9CommentFocus(taskId: task.id, commentId: item.id, requestId: commentFocusRequestCounter)
    }
}
