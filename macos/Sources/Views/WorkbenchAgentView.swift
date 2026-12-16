import AppKit
import SwiftUI

struct WorkbenchAgentGlyph: View {
    let size: CGFloat
    var isActive: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(K9Hue.purple.symbolColor)
            .symbolEffect(.pulse, options: .repeating, isActive: isActive && !reduceMotion)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(K9Hue.purple.softFillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(K9Hue.purple.symbolColor.opacity(colorScheme == .dark ? 0.32 : 0.22), lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

struct WorkbenchSuggestion: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbolName: String
    let hue: K9Hue
    let sendsImmediately: Bool

    static var inspect: [WorkbenchSuggestion] {
        [
            WorkbenchSuggestion(
                id: "status",
                title: String(localized: "How is K9 doing right now?"),
                subtitle: String(localized: "Running, queued and stuck work at a glance"),
                symbolName: "gauge.with.dots.needle.33percent",
                hue: .blue,
                sendsImmediately: true
            ),
            WorkbenchSuggestion(
                id: "stuck",
                title: String(localized: "Which tasks are stuck or failed, and why?"),
                subtitle: String(localized: "Reads task details and logs to find the cause"),
                symbolName: "exclamationmark.triangle",
                hue: .red,
                sendsImmediately: true
            ),
            WorkbenchSuggestion(
                id: "decisions",
                title: String(localized: "What is waiting on my decision?"),
                subtitle: String(localized: "Decisions, drafts and PRs ready to merge"),
                symbolName: "tray.full",
                hue: .amber,
                sendsImmediately: true
            ),
            WorkbenchSuggestion(
                id: "logs",
                title: String(localized: "Anything unusual in the recent server log?"),
                subtitle: String(localized: "Scans the last few hundred log lines"),
                symbolName: "text.magnifyingglass",
                hue: .cyan,
                sendsImmediately: true
            )
        ]
    }

    static var dispatch: [WorkbenchSuggestion] {
        [
            WorkbenchSuggestion(
                id: "implement",
                title: String(localized: "Implement Issue #"),
                subtitle: String(localized: "Start an implementation run for an issue"),
                symbolName: "hammer",
                hue: .purple,
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "verify",
                title: String(localized: "Verify PR # again"),
                subtitle: String(localized: "Queue an independent verification run"),
                symbolName: "checkmark.seal",
                hue: .green,
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "pause",
                title: String(localized: "Pause GitHub polling"),
                subtitle: String(localized: "Stop picking up new PRs and issues"),
                symbolName: "pause.circle",
                hue: .indigo,
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "sync",
                title: String(localized: "Sync with GitHub now"),
                subtitle: String(localized: "Run one polling pass right away"),
                symbolName: "arrow.triangle.2.circlepath",
                hue: .blue,
                sendsImmediately: false
            )
        ]
    }

    static var localDispatch: [WorkbenchSuggestion] {
        [
            WorkbenchSuggestion(
                id: "task",
                title: String(localized: "Dispatch a task: "),
                subtitle: String(localized: "Start an ad-hoc implementation run on a fresh branch"),
                symbolName: "paperplane",
                hue: .purple,
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "eval",
                title: String(localized: "Evaluate a feature: "),
                subtitle: String(localized: "Run a read-only evaluation before implementing"),
                symbolName: "lightbulb.max",
                hue: .amber,
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "local",
                title: String(localized: "Review local branch "),
                subtitle: String(localized: "Run verification and quality gates on a branch"),
                symbolName: "arrow.triangle.branch",
                hue: .blue,
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "merge-local",
                title: String(localized: "Merge task "),
                subtitle: String(localized: "Merge a verified local branch into its base branch"),
                symbolName: "arrow.triangle.merge",
                hue: .green,
                sendsImmediately: false
            )
        ]
    }
}

enum WorkbenchFormat {
    static let actionTools: Set<String> = [
        "enqueue_pr", "enqueue_issue", "enqueue_local_branch", "start_task", "implement_issue",
        "rerun_task", "send_followup", "run_verify", "run_interrogate", "scan_comments",
        "stop_task", "hold_task", "unhold_task", "archive_task", "unarchive_task", "skip_task",
        "set_polling", "sync_now", "set_task_autonomy", "create_issue", "create_feature_eval",
        "approve_evaluation", "reject_evaluation", "test_evaluation", "dispatch_adhoc",
        "fix_pr_ci", "cancel_fix_ci", "approve_pr_workflows", "mark_comments_read",
        "publish_draft", "regenerate_draft", "dismiss_draft", "create_pr", "merge_pr",
        "merge_local_task",
        "cancel_auto_merge", "close_task", "babysit_pr", "triage_review_threads",
        "reply_review_thread", "restack_stack", "ship_stack", "start_preview", "stop_preview",
        "install_on_device", "run_gc", "clean_disk", "update_settings", "upsert_project",
        "remove_project", "upsert_repository", "add_repositories", "remove_repository",
        "upsert_api_provider", "remove_api_provider", "upsert_engine", "remove_engine",
        "create_simulator", "update_project_document", "draft_project_document"
    ]

    static let dispatchTools: Set<String> = [
        "dispatch_adhoc", "send_followup", "enqueue_pr", "enqueue_issue", "enqueue_local_branch", "fix_pr_ci",
        "start_task", "implement_issue", "rerun_task", "run_verify", "run_interrogate", "watch_task", "create_issue"
    ]

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()

    private static let dayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd HH:mm")
        return formatter
    }()

    static func toolTitle(_ name: String) -> String {
        switch name {
        case "get_overview": return String(localized: "System overview")
        case "list_tasks": return String(localized: "Task list")
        case "get_task": return String(localized: "Task details")
        case "read_logs": return String(localized: "Server log")
        case "watch_task": return String(localized: "Monitor task")
        case "enqueue_pr": return String(localized: "Enqueue PR")
        case "enqueue_issue": return String(localized: "Enqueue issue")
        case "enqueue_local_branch": return String(localized: "Enqueue local branch")
        case "start_task": return String(localized: "Start task")
        case "implement_issue": return String(localized: "Implement issue")
        case "rerun_task": return String(localized: "Rerun task")
        case "send_followup": return String(localized: "Send follow-up")
        case "run_verify": return String(localized: "Independent verification")
        case "run_interrogate": return String(localized: "Adversarial review")
        case "scan_comments": return String(localized: "Rescan comments")
        case "stop_task": return String(localized: "Stop task")
        case "hold_task": return String(localized: "Put on hold")
        case "unhold_task": return String(localized: "Release hold")
        case "archive_task": return String(localized: "Archive task")
        case "unarchive_task": return String(localized: "Restore task")
        case "skip_task": return String(localized: "Skip task")
        case "close_task": return String(localized: "Close on GitHub")
        case "set_task_autonomy": return String(localized: "Set task autonomy")
        case "set_polling": return String(localized: "Set polling")
        case "sync_now": return String(localized: "Sync now")
        case "discover_git_repos": return String(localized: "Scan Git repositories")
        case "add_repositories": return String(localized: "Add repositories")
        case "list_repo_files": return String(localized: "List files")
        case "read_repo_file": return String(localized: "Read file")
        case "search_repo": return String(localized: "Search repository")
        case "run_git_read": return String(localized: "Git history")
        case "get_project_context": return String(localized: "Project context")
        case "get_settings": return String(localized: "Read settings")
        case "update_settings": return String(localized: "Update settings")
        case "upsert_project": return String(localized: "Save project")
        case "remove_project": return String(localized: "Remove project")
        case "upsert_repository": return String(localized: "Save repository")
        case "remove_repository": return String(localized: "Remove repository")
        case "upsert_api_provider": return String(localized: "Save API provider")
        case "remove_api_provider": return String(localized: "Remove API provider")
        case "upsert_engine": return String(localized: "Save engine")
        case "remove_engine": return String(localized: "Remove engine")
        case "create_simulator": return String(localized: "Create simulator")
        case "get_project_document": return String(localized: "Read project doc")
        case "update_project_document": return String(localized: "Update project doc")
        case "draft_project_document": return String(localized: "Draft project doc")
        case "capture_rex_tail": return String(localized: "Read terminal output")
        case "open_rex_tab": return String(localized: "Open Rex terminal")
        case "list_ci_runs": return String(localized: "List CI runs")
        case "get_ci_run_details": return String(localized: "CI run details")
        case "fix_pr_ci": return String(localized: "Fix PR CI")
        case "cancel_fix_ci": return String(localized: "Cancel CI fix")
        case "approve_pr_workflows": return String(localized: "Approve PR workflows")
        case "create_issue": return String(localized: "Create issue")
        case "create_feature_eval": return String(localized: "Create feature evaluation")
        case "approve_evaluation": return String(localized: "Approve evaluation")
        case "reject_evaluation": return String(localized: "Reject evaluation")
        case "test_evaluation": return String(localized: "Test evaluation")
        case "dispatch_adhoc": return String(localized: "Dispatch task")
        case "get_task_comments": return String(localized: "Read task comments")
        case "mark_comments_read": return String(localized: "Mark comments read")
        case "get_followup_history": return String(localized: "Follow-up history")
        case "refresh_decision_brief": return String(localized: "Refresh decision brief")
        case "publish_draft": return String(localized: "Publish draft")
        case "regenerate_draft": return String(localized: "Regenerate draft")
        case "dismiss_draft": return String(localized: "Dismiss draft")
        case "create_pr": return String(localized: "Create PR")
        case "merge_pr": return String(localized: "Merge PR")
        case "merge_local_task": return String(localized: "Merge locally")
        case "cancel_auto_merge": return String(localized: "Cancel auto-merge")
        case "babysit_pr": return String(localized: "Babysit PR")
        case "triage_review_threads": return String(localized: "Triage review threads")
        case "reply_review_thread": return String(localized: "Reply to review thread")
        case "restack_stack": return String(localized: "Restack PR stack")
        case "ship_stack": return String(localized: "Ship PR stack")
        case "start_preview": return String(localized: "Start preview")
        case "stop_preview": return String(localized: "Stop preview")
        case "install_on_device": return String(localized: "Install on device")
        case "run_gc": return String(localized: "Clean worktrees")
        case "audit_disk": return String(localized: "Audit disk usage")
        case "clean_disk": return String(localized: "Clean disk")
        case "get_lessons": return String(localized: "Read lessons")
        case "get_api_usage": return String(localized: "API usage")
        default:
            return name
                .split(separator: "_")
                .map { $0.capitalized }
                .joined(separator: " ")
        }
    }

    static func toolSymbol(_ name: String) -> String {
        switch name {
        case "get_overview": return "gauge.with.dots.needle.33percent"
        case "list_tasks": return "list.bullet"
        case "get_task": return "doc.text.magnifyingglass"
        case "read_logs": return "text.alignleft"
        case "watch_task", "babysit_pr": return "eye"
        case "enqueue_pr", "create_pr": return "arrow.triangle.pull"
        case "enqueue_issue": return "smallcircle.filled.circle"
        case "enqueue_local_branch": return "arrow.triangle.branch"
        case "start_task": return "play.fill"
        case "implement_issue": return "hammer"
        case "rerun_task", "refresh_decision_brief", "regenerate_draft": return "arrow.clockwise"
        case "send_followup": return "arrowshape.turn.up.right"
        case "run_verify": return "checkmark.seal"
        case "run_interrogate": return "person.fill.questionmark"
        case "scan_comments", "get_ci_run_details": return "text.magnifyingglass"
        case "stop_task": return "stop.fill"
        case "hold_task": return "pause.fill"
        case "unhold_task", "test_evaluation": return "play.circle"
        case "archive_task": return "archivebox"
        case "unarchive_task": return "tray.and.arrow.up"
        case "skip_task": return "forward.end"
        case "close_task", "reject_evaluation", "cancel_fix_ci", "cancel_auto_merge", "dismiss_draft": return "xmark.circle"
        case "set_task_autonomy": return "dial.medium"
        case "set_polling": return "antenna.radiowaves.left.and.right"
        case "sync_now": return "arrow.triangle.2.circlepath"
        case "discover_git_repos": return "magnifyingglass"
        case "add_repositories", "upsert_repository": return "folder.badge.plus"
        case "list_repo_files": return "folder"
        case "read_repo_file", "get_project_document": return "doc.text"
        case "search_repo": return "magnifyingglass"
        case "run_git_read": return "clock.arrow.circlepath"
        case "get_project_context": return "square.stack.3d.up"
        case "get_settings": return "gearshape"
        case "update_settings": return "slider.horizontal.3"
        case "upsert_project": return "folder.badge.gearshape"
        case "remove_project", "remove_repository", "remove_api_provider", "remove_engine", "run_gc", "clean_disk": return "trash"
        case "upsert_api_provider": return "key"
        case "upsert_engine": return "cpu"
        case "create_simulator": return "iphone"
        case "update_project_document": return "square.and.pencil"
        case "draft_project_document": return "sparkles"
        case "capture_rex_tail", "open_rex_tab": return "terminal"
        case "list_ci_runs", "create_feature_eval": return "checklist"
        case "fix_pr_ci": return "wrench.and.screwdriver"
        case "approve_pr_workflows": return "checkmark.shield"
        case "create_issue": return "plus.circle"
        case "approve_evaluation": return "checkmark.circle"
        case "dispatch_adhoc", "publish_draft": return "paperplane"
        case "get_task_comments": return "text.bubble"
        case "mark_comments_read": return "checkmark.bubble"
        case "get_followup_history": return "clock"
        case "merge_pr", "merge_local_task": return "arrow.triangle.merge"
        case "triage_review_threads": return "bubble.left.and.bubble.right"
        case "reply_review_thread": return "arrowshape.turn.up.left"
        case "restack_stack": return "square.3.layers.3d"
        case "ship_stack": return "paperplane.fill"
        case "start_preview": return "play.rectangle"
        case "stop_preview": return "stop.circle"
        case "install_on_device": return "iphone.and.arrow.forward"
        case "audit_disk": return "internaldrive"
        case "get_lessons": return "book"
        case "get_api_usage": return "chart.bar"
        default: return "wrench.and.screwdriver"
        }
    }

    static func actionStateTitle(_ state: String) -> String {
        switch state {
        case "pending": return String(localized: "Needs confirmation")
        case "running": return String(localized: "Running")
        case "confirmed": return String(localized: "Done")
        case "cancelled": return String(localized: "Cancelled")
        case "expired": return String(localized: "Expired")
        default: return String(localized: "Failed")
        }
    }

    static func actionStateTone(_ state: String) -> K9StatusTone {
        switch state {
        case "pending": return .amber
        case "running": return .purple
        case "confirmed": return .green
        case "cancelled", "expired": return .gray
        default: return .red
        }
    }

    static func duration(_ milliseconds: Int) -> String {
        if milliseconds < 1000 {
            return String(format: "%.1fs", Double(milliseconds) / 1000)
        }
        let seconds = milliseconds / 1000
        if seconds < 60 {
            return "\(seconds)s"
        }
        return "\(seconds / 60)m \(String(format: "%02d", seconds % 60))s"
    }

    static func elapsed(since iso: String?, now: Date) -> String {
        guard let date = K9Formatter.parseISO(iso) else { return "" }
        return duration(max(0, Int(now.timeIntervalSince(date) * 1000)))
    }

    static func clock(_ iso: String?) -> String {
        guard let date = K9Formatter.parseISO(iso) else { return "" }
        if Calendar.current.isDateInToday(date) {
            return clockFormatter.string(from: date)
        }
        return dayTimeFormatter.string(from: date)
    }

    static func listStamp(_ iso: String?) -> String {
        guard let date = K9Formatter.parseISO(iso) else { return "" }
        if Calendar.current.isDateInToday(date) {
            return clockFormatter.string(from: date)
        }
        if Calendar.current.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        return dayFormatter.string(from: date)
    }

    static func eventSymbol(_ code: String?) -> String {
        switch code {
        case "finished": return "checkmark.circle.fill"
        case "failed": return "xmark.octagon.fill"
        case "stalled": return "exclamationmark.triangle.fill"
        case "needs_input": return "questionmark.bubble.fill"
        case "action_done": return "checkmark.seal.fill"
        case "action_failed": return "xmark.octagon.fill"
        default: return "minus.circle"
        }
    }

    static func eventHue(_ code: String?) -> K9Hue? {
        switch code {
        case "finished", "action_done": return .green
        case "failed", "action_failed": return .red
        case "stalled", "needs_input": return .amber
        default: return nil
        }
    }

    static func eventTitle(_ code: String?) -> String {
        switch code {
        case "finished": return String(localized: "Finished")
        case "failed": return String(localized: "Failed")
        case "stalled": return String(localized: "Stalled")
        case "needs_input": return String(localized: "Waiting for input")
        case "action_done": return String(localized: "Confirmed action done")
        case "action_failed": return String(localized: "Confirmed action failed")
        default: return String(localized: "No longer tracked")
        }
    }

    static func activityLabel(_ activity: WorkbenchActivity?) -> String {
        guard let activity, activity.phase == "tool", let name = activity.toolName else {
            return String(localized: "Thinking")
        }
        return toolTitle(name)
    }

    static func referencedTaskIds(
        in text: String,
        tasks: [TaskRecord],
        preferredRepoKeys: Set<String>,
        repoKeys: Set<String>
    ) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"\b(PR|Issue)\s*#(\d+)(?:\s*@([a-z0-9][a-z0-9-]{0,31}))?"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen: Set<String> = []
        var ids: [String] = []
        for match in regex.matches(in: text, range: range) {
            guard let kindRange = Range(match.range(at: 1), in: text),
                  let numberRange = Range(match.range(at: 2), in: text),
                  let number = Int(text[numberRange]) else { continue }
            let isPR = text[kindRange].lowercased() == "pr"
            let repoKey = Range(match.range(at: 3), in: text).map { text[$0].lowercased() }
            let candidates = tasks.filter { task in
                task.number == number && (isPR ? task.isPR : (task.isIssue || task.isFeatureEval))
            }
            if let repoKey,
               !candidates.contains(where: { $0.repoKey == repoKey }),
               repoKeys.contains(repoKey) || tasks.contains(where: { $0.repoKey == repoKey }) {
                continue
            }
            guard let task = referencedTask(among: candidates, repoKey: repoKey, preferredRepoKeys: preferredRepoKeys),
                  !seen.contains(task.id) else { continue }
            seen.insert(task.id)
            ids.append(task.id)
        }
        return ids
    }

    private static func referencedTask(
        among candidates: [TaskRecord],
        repoKey: String?,
        preferredRepoKeys: Set<String>
    ) -> TaskRecord? {
        if let repoKey, let keyed = candidates.first(where: { $0.repoKey == repoKey }) {
            return keyed
        }
        if candidates.count == 1 {
            return candidates[0]
        }
        let preferred = candidates.filter { task in
            task.repoKey.map { preferredRepoKeys.contains($0) } ?? false
        }
        if preferred.count == 1 {
            return preferred[0]
        }
        return candidates.first(where: { $0.repoLabelSuffix.isEmpty && $0.repoConfigured })
            ?? candidates.first(where: { $0.repoLabelSuffix.isEmpty })
    }
}

private struct WorkbenchTurn: Identifiable {
    let id: String
    let user: WorkbenchMessage?
    let event: WorkbenchMessage?
    let replies: [WorkbenchMessage]
}

private enum WorkbenchSegment: Identifiable {
    case steps([WorkbenchMessage])
    case text(WorkbenchMessage)
    case notice(WorkbenchMessage)
    case action(WorkbenchMessage)

    var id: String {
        switch self {
        case .steps(let messages): return "steps-\(messages.first?.id ?? "")"
        case .text(let message): return message.id
        case .notice(let message): return message.id
        case .action(let message): return message.id
        }
    }
}

private struct WorkbenchNewConversationCaption: View {
    let store: K9Store

    private var caption: String {
        let taskIds = store.workbenchDrafts[store.workbenchDraftKey(nil)]?.taskIds ?? []
        guard let projectId = store.newWorkbenchProjectId(taskIds: taskIds) else {
            return String(localized: "Not bound to a project")
        }
        let name = store.projects.first(where: { $0.id == projectId })?.name ?? projectId
        return String(localized: "New conversation in \(name)")
    }

    var body: some View {
        Text(caption)
            .font(K9Type.caption)
            .foregroundStyle(K9TextColor.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

struct WorkbenchAgentView: View {
    @Bindable var store: K9Store
    var onOpenLightbox: ((ScreenshotLightboxContext) -> Void)? = nil
    var onBackToList: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focusRequest = 0
    @State private var renameDraft = ""
    @State private var expandedSteps: Set<String> = []
    @State private var expandedDetails: Set<String> = []
    @State private var hoveredItemId: String?
    @State private var copiedItemId: String?
    @State private var expandedUserMessages: Set<String> = []
    @State private var imageLightbox: K9ImageLightboxItem?
    @State private var externalDrop: WorkbenchDropBatch?
    @State private var isCanvasDropTargeted = false
    @State private var viewWidth: CGFloat = 780
    @FocusState private var isRenameFocused: Bool

    private static let bottomAnchor = "workbench-bottom"
    private static let columnWidth: CGFloat = 780

    private var isCompactWidth: Bool {
        viewWidth < 540
    }

    private var contentHorizontalPadding: CGFloat {
        isCompactWidth ? 12 : 24
    }

    private var session: WorkbenchSessionSummary? {
        store.selectedWorkbenchSession
    }

    private var messages: [WorkbenchMessage] {
        store.selectedWorkbenchMessages ?? []
    }

    private var isLoading: Bool {
        guard let session else { return false }
        return store.selectedWorkbenchMessages == nil && session.messageCount > 0
    }

    private var isBusy: Bool {
        session?.busy ?? false
    }

    private var isArchived: Bool {
        session?.isArchived ?? false
    }

    private var isRenaming: Bool {
        guard let session else { return false }
        return store.renamingWorkbenchSessionId == session.id
    }

    private var pendingMessage: String? {
        store.isSendingWorkbenchMessage ? store.pendingWorkbenchMessage : nil
    }

    private var liveStream: WorkbenchLiveStream? {
        guard let session, let stream = store.workbenchStreamsBySessionId[session.id] else {
            return nil
        }
        if let awaitingId = stream.awaitingMessageId, messages.contains(where: { $0.id == awaitingId }) {
            return nil
        }
        return stream
    }

    private var userHistory: [String] {
        messages
            .filter { $0.role == "user" }
            .map { WorkbenchAttachment.split($0.text).text }
            .filter { !$0.isEmpty }
            .reversed()
    }

    private var watchedTasks: [TaskRecord] {
        (session?.watchedTaskIds ?? []).compactMap { store.task(for: $0) }
    }

    private var subConversationTask: TaskRecord? {
        store.selectedWorkbenchTaskId.flatMap { store.task(for: $0) }
    }

    private var subConversationTasks: [TaskRecord] {
        var seen: Set<String> = []
        var result: [TaskRecord] = []
        for message in messages.reversed() {
            let toolName: String?
            let linkedTaskId: String?
            if message.role == "tool" && message.toolOk == true {
                toolName = message.toolName
                linkedTaskId = message.taskId
            } else if message.role == "action", let action = message.action, action.state == "confirmed" {
                toolName = action.tool
                linkedTaskId = action.taskId ?? message.taskId
            } else {
                continue
            }
            guard let name = toolName, WorkbenchFormat.dispatchTools.contains(name),
                  let taskId = linkedTaskId, !seen.contains(taskId) else { continue }
            seen.insert(taskId)
            if let task = store.task(for: taskId) {
                result.append(task)
            }
        }
        return result
    }

    private var turns: [WorkbenchTurn] {
        var result: [WorkbenchTurn] = []
        var opener: WorkbenchMessage?
        var replies: [WorkbenchMessage] = []
        func flush() {
            guard opener != nil || !replies.isEmpty else { return }
            result.append(
                WorkbenchTurn(
                    id: opener?.id ?? replies.first?.id ?? UUID().uuidString,
                    user: opener?.role == "user" ? opener : nil,
                    event: opener?.role == "event" ? opener : nil,
                    replies: replies
                )
            )
        }
        for message in messages {
            if message.role == "user" || message.role == "event" {
                flush()
                opener = message
                replies = []
            } else {
                replies.append(message)
            }
        }
        flush()
        return result
    }

    var body: some View {
        let subTask = subConversationTask
        ZStack {
            parentView
                .opacity(subTask == nil ? 1 : 0)
                .allowsHitTesting(subTask == nil)
                .disabled(subTask != nil)
                .accessibilityHidden(subTask != nil)
            if let subTask {
                WorkbenchSubConversationView(
                    store: store,
                    taskId: subTask.id,
                    sessionId: session?.id,
                    sessionTitle: session?.title ?? String(localized: "New Conversation"),
                    onOpenLightbox: onOpenLightbox,
                    hidesSecondaryToggle: onBackToList != nil
                )
                .id(subTask.id)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .opacity.combined(with: .offset(x: 18))
                )
            }
        }
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: subTask?.id)
        .background(K9Surface.canvasBackground(colorScheme))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - viewWidth) >= 1 {
                viewWidth = width
            }
        }
        .sheet(item: $imageLightbox) { item in
            K9ImageLightboxSheet(urls: item.urls, initialIndex: item.initialIndex, title: item.title, titles: item.titles)
                .focusEffectDisabled()
        }
        .onChange(of: store.selectedWorkbenchTaskId) { _, newValue in
            if newValue == nil && store.renamingWorkbenchSessionId == nil {
                focusRequest += 1
            }
        }
    }

    private var parentView: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            conversation
            if isArchived {
                archivedBar
            } else {
                if !watchedTasks.isEmpty {
                    monitorStrip(watchedTasks)
                        .frame(maxWidth: Self.columnWidth)
                        .padding(.horizontal, contentHorizontalPadding)
                        .padding(.top, 8)
                        .frame(maxWidth: .infinity)
                }
                WorkbenchComposer(
                    store: store,
                    sessionId: session?.id,
                    isBusy: isBusy,
                    history: userHistory,
                    focusRequest: focusRequest,
                    externalDrop: externalDrop,
                    onConsumeExternalDrop: { externalDrop = nil }
                )
                .frame(maxWidth: Self.columnWidth)
                .padding(.horizontal, contentHorizontalPadding)
                .padding(.bottom, isCompactWidth ? 12 : 16)
                .padding(.top, 6)
                .frame(maxWidth: .infinity)
            }
        }
        .background(K9Surface.canvasBackground(colorScheme))
        .onChange(of: store.selectedWorkbenchSessionId) {
            if store.renamingWorkbenchSessionId != store.selectedWorkbenchSessionId {
                store.renamingWorkbenchSessionId = nil
            }
        }
        .onChange(of: store.renamingWorkbenchSessionId) {
            if isRenaming, let session {
                renameDraft = session.title
                isRenameFocused = true
            }
        }
    }

    private var header: some View {
        let dispatched = subConversationTasks
        return HStack(alignment: .center, spacing: isCompactWidth ? 8 : 10) {
            if let onBackToList {
                K9CompactBackButton(title: String(localized: "Sessions"), action: onBackToList)
            }
            if !isCompactWidth {
                WorkbenchAgentGlyph(size: 28, isActive: isBusy)
            }
            VStack(alignment: .leading, spacing: 3) {
                titleView
                headerMeta
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            if !dispatched.isEmpty {
                WorkbenchSubConversationsButton(tasks: dispatched) { task in
                    openSubConversation(task)
                }
            }
            if isBusy {
                Button {
                    Task { await store.stopWorkbench() }
                } label: {
                    if isCompactWidth {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 14, height: 14)
                    } else {
                        K9ActionButtonLabel(title: String(localized: "Stop"), symbolName: "stop.fill", iconSize: 10, fontSize: 11.5)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(".", modifiers: [.command])
                .help(String(localized: "Stop the agent (⌘.)"))
            }
            if let session {
                Menu {
                    Button(String(localized: "Rename")) {
                        store.renamingWorkbenchSessionId = session.id
                    }
                    Button(String(localized: "Copy Conversation")) {
                        copyConversation(session)
                    }
                    .disabled(messages.isEmpty)
                    Divider()
                    Button(session.isArchived ? String(localized: "Restore") : String(localized: "Archive")) {
                        Task { await store.setWorkbenchSessionArchived(session.id, archived: !session.isArchived) }
                    }
                    .disabled(isBusy || !store.connectionState.isConnected)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "Conversation actions"))
            }
            if onBackToList == nil {
                K9FocusExpandButton(
                    isCollapsed: store.isSecondarySidebarCollapsed,
                    expandHelp: String(localized: "Expand Conversation (⌘B)"),
                    restoreHelp: String(localized: "Show Sessions (⌘B)"),
                    expandAccessibilityLabel: String(localized: "Expand Conversation"),
                    restoreAccessibilityLabel: String(localized: "Show Sessions")
                ) {
                    store.toggleSecondarySidebar()
                }
            }
        }
        .padding(.horizontal, isCompactWidth ? 12 : 16)
        .frame(height: 54)
    }

    @ViewBuilder
    private var titleView: some View {
        if isRenaming, let session {
            TextField(String(localized: "Conversation title"), text: $renameDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, weight: .semibold))
                .focused($isRenameFocused)
                .onSubmit {
                    let title = renameDraft
                    store.renamingWorkbenchSessionId = nil
                    Task { await store.renameWorkbenchSession(session.id, title: title) }
                }
                .onExitCommand {
                    store.renamingWorkbenchSessionId = nil
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .fill(K9Surface.inputFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                )
                .frame(maxWidth: 420)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(session?.title ?? String(localized: "New Conversation"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture(count: 2) {
                        if let session, !session.isArchived {
                            store.renamingWorkbenchSessionId = session.id
                        }
                    }
                    .help(session == nil ? "" : String(localized: "Double-click to rename"))
                if session == nil, pendingMessage == nil, store.showsProjectSwitcher {
                    WorkbenchNewConversationCaption(store: store)
                }
            }
        }
    }

    private var headerMeta: some View {
        HStack(alignment: .center, spacing: 6) {
            if let session {
                if session.busy {
                    statusDot(K9Hue.purple.symbolColor)
                    Text(String(localized: "Working"))
                        .foregroundStyle(K9Hue.purple.textColor)
                } else if session.isArchived {
                    Image(systemName: "archivebox")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(String(localized: "Archived"))
                } else {
                    statusDot(K9Hue.green.symbolColor)
                    Text(String(localized: "Idle"))
                }
                metaSeparator
                Text(String(localized: "\(session.messageCount) messages"))
                if !isCompactWidth {
                    metaSeparator
                    Text(String(localized: "Started \(WorkbenchFormat.clock(session.createdAt))"))
                }
                metaSeparator
                if let usage = session.usage, usage.calls > 0 {
                    Text(verbatim: usage.costLabel)
                        .font(.system(size: 10.5, design: usage.isFullySubscription ? .default : .monospaced))
                        .help(usage.breakdownText)
                    metaSeparator
                }
            }
            if let provider = store.workbench.provider {
                Image(systemName: "cpu")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(provider)
                    .font(.system(size: 10.5, design: .monospaced))
                    .help(String(localized: "Runs on the first ready Anthropic, Gemini or ChatGPT channel"))
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(K9Hue.amber.symbolColor)
                Text(store.agentModelMissingText)
                    .foregroundStyle(K9Hue.amber.textColor)
                    .help(store.agentModelMissingHelp)
                if store.workbench.providerBudgetBlocked != true {
                    Button {
                        store.openSetupGuide(at: .connectModel)
                    } label: {
                        Text(String(localized: "Connect…"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(K9TextColor.tertiary)
        .lineLimit(1)
    }

    private func statusDot(_ color: Color) -> some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
    }

    private var metaSeparator: some View {
        Text(verbatim: "·")
            .foregroundStyle(K9TextColor.tertiary.opacity(0.7))
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if session == nil && pendingMessage == nil {
                        introView
                    } else if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 32)
                    }
                    let allTurns = turns
                    ForEach(Array(allTurns.enumerated()), id: \.element.id) { index, turn in
                        turnView(turn, isLast: index == allTurns.count - 1)
                    }
                    if let pendingMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            userBubble(text: pendingMessage, createdAt: nil, id: "pending", images: store.pendingWorkbenchImages)
                            agentShell(isLive: true) {
                                liveActivityRow(nil)
                            }
                        }
                    } else if (isBusy || liveStream != nil) && turns.isEmpty {
                        agentShell(isLive: isBusy) {
                            if let stream = liveStream, !stream.text.isEmpty {
                                K9MarkdownBody(markdown: stream.text)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if isBusy {
                                liveActivityRow(
                                    session?.activity,
                                    isStreamingResponse: liveStream?.phase == "writing" && !(liveStream?.text.isEmpty ?? true)
                                )
                            }
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomAnchor)
                }
                .frame(maxWidth: Self.columnWidth, alignment: .leading)
                .padding(.horizontal, contentHorizontalPadding)
                .padding(.top, isCompactWidth ? 14 : 20)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
            }
            .overlay {
                if isCanvasDropTargeted {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.accentColor.opacity(0.05))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.accentColor.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                            )
                            .padding(12)
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.doc")
                                .font(.system(size: 11, weight: .semibold))
                            Text(String(localized: "Drop to add to message"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            Capsule()
                                .fill(K9Surface.inputFill(colorScheme))
                                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.3 : 0.1), radius: 8, y: 2)
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 0.5)
                        )
                        .padding(.bottom, 20)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .dropDestination(for: WorkbenchDropItem.self) { items, _ in
                guard !isArchived, store.connectionState.isConnected, !items.isEmpty else { return false }
                externalDrop = WorkbenchDropBatch(items: items)
                return true
            } isTargeted: { targeted in
                isCanvasDropTargeted = targeted && !isArchived && store.connectionState.isConnected
            }
            .animation(K9Motion.hoverEase, value: isCanvasDropTargeted)
            .onAppear {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
            .onChange(of: store.selectedWorkbenchSessionId) {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
            .onChange(of: messages.count) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            }
            .onChange(of: session?.activity) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            }
            .onChange(of: liveStream?.text) {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
            .onChange(of: pendingMessage) {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
        }
    }

    private var introView: some View {
        VStack(alignment: .center, spacing: 22) {
            VStack(spacing: 10) {
                WorkbenchAgentGlyph(size: 46)
                Text(String(localized: "K9 Agent"))
                    .font(.system(size: 20, weight: .semibold))
                Text(String(localized: "Ask about any task, run or log, or tell it what to start. Before it merges, closes, publishes or removes anything, it asks you to confirm."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(K9TextColor.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 480)
            }
            snapshotStrip
            suggestionSection(String(localized: "Inspect"), WorkbenchSuggestion.inspect)
            suggestionSection(
                String(localized: "Dispatch"),
                store.scopeHasGitHubRepo ? WorkbenchSuggestion.dispatch : WorkbenchSuggestion.localDispatch
            )
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
    }

    private var snapshotStrip: some View {
        let tasks = store.tasks
        let running = tasks.filter { $0.status == .running || $0.status == .awaitingInput }.count
        let queued = tasks.filter { $0.status == .queued || $0.status == .triaging }.count
        let failed = tasks.filter { $0.status == .failed || $0.status == .stalled }.count
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: viewWidth >= 560 ? 4 : 2
        )
        return LazyVGrid(columns: columns, spacing: 8) {
            metricTile(String(localized: "Running"), value: running, symbolName: "play.circle", hue: .green)
            metricTile(String(localized: "Queued"), value: queued, symbolName: "clock", hue: .blue)
            metricTile(String(localized: "Waiting on you"), value: store.inboxCount, symbolName: "tray.full", hue: .amber)
            metricTile(String(localized: "Failed"), value: failed, symbolName: "exclamationmark.triangle", hue: .red)
        }
    }

    private func metricTile(_ title: String, value: Int, symbolName: String, hue: K9Hue) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: symbolName)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(value > 0 ? hue.symbolColor : K9TextColor.tertiary)
                Text(title)
                    .font(K9Type.caption)
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
            }
            Text(String(value))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(value > 0 ? Color.primary : K9TextColor.tertiary)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func suggestionSection(_ title: String, _ items: [WorkbenchSuggestion]) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: isCompactWidth ? 1 : 2
        )
        return VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(K9Type.captionSemibold)
                .foregroundStyle(K9TextColor.tertiary)
                .padding(.leading, 2)
            LazyVGrid(
                columns: columns,
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(items) { item in
                    suggestionCard(item)
                }
            }
        }
    }

    private func suggestionCard(_ item: WorkbenchSuggestion) -> some View {
        let isHovered = hoveredItemId == "suggestion-\(item.id)"
        return Button {
            useSuggestion(item)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: item.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(item.hue.symbolColor)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(item.hue.softFillColor)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Text(item.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: item.sendsImmediately ? "arrow.up.circle.fill" : "square.and.pencil")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isHovered ? Color.accentColor : K9TextColor.tertiary.opacity(0.7))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.cardFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .strokeBorder(isHovered ? K9Surface.strongBorder(colorScheme) : K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.98))
        .disabled(!store.connectionState.isConnected || store.isSendingWorkbenchMessage)
        .onHover { hovering in
            setHovered("suggestion-\(item.id)", hovering)
        }
        .help(item.sendsImmediately ? String(localized: "Ask this now") : String(localized: "Put this in the message box to finish"))
    }

    private func turnView(_ turn: WorkbenchTurn, isLast: Bool) -> some View {
        let isLive = isLast && isBusy
        let stream = isLast ? liveStream : nil
        return VStack(alignment: .leading, spacing: 8) {
            if let user = turn.user {
                userBubble(
                    text: user.text,
                    createdAt: user.createdAt,
                    id: user.id,
                    taskIds: user.taskIds ?? [],
                    images: user.images ?? []
                )
            } else if let event = turn.event {
                eventRow(event)
            }
            if !turn.replies.isEmpty || isLive || stream != nil {
                agentBlock(turn, isLast: isLast, isLive: isLive, liveStream: stream)
            }
        }
    }

    private func userBubble(
        text: String,
        createdAt: String?,
        id: String,
        taskIds: [String] = [],
        images: [WorkbenchMessageImage] = []
    ) -> some View {
        let isHovered = hoveredItemId == id
        let hasCopyableText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasFooterMeta = createdAt != nil || hasCopyableText
        let showsFooter = (isHovered || copiedItemId == id) && hasFooterMeta
        let parts = WorkbenchAttachment.split(text)
        let lineCount = parts.text.split(separator: "\n", omittingEmptySubsequences: false).count
        let isLong = parts.text.count > 900 || lineCount > 14
        let isExpanded = expandedUserMessages.contains(id)
        let tasks = taskIds.compactMap { store.task(for: $0) }
        let copiedBinding = Binding<Bool>(
            get: { copiedItemId == id },
            set: { isCopied in
                if !isCopied && copiedItemId == id {
                    copiedItemId = nil
                }
            }
        )

        return HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: isCompactWidth ? 32 : 96)
            K9MaxWidthContainer(maxWidth: 560, alignment: .trailing) {
                VStack(alignment: .trailing, spacing: 4) {
                    if !images.isEmpty {
                        WorkbenchImageTiles(images: images) { index in
                            imageLightbox = K9ImageLightboxItem(
                                urls: images.map(\.url),
                                initialIndex: index,
                                titles: images.map(\.name)
                            )
                        }
                        .padding(.bottom, text.isEmpty ? 0 : 2)
                    }
                    if !parts.attachments.isEmpty {
                        WorkbenchAttachmentCards(attachments: parts.attachments)
                            .padding(.bottom, parts.text.isEmpty ? 0 : 2)
                    }
                    if !parts.text.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(parts.text)
                                .font(.system(size: 13))
                                .lineSpacing(3)
                                .foregroundStyle(.primary)
                                .lineLimit(isLong && !isExpanded ? 12 : nil)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if isLong {
                                Button {
                                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                                        toggle(&expandedUserMessages, id)
                                    }
                                } label: {
                                    HStack(alignment: .center, spacing: 4) {
                                        Text(isExpanded ? String(localized: "Show less") : String(localized: "Show more"))
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 9, weight: .semibold))
                                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                                    }
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(K9Surface.userMessageBubbleFill(colorScheme))
                        )
                    }

                    if !tasks.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(tasks) { task in
                                attachedTaskChip(task)
                            }
                        }
                        .padding(.top, 2)
                    }

                    HStack(alignment: .center, spacing: 8) {
                        if let createdAt {
                            Text(WorkbenchFormat.clock(createdAt))
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(K9TextColor.tertiary)
                        }
                        if hasCopyableText {
                            K9MessageCopyButton(
                                text: text,
                                helpText: String(localized: "Copy message"),
                                isCopied: copiedBinding,
                                onCopy: { copy(text, id: id) }
                            )
                        }
                    }
                    .padding(.trailing, 4)
                    .frame(height: 24)
                    .opacity(showsFooter ? 1 : 0)
                    .allowsHitTesting(showsFooter)
                    .accessibilityHidden(!showsFooter)
                    .animation(reduceMotion ? nil : K9Motion.hoverEase, value: showsFooter)
                }
                .contentShape(Rectangle())
                .onHover { hovering in
                    setHovered(id, hovering)
                }
            }
        }
    }

    private func eventRow(_ event: WorkbenchMessage) -> some View {
        let task = event.taskId.flatMap { store.task(for: $0) }
        let hue = WorkbenchFormat.eventHue(event.code)
        let status = event.taskStatus.flatMap { TaskStatus(rawValue: $0) }
        return K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 4) {
            K9FlowLayout(spacing: 6, lineSpacing: 3) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: WorkbenchFormat.eventSymbol(event.code))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(hue?.symbolColor ?? K9TextColor.tertiary)
                        .frame(width: 16)
                    Text(task?.displayBadgeTag ?? event.taskId ?? "")
                        .font(K9Type.code)
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
                Text(WorkbenchFormat.eventTitle(event.code))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(hue?.textColor ?? K9TextColor.secondary)
                if let toolName = event.toolName {
                    Text(WorkbenchFormat.toolTitle(toolName))
                        .font(.system(size: 12))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
                if let status, event.code != "closed" {
                    HStack(spacing: 5) {
                        metaSeparator
                        Text(status.shortLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(K9TextColor.secondary)
                    }
                }
                if let title = task?.title {
                    Text(title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        } trailing: {
            HStack(alignment: .center, spacing: 8) {
                Text(WorkbenchFormat.clock(event.createdAt))
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                if let task {
                    Button(String(localized: "Open")) {
                        openSubConversation(task)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11, weight: .medium))
                    .help(String(localized: "Show \(task.id)"))
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func monitorStrip(_ tasks: [TaskRecord]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "eye")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(K9Hue.purple.symbolColor)
                Text(String(localized: "Monitoring"))
                    .font(K9Type.captionSemibold)
                    .foregroundStyle(K9TextColor.secondary)
                Text(String(localized: "The agent reports back when these finish"))
                    .font(K9Type.caption)
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 3)
            ForEach(tasks.prefix(4)) { task in
                monitorRow(task)
            }
        }
        .padding(.horizontal, 3)
        .padding(.bottom, 4)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func monitorRow(_ task: TaskRecord) -> some View {
        let rowId = "monitor-\(task.id)"
        let isHovered = hoveredItemId == rowId
        let isActive = [TaskStatus.queued, .triaging, .running].contains(task.status)
        let step = isActive ? task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        return Button {
            openSubConversation(task)
        } label: {
            HStack(alignment: .center, spacing: 8) {
                Group {
                    if isActive {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: task.status.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(task.status.tone.symbolColor)
                    }
                }
                .frame(width: 16, height: 16)
                Text(task.displayBadgeTag)
                    .font(K9Type.code)
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Text(task.title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                if let step, !step.isEmpty {
                    Text(step)
                        .font(.system(size: 11))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 280, alignment: .trailing)
                        .help(step)
                }
                Text(task.status.shortLabel)
                    .font(K9Type.captionSemibold)
                    .monospacedDigit()
                    .foregroundStyle(task.status.tone.textColor)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            setHovered(rowId, hovering)
        }
        .help(String(localized: "Show \(task.id)"))
    }

    private func attachedTaskChip(_ task: TaskRecord) -> some View {
        Button {
            openSubConversation(task)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: task.status.symbolName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(task.status.tone.symbolColor)
                Text(task.displayBadgeTag)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Text(task.status.shortLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(task.status.tone.textColor)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(
                Capsule()
                    .fill(K9Surface.subtleFill(colorScheme))
            )
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.96))
        .help(String(localized: "Show \(task.id)"))
    }

    private func agentShell<Content: View>(isLive: Bool, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 11) {
            WorkbenchAgentGlyph(size: 26, isActive: isLive)
            VStack(alignment: .leading, spacing: 10) {
                Text(String(localized: "K9 Agent"))
                    .font(.system(size: 12, weight: .semibold))
                    .frame(height: 26, alignment: .center)
                    .padding(.bottom, -6)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func agentBlock(
        _ turn: WorkbenchTurn,
        isLast: Bool,
        isLive: Bool,
        liveStream: WorkbenchLiveStream? = nil
    ) -> some View {
        let segments = segments(for: turn.replies)
        let replyText = turn.replies.filter { $0.role == "assistant" }.map(\.text).joined(separator: "\n\n")
        let duration = turn.replies.last(where: { $0.role == "assistant" && $0.durationMs != nil })?.durationMs
        let replyId = "reply-\(turn.id)"
        let isHovered = hoveredItemId == replyId
        let references = referencedTasks(in: turn)
        let isStreamingResponse = liveStream?.phase == "writing" && !(liveStream?.text.isEmpty ?? true)

        return HStack(alignment: .top, spacing: 11) {
            WorkbenchAgentGlyph(size: 26, isActive: isLive)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 6) {
                    Text(String(localized: "K9 Agent"))
                        .font(.system(size: 12, weight: .semibold))
                    if let first = turn.replies.first {
                        Text(WorkbenchFormat.clock(first.createdAt))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(K9TextColor.tertiary)
                    }
                    if let duration {
                        Text(String(localized: "Took \(WorkbenchFormat.duration(duration))"))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(K9TextColor.tertiary)
                    }
                    Spacer(minLength: 4)
                }
                .frame(height: 26)
                .padding(.bottom, -6)
                ForEach(segments) { segment in
                    segmentView(segment, turn: turn, isLast: isLast, isLive: isLive)
                }
                if let liveStream, !liveStream.text.isEmpty {
                    K9MarkdownBody(markdown: liveStream.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if isLive {
                    liveActivityRow(session?.activity, isStreamingResponse: isStreamingResponse)
                }
                if !references.isEmpty {
                    referenceGrid(references)
                }
                if !replyText.isEmpty && !isLive {
                    let showsCopy = isHovered || copiedItemId == replyId
                    let copiedBinding = Binding<Bool>(
                        get: { copiedItemId == replyId },
                        set: { isCopied in
                            if !isCopied && copiedItemId == replyId {
                                copiedItemId = nil
                            }
                        }
                    )
                    HStack(alignment: .center, spacing: 6) {
                        K9MessageCopyButton(
                            text: replyText,
                            helpText: String(localized: "Copy response"),
                            isCopied: copiedBinding,
                            onCopy: { copy(replyText, id: replyId) }
                        )
                        Spacer(minLength: 0)
                    }
                    .frame(height: 24)
                    .padding(.leading, -4)
                    .padding(.top, 6)
                    .opacity(showsCopy ? 1 : 0)
                    .allowsHitTesting(showsCopy)
                    .accessibilityHidden(!showsCopy)
                    .animation(reduceMotion ? nil : K9Motion.hoverEase, value: showsCopy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            setHovered(replyId, hovering)
        }
    }

    private func segments(for replies: [WorkbenchMessage]) -> [WorkbenchSegment] {
        var result: [WorkbenchSegment] = []
        var tools: [WorkbenchMessage] = []
        for message in replies {
            if message.role == "tool" {
                tools.append(message)
                continue
            }
            if !tools.isEmpty {
                result.append(.steps(tools))
                tools = []
            }
            switch message.role {
            case "error": result.append(.notice(message))
            case "action": result.append(.action(message))
            default: result.append(.text(message))
            }
        }
        if !tools.isEmpty {
            result.append(.steps(tools))
        }
        return result
    }

    @ViewBuilder
    private func segmentView(_ segment: WorkbenchSegment, turn: WorkbenchTurn, isLast: Bool, isLive: Bool) -> some View {
        switch segment {
        case .steps(let tools):
            stepsCard(tools, key: segment.id, isLive: isLive)
        case .text(let message):
            K9MarkdownBody(markdown: message.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .notice(let message):
            noticeCard(message, turn: turn, canAct: isLast && !isBusy && !isArchived)
        case .action(let message):
            if let action = message.action {
                actionCard(action, messageId: message.id)
            }
        }
    }

    private func stepsCard(_ tools: [WorkbenchMessage], key: String, isLive: Bool) -> some View {
        let isExpanded = expandedSteps.contains(key)
        let failures = tools.filter { $0.toolOk == false }.count
        let actions = tools.filter { WorkbenchFormat.actionTools.contains($0.toolName ?? "") }.count
        let totalMs = tools.compactMap(\.durationMs).reduce(0, +)
        let summary = tools.map { WorkbenchFormat.toolTitle($0.toolName ?? "") }.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    toggle(&expandedSteps, key)
                }
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: failures > 0 ? "exclamationmark.triangle.fill" : (actions > 0 ? "bolt.fill" : "checkmark.circle.fill"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(failures > 0 ? K9Hue.red.symbolColor : (actions > 0 ? K9Hue.purple.symbolColor : K9Hue.green.symbolColor))
                        .frame(width: 16)
                    Text(String(localized: "\(tools.count) steps"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.primary)
                    Text(summary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 6)
                    if failures > 0 {
                        Text(String(localized: "\(failures) failed"))
                            .font(K9Type.captionSemibold)
                            .foregroundStyle(K9Hue.red.textColor)
                    }
                    if totalMs >= 100 {
                        Text(WorkbenchFormat.duration(totalMs))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(K9TextColor.tertiary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? String(localized: "Hide steps") : String(localized: "Show steps"))

            if isExpanded {
                Rectangle()
                    .fill(K9Surface.hairlineBorder(colorScheme))
                    .frame(height: 0.5)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(tools) { tool in
                        stepRow(tool)
                    }
                }
                .padding(.vertical, 3)
                .transition(.opacity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
    }

    private func stepRow(_ tool: WorkbenchMessage) -> some View {
        let ok = tool.toolOk != false
        let name = tool.toolName ?? ""
        let isAction = WorkbenchFormat.actionTools.contains(name)
        let linkedTask = tool.taskId.flatMap { store.task(for: $0) }
        let showsDetail = expandedDetails.contains(tool.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: WorkbenchFormat.toolSymbol(name))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(ok ? (isAction ? K9Hue.purple.symbolColor : K9TextColor.secondary) : K9Hue.red.symbolColor)
                    .frame(width: 16)
                Text(WorkbenchFormat.toolTitle(name))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(ok ? Color.primary : K9Hue.red.textColor)
                    .fixedSize()
                if !tool.text.isEmpty {
                    Text(tool.text)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ok ? K9TextColor.tertiary : K9Hue.red.textColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(tool.text)
                }
                Spacer(minLength: 6)
                if isAction && ok {
                    K9StatusBadge(text: String(localized: "Changed"), tone: .purple)
                }
                if !ok {
                    K9StatusBadge(text: String(localized: "Failed"), tone: .red)
                }
                if let durationMs = tool.durationMs, durationMs >= 100 {
                    Text(WorkbenchFormat.duration(durationMs))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                if let linkedTask {
                    Button(String(localized: "Open")) {
                        openSubConversation(linkedTask)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11, weight: .medium))
                    .help(String(localized: "Show \(linkedTask.id)"))
                }
                if tool.detail != nil {
                    Button {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            toggle(&expandedDetails, tool.id)
                        }
                    } label: {
                        Image(systemName: showsDetail ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                            .frame(width: 20, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(showsDetail ? String(localized: "Hide result") : String(localized: "Show result"))
                    .accessibilityLabel(showsDetail ? String(localized: "Hide result") : String(localized: "Show result"))
                }
            }
            if showsDetail, let detail = tool.detail {
                detailBox(detail, id: "detail-\(tool.id)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func detailBox(_ text: String, id: String) -> some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                Text(text)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 220)
            copyButton(id: id, text: text)
                .padding(6)
        }
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .padding(.leading, 24)
        .transition(.opacity)
    }

    @ViewBuilder
    private func actionCard(_ action: WorkbenchAction, messageId: String) -> some View {
        if action.state == "pending", let expiry = action.expiryDate {
            TimelineView(.explicit([expiry])) { _ in
                actionCardBody(action, state: action.effectiveState(at: Date()), messageId: messageId)
            }
        } else {
            actionCardBody(action, state: action.state, messageId: messageId)
        }
    }

    private func actionCardBody(_ action: WorkbenchAction, state: String, messageId: String) -> some View {
        let isPending = state == "pending"
        let tone = WorkbenchFormat.actionStateTone(state)
        let task = action.taskId.flatMap { store.task(for: $0) }
        let showsDetail = expandedDetails.contains(messageId)
        let canResolve = isPending && store.connectionState.isConnected && !isArchived
            && !store.resolvingWorkbenchActionIds.contains(action.id)
        let result = action.result?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: WorkbenchFormat.toolSymbol(action.tool))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tone.symbolColor)
                    .frame(width: 16)
                Text(WorkbenchFormat.toolTitle(action.tool))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                if let task {
                    Button(task.displayBadgeTag) {
                        openSubConversation(task)
                    }
                    .buttonStyle(.link)
                    .font(K9Type.code)
                    .help(String(localized: "Show \(task.id)"))
                }
                Spacer(minLength: 6)
                if state == "running" {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 16, height: 16)
                }
                K9StatusBadge(text: WorkbenchFormat.actionStateTitle(state), tone: tone)
            }
            if let label = action.label, !label.isEmpty {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24)
            }
            if !action.summary.isEmpty {
                Text(action.summary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24)
            }
            if let preview = action.preview, !preview.isEmpty {
                ScrollView {
                    Text(preview)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 160)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(K9Surface.subtleFill(colorScheme))
                )
                .padding(.leading, 24)
            }
            if !result.isEmpty, state == "failed" || state == "expired" || state == "cancelled" {
                Text(result)
                    .font(.system(size: 11, design: state == "failed" ? Font.Design.monospaced : Font.Design.default))
                    .foregroundStyle(state == "failed" ? K9Hue.red.textColor : K9TextColor.secondary)
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24)
            }
            if showsDetail {
                detailBox(action.detail, id: "detail-\(messageId)")
                if state == "confirmed", !result.isEmpty {
                    detailBox(result, id: "result-\(messageId)")
                }
            }
            HStack(alignment: .center, spacing: 8) {
                if isPending {
                    Button(String(localized: "Cancel")) {
                        resolveAction(action, confirm: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!canResolve)
                    .help(String(localized: "Don't run this action"))
                    Button(String(localized: "Confirm")) {
                        resolveAction(action, confirm: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canResolve)
                    .help(String(localized: "Run this action now"))
                    Text(String(localized: "Expires \(WorkbenchFormat.clock(action.expiresAt))"))
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                }
                Spacer(minLength: 6)
                Button(showsDetail ? String(localized: "Hide details") : String(localized: "Show details")) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        toggle(&expandedDetails, messageId)
                    }
                }
                .buttonStyle(.link)
                .font(.system(size: 11, weight: .medium))
                if state == "failed", !result.isEmpty {
                    noticeButton(String(localized: "Copy Error"), symbolName: "doc.on.doc") {
                        copy(result, id: "error-\(messageId)")
                    }
                }
            }
            .padding(.leading, 24)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(isPending ? K9Hue.amber.softFillColor.opacity(0.5) : K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(
                    isPending ? K9Hue.amber.borderColor : K9Surface.hairlineBorder(colorScheme),
                    lineWidth: isPending ? 1 : 0.5
                )
        )
    }

    private func resolveAction(_ action: WorkbenchAction, confirm: Bool) {
        guard let sessionId = session?.id else { return }
        Task { await store.resolveWorkbenchAction(action.id, in: sessionId, confirm: confirm) }
    }

    private func liveActivityRow(_ activity: WorkbenchActivity?, isStreamingResponse: Bool = false) -> some View {
        WorkbenchActivityRow(activity: activity, isStreamingResponse: isStreamingResponse)
    }

    private func referencedTasks(in turn: WorkbenchTurn) -> [TaskRecord] {
        var ids: [String] = turn.event?.taskId.map { [$0] } ?? []
        let sessionProject = session?.projectId.flatMap { id in store.projects.first(where: { $0.id == id }) }
        let preferredRepoKeys = Set(sessionProject?.repos.map(\.key) ?? [])
        let repoKeys = Set(store.allRepos.map(\.key))
        for message in turn.replies {
            if message.role == "tool" || message.role == "action",
               let taskId = message.action?.taskId ?? message.taskId {
                ids.append(taskId)
            } else if message.role == "assistant" {
                ids.append(
                    contentsOf: WorkbenchFormat.referencedTaskIds(
                        in: message.text,
                        tasks: store.allTasks,
                        preferredRepoKeys: preferredRepoKeys,
                        repoKeys: repoKeys
                    )
                )
            }
        }
        var seen: Set<String> = []
        var tasks: [TaskRecord] = []
        for id in ids where !seen.contains(id) {
            seen.insert(id)
            if let task = store.task(for: id) {
                tasks.append(task)
            }
            if tasks.count == 4 { break }
        }
        return tasks
    }

    private func referenceGrid(_ tasks: [TaskRecord]) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 240), spacing: 8, alignment: .leading)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(tasks) { task in
                taskCard(task)
            }
        }
        .padding(.top, 2)
    }

    private func taskCard(_ task: TaskRecord) -> some View {
        let cardId = "task-\(task.id)"
        let isHovered = hoveredItemId == cardId
        let isRunning = task.status == .running && task.clampedProgress > 0

        return Button {
            openSubConversation(task)
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: task.status.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(task.status.tone.symbolColor)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: 6) {
                        Text(task.displayBadgeTag)
                            .font(K9Type.code)
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(task.status.shortLabel)
                            .font(K9Type.captionSemibold)
                            .foregroundStyle(task.status.tone.textColor)
                            .lineLimit(1)
                    }
                    Text(task.title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if isRunning {
                        ProgressView(value: Double(task.clampedProgress), total: 100)
                            .progressViewStyle(.linear)
                            .controlSize(.mini)
                            .tint(task.status.tone.symbolColor)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.cardFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .strokeBorder(isHovered ? K9Surface.strongBorder(colorScheme) : K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.98))
        .onHover { hovering in
            setHovered(cardId, hovering)
        }
        .help(String(localized: "Show \(task.id)"))
    }

    private func noticeCard(_ message: WorkbenchMessage, turn: WorkbenchTurn, canAct: Bool) -> some View {
        let code = message.code ?? "failed"
        let hue: K9Hue? = code == "failed" ? .red : (code == "empty" || code == "refused" ? .amber : nil)
        let symbol: String = {
            switch code {
            case "failed": return "exclamationmark.octagon.fill"
            case "empty": return "questionmark.bubble"
            case "refused": return "hand.raised"
            case "stopped": return "stop.circle"
            case "step_limit": return "pause.circle"
            default: return "info.circle"
            }
        }()
        let title: String = {
            switch code {
            case "failed": return String(localized: "The request failed")
            case "empty": return String(localized: "The agent returned no reply")
            case "refused": return String(localized: "The model declined this request. Rephrase it, or start a new conversation.")
            case "stopped": return String(localized: "Stopped.")
            case "step_limit": return String(localized: "Paused after many rounds of tool calls. Send a message to let it continue.")
            case "truncated": return String(localized: "The reply was cut off at the output limit.")
            default: return message.text
            }
        }()
        let retry = outgoing(repeating: turn.user)
        let proceed = outgoing(repeating: turn.user, text: String(localized: "Continue"))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(hue?.symbolColor ?? K9TextColor.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(hue?.textColor ?? K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if code == "failed" && !message.text.isEmpty {
                Text(message.text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 24)
            }
            if canAct {
                HStack(spacing: 8) {
                    if code == "step_limit", let proceed {
                        noticeButton(String(localized: "Continue"), symbolName: "play.fill") {
                            submit(proceed)
                        }
                    } else if code != "truncated", let retry {
                        noticeButton(String(localized: "Retry"), symbolName: "arrow.clockwise") {
                            submit(retry)
                        }
                    }
                    if code == "failed" {
                        noticeButton(String(localized: "Copy Error"), symbolName: "doc.on.doc") {
                            copy(message.text, id: message.id)
                        }
                    }
                }
                .padding(.leading, 24)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .fill(hue.map { $0.softFillColor.opacity(0.7) } ?? K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                .strokeBorder(hue.map { $0.borderColor.opacity(0.7) } ?? K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func noticeButton(_ title: String, symbolName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            K9ActionButtonLabel(title: title, symbolName: symbolName, iconSize: 10, fontSize: 11.5)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!store.connectionState.isConnected || store.isSendingWorkbenchMessage)
    }

    private func copyButton(id: String, text: String) -> some View {
        let copied = copiedItemId == id
        return Button {
            copy(text, id: id)
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(copied ? K9Hue.green.symbolColor : K9TextColor.secondary)
                .frame(width: 22, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(K9Surface.subtleFill(colorScheme))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Copy"))
    }

    private var archivedBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "archivebox")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
            Text(String(localized: "This conversation is archived. Restore it to continue."))
                .font(.system(size: 12))
                .foregroundStyle(K9TextColor.secondary)
            Spacer(minLength: 8)
            if let session {
                Button {
                    Task { await store.setWorkbenchSessionArchived(session.id, archived: false) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Restore"), symbolName: "tray.and.arrow.up", iconSize: 10.5, fontSize: 11.5)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!store.connectionState.isConnected)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .frame(maxWidth: Self.columnWidth)
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .padding(.top, 6)
        .frame(maxWidth: .infinity)
    }

    private func useSuggestion(_ item: WorkbenchSuggestion) {
        if item.sendsImmediately {
            submit(WorkbenchOutgoing(text: item.title, taskIds: []))
        } else {
            store.workbenchDrafts[store.workbenchDraftKey(session?.id), default: WorkbenchDraft()].text = item.title
            focusRequest += 1
        }
    }

    private func submit(_ outgoing: WorkbenchOutgoing) {
        guard store.connectionState.isConnected, !store.isSendingWorkbenchMessage, !isBusy, !isArchived else { return }
        let target = session?.id
        Task { _ = await store.sendWorkbenchMessage(outgoing, to: target) }
    }

    private func outgoing(repeating message: WorkbenchMessage?, text: String? = nil) -> WorkbenchOutgoing? {
        guard let message else { return nil }
        return WorkbenchOutgoing(
            text: text ?? message.text,
            taskIds: message.taskIds ?? [],
            images: text == nil ? message.images ?? [] : []
        )
    }

    private func openSubConversation(_ task: TaskRecord) {
        store.openWorkbenchSubConversation(task.id)
    }

    private func copy(_ text: String, id: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(K9Motion.hoverEase) {
            copiedItemId = id
        }
        Task {
            try? await Task.sleep(for: .milliseconds(1500))
            if copiedItemId == id {
                withAnimation(K9Motion.hoverEase) {
                    copiedItemId = nil
                }
            }
        }
    }

    private func copyConversation(_ session: WorkbenchSessionSummary) {
        var lines: [String] = ["# \(session.title)", ""]
        for message in messages {
            switch message.role {
            case "user":
                let imageNames = (message.images ?? []).map { "[\($0.name)]" }
                lines.append("**\(String(localized: "You"))**: \(([message.text] + imageNames).filter { !$0.isEmpty }.joined(separator: " "))")
            case "assistant":
                lines.append("**\(String(localized: "K9 Agent"))**:\n\(message.text)")
            case "tool":
                let detail = message.text.isEmpty ? "" : " (\(message.text))"
                lines.append("- \(WorkbenchFormat.toolTitle(message.toolName ?? ""))\(detail)")
            case "action":
                if let action = message.action {
                    let state = WorkbenchFormat.actionStateTitle(action.effectiveState(at: Date()))
                    lines.append("- \(WorkbenchFormat.toolTitle(action.tool)) (\(action.summary)) · \(state)")
                }
            case "event":
                lines.append("> \(message.taskId ?? "") \(WorkbenchFormat.eventTitle(message.code))")
            default:
                if !message.text.isEmpty {
                    lines.append("> \(message.text)")
                }
            }
            lines.append("")
        }
        copy(lines.joined(separator: "\n"), id: "conversation")
    }

    private func setHovered(_ id: String, _ hovering: Bool) {
        withAnimation(K9Motion.hoverEase) {
            if hovering {
                hoveredItemId = id
            } else if hoveredItemId == id {
                hoveredItemId = nil
            }
        }
    }

    private func toggle(_ set: inout Set<String>, _ key: String) {
        if set.contains(key) {
            set.remove(key)
        } else {
            set.insert(key)
        }
    }
}
