import AppKit
import SwiftUI

struct WorkbenchAgentGlyph: View {
    let size: CGFloat
    var isActive: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isActive && !reduceMotion {
            mark
                .phaseAnimator([false, true]) { content, dimmed in
                    content.opacity(dimmed ? 0.45 : 1)
                } animation: { _ in
                    .easeInOut(duration: 0.9)
                }
        } else {
            mark
        }
    }

    private var mark: some View {
        Text(verbatim: "K9")
            .font(.system(size: size * 0.46, weight: .heavy))
            .tracking(-0.3)
            .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.88) : Color.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(colorScheme == .dark ? Color(white: 0.9) : Color(white: 0.12))
            )
            .accessibilityHidden(true)
    }
}

struct WorkbenchSuggestion: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbolName: String
    let sendsImmediately: Bool

    static var inspect: [WorkbenchSuggestion] {
        [
            WorkbenchSuggestion(
                id: "status",
                title: String(localized: "How is K9 doing right now?"),
                subtitle: String(localized: "Running, queued and stuck work at a glance"),
                symbolName: "gauge.with.dots.needle.33percent",
                sendsImmediately: true
            ),
            WorkbenchSuggestion(
                id: "stuck",
                title: String(localized: "Which tasks are stuck or failed, and why?"),
                subtitle: String(localized: "Reads task details and logs to find the cause"),
                symbolName: "exclamationmark.triangle",
                sendsImmediately: true
            ),
            WorkbenchSuggestion(
                id: "decisions",
                title: String(localized: "What is waiting on my decision?"),
                subtitle: String(localized: "Decisions, drafts and PRs ready to merge"),
                symbolName: "tray.full",
                sendsImmediately: true
            ),
            WorkbenchSuggestion(
                id: "logs",
                title: String(localized: "Anything unusual in the recent server log?"),
                subtitle: String(localized: "Scans the last few hundred log lines"),
                symbolName: "text.magnifyingglass",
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
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "verify",
                title: String(localized: "Verify PR # again"),
                subtitle: String(localized: "Queue an independent verification run"),
                symbolName: "checkmark.seal",
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "pause",
                title: String(localized: "Pause GitHub polling"),
                subtitle: String(localized: "Stop picking up new PRs and issues"),
                symbolName: "pause.circle",
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "sync",
                title: String(localized: "Sync with GitHub now"),
                subtitle: String(localized: "Run one polling pass right away"),
                symbolName: "arrow.triangle.2.circlepath",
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
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "eval",
                title: String(localized: "Evaluate a feature: "),
                subtitle: String(localized: "Run a read-only evaluation before implementing"),
                symbolName: "lightbulb.max",
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "local",
                title: String(localized: "Review local branch "),
                subtitle: String(localized: "Run verification and quality gates on a branch"),
                symbolName: "arrow.triangle.branch",
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "merge-local",
                title: String(localized: "Merge task "),
                subtitle: String(localized: "Merge a verified local branch into its base branch"),
                symbolName: "arrow.triangle.merge",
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

    private static let shortDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("Md")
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
        case "ask_maintainer": return String(localized: "Ask you")
        case "close_question": return String(localized: "Close a question")
        case "update_plan": return String(localized: "Update progress")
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
        case "read_skill": return String(localized: "Read skill")
        case "run_shell": return String(localized: "Run command")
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
        case "ask_maintainer", "close_question": return "questionmark.bubble"
        case "update_plan": return "checklist"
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
        case "read_skill": return "puzzlepiece.extension"
        case "run_shell": return "terminal"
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
        case "running": return .blue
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

    static func runDuration(_ milliseconds: Int) -> String {
        let minutes = Duration.seconds(max(60, (milliseconds / 60_000) * 60))
        return minutes.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    static func absence(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(seconds)).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 1, fractionalPart: .hide(rounded: .down))
        )
    }

    static func dayLabel(_ iso: String?, after previous: String?) -> String? {
        guard let date = K9Formatter.parseISO(iso), let earlier = K9Formatter.parseISO(previous),
              !Calendar.current.isDate(date, inSameDayAs: earlier)
        else { return nil }
        if Calendar.current.isDateInToday(date) {
            return String(localized: "Today")
        }
        if Calendar.current.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        return date.formatted(.dateTime.month(.wide).day())
    }

    static func time(_ iso: String?) -> String {
        K9Formatter.parseISO(iso).map(clockFormatter.string(from:)) ?? ""
    }

    static func dispatchTitle(_ message: WorkbenchMessage) -> String {
        switch message.toolName {
        case "dispatch_adhoc": return String(localized: "Task started")
        case "send_followup": return String(localized: "Follow-up sent to the agent")
        case "enqueue_pr", "enqueue_issue", "enqueue_local_branch": return String(localized: "Added to K9")
        case "fix_pr_ci": return String(localized: "CI fix started")
        case "implement_issue": return String(localized: "Implementation started")
        case "run_verify": return String(localized: "Independent verification started")
        case "run_interrogate": return String(localized: "Adversarial review started")
        case "create_issue": return String(localized: "Issue created")
        default: return String(localized: "Run started")
        }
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

    static func shortStamp(_ iso: String?) -> String {
        guard let date = K9Formatter.parseISO(iso) else { return "" }
        if Calendar.current.isDateInToday(date) {
            return clockFormatter.string(from: date)
        }
        if Calendar.current.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        return shortDayFormatter.string(from: date)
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

    private static let referencedTaskRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\b(PR|Issue)\s*#(\d+)(?:\s*@([a-z0-9][a-z0-9-]{0,31}))?"#,
        options: [.caseInsensitive]
    )

    private static let backtickTokenRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"`([A-Za-z0-9][A-Za-z0-9._@-]{1,160})`"#
    )

    static func referencedTaskIds(
        in text: String,
        tasks: [TaskRecord],
        preferredRepoKeys: Set<String>,
        repoKeys: Set<String>
    ) -> [String] {
        referencedTaskIds(
            in: text,
            index: WorkbenchTaskIndex(tasks: tasks),
            preferredRepoKeys: preferredRepoKeys,
            repoKeys: repoKeys
        )
    }

    fileprivate static func referencedTaskIds(
        in text: String,
        index: WorkbenchTaskIndex,
        preferredRepoKeys: Set<String>,
        repoKeys: Set<String>
    ) -> [String] {
        guard text.contains("#"), let regex = referencedTaskRegex else {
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
            let candidates = isPR
                ? (index.prsByNumber[number] ?? [])
                : (index.issuesByNumber[number] ?? [])
            if let repoKey,
               !candidates.contains(where: { $0.repoKey == repoKey }),
               repoKeys.contains(repoKey) || index.taskRepoKeys.contains(repoKey) {
                continue
            }
            guard let task = referencedTask(among: candidates, repoKey: repoKey, preferredRepoKeys: preferredRepoKeys),
                  !seen.contains(task.id) else { continue }
            seen.insert(task.id)
            ids.append(task.id)
        }
        return ids
    }

    static let taskLinkScheme = "k9task"

    static func taskId(fromLink url: URL) -> String? {
        guard url.scheme == taskLinkScheme else { return nil }
        let id = url.absoluteString.dropFirst(taskLinkScheme.count + 1)
        return id.isEmpty ? nil : String(id)
    }

    static func linkingTaskIds(in markdown: String, resolve: (String) -> TaskRecord?) -> String {
        guard markdown.contains("`"), let regex = backtickTokenRegex else {
            return markdown
        }
        var isInFence = false
        let lines = markdown.components(separatedBy: "\n").map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                isInFence.toggle()
                return line
            }
            guard !isInFence, line.contains("`") else { return line }
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            var result = ""
            var cursor = line.startIndex
            for match in regex.matches(in: line, range: range) {
                guard let whole = Range(match.range, in: line),
                      let inner = Range(match.range(at: 1), in: line),
                      let task = resolve(String(line[inner])) else { continue }
                result += line[cursor..<whole.lowerBound]
                result += "[\(task.workbenchReferenceLabel)](\(taskLinkScheme):\(task.id))"
                cursor = whole.upperBound
            }
            result += line[cursor...]
            return result
        }
        return lines.joined(separator: "\n")
    }

    static func linkedTaskIds(in markdown: String, resolve: (String) -> TaskRecord?) -> [String] {
        guard markdown.contains("`"), let regex = backtickTokenRegex else {
            return []
        }
        let range = NSRange(markdown.startIndex..<markdown.endIndex, in: markdown)
        return regex.matches(in: markdown, range: range).compactMap { match in
            Range(match.range(at: 1), in: markdown).flatMap { resolve(String(markdown[$0]))?.id }
        }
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

extension TaskRecord {
    var workbenchReferenceLabel: String {
        if isLocal {
            return number > 0 ? String(localized: "Local #\(String(number))") : displayNumber
        }
        if isFeatureEval {
            return number > 0 ? String(localized: "Evaluation #\(String(number))") : baseTaskId
        }
        return (isPR ? "PR #\(String(number))" : "Issue #\(String(number))") + repoLabelSuffix
    }
}

fileprivate struct WorkbenchTaskIndex {
    let tasksById: [String: TaskRecord]
    let prsByNumber: [Int: [TaskRecord]]
    let issuesByNumber: [Int: [TaskRecord]]
    let taskRepoKeys: Set<String>
    let structureFingerprint: Int

    init(tasks: [TaskRecord], structureFingerprint: Int? = nil) {
        var byId: [String: TaskRecord] = [:]
        byId.reserveCapacity(tasks.count)
        var prs: [Int: [TaskRecord]] = [:]
        var issues: [Int: [TaskRecord]] = [:]
        var repoKeys: Set<String> = []
        var hasher = Hasher()
        hasher.combine(tasks.count)
        for task in tasks {
            byId[task.id] = task
            if task.isPR {
                prs[task.number, default: []].append(task)
            } else if task.isIssue || task.isFeatureEval {
                issues[task.number, default: []].append(task)
            }
            if let key = task.repoKey {
                repoKeys.insert(key)
            }
            if structureFingerprint == nil {
                hasher.combine(task.id)
                hasher.combine(task.kind.rawValue)
                hasher.combine(task.number)
                hasher.combine(task.repoKey)
                hasher.combine(task.repoConfigured)
            }
        }
        self.tasksById = byId
        self.prsByNumber = prs
        self.issuesByNumber = issues
        self.taskRepoKeys = repoKeys
        self.structureFingerprint = structureFingerprint ?? hasher.finalize()
    }

    static func fingerprint(for tasks: [TaskRecord]) -> Int {
        var hasher = Hasher()
        hasher.combine(tasks.count)
        for task in tasks {
            hasher.combine(task.id)
            hasher.combine(task.kind.rawValue)
            hasher.combine(task.number)
            hasher.combine(task.repoKey)
            hasher.combine(task.repoConfigured)
        }
        return hasher.finalize()
    }
}

@MainActor
fileprivate final class WorkbenchDerivedCache {
    static let shared = WorkbenchDerivedCache()

    private struct LinkedMarkdownKey: Hashable {
        let structureFingerprint: Int
        let markdown: String
    }

    private struct TurnsKey: Hashable {
        let sessionId: String?
        let messagesFingerprint: Int
    }

    private struct InvolvedKey: Hashable {
        let sessionId: String?
        let projectId: String?
        let messagesFingerprint: Int
        let preferredRepoKeys: Set<String>
        let repoKeys: Set<String>
        let structureFingerprint: Int
    }

    private struct ExtractedInvolved {
        let orderedIds: [String]
        let actions: [(taskId: String, action: WorkbenchAction)]
    }

    private var cachedIndex: WorkbenchTaskIndex?
    private var linkedMarkdownCache: [LinkedMarkdownKey: String] = [:]
    private var turnsCache: [TurnsKey: [WorkbenchTurn]] = [:]
    private var involvedCache: [InvolvedKey: ExtractedInvolved] = [:]
    private var reportCache: [String: WorkbenchReportText] = [:]

    func taskIndex(for tasks: [TaskRecord]) -> WorkbenchTaskIndex {
        let fp = WorkbenchTaskIndex.fingerprint(for: tasks)
        if let cachedIndex, cachedIndex.structureFingerprint == fp {
            return cachedIndex
        }
        let next = WorkbenchTaskIndex(tasks: tasks, structureFingerprint: fp)
        cachedIndex = next
        return next
    }

    func messagesFingerprint(for messages: [WorkbenchMessage]) -> Int {
        var hasher = Hasher()
        hasher.combine(messages.count)
        for message in messages {
            hasher.combine(message.id)
            hasher.combine(message.role)
            hasher.combine(message.text.count)
            hasher.combine(message.taskId)
            hasher.combine(message.taskIds?.count ?? 0)
            hasher.combine(message.action?.id)
            hasher.combine(message.action?.state)
            hasher.combine(message.toolOk)
            hasher.combine(message.question)
        }
        return hasher.finalize()
    }

    func reportText(for markdown: String) -> WorkbenchReportText {
        if let cached = reportCache[markdown] {
            return cached
        }
        let report = WorkbenchReportText(markdown)
        if reportCache.count >= 256 {
            reportCache.removeAll(keepingCapacity: true)
        }
        reportCache[markdown] = report
        return report
    }

    func linkedMarkdown(for markdown: String, tasks: [TaskRecord]) -> String {
        guard markdown.contains("`") else { return markdown }
        let index = taskIndex(for: tasks)
        let key = LinkedMarkdownKey(structureFingerprint: index.structureFingerprint, markdown: markdown)
        if let cached = linkedMarkdownCache[key] {
            return cached
        }
        let linked = WorkbenchFormat.linkingTaskIds(in: markdown) { id in index.tasksById[id] }
        if linkedMarkdownCache.count >= 512 {
            linkedMarkdownCache.removeAll(keepingCapacity: true)
        }
        linkedMarkdownCache[key] = linked
        return linked
    }

    func turns(for sessionId: String?, messages: [WorkbenchMessage]) -> [WorkbenchTurn] {
        let key = TurnsKey(sessionId: sessionId, messagesFingerprint: messagesFingerprint(for: messages))
        if let cached = turnsCache[key] {
            return cached
        }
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
        if turnsCache.count >= 64 {
            turnsCache.removeAll(keepingCapacity: true)
        }
        turnsCache[key] = result
        return result
    }

    func involvedTasks(
        messages: [WorkbenchMessage],
        session: WorkbenchSessionSummary?,
        allTasks: [TaskRecord],
        projects: [ProjectSummary],
        allRepos: [RepoSummary],
        resolveLiveTask: (String) -> TaskRecord?,
        now: Date
    ) -> [WorkbenchInvolvedTask] {
        let sessionProject = session?.projectId.flatMap { id in projects.first(where: { $0.id == id }) }
        let preferredRepoKeys = Set(sessionProject?.repos.map(\.key) ?? [])
        let repoKeys = Set(allRepos.map(\.key))
        let index = taskIndex(for: allTasks)
        let key = InvolvedKey(
            sessionId: session?.id,
            projectId: session?.projectId,
            messagesFingerprint: messagesFingerprint(for: messages),
            preferredRepoKeys: preferredRepoKeys,
            repoKeys: repoKeys,
            structureFingerprint: index.structureFingerprint
        )

        let extracted: ExtractedInvolved
        if let cached = involvedCache[key] {
            extracted = cached
        } else {
            let resolveIndex: (String) -> TaskRecord? = { id in index.tasksById[id] }
            var ordered: [String] = []
            var actions: [(taskId: String, action: WorkbenchAction)] = []
            for message in messages.reversed() {
                var ids: [String] = []
                switch message.role {
                case "user":
                    ids = message.taskIds ?? []
                case "event", "tool":
                    ids = message.taskId.map { [$0] } ?? []
                case "action":
                    if let action = message.action, let id = action.taskId ?? message.taskId {
                        ids = [id]
                        actions.append((id, action))
                    }
                case "assistant":
                    ids = WorkbenchFormat.linkedTaskIds(in: message.text, resolve: resolveIndex)
                        + WorkbenchFormat.referencedTaskIds(
                            in: message.text,
                            index: index,
                            preferredRepoKeys: preferredRepoKeys,
                            repoKeys: repoKeys
                        )
                default:
                    break
                }
                ordered.append(contentsOf: ids)
            }
            let built = ExtractedInvolved(orderedIds: ordered, actions: actions)
            if involvedCache.count >= 64 {
                involvedCache.removeAll(keepingCapacity: true)
            }
            involvedCache[key] = built
            extracted = built
        }

        var pending: [String: WorkbenchAction] = [:]
        for entry in extracted.actions {
            if entry.action.effectiveState(at: now) == "pending", pending[entry.taskId] == nil {
                pending[entry.taskId] = entry.action
            }
        }
        let watched = Set(session?.watchedTaskIds ?? [])
        var seen: Set<String> = []
        var result: [WorkbenchInvolvedTask] = []
        for id in Array(pending.keys).sorted() + (session?.watchedTaskIds ?? []) + extracted.orderedIds where !seen.contains(id) {
            seen.insert(id)
            guard let task = resolveLiveTask(id) else { continue }
            result.append(WorkbenchInvolvedTask(task: task, pendingAction: pending[id], isWatched: watched.contains(id)))
        }
        return result
    }
}

struct WorkbenchInvolvedTask: Identifiable {
    let task: TaskRecord
    let pendingAction: WorkbenchAction?
    let isWatched: Bool

    var id: String { task.id }
}

extension K9Store {
    func workbenchInvolvedTasks(messages: [WorkbenchMessage], session: WorkbenchSessionSummary?, now: Date = Date()) -> [WorkbenchInvolvedTask] {
        WorkbenchDerivedCache.shared.involvedTasks(
            messages: messages,
            session: session,
            allTasks: allTasks,
            projects: projects,
            allRepos: allRepos,
            resolveLiveTask: { [self] id in task(for: id) },
            now: now
        )
    }
}

fileprivate struct WorkbenchTurn: Identifiable {
    let id: String
    let user: WorkbenchMessage?
    let event: WorkbenchMessage?
    let replies: [WorkbenchMessage]

    var finalReply: WorkbenchMessage? {
        replies.last(where: { $0.role == "assistant" })
    }

    var isReport: Bool {
        event != nil && finalReply != nil
    }

    var startedAt: String? {
        (user ?? event ?? replies.first)?.createdAt
    }

    var lastMessageId: String? {
        (replies.last ?? user ?? event)?.id
    }

    var question: WorkbenchQuestion? {
        replies.compactMap(\.question).last(where: \.isOpen)
    }
}

private enum WorkbenchSegment: Identifiable {
    case dispatch(WorkbenchMessage)
    case text(WorkbenchMessage)
    case notice(WorkbenchMessage)
    case action(WorkbenchMessage)
    case question(WorkbenchMessage)

    var id: String {
        switch self {
        case .dispatch(let message): return message.id
        case .text(let message): return message.id
        case .notice(let message): return message.id
        case .action(let message): return message.id
        case .question(let message): return message.id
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
            .font(.k9(.meta, weight: .medium))
            .foregroundStyle(K9TextColor.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

struct WorkbenchAgentView: View {
    @Bindable var store: K9Store
    var canShowTaskPanel: Bool = false
    var isSidePaneVisible: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focusRequest = 0
    @State private var renameDraft = ""
    @State private var copiedItemId: String?
    @State private var imageLightbox: K9ImageLightboxItem?
    @State private var externalDrop: WorkbenchDropBatch?
    @State private var isCanvasDropTargeted = false
    @State private var viewWidth: CGFloat = 780
    @FocusState private var isRenameFocused: Bool

    private static let columnWidth: CGFloat = 680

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
        store.isSendingWorkbenchMessage && store.pendingWorkbenchTargetSessionId == session?.id
            ? store.pendingWorkbenchMessage
            : nil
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

    private var viewing: WorkbenchViewing? {
        session == nil ? nil : store.workbenchViewing
    }

    var body: some View {
        conversationPage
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

    private var showsIntro: Bool {
        session == nil && pendingMessage == nil
    }

    private var conversationPage: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            if showsIntro {
                introView
            } else {
                conversation
                if isArchived {
                    archivedBar
                } else {
                    if !watchedTasks.isEmpty && !isSidePaneVisible {
                        monitorStrip(watchedTasks)
                            .frame(maxWidth: Self.columnWidth)
                            .padding(.horizontal, contentHorizontalPadding)
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity)
                    }
                    composer
                        .frame(maxWidth: Self.columnWidth)
                        .padding(.horizontal, contentHorizontalPadding)
                        .padding(.bottom, isCompactWidth ? 12 : 18)
                        .padding(.top, 8)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .background(K9Surface.canvasBackground(colorScheme))
        .overlay {
            if isCanvasDropTargeted {
                dropOverlay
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
        .environment(\.openURL, OpenURLAction { url in
            guard let taskId = WorkbenchFormat.taskId(fromLink: url) else { return .systemAction }
            store.openWorkbenchTask(taskId)
            return .handled
        })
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
        .onChange(of: showsIntro) {
            focusRequest += 1
        }
    }

    private var composer: some View {
        WorkbenchComposer(
            store: store,
            sessionId: session?.id,
            isBusy: isBusy,
            history: userHistory,
            focusRequest: focusRequest,
            externalDrop: externalDrop,
            onConsumeExternalDrop: { externalDrop = nil },
            viewing: viewing
        )
    }

    private var dropOverlay: some View {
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
                    .font(.k9Icon(11, weight: .semibold))
                Text(String(localized: "Drop to add to message"))
                    .font(.k9(.caption, weight: .medium))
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

    private var header: some View {
        HStack(alignment: .center, spacing: isCompactWidth ? 6 : 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                titleView
                    .layoutPriority(1)
                headerMeta
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            if isBusy {
                Button {
                    Task { await store.stopWorkbench(sessionId: session?.id) }
                } label: {
                    if isCompactWidth {
                        Image(systemName: "stop.fill")
                            .font(.k9Icon(10, weight: .semibold))
                            .frame(width: 14, height: 14)
                    } else {
                        K9ActionButtonLabel(title: String(localized: "Stop"), symbolName: "stop.fill", iconSize: 10)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(store.selectedTab == .workbench ? KeyboardShortcut(".", modifiers: [.command]) : nil)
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
                        .font(.k9Icon(13, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "Conversation actions"))
            }
            if canShowTaskPanel && !isSidePaneVisible {
                WorkbenchPanelToggle(store: store, isPanelVisible: false)
            }
        }
        .padding(.leading, isCompactWidth ? 12 : 24)
        .padding(.trailing, 10)
        .frame(height: WorkbenchPanelToggle.headerHeight)
    }

    @ViewBuilder
    private var titleView: some View {
        if isRenaming, let session {
            TextField(String(localized: "Conversation title"), text: $renameDraft)
                .textFieldStyle(.plain)
                .font(.k9(.headline, weight: .semibold))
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
            Text(session?.title ?? String(localized: "New Conversation"))
                .font(.k9(.headline, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .onTapGesture(count: 2) {
                    if let session, !session.isArchived {
                        store.renamingWorkbenchSessionId = session.id
                    }
                }
                .help(session == nil ? "" : String(localized: "Double-click to rename"))
        }
    }

    private var headerMeta: some View {
        let showsDetails = !isSidePaneVisible
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let session {
                if session.busy {
                    statusDot(Color.accentColor)
                    Text(String(localized: "Working"))
                } else if session.isArchived {
                    Image(systemName: "archivebox")
                        .font(.k9Icon(9.5, weight: .semibold))
                    Text(String(localized: "Archived"))
                }
                if showsDetails {
                    if session.busy || session.isArchived {
                        metaSeparator
                    }
                    Text(String(localized: "\(session.messageCount) messages"))
                    if let usage = session.usage, usage.calls > 0 {
                        metaSeparator
                        Text(verbatim: usage.costLabel)
                            .font(.k9(.meta, design: usage.isFullySubscription ? .default : .monospaced))
                            .help(usage.breakdownText)
                    }
                }
            } else if pendingMessage == nil, store.showsProjectSwitcher {
                WorkbenchNewConversationCaption(store: store)
            }
            if let provider = store.workbench.provider {
                if showsDetails || session == nil {
                    if session != nil || store.showsProjectSwitcher {
                        metaSeparator
                    }
                    Text(provider)
                        .help(String(localized: "Runs on the first ready Anthropic, Gemini or ChatGPT channel"))
                }
            } else {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.k9Icon(9.5, weight: .semibold))
                    .foregroundStyle(K9Hue.amber.symbolColor)
                Text(store.agentModelMissingText)
                    .foregroundStyle(K9Hue.amber.textColor)
                    .help(store.agentModelMissingHelp)
                if store.workbench.providerBudgetBlocked != true {
                    Button {
                        store.openSetupGuide(at: .connectModel)
                    } label: {
                        Text(String(localized: "Connect…"))
                            .font(.k9(.meta, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .font(.k9(.meta))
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
        WorkbenchTranscriptView(
            store: store,
            sessionId: session?.id,
            suppressInlineApprovals: false,
            columnWidth: Self.columnWidth,
            horizontalPadding: contentHorizontalPadding,
            topPadding: isCompactWidth ? 14 : 22,
            showsTopFade: true,
            onOpenTask: { task in
                store.openWorkbenchTask(task.id)
            },
            onOpenTaskView: { taskId, view in
                store.openWorkbenchTask(taskId, view: view)
            },
            onWriteOwn: {
                focusRequest += 1
            },
            onOpenImageLightbox: { item in
                imageLightbox = item
            }
        )
    }

    private var introView: some View {
        let suggestions = WorkbenchSuggestion.inspect
            + Array((store.scopeHasGitHubRepo ? WorkbenchSuggestion.dispatch : WorkbenchSuggestion.localDispatch).prefix(2))
        return GeometryReader { geo in
            ScrollView(.vertical) {
                VStack(alignment: .center, spacing: 0) {
                    VStack(spacing: 10) {
                        WorkbenchAgentGlyph(size: 40)
                        Text(String(localized: "workbench.intro.title", defaultValue: "Ask K9 Agent"))
                            .font(.k9(.title, weight: .semibold))
                            .padding(.top, 6)
                        Text(String(localized: "Ask about any task, run or log, or tell it what to start. Before it merges, closes, publishes or removes anything, it asks you to confirm."))
                            .font(.k9(.body))
                            .foregroundStyle(K9TextColor.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 440)
                    }
                    composer
                        .padding(.top, 24)
                    K9FlowLayout(spacing: 8, lineSpacing: 8, centersLines: true) {
                        ForEach(suggestions) { item in
                            suggestionChip(item)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 16)
                }
                .frame(maxWidth: Self.columnWidth)
                .padding(.horizontal, contentHorizontalPadding)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
    }

    private func suggestionChip(_ item: WorkbenchSuggestion) -> some View {
        WorkbenchSuggestionChipView(
            title: chipTitle(item),
            subtitle: item.subtitle,
            symbolName: item.symbolName,
            isDisabled: !store.connectionState.isConnected || store.isSendingWorkbenchMessage,
            colorScheme: colorScheme
        ) {
            useSuggestion(item)
        }
    }

    private func chipTitle(_ item: WorkbenchSuggestion) -> String {
        let title = item.title.trimmingCharacters(in: .whitespaces)
        guard !item.sendsImmediately else { return title }
        let stem = title.hasSuffix(":") || title.hasSuffix("：") ? String(title.dropLast()) : title
        return stem + "…"
    }

    private func monitorStrip(_ tasks: [TaskRecord]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "eye")
                    .font(.k9Icon(10, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                Text(String(localized: "Monitoring"))
                    .font(.k9(.meta, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                Text(String(localized: "The agent reports back when these finish"))
                    .font(.k9(.meta, weight: .medium))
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
        WorkbenchMonitorRowView(task: task, colorScheme: colorScheme) {
            store.openWorkbenchTask(task.id)
        }
    }

    private var archivedBar: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "archivebox")
                .font(.k9Icon(12, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
            Text(String(localized: "This conversation is archived. Restore it to continue."))
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
            Spacer(minLength: 8)
            if let session {
                Button {
                    Task { await store.setWorkbenchSessionArchived(session.id, archived: false) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Restore"), symbolName: "tray.and.arrow.up", iconSize: 10.5)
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
            case "question":
                if let question = message.question {
                    lines.append("> \(String(localized: "Waiting for you")): \(question.title)")
                    lines += question.items.enumerated().map { "> \($0.offset + 1). \($0.element.text)" }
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
}

struct WorkbenchTranscriptView: View {
    @Bindable var store: K9Store
    let sessionId: String?
    var compact: Bool = false
    var suppressInlineApprovals: Bool = false
    var columnWidth: CGFloat = 680
    var horizontalPadding: CGFloat = 24
    var topPadding: CGFloat = 22
    var showsTopFade: Bool = true
    var onOpenTask: (TaskRecord) -> Void
    var onOpenTaskView: ((String, WorkbenchTaskView) -> Void)? = nil
    var onWriteOwn: (() -> Void)? = nil
    var onOpenInWorkbench: (() -> Void)? = nil
    var onOpenImageLightbox: ((K9ImageLightboxItem) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedSteps: Set<String> = []
    @State private var expandedDetails: Set<String> = []
    @State private var copiedItemId: String?
    @State private var lastScrolledSessionId: String?
    @State private var landingTask: Task<Void, Never>?
    @State private var readingPlace = WorkbenchReadingPlace()
    @State private var shownTurnLimit = Self.turnPage
    @State private var isUserScrolling = false
    @State private var expandedUserMessages: Set<String> = []
    @State private var openedReports: Set<String> = []
    @State private var visibleQuestions: Set<String> = []
    @State private var isFollowing = true
    @State private var isFarFromEnd = false
    @State private var isAppActive = NSApp.isActive

    private static let turnPage = 60
    private static let bottomAnchor = "workbench-bottom"

    private var session: WorkbenchSessionSummary? {
        guard let sessionId else { return nil }
        return store.workbench.sessions.first(where: { $0.id == sessionId })
    }

    private var messages: [WorkbenchMessage] {
        sessionId.flatMap { store.workbenchMessagesBySessionId[$0] } ?? []
    }

    private var isLoading: Bool {
        guard let session else { return false }
        return store.workbenchMessagesBySessionId[session.id] == nil && session.messageCount > 0
    }

    private var isBusy: Bool {
        session?.busy ?? false
    }

    private var isArchived: Bool {
        session?.isArchived ?? false
    }

    private var pendingMessage: String? {
        guard store.isSendingWorkbenchMessage,
              store.pendingWorkbenchTargetSessionId == sessionId
        else { return nil }
        return store.pendingWorkbenchMessage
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

    private var turns: [WorkbenchTurn] {
        WorkbenchDerivedCache.shared.turns(for: session?.id, messages: messages)
    }

    private var watchedSessionId: String? {
        guard isAppActive, !messages.isEmpty, store.activeViewedWorkbenchSessionId == sessionId else { return nil }
        return sessionId
    }

    private var awayMark: WorkbenchAwayMark? {
        compact ? nil : sessionId.flatMap { store.workbenchAwayMarks[$0] }
    }

    var body: some View {
        let allTurns = turns
        let superseded = supersededReportIds(allTurns)
        let hiddenCount = max(0, allTurns.count - shownTurnLimit)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 14 : 22) {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 32)
                    }
                    if hiddenCount > 0 {
                        Button(String(localized: "Show earlier messages")) {
                            showEarlier(than: allTurns[hiddenCount].id, proxy: proxy)
                        }
                        .buttonStyle(.link)
                        .font(.k9(.caption, weight: .medium))
                        .frame(maxWidth: .infinity)
                    }
                    ForEach(Array(allTurns.enumerated().dropFirst(hiddenCount)), id: \.element.id) { index, turn in
                        turnView(
                            turn,
                            previous: index > 0 ? allTurns[index - 1] : nil,
                            isLast: index == allTurns.count - 1,
                            isSuperseded: superseded.contains(turn.id)
                        )
                    }
                    if let pendingMessage {
                        VStack(alignment: .leading, spacing: 10) {
                            userBubble(text: pendingMessage, createdAt: nil, id: "pending", images: store.pendingWorkbenchImages)
                            agentShell(isLive: true) {
                                liveActivityRow(nil)
                            }
                        }
                    } else if (isBusy || liveStream != nil) && allTurns.isEmpty {
                        agentShell(isLive: isBusy) {
                            if let stream = liveStream, !stream.text.isEmpty {
                                K9MarkdownBody(markdown: linkingTaskIds(stream.text))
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
                        .frame(height: 13)
                        .id(Self.bottomAnchor)
                }
                .frame(maxWidth: columnWidth, alignment: .leading)
                .padding(.horizontal, horizontalPadding)
                .padding(.top, topPadding)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollPhaseChange { _, newPhase in
                let scrolling = newPhase == .tracking || newPhase == .interacting || newPhase == .decelerating
                if isUserScrolling != scrolling {
                    isUserScrolling = scrolling
                }
            }
            .onScrollGeometryChange(for: WorkbenchScrollPosition.self) { geometry in
                WorkbenchScrollPosition(geometry)
            } action: { old, new in
                noteScroll(from: old, to: new)
            }
            .onScrollGeometryChange(for: CGSize.self) { geometry in
                CGSize(width: geometry.containerSize.width.rounded(), height: geometry.containerSize.height.rounded())
            } action: { old, new in
                let place = readingPlace.hold(whenWidthBecomes: new.width, viewportHeight: new.height)
                if isFollowing {
                    settleAtEnd(proxy)
                } else if old.width != new.width, let place, new.height > 0 {
                    settle {
                        proxy.scrollTo(WorkbenchReadingPlace.markerId(place.id), anchor: UnitPoint(x: 0, y: place.top / new.height))
                    }
                }
            }
            .overlay(alignment: .top) {
                if showsTopFade {
                    LinearGradient(
                        colors: [
                            K9Surface.canvasBackground(colorScheme),
                            K9Surface.canvasBackground(colorScheme).opacity(0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 14)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                floatingControls(allTurns, proxy: proxy)
            }
            .environment(\.openURL, OpenURLAction { url in
                guard let taskId = WorkbenchFormat.taskId(fromLink: url),
                      let task = store.task(for: taskId)
                else { return .systemAction }
                onOpenTask(task)
                return .handled
            })
            .onAppear {
                lastScrolledSessionId = sessionId
                land(proxy)
            }
            .onChange(of: sessionId) { previousSessionId, nextSessionId in
                if let previousSessionId {
                    store.clearWorkbenchAwayMark(previousSessionId)
                }
                lastScrolledSessionId = nextSessionId
                openedReports = []
                visibleQuestions = []
                shownTurnLimit = Self.turnPage
                land(proxy)
            }
            .onChange(of: watchedSessionId, initial: true) { previous, current in
                if let previous, previous != current {
                    store.noteWorkbenchSessionRead(previous)
                }
                guard let current else { return }
                let hadMark = awayMark != nil
                store.arriveAtWorkbenchSession(current)
                if awayMark != nil, !hadMark {
                    land(proxy)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                isAppActive = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                isAppActive = false
            }
            .onChange(of: messages.last?.id) {
                if let watchedSessionId {
                    store.noteWorkbenchSessionRead(watchedSessionId)
                }
            }
            .onChange(of: allTurns.last(where: \.isReport)?.id) { previousId, _ in
                if let previousId, !isFollowing {
                    openedReports.insert(previousId)
                }
            }
            .onChange(of: messages.count) { oldCount, _ in
                if lastScrolledSessionId != sessionId || oldCount == 0 {
                    lastScrolledSessionId = sessionId
                    land(proxy)
                } else {
                    follow(proxy, animated: true)
                }
            }
            .onChange(of: session?.activity) {
                follow(proxy, animated: true)
            }
            .onChange(of: liveStream?.text) {
                follow(proxy, animated: false)
            }
            .onChange(of: pendingMessage) {
                if pendingMessage != nil {
                    isFollowing = true
                }
                follow(proxy, animated: false)
            }
        }
    }

    private func supersededReportIds(_ turns: [WorkbenchTurn]) -> Set<String> {
        var newer: Set<String> = []
        var result: Set<String> = []
        for turn in turns.reversed() where turn.isReport {
            guard let taskId = turn.event?.taskId else { continue }
            if !newer.insert(taskId).inserted {
                result.insert(turn.id)
            }
        }
        return result
    }

    private func noteScroll(from old: WorkbenchScrollPosition, to new: WorkbenchScrollPosition) {
        if old.width != new.width || readingPlace.isHeld {
            return
        }
        if new.distanceFromEnd <= 1 {
            if !isFollowing {
                isFollowing = true
            }
        } else if isFollowing, new.offset < old.offset, new.distanceFromEnd > old.distanceFromEnd {
            isFollowing = false
        }
        let far = new.distanceFromEnd >= 10
        if isFarFromEnd != far {
            isFarFromEnd = far
        }
    }

    private func follow(_ proxy: ScrollViewProxy, animated: Bool) {
        guard isFollowing else { return }
        if animated {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
        }
    }

    private func land(_ proxy: ScrollViewProxy) {
        landingTask?.cancel()
        let away = awayMark.flatMap { mark in
            zip(turns, turns.dropFirst()).first(where: { $0.0.lastMessageId == mark.messageId })?.1.id
        }
        if let away {
            reveal(away)
        }
        isFollowing = away == nil
        func scroll() {
            if let away {
                proxy.scrollTo(away, anchor: .top)
            } else {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
        }
        settle(scroll)
    }

    private func reveal(_ turnId: String) {
        let all = turns
        guard let index = all.firstIndex(where: { $0.id == turnId }) else { return }
        shownTurnLimit = max(shownTurnLimit, all.count - index + 1)
    }

    private func showEarlier(than turnId: String, proxy: ScrollViewProxy) {
        isFollowing = false
        shownTurnLimit += Self.turnPage
        settle {
            proxy.scrollTo(turnId, anchor: UnitPoint(x: 0, y: 0.15))
        }
    }

    private func settleAtEnd(_ proxy: ScrollViewProxy) {
        settle {
            proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
        }
    }

    private func settle(_ scroll: @escaping () -> Void) {
        landingTask?.cancel()
        landingTask = Task { @MainActor in
            await Task.yield()
            if Task.isCancelled { return }
            scroll()
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
                if isUserScrolling { break }
                scroll()
            }
            landingTask = nil
            readingPlace.release()
        }
    }

    @ViewBuilder
    private func floatingControls(_ turns: [WorkbenchTurn], proxy: ScrollViewProxy) -> some View {
        let asking = turns.last(where: { $0.question != nil })
        let hiddenQuestion = asking?.question.flatMap { visibleQuestions.contains($0.id) ? nil : $0 }
        HStack(alignment: .center, spacing: 8) {
            if let asking, let question = hiddenQuestion, !isLoading {
                WorkbenchFloatingButton(
                    text: waitingText(question),
                    actionTitle: String(localized: "Go to the question"),
                    symbolName: nil,
                    dotColor: K9Hue.amber.symbolColor
                ) {
                    if asking.id == turns.last?.id {
                        isFollowing = true
                        settleAtEnd(proxy)
                    } else {
                        isFollowing = false
                        reveal(asking.id)
                        settle {
                            proxy.scrollTo(question.id, anchor: .center)
                        }
                    }
                }
                .transition(.opacity)
            }
            if isFarFromEnd && !isFollowing {
                WorkbenchFloatingButton(
                    text: compact || hiddenQuestion != nil ? nil : String(localized: "Jump to latest"),
                    actionTitle: nil,
                    symbolName: "arrow.down",
                    dotColor: nil
                ) {
                    isFollowing = true
                    settleAtEnd(proxy)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .animation(K9Motion.hoverEase, value: hiddenQuestion?.id)
        .animation(K9Motion.hoverEase, value: isFarFromEnd && !isFollowing)
    }

    private func waitingText(_ question: WorkbenchQuestion) -> String {
        if let task = question.taskId.flatMap({ store.task(for: $0) }) {
            return String(localized: "\(task.workbenchReferenceLabel) is waiting for your answer")
        }
        return String(localized: "K9 is waiting for your answer")
    }

    private var metaSeparator: some View {
        Text(verbatim: "·")
            .foregroundStyle(K9TextColor.tertiary.opacity(0.7))
    }

    private func turnView(_ turn: WorkbenchTurn, previous: WorkbenchTurn?, isLast: Bool, isSuperseded: Bool) -> some View {
        let isLive = isLast && isBusy
        let stream = isLast ? liveStream : nil
        let away = awayMark.flatMap { mark in previous?.lastMessageId == mark.messageId ? mark : nil }
        return VStack(alignment: .leading, spacing: compact ? 14 : 16) {
            Color.clear
                .frame(height: 0)
                .id(WorkbenchReadingPlace.markerId(turn.id))
                .onGeometryChange(for: CGPoint.self) { geometry in
                    CGPoint(
                        x: geometry.bounds(of: .scrollView)?.width.rounded() ?? 0,
                        y: geometry.frame(in: .scrollView).minY.rounded()
                    )
                } action: { place in
                    readingPlace.note(turn.id, top: place.y, width: place.x)
                }
                .onDisappear {
                    readingPlace.forget(turn.id)
                }
                .padding(.bottom, compact ? -14 : -16)
            if let away {
                WorkbenchTranscriptDivider(
                    text: String(localized: "While you were away · \(WorkbenchFormat.absence(away.seconds))"),
                    showsLine: true
                )
                .padding(.vertical, 4)
            } else if !compact, let day = WorkbenchFormat.dayLabel(turn.startedAt, after: previous?.startedAt) {
                WorkbenchTranscriptDivider(text: day)
            }
            if let user = turn.user {
                userBubble(
                    text: user.text,
                    createdAt: user.createdAt,
                    id: user.id,
                    taskIds: user.taskIds ?? [],
                    images: user.images ?? []
                )
            }
            if let event = turn.event {
                if turn.isReport {
                    reportBlock(turn, event: event, isLast: isLast, isLive: isLive, isSuperseded: isSuperseded, stream: stream)
                } else {
                    eventRow(event)
                    if !turn.replies.isEmpty || isLive || stream != nil {
                        agentBlock(turn, isLast: isLast, isLive: isLive, liveStream: stream)
                    }
                }
            } else if !turn.replies.isEmpty || isLive || stream != nil {
                agentBlock(turn, isLast: isLast, isLive: isLive, liveStream: stream)
            }
        }
    }

    private func reportBlock(
        _ turn: WorkbenchTurn,
        event: WorkbenchMessage,
        isLast: Bool,
        isLive: Bool,
        isSuperseded: Bool,
        stream: WorkbenchLiveStream?
    ) -> some View {
        let report = WorkbenchDerivedCache.shared.reportText(for: turn.finalReply?.text ?? "")
        let isFolded = isSuperseded && !openedReports.contains(turn.id)
        return VStack(alignment: .leading, spacing: 8) {
            reportMeta(event)
            if isSuperseded {
                WorkbenchFoldedReport(
                    title: WorkbenchReportText.inline(linkingTaskIds(report.summary)),
                    isExpanded: !isFolded,
                    compact: compact,
                    hangsChevron: horizontalPadding >= 20
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        toggle(&openedReports, turn.id)
                    }
                }
            } else if let headline = report.headline {
                Text(WorkbenchReportText.inline(linkingTaskIds(headline)))
                    .font(.k9(compact ? .headline : .title, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if !isFolded {
                if !isSuperseded {
                    liveStatusLine(event)
                }
                agentBlock(turn, isLast: isLast, isLive: isLive, liveStream: stream, report: report)
            } else {
                ForEach(turn.replies.filter { $0.question?.isOpen == true }) { message in
                    if let question = message.question {
                        questionCard(question)
                    }
                }
            }
        }
    }

    private func reportMeta(_ event: WorkbenchMessage) -> some View {
        let isTrouble = event.code != "finished" && event.code != "action_done"
        let facts = [
            event.engines.flatMap { $0.isEmpty ? nil : ListFormatter.localizedString(byJoining: $0) },
            event.durationMs.map(WorkbenchFormat.runDuration),
            WorkbenchFormat.time(event.createdAt)
        ].compactMap { $0 }
        return HStack(alignment: .center, spacing: 8) {
            taskReference(event)
            if isTrouble {
                HStack(alignment: .center, spacing: 4) {
                    Image(systemName: WorkbenchFormat.eventSymbol(event.code))
                        .font(.k9Icon(11, weight: .semibold))
                        .foregroundStyle(WorkbenchFormat.eventHue(event.code)?.symbolColor ?? K9TextColor.tertiary)
                    Text(WorkbenchFormat.eventTitle(event.code))
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(WorkbenchFormat.eventHue(event.code)?.textColor ?? K9TextColor.secondary)
                }
                .fixedSize()
            } else if let toolName = event.toolName {
                Text(WorkbenchFormat.toolTitle(toolName))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize()
            }
            Text(facts.joined(separator: " · "))
                .font(.k9(.caption))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private func taskReference(_ message: WorkbenchMessage) -> some View {
        if let task = message.taskId.flatMap({ store.task(for: $0) }) {
            WorkbenchTaskPill(task: task, isOpen: !compact && store.selectedWorkbenchTaskId == task.id) {
                onOpenTask(task)
            }
        } else if let taskId = message.taskId {
            Text(taskId)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder
    private func liveStatusLine(_ event: WorkbenchMessage) -> some View {
        if let task = event.taskId.flatMap({ store.task(for: $0) }),
           let reported = event.taskStatus,
           task.status.rawValue != reported {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.k9Icon(10, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(String(localized: "Now: \(task.workbenchStatusText)"))
                    .font(.k9(.caption))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
            }
        }
    }

    private func questionCard(_ question: WorkbenchQuestion) -> some View {
        WorkbenchQuestionCard(
            store: store,
            question: question,
            sessionId: sessionId ?? "",
            canAnswer: store.connectionState.isConnected && !isBusy && !isArchived && !store.isSendingWorkbenchMessage,
            compact: compact,
            onOpenView: onOpenTaskView,
            onWriteOwn: onWriteOwn
        )
        .id(question.id)
        .onScrollVisibilityChange(threshold: 0.3) { isVisible in
            if isVisible {
                visibleQuestions.insert(question.id)
            } else {
                visibleQuestions.remove(question.id)
            }
        }
        .onDisappear {
            visibleQuestions.remove(question.id)
        }
    }

    private func userBubble(
        text: String,
        createdAt: String?,
        id: String,
        taskIds: [String] = [],
        images: [WorkbenchMessageImage] = []
    ) -> some View {
        let hasCopyableText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasFooterMeta = createdAt != nil || hasCopyableText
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
            Spacer(minLength: compact ? 24 : 48)
            K9MaxWidthContainer(maxWidth: compact ? 310 : 560, alignment: .trailing) {
                WorkbenchHoverFooterContainer(
                    alignment: .trailing,
                    spacing: 4,
                    hasFooter: hasFooterMeta,
                    overlapsNext: true,
                    forceShowFooter: copiedItemId == id,
                    reduceMotion: reduceMotion
                ) {
                    if !images.isEmpty {
                        WorkbenchImageTiles(images: images) { index in
                            onOpenImageLightbox?(
                                K9ImageLightboxItem(
                                    urls: images.map(\.url),
                                    initialIndex: index,
                                    titles: images.map(\.name)
                                )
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
                                .font(.k9(compact ? .caption : .body))
                                .lineSpacing(compact ? 2.5 : 3)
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
                                            .font(.k9Icon(9, weight: .semibold))
                                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                                    }
                                    .font(.k9(.caption, weight: .medium))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, compact ? 11 : 14)
                        .padding(.vertical, compact ? 7 : 9)
                        .background(
                            RoundedRectangle(cornerRadius: compact ? 13 : 16, style: .continuous)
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
                } pinned: {
                    EmptyView()
                } footer: {
                    HStack(alignment: .center, spacing: 8) {
                        if let createdAt {
                            Text(WorkbenchFormat.clock(createdAt))
                                .font(.k9(.meta))
                                .monospacedDigit()
                                .foregroundStyle(K9TextColor.tertiary)
                        }
                        if hasCopyableText {
                            K9MessageCopyButton(
                                text: text,
                                compact: compact,
                                helpText: String(localized: "Copy message"),
                                isCopied: copiedBinding,
                                onCopy: { copy(text, id: id) }
                            )
                        }
                    }
                    .padding(.trailing, 4)
                    .frame(height: compact ? 20 : 24)
                }
            }
        }
    }

    private func eventRow(_ event: WorkbenchMessage) -> some View {
        let hue = WorkbenchFormat.eventHue(event.code)
        let title = [WorkbenchFormat.eventTitle(event.code), event.toolName.map(WorkbenchFormat.toolTitle)]
            .compactMap { $0 }
            .joined(separator: " · ")
        return HStack(alignment: .center, spacing: 8) {
            taskReference(event)
            if let hue, hue != .green {
                Image(systemName: WorkbenchFormat.eventSymbol(event.code))
                    .font(.k9Icon(11, weight: .semibold))
                    .foregroundStyle(hue.symbolColor)
            }
            Text(title)
                .font(.k9(.caption))
                .foregroundStyle(hue == .red ? K9Hue.red.textColor : K9TextColor.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(WorkbenchFormat.time(event.createdAt))
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize()
        }
    }

    private func dispatchRow(_ message: WorkbenchMessage) -> some View {
        HStack(alignment: .center, spacing: 8) {
            taskReference(message)
            Text(WorkbenchFormat.dispatchTitle(message))
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(WorkbenchFormat.time(message.createdAt))
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize()
        }
    }

    private func attachedTaskChip(_ task: TaskRecord) -> some View {
        Button {
            onOpenTask(task)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: task.status.symbolName)
                    .font(.k9Icon(9.5, weight: .semibold))
                    .foregroundStyle(task.status.tone.symbolColor)
                Text(task.workbenchReferenceLabel)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Text(task.status.shortLabel)
                    .font(.k9(.micro, weight: .semibold))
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

    private func agentWho(time: String?, duration: Int?, isLive: Bool) -> some View {
        HStack(alignment: .center, spacing: 7) {
            WorkbenchAgentGlyph(size: compact ? 16 : 18, isActive: isLive)
            Text(String(localized: "K9 Agent"))
                .font(.k9(.caption, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
            if let time, !time.isEmpty {
                Text(time)
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
            }
            if let duration {
                Text(verbatim: "·")
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(String(localized: "Took \(WorkbenchFormat.duration(duration))"))
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
            }
            Spacer(minLength: 4)
        }
    }

    private func agentShell<Content: View>(isLive: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if compact {
                agentWho(time: nil, duration: nil, isLive: isLive)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func agentBlock(
        _ turn: WorkbenchTurn,
        isLast: Bool,
        isLive: Bool,
        liveStream: WorkbenchLiveStream? = nil,
        report: WorkbenchReportText? = nil
    ) -> some View {
        let segments = segments(for: turn, report: report)
        let steps = steps(for: turn)
        let stepsKey = "steps-\(turn.id)"
        let replyText = turn.replies.filter { $0.role == "assistant" }.map(\.text).joined(separator: "\n\n")
        let duration = turn.replies.last(where: { $0.role == "assistant" && $0.durationMs != nil })?.durationMs
        let replyId = "reply-\(turn.id)"
        let isStreamingResponse = liveStream?.phase == "writing" && !(liveStream?.text.isEmpty ?? true)
        let hasFooter = !replyText.isEmpty && !isLive
        let copiedBinding = Binding<Bool>(
            get: { copiedItemId == replyId },
            set: { isCopied in
                if !isCopied && copiedItemId == replyId {
                    copiedItemId = nil
                }
            }
        )

        return VStack(alignment: .leading, spacing: 4) {
            WorkbenchHoverFooterContainer(
                alignment: .leading,
                spacing: compact ? 8 : 10,
                hasFooter: hasFooter,
                overlapsNext: steps.isEmpty && hasFooter,
                forceShowFooter: copiedItemId == replyId,
                reduceMotion: reduceMotion
            ) {
                if compact, report == nil {
                    agentWho(
                        time: turn.replies.first.map { WorkbenchFormat.clock($0.createdAt) },
                        duration: duration,
                        isLive: isLive
                    )
                }
                ForEach(segments) { segment in
                    segmentView(segment, turn: turn, isLast: isLast, report: report)
                }
                if let liveStream, !liveStream.text.isEmpty {
                    K9MarkdownBody(markdown: linkingTaskIds(liveStream.text))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if isLive {
                    liveActivityRow(session?.activity, isStreamingResponse: isStreamingResponse)
                }
            } pinned: {
                if !steps.isEmpty {
                    stepsButton(steps, key: stepsKey)
                }
            } footer: {
                if hasFooter {
                    HStack(alignment: .center, spacing: 6) {
                        K9MessageCopyButton(
                            text: replyText,
                            compact: compact,
                            helpText: String(localized: "Copy response"),
                            isCopied: copiedBinding,
                            onCopy: { copy(replyText, id: replyId) }
                        )
                        if !compact, report == nil {
                            Text(
                                [
                                    WorkbenchFormat.time(turn.replies.last?.createdAt),
                                    duration.map { String(localized: "Took \(WorkbenchFormat.duration($0))") }
                                ]
                                .compactMap { $0 }
                                .joined(separator: " · ")
                            )
                            .font(.k9(.meta))
                            .monospacedDigit()
                            .foregroundStyle(K9TextColor.tertiary)
                        }
                    }
                    .frame(height: compact ? 20 : 24)
                    .padding(.leading, steps.isEmpty ? -4 : 0)
                }
            }
            if expandedSteps.contains(stepsKey) {
                stepsList(steps)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func linkingTaskIds(_ markdown: String) -> String {
        WorkbenchDerivedCache.shared.linkedMarkdown(for: markdown, tasks: store.allTasks)
    }

    private func segments(for turn: WorkbenchTurn, report: WorkbenchReportText?) -> [WorkbenchSegment] {
        var result: [WorkbenchSegment] = []
        for message in turn.replies {
            switch message.role {
            case "tool":
                if isDispatch(message) {
                    result.append(.dispatch(message))
                }
            case "error":
                result.append(.notice(message))
            case "action":
                result.append(.action(message))
            case "question":
                result.append(.question(message))
            default:
                if report == nil || message.id == turn.finalReply?.id {
                    result.append(.text(message))
                }
            }
        }
        let now = Date()
        func rank(_ segment: WorkbenchSegment) -> Int {
            switch segment {
            case .question: return 3
            case .action(let message) where message.action?.effectiveState(at: now) == "pending": return 2
            case .action, .dispatch: return report == nil ? 0 : 1
            default: return 0
            }
        }
        return (0...3).flatMap { level in result.filter { rank($0) == level } }
    }

    private func steps(for turn: WorkbenchTurn) -> [WorkbenchMessage] {
        turn.replies.filter { message in
            if message.role == "tool" {
                return !isDispatch(message)
            }
            return turn.isReport && message.role == "assistant" && message.id != turn.finalReply?.id
        }
    }

    private func isDispatch(_ message: WorkbenchMessage) -> Bool {
        guard message.toolOk == true, message.taskId != nil, let name = message.toolName else { return false }
        return name != "watch_task" && WorkbenchFormat.dispatchTools.contains(name)
    }

    @ViewBuilder
    private func segmentView(_ segment: WorkbenchSegment, turn: WorkbenchTurn, isLast: Bool, report: WorkbenchReportText?) -> some View {
        switch segment {
        case .dispatch(let message):
            dispatchRow(message)
        case .text(let message):
            let text = report?.body ?? message.text
            if !text.isEmpty {
                K9MarkdownBody(markdown: linkingTaskIds(text))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if message.code == "interrupted" {
                Text(String(localized: "Stopped here to read your next message"))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        case .notice(let message):
            noticeCard(message, turn: turn, canAct: isLast && !isBusy && !isArchived)
        case .action(let message):
            if let action = message.action {
                actionCard(action, messageId: message.id)
            }
        case .question(let message):
            if let question = message.question {
                questionCard(question)
            }
        }
    }

    private func stepsButton(_ steps: [WorkbenchMessage], key: String) -> some View {
        let tools = steps.filter { $0.role == "tool" }
        return WorkbenchStepsHeaderButton(
            stepCount: steps.count,
            failures: tools.filter { $0.toolOk == false }.count,
            totalMs: tools.compactMap(\.durationMs).reduce(0, +),
            isExpanded: expandedSteps.contains(key)
        ) {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                toggle(&expandedSteps, key)
            }
        }
    }

    private func stepsList(_ steps: [WorkbenchMessage]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                if step.role == "tool" {
                    stepRow(step)
                } else {
                    Text(step.text)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 16)
                        .padding(.vertical, 5)
                }
            }
        }
        .padding(.vertical, 2)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(K9Surface.hairlineBorder(colorScheme))
                .frame(width: 1)
                .padding(.leading, 5)
        }
        .transition(.opacity)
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
                    .font(.k9Icon(10.5, weight: .semibold))
                    .foregroundStyle(ok ? (isAction ? Color.primary : K9TextColor.secondary) : K9Hue.red.symbolColor)
                    .frame(width: 16)
                Text(WorkbenchFormat.toolTitle(name))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(ok ? Color.primary : K9Hue.red.textColor)
                    .fixedSize()
                if !tool.text.isEmpty {
                    Text(tool.text)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(ok ? K9TextColor.tertiary : K9Hue.red.textColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(tool.text)
                }
                Spacer(minLength: 6)
                if isAction && ok {
                    K9StatusBadge(text: String(localized: "Changed"), tone: .blue)
                }
                if !ok {
                    K9StatusBadge(text: String(localized: "Failed"), tone: .red)
                }
                if let durationMs = tool.durationMs, durationMs >= 100 {
                    Text(WorkbenchFormat.duration(durationMs))
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                if let linkedTask {
                    Button(String(localized: "Open")) {
                        onOpenTask(linkedTask)
                    }
                    .buttonStyle(.link)
                    .font(.k9(.meta, weight: .medium))
                    .help(String(localized: "Show \(linkedTask.id)"))
                }
                if tool.detail != nil {
                    Button {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            toggle(&expandedDetails, tool.id)
                        }
                    } label: {
                        Image(systemName: showsDetail ? "chevron.up" : "chevron.down")
                            .font(.k9Icon(9.5, weight: .semibold))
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
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 5)
    }

    private func detailBox(_ text: String, id: String) -> some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                Text(text)
                    .font(.k9(.meta, design: .monospaced))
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
                let resolvedState = action.effectiveState(at: Date())
                if suppressInlineApprovals {
                    sideChatActionRow(action, state: resolvedState)
                } else {
                    actionCardBody(action, state: resolvedState, messageId: messageId)
                }
            }
        } else if suppressInlineApprovals {
            sideChatActionRow(action, state: action.state)
        } else if action.state == "running" || action.state == "failed" {
            actionCardBody(action, state: action.state, messageId: messageId)
        } else {
            settledActionRow(action, messageId: messageId)
        }
    }

    private func readableSummary(_ action: WorkbenchAction) -> String {
        guard let taskId = action.taskId, action.summary.hasPrefix(taskId) else { return action.summary }
        return String(action.summary.dropFirst(taskId.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
    }

    private func settledActionRow(_ action: WorkbenchAction, messageId: String) -> some View {
        let showsDetail = expandedDetails.contains(messageId)
        let summary = readableSummary(action)
        let result = action.result?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                if let task = action.taskId.flatMap({ store.task(for: $0) }) {
                    WorkbenchTaskPill(task: task, isOpen: !compact && store.selectedWorkbenchTaskId == task.id) {
                        onOpenTask(task)
                    }
                }
                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        toggle(&expandedDetails, messageId)
                    }
                } label: {
                    HStack(alignment: .center, spacing: 6) {
                        Text(verbatim: "\(WorkbenchFormat.toolTitle(action.tool)) · \(WorkbenchFormat.actionStateTitle(action.state))")
                            .font(.k9(.caption))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.k9Icon(9, weight: .semibold))
                            .rotationEffect(.degrees(showsDetail ? 90 : 0))
                    }
                    .foregroundStyle(K9TextColor.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showsDetail ? String(localized: "Hide details") : String(localized: "Show details"))
            }
            if showsDetail {
                VStack(alignment: .leading, spacing: 6) {
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 24)
                    }
                    detailBox(action.detail, id: "detail-\(messageId)")
                    if !result.isEmpty {
                        detailBox(result, id: "result-\(messageId)")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sideChatActionRow(_ action: WorkbenchAction, state: String) -> some View {
        if state == "pending" {
            Button {
                onOpenInWorkbench?()
            } label: {
                HStack(alignment: .center, spacing: 7) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.k9Icon(11, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                    Text(String(localized: "Action requires confirmation in Workbench"))
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.right")
                        .font(.k9Icon(10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                        .fill(K9Surface.subtleFill(colorScheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(String(localized: "Open in Workbench"))
        } else {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: WorkbenchFormat.toolSymbol(action.tool))
                    .font(.k9Icon(10.5, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                Text(WorkbenchFormat.toolTitle(action.tool))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                K9StatusBadge(text: WorkbenchFormat.actionStateTitle(state), tone: WorkbenchFormat.actionStateTone(state))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(K9Surface.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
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
        let subtitle = task?.title ?? action.label
        let summary = action.preview?.isEmpty == false ? "" : readableSummary(action)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                K9StatusBadge(text: WorkbenchFormat.actionStateTitle(state), tone: tone)
                Spacer(minLength: 6)
                if state == "running" {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 16, height: 16)
                }
                if isPending {
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.k9Icon(10, weight: .medium))
                        Text(String(localized: "Expires \(WorkbenchFormat.clock(action.expiresAt))"))
                            .monospacedDigit()
                    }
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                }
            }
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: WorkbenchFormat.toolSymbol(action.tool))
                    .font(.k9Icon(12.5, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                Text(WorkbenchFormat.toolTitle(action.tool))
                    .font(.k9(.headline, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                if let task {
                    Button(task.workbenchReferenceLabel) {
                        onOpenTask(task)
                    }
                    .buttonStyle(.link)
                    .font(.k9(.body, weight: .medium))
                    .help(String(localized: "Show \(task.id)"))
                }
            }
            .padding(.top, 10)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
            }
            VStack(alignment: .leading, spacing: 6) {
                if !summary.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "arrow.right")
                            .font(.k9Icon(9.5, weight: .semibold))
                            .foregroundStyle(K9TextColor.tertiary)
                        Text(summary)
                            .font(.k9(.meta, design: .monospaced))
                            .foregroundStyle(K9TextColor.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let preview = action.preview, !preview.isEmpty {
                    ScrollView {
                        Text(preview)
                            .font(.k9(.caption))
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
                }
                if !result.isEmpty, state == "failed" || state == "expired" || state == "cancelled" {
                    Text(result)
                        .font(.k9(.meta, design: state == "failed" ? Font.Design.monospaced : Font.Design.default))
                        .foregroundStyle(state == "failed" ? K9Hue.red.textColor : K9TextColor.secondary)
                        .textSelection(.enabled)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if showsDetail {
                    detailBox(action.detail, id: "detail-\(messageId)")
                    if state == "confirmed", !result.isEmpty {
                        detailBox(result, id: "result-\(messageId)")
                    }
                }
            }
            .padding(.top, 10)
            HStack(alignment: .center, spacing: 8) {
                Button(showsDetail ? String(localized: "Hide details") : String(localized: "Show details")) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        toggle(&expandedDetails, messageId)
                    }
                }
                .buttonStyle(.borderless)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                if state == "failed", !result.isEmpty {
                    noticeButton(String(localized: "Copy Error"), symbolName: "doc.on.doc") {
                        copy(result, id: "error-\(messageId)")
                    }
                }
                Spacer(minLength: 6)
                if isPending {
                    Button(String(localized: "Cancel")) {
                        resolveAction(action, confirm: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(!canResolve)
                    .help(String(localized: "Don't run this action"))
                    Button(String(localized: "Confirm")) {
                        resolveAction(action, confirm: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(!canResolve)
                    .help(String(localized: "Run this action now"))
                }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
                .shadow(color: Color.black.opacity(isPending ? (colorScheme == .dark ? 0.32 : 0.08) : 0), radius: 8, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func resolveAction(_ action: WorkbenchAction, confirm: Bool) {
        guard let sessionId else { return }
        Task { await store.resolveWorkbenchAction(action.id, in: sessionId, confirm: confirm) }
    }

    private func liveActivityRow(_ activity: WorkbenchActivity?, isStreamingResponse: Bool = false) -> some View {
        WorkbenchActivityRow(activity: activity, isStreamingResponse: isStreamingResponse)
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
                    .font(.k9Icon(11.5, weight: .semibold))
                    .foregroundStyle(hue?.symbolColor ?? K9TextColor.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(hue?.textColor ?? K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if code == "failed" && !message.text.isEmpty {
                Text(message.text)
                    .font(.k9(.meta, design: .monospaced))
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
            K9ActionButtonLabel(title: title, symbolName: symbolName, iconSize: 10)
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
                .font(.k9Icon(10.5, weight: .medium))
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

    private func submit(_ outgoing: WorkbenchOutgoing) {
        guard store.connectionState.isConnected, !store.isSendingWorkbenchMessage, !isBusy, !isArchived else { return }
        let target = sessionId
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

    private func toggle(_ set: inout Set<String>, _ key: String) {
        if set.contains(key) {
            set.remove(key)
        } else {
            set.insert(key)
        }
    }
}

private struct WorkbenchSuggestionChipView: View {
    let title: String
    let subtitle: String
    let symbolName: String
    let isDisabled: Bool
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: symbolName)
                    .font(.k9Icon(11, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(title)
                    .font(.k9(.caption))
                    .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(
                Capsule()
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .overlay(
                Capsule()
                    .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.97))
        .disabled(isDisabled)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(subtitle)
    }
}

private struct WorkbenchScrollPosition: Equatable {
    let width: Int
    let offset: Int
    let distanceFromEnd: Int

    init(_ geometry: ScrollGeometry) {
        let end = geometry.contentSize.height + geometry.contentInsets.bottom - geometry.containerSize.height
        width = Int(geometry.containerSize.width.rounded())
        offset = Int((geometry.contentOffset.y / 24).rounded())
        distanceFromEnd = Int((max(0, end - geometry.contentOffset.y) / 24).rounded())
    }
}

@MainActor
private final class WorkbenchReadingPlace {
    private var width: CGFloat = 0
    private var tops: [String: CGFloat] = [:]
    private var held: (id: String, top: CGFloat)?

    var isHeld: Bool {
        held != nil
    }

    nonisolated static func markerId(_ turnId: String) -> String {
        "place-\(turnId)"
    }

    func note(_ id: String, top: CGFloat, width: CGFloat) {
        if self.width == 0 {
            self.width = width
        }
        guard width == self.width else { return }
        tops[id] = top
    }

    func forget(_ id: String) {
        tops[id] = nil
    }

    func hold(whenWidthBecomes newWidth: CGFloat, viewportHeight: CGFloat) -> (id: String, top: CGFloat)? {
        guard newWidth != width else { return held }
        if held == nil {
            let onScreen = tops.filter { $0.value >= 0 && $0.value < viewportHeight * 0.85 }
            held = (onScreen.min { $0.value < $1.value } ?? tops.filter { $0.value < 0 }.max { $0.value < $1.value })
                .map { ($0.key, $0.value) }
        }
        if let place = held, place.top < 0, width > 0 {
            held = (place.id, place.top * width / newWidth)
        }
        width = newWidth
        tops = [:]
        return held
    }

    func release() {
        held = nil
    }
}

private struct WorkbenchFoldedReport: View {
    let title: AttributedString
    let isExpanded: Bool
    let compact: Bool
    let hangsChevron: Bool
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.k9Icon(9.5, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12)
                    .padding(.leading, hangsChevron ? -18 : 0)
                Text(title)
                    .font(.k9(compact ? .caption : .body, weight: .medium))
                    .lineLimit(isExpanded ? 2 : 1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(isHovered || isExpanded ? Color.primary : K9TextColor.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(isExpanded ? String(localized: "Hide this earlier report") : String(localized: "Show this earlier report"))
    }
}

private struct WorkbenchFloatingButton: View {
    let text: String?
    let actionTitle: String?
    let symbolName: String?
    let dotColor: Color?
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 7) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.k9Icon(10.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.secondary)
                }
                if let text {
                    Text(text)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                if let actionTitle {
                    Text(actionTitle)
                        .foregroundStyle(Color.accentColor)
                        .fixedSize()
                }
            }
            .font(.k9(.caption, weight: .medium))
            .padding(.horizontal, text == nil ? 9 : 13)
            .frame(minHeight: 30)
            .background {
                ZStack {
                    Capsule()
                        .fill(K9Surface.canvasBackground(colorScheme))
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.4 : 0.12), radius: 8, y: 2)
                    Capsule()
                        .fill(isHovered ? K9Surface.hoverFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                }
            }
            .overlay(
                Capsule()
                    .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.97))
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(actionTitle ?? String(localized: "Jump to latest"))
        .accessibilityLabel([text, actionTitle].compactMap { $0 }.joined(separator: ", ").isEmpty
            ? String(localized: "Jump to latest")
            : [text, actionTitle].compactMap { $0 }.joined(separator: ", "))
    }
}

private struct WorkbenchHoverFooterContainer<Content: View, Pinned: View, Footer: View>: View {
    let alignment: HorizontalAlignment
    let spacing: CGFloat
    let hasFooter: Bool
    let overlapsNext: Bool
    let forceShowFooter: Bool
    let reduceMotion: Bool
    @ViewBuilder let content: () -> Content
    @ViewBuilder let pinned: () -> Pinned
    @ViewBuilder let footer: () -> Footer

    @State private var isHovered = false

    var body: some View {
        let showsFooter = (isHovered || forceShowFooter) && hasFooter
        VStack(alignment: alignment, spacing: spacing) {
            content()
            HStack(alignment: .center, spacing: 8) {
                pinned()
                footer()
                    .opacity(showsFooter ? 1 : 0)
                    .allowsHitTesting(showsFooter)
                    .accessibilityHidden(!showsFooter)
                    .animation(reduceMotion ? nil : K9Motion.hoverEase, value: showsFooter)
            }
        }
        .contentShape(Rectangle())
        .background(
            WorkbenchHoverTrackingView { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHovered = hovering
                }
            }
        )
        .padding(.bottom, overlapsNext ? -12 : 0)
    }
}

private struct WorkbenchHoverTrackingView: NSViewRepresentable {
    let onHoverChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onHoverChange = onHoverChange
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onHoverChange = onHoverChange
    }

    final class TrackingView: NSView {
        var onHoverChange: ((Bool) -> Void)?
        private var trackingArea: NSTrackingArea?
        private var isHovering = false

        override var isOpaque: Bool { false }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                setHovering(false, async: true)
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self
            )
            addTrackingArea(area)
            trackingArea = area
            syncCurrentHover()
        }

        override func mouseEntered(with event: NSEvent) {
            setHovering(true, async: false)
        }

        override func mouseExited(with event: NSEvent) {
            setHovering(false, async: false)
        }

        private func syncCurrentHover() {
            guard let window, window.isKeyWindow else {
                setHovering(false, async: true)
                return
            }
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            setHovering(visibleRect.contains(point), async: true)
        }

        private func setHovering(_ next: Bool, async: Bool) {
            guard isHovering != next else { return }
            isHovering = next
            if async {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isHovering == next else { return }
                    self.onHoverChange?(next)
                }
            } else {
                onHoverChange?(next)
            }
        }
    }
}

private struct WorkbenchMonitorRowView: View {
    let task: TaskRecord
    let colorScheme: ColorScheme
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        let isActive = [TaskStatus.queued, .triaging, .running].contains(task.status)
        let step = isActive ? task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 8) {
                Group {
                    if isActive {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: task.status.symbolName)
                            .font(.k9Icon(11, weight: .semibold))
                            .foregroundStyle(task.status.tone.symbolColor)
                    }
                }
                .frame(width: 16, height: 16)
                Text(task.workbenchReferenceLabel)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Text(task.title)
                    .font(.k9(.caption))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                if let step, !step.isEmpty {
                    Text(step)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 280, alignment: .trailing)
                        .help(step)
                }
                Text(task.status.shortLabel)
                    .font(.k9(.meta, weight: .semibold))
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
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(String(localized: "Show \(task.id)"))
    }
}

private struct WorkbenchStepsHeaderButton: View {
    let stepCount: Int
    let failures: Int
    let totalMs: Int
    let isExpanded: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.k9Icon(9.5, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12)
                Text(String(localized: "\(stepCount) steps"))
                    .fixedSize()
                if failures > 0 {
                    Text(String(localized: "\(failures) failed"))
                        .fontWeight(.medium)
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize()
                }
                if totalMs >= 100 {
                    Text(WorkbenchFormat.duration(totalMs))
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .font(.k9(.meta))
            .foregroundStyle(isHovered ? Color.primary : K9TextColor.tertiary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(isExpanded ? String(localized: "Hide steps") : String(localized: "Show steps"))
    }
}
