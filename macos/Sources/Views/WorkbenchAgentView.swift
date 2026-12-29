import AppKit
import SwiftUI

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
                symbolName: "text.alignleft",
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
                symbolName: "pause",
                sendsImmediately: false
            ),
            WorkbenchSuggestion(
                id: "sync",
                title: String(localized: "Sync with GitHub now"),
                subtitle: String(localized: "Run one polling pass right away"),
                symbolName: "arrow.clockwise",
                sendsImmediately: false
            )
        ]
    }

    static var localDispatch: [WorkbenchSuggestion] {
        [
            WorkbenchSuggestion(
                id: "task",
                title: String(localized: "Start a new task: "),
                subtitle: String(localized: "Start an ad-hoc implementation run on a fresh branch"),
                symbolName: "play",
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

    static func toolTitle(_ name: String) -> String {
        switch name {
        case "get_overview": return String(localized: "System Overview")
        case "list_tasks": return String(localized: "Task List")
        case "get_task": return String(localized: "Task Details")
        case "read_logs": return String(localized: "Server Log")
        case "watch_task": return String(localized: "Monitor Task")
        case "ask_maintainer": return String(localized: "Ask You")
        case "close_question": return String(localized: "Close Question")
        case "update_plan": return String(localized: "Update Progress")
        case "enqueue_pr": return String(localized: "Add PR")
        case "enqueue_issue": return String(localized: "Add Issue")
        case "enqueue_local_branch": return String(localized: "Add Local Branch")
        case "start_task": return String(localized: "Run Task")
        case "implement_issue": return String(localized: "Implement Issue")
        case "rerun_task": return String(localized: "Rerun Task")
        case "send_followup": return String(localized: "Send Follow-up")
        case "run_verify": return String(localized: "Independent Verification")
        case "run_interrogate": return String(localized: "Adversarial Review")
        case "scan_comments": return String(localized: "Rescan Comments")
        case "stop_task": return String(localized: "Stop Run")
        case "hold_task": return String(localized: "Hold Task")
        case "unhold_task": return String(localized: "Resume Task")
        case "archive_task": return String(localized: "Archive Task")
        case "unarchive_task": return String(localized: "Restore Task")
        case "skip_task": return String(localized: "Skip Task")
        case "close_task": return String(localized: "Close on GitHub")
        case "set_task_autonomy": return String(localized: "Set Task Autonomy")
        case "set_polling": return String(localized: "Set Polling")
        case "sync_now": return String(localized: "Sync Now")
        case "discover_git_repos": return String(localized: "Scan Git Repositories")
        case "add_repositories": return String(localized: "Add Repositories")
        case "list_repo_files": return String(localized: "List Files")
        case "read_repo_file": return String(localized: "Read File")
        case "read_skill": return String(localized: "Read Skill")
        case "run_shell": return String(localized: "Run Command")
        case "search_repo": return String(localized: "Search Repository")
        case "run_git_read": return String(localized: "Git History")
        case "get_project_context": return String(localized: "Project Context")
        case "get_settings": return String(localized: "Read Settings")
        case "update_settings": return String(localized: "Update Settings")
        case "upsert_project": return String(localized: "Save Project")
        case "remove_project": return String(localized: "Remove Project")
        case "upsert_repository": return String(localized: "Save Repository")
        case "remove_repository": return String(localized: "Remove Repository")
        case "upsert_api_provider": return String(localized: "Save API Provider")
        case "remove_api_provider": return String(localized: "Remove API Provider")
        case "upsert_engine": return String(localized: "Save Engine")
        case "remove_engine": return String(localized: "Remove Engine")
        case "create_simulator": return String(localized: "Create Simulator")
        case "get_project_document": return String(localized: "Read Project Doc")
        case "update_project_document": return String(localized: "Update Project Doc")
        case "draft_project_document": return String(localized: "Draft Project Doc")
        case "capture_rex_tail": return String(localized: "Read Terminal Output")
        case "open_rex_tab": return String(localized: "Open Rex Terminal")
        case "list_ci_runs": return String(localized: "List CI Runs")
        case "get_ci_run_details": return String(localized: "CI Run Details")
        case "fix_pr_ci": return String(localized: "Fix PR CI")
        case "cancel_fix_ci": return String(localized: "Cancel CI Fix")
        case "approve_pr_workflows": return String(localized: "Approve PR Workflows")
        case "create_issue": return String(localized: "Create Issue")
        case "create_feature_eval": return String(localized: "Create Evaluation")
        case "approve_evaluation": return String(localized: "Approve Evaluation")
        case "reject_evaluation": return String(localized: "Reject Evaluation")
        case "test_evaluation": return String(localized: "Test Evaluation")
        case "dispatch_adhoc": return String(localized: "New Task")
        case "get_task_comments": return String(localized: "Read Task Comments")
        case "mark_comments_read": return String(localized: "Mark Comments Read")
        case "get_followup_history": return String(localized: "Follow-up History")
        case "refresh_decision_brief": return String(localized: "Refresh Decision Brief")
        case "publish_draft": return String(localized: "Publish Draft")
        case "regenerate_draft": return String(localized: "Regenerate Draft")
        case "dismiss_draft": return String(localized: "Dismiss Draft")
        case "create_pr": return String(localized: "Create PR")
        case "merge_pr": return String(localized: "Merge PR")
        case "merge_local_task": return String(localized: "Merge Locally")
        case "cancel_auto_merge": return String(localized: "Cancel Auto-Merge")
        case "babysit_pr": return String(localized: "Monitor PR")
        case "triage_review_threads": return String(localized: "Triage Review Threads")
        case "reply_review_thread": return String(localized: "Reply to Review Thread")
        case "restack_stack": return String(localized: "Restack PR Stack")
        case "ship_stack": return String(localized: "Merge Stack")
        case "start_preview": return String(localized: "Start Preview")
        case "stop_preview": return String(localized: "Stop Preview")
        case "install_on_device": return String(localized: "Install on Device")
        case "run_gc": return String(localized: "Clean Worktrees")
        case "audit_disk": return String(localized: "Audit Disk Usage")
        case "clean_disk": return String(localized: "Clean Disk")
        case "get_lessons": return String(localized: "Read Memory")
        case "get_api_usage": return String(localized: "API Usage")
        default: return String(localized: "Other Step")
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
        case "enqueue_pr": return "arrow.triangle.pull"
        case "create_pr": return "arrow.up.doc.fill"
        case "enqueue_issue": return "smallcircle.filled.circle"
        case "enqueue_local_branch": return "arrow.triangle.branch"
        case "start_task", "dispatch_adhoc", "start_preview": return "play.fill"
        case "implement_issue": return "hammer.fill"
        case "rerun_task", "refresh_decision_brief", "regenerate_draft", "sync_now": return "arrow.clockwise"
        case "send_followup", "get_followup_history": return "ellipsis.bubble"
        case "run_verify": return "checkmark.seal"
        case "run_interrogate": return "person.fill.questionmark"
        case "scan_comments": return "text.magnifyingglass"
        case "stop_task", "cancel_fix_ci", "stop_preview": return "stop.fill"
        case "hold_task": return "pause.circle"
        case "unhold_task": return "play.circle"
        case "test_evaluation": return "hand.tap"
        case "archive_task": return "archivebox"
        case "unarchive_task": return "arrow.uturn.backward.circle"
        case "skip_task": return "forward.end"
        case "close_task": return "xmark.octagon"
        case "approve_evaluation", "approve_pr_workflows": return "checkmark.circle.fill"
        case "reject_evaluation": return "xmark.circle"
        case "cancel_auto_merge": return "clock.badge.xmark"
        case "dismiss_draft", "remove_project", "remove_repository", "remove_api_provider", "remove_engine": return "xmark"
        case "set_task_autonomy": return "dial.medium"
        case "set_polling": return "arrow.triangle.2.circlepath"
        case "discover_git_repos", "search_repo": return "magnifyingglass"
        case "add_repositories", "create_issue": return "plus"
        case "upsert_repository": return "shippingbox"
        case "list_repo_files": return "folder"
        case "read_repo_file", "get_project_document": return "doc.text"
        case "read_skill": return "puzzlepiece.extension"
        case "run_shell": return "apple.terminal"
        case "run_git_read": return "clock.arrow.circlepath"
        case "get_project_context", "upsert_project": return "square.stack.3d.up"
        case "get_settings", "update_settings": return "gearshape"
        case "run_gc", "clean_disk": return "trash"
        case "upsert_api_provider": return "cpu"
        case "upsert_engine": return "engine.combustion"
        case "create_simulator": return "iphone"
        case "update_project_document": return "pencil"
        case "draft_project_document": return "sparkles"
        case "capture_rex_tail", "open_rex_tab": return "terminal"
        case "list_ci_runs", "get_ci_run_details": return "gearshape.2"
        case "create_feature_eval": return "lightbulb.max"
        case "fix_pr_ci": return "wrench.and.screwdriver.fill"
        case "publish_draft": return "paperplane.fill"
        case "get_task_comments", "triage_review_threads": return "bubble.left.and.bubble.right"
        case "mark_comments_read": return "checkmark.bubble"
        case "merge_pr", "merge_local_task", "ship_stack": return "arrow.triangle.merge"
        case "reply_review_thread": return "arrowshape.turn.up.left"
        case "restack_stack": return "square.stack"
        case "install_on_device": return "iphone.and.arrow.forward"
        case "audit_disk": return "internaldrive"
        case "get_lessons": return "brain"
        case "get_api_usage": return "chart.bar"
        default: return "ellipsis.curlybraces"
        }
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
        return K9Formatter.formatDay(iso)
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
        return K9Formatter.formatDuration(milliseconds: max(0, Int(now.timeIntervalSince(date) * 1000)))
    }

    static func activityLabel(_ activity: WorkbenchActivity?) -> String {
        if activity?.phase == "compacting" {
            return String(localized: "Summarizing earlier messages…")
        }
        guard let activity, activity.phase == "tool", let name = activity.toolName else {
            return String(localized: "Thinking…")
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
            guard number <= 0 else { return String(localized: "Local #\(String(number))") }
            return branchName.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Local Branch")
        }
        if isFeatureEval {
            return number > 0 ? String(localized: "Evaluation #\(String(number))") : String(localized: "Evaluation")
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
        let baseRootPaths: [String]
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
    private var cachedIndexVersion: Int?
    private var linkedMarkdownCache: [LinkedMarkdownKey: String] = [:]
    private var turnsCache: [TurnsKey: [WorkbenchTurn]] = [:]
    private var involvedCache: [InvolvedKey: ExtractedInvolved] = [:]
    private var reportCache: [String: WorkbenchReportText] = [:]

    func taskIndex(for tasks: [TaskRecord], version: Int) -> WorkbenchTaskIndex {
        if let cachedIndex, cachedIndexVersion == version {
            return cachedIndex
        }
        cachedIndexVersion = version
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

    func linkedMarkdown(for markdown: String, tasks: [TaskRecord], version: Int, baseRoots: [URL] = []) -> String {
        guard !markdown.isEmpty else { return markdown }
        let index = taskIndex(for: tasks, version: version)
        let key = LinkedMarkdownKey(
            structureFingerprint: index.structureFingerprint,
            baseRootPaths: baseRoots.map(\.path),
            markdown: markdown
        )
        if let cached = linkedMarkdownCache[key] {
            return cached
        }
        let linked = K9AgentLinkResolver.linkifyMarkdown(markdown, baseRoots: baseRoots) { id in
            guard let task = index.tasksById[id] else { return nil }
            return "[\(task.workbenchReferenceLabel)](\(WorkbenchFormat.taskLinkScheme):\(task.id))"
        }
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
        tasksVersion: Int,
        projects: [ProjectSummary],
        allRepos: [RepoSummary],
        resolveLiveTask: (String) -> TaskRecord?,
        now: Date
    ) -> [WorkbenchInvolvedTask] {
        let sessionProject = session?.projectId.flatMap { id in projects.first(where: { $0.id == id }) }
        let preferredRepoKeys = Set(sessionProject?.repos.map(\.key) ?? [])
        let repoKeys = Set(allRepos.map(\.key))
        let index = taskIndex(for: allTasks, version: tasksVersion)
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
            tasksVersion: tasksVersion,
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
        guard let projectId = store.newWorkbenchProjectId(taskIds: taskIds),
              let name = store.projects.first(where: { $0.id == projectId })?.name
        else {
            return String(localized: "Not bound to a project")
        }
        return String(localized: "New conversation in \(name)")
    }

    var body: some View {
        Text(caption)
            .font(.k9(.meta))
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
    @State private var imageLightbox: K9ImageLightboxItem?
    @State private var externalDrop: WorkbenchDropBatch?
    @State private var isCanvasDropTargeted = false
    @State private var viewWidth: CGFloat = 780
    @FocusState private var isRenameFocused: Bool

    private static let columnWidth: CGFloat = K9Layout.readingWidth

    private var isCompactWidth: Bool {
        viewWidth < 520
    }

    private var contentHorizontalPadding: CGFloat {
        K9Layout.pageGutter(for: viewWidth)
    }

    private var session: WorkbenchSessionSummary? {
        store.selectedWorkbenchSession
    }

    private var messages: [WorkbenchMessage] {
        store.selectedWorkbenchMessages ?? []
    }

    private var isCompacting: Bool {
        session.map { store.compactingWorkbenchSessionIds.contains($0.id) } ?? false
    }

    private var isBusy: Bool {
        ((session?.busy ?? false) || isCompacting) && store.connectionState != .serverStopped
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

    private var awaitsSession: Bool {
        store.selectedWorkbenchSessionId != nil
            && session == nil
            && store.snapshot == nil
            && pendingMessage == nil
    }

    private var showsIntro: Bool {
        session == nil && pendingMessage == nil && !awaitsSession
    }

    private var lacksModel: Bool {
        store.snapshot != nil && store.workbench.provider == nil
    }

    private var sessionBaseRoots: [URL] {
        var extraTaskIds = session?.watchedTaskIds ?? []
        if let selectedTaskId = store.selectedWorkbenchTaskId {
            extraTaskIds.insert(selectedTaskId, at: 0)
        }
        return store.candidateFileRoots(
            taskIds: extraTaskIds,
            projectId: session?.projectId
        )
    }

    private var conversationPage: some View {
        VStack(spacing: 0) {
            header
            if awaitsSession {
                awaitedSession
            } else if showsIntro {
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
                    if lacksModel {
                        missingModelCallout
                            .frame(maxWidth: Self.columnWidth)
                            .padding(.horizontal, contentHorizontalPadding)
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity)
                    }
                    composer
                        .frame(maxWidth: Self.columnWidth)
                        .padding(.horizontal, contentHorizontalPadding)
                        .padding(.bottom, 20)
                        .padding(.top, 8)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .coordinateSpace(.named(WorkbenchComposer.popupSpace))
        .background(K9Surface.panelBackground(colorScheme))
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
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: isCanvasDropTargeted)
        .environment(\.openURL, OpenURLAction { url in
            let handled = store.openAgentURL(
                url,
                baseRoots: sessionBaseRoots,
                onOpenTask: { taskId in
                    store.openWorkbenchTask(taskId)
                },
                onOpenView: { viewRaw in
                    if let view = WorkbenchTaskView(rawValue: viewRaw),
                       let taskId = store.selectedWorkbenchTaskId
                    {
                        store.openWorkbenchTask(taskId, view: view)
                    }
                }
            )
            return handled ? .handled : .systemAction
        })
        .environment(\.k9MarkdownLinkContext, K9MarkdownLinkContext(
            baseRoots: sessionBaseRoots,
            onOpenFileInK9: { target in
                store.openFileInK9(target)
            },
            onNotice: { message in
                store.noticeMessage = message
            }
        ))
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
        .onChange(of: awaitsSession) {
            focusRequest += 1
        }
    }

    @ViewBuilder
    private var awaitedSession: some View {
        if store.connectionState == .serverStopped {
            K9EmptyState(
                symbolName: "server.rack",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "Messages load once the K9 server is running.")
            )
        } else {
            K9Spinner(size: .area)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var missingModelCallout: some View {
        K9Callout(
            hue: .amber,
            symbolName: "exclamationmark.triangle.fill",
            message: store.agentModelMissingHelp
        ) {
            if store.workbench.providerBudgetBlocked != true {
                Button {
                    store.openSetupGuide(at: .connectModel)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Connect Model…"))
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
            }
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
            onCompact: { focus in
                guard let sessionId = session?.id else { return }
                Task { await store.compactWorkbenchSession(sessionId: sessionId, focus: focus) }
            },
            viewing: viewing
        )
    }

    private var dropOverlay: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: K9Radius.panel, style: .continuous)
                .fill(K9Surface.dropTargetFill)
                .overlay(
                    RoundedRectangle(cornerRadius: K9Radius.panel, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                )
                .padding(12)
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.doc")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                Text(String(localized: "Drop to add to message"))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .k9FloatingSurface(Capsule(style: .circular))
            .padding(.bottom, 24)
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
                stopButton
                    .keyboardShortcut(store.selectedTab == .workbench ? KeyboardShortcut(".", modifiers: [.command]) : nil)
            }
            if let session {
                K9IconMenu(label: String(localized: "Conversation Actions")) {
                    Button(String(localized: "Rename")) {
                        store.renamingWorkbenchSessionId = session.id
                    }
                    Button(String(localized: "Copy Conversation")) {
                        copyConversation(session)
                    }
                    .k9Disabled(messages.isEmpty ? String(localized: "This conversation has no messages to copy.") : nil)
                    Button(String(localized: "Summarize Earlier Messages")) {
                        Task { await store.compactWorkbenchSession(sessionId: session.id) }
                    }
                    .k9Disabled(compactDisabledReason(for: session))
                    Divider()
                    Button(session.isArchived ? String(localized: "Restore") : String(localized: "Archive")) {
                        Task { await store.setWorkbenchSessionArchived(session.id, archived: !session.isArchived) }
                    }
                    .k9Disabled(store.offlineReason ?? (isBusy ? String(localized: "K9 Agent is still working.") : nil))
                }
            }
            if canShowTaskPanel && !isSidePaneVisible {
                WorkbenchPanelToggle(store: store, isPanelVisible: false)
            }
        }
        .padding(.leading, K9Layout.pageColumnInset(for: viewWidth))
        .padding(.trailing, 12)
        .frame(height: WorkbenchPanelToggle.headerHeight)
    }

    @ViewBuilder
    private var stopButton: some View {
        let label = String(localized: "Stop K9 Agent")
        if isCompactWidth {
            K9IconButton(
                symbolName: "stop.fill",
                label: label,
                shortcut: "⌘.",
                disabledReason: store.offlineReason,
                action: stopAgent
            )
            .disabled(store.offlineReason != nil)
        } else {
            Button(action: stopAgent) {
                K9ActionButtonLabel(title: String(localized: "Stop"), symbolName: "stop.fill")
            }
            .buttonStyle(.k9Filled)
            .controlSize(.small)
            .k9Disabled(store.offlineReason, help: "\(label) (⌘.)")
        }
    }

    private func stopAgent() {
        let target = session?.id
        Task { await store.stopWorkbench(sessionId: target) }
    }

    private func compactDisabledReason(for session: WorkbenchSessionSummary) -> String? {
        if let offline = store.offlineReason {
            return offline
        }
        if session.isArchived {
            return String(localized: "This conversation is archived.")
        }
        if isBusy || store.isSendingWorkbenchMessage {
            return String(localized: "K9 Agent is still working.")
        }
        if messages.isEmpty {
            return String(localized: "This conversation has no messages to summarize.")
        }
        return nil
    }

    private var headerTitle: String {
        session?.title ?? (awaitsSession ? "" : String(localized: "New Conversation"))
    }

    @ViewBuilder
    private var titleView: some View {
        if isRenaming, let session {
            TextField(String(localized: "Conversation title"), text: $renameDraft)
                .textFieldStyle(.plain)
                .font(.k9(.body, weight: .semibold))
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
                .k9InputSurface()
                .frame(maxWidth: 420)
        } else {
            Text(headerTitle)
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
                .onTapGesture(count: 2) {
                    if let session, !session.isArchived {
                        store.renamingWorkbenchSessionId = session.id
                    }
                }
                .help(session == nil ? "" : String(localized: "Double-click to rename."))
        }
    }

    private var headerMeta: some View {
        let showsDetails = !isSidePaneVisible
        return ViewThatFits(in: .horizontal) {
            headerMetaLine(showsDetails: showsDetails, showsProvider: showsDetails && session != nil)
            headerMetaLine(showsDetails: showsDetails, showsProvider: false)
            headerMetaLine(showsDetails: false, showsProvider: false)
        }
        .font(.k9(.meta))
        .foregroundStyle(K9TextColor.secondary)
        .lineLimit(1)
    }

    private func headerMetaLine(showsDetails: Bool, showsProvider: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let session {
                if isBusy {
                    K9StatusBadge(text: String(localized: "Working"), tone: .blue, style: .subtleDot)
                } else if session.isArchived {
                    K9StatusBadge(text: String(localized: "Archived"), tone: .gray, symbolName: "archivebox")
                }
                if showsDetails {
                    Text(String(localized: "\(session.messageCount) messages"))
                    if let usage = session.usage, usage.calls > 0 {
                        metaSeparator
                        Text(verbatim: usage.costLabel)
                            .monospacedDigit()
                            .help(usage.breakdownText)
                    }
                }
            } else if showsIntro && store.showsProjectSwitcher {
                WorkbenchNewConversationCaption(store: store)
            }
            if let provider = store.workbench.provider, showsProvider {
                metaSeparator
                Text(K9HarnessMark.modelTitle(for: provider))
                    .truncationMode(.middle)
                    .help(String(localized: "Runs on the first ready Anthropic, Gemini or ChatGPT provider."))
            }
        }
    }

    private var metaSeparator: some View {
        Text(verbatim: "·")
            .foregroundStyle(K9TextColor.tertiary)
    }

    private var conversation: some View {
        WorkbenchTranscriptView(
            store: store,
            sessionId: session?.id,
            suppressInlineApprovals: false,
            columnWidth: Self.columnWidth,
            horizontalPadding: contentHorizontalPadding,
            topPadding: 12,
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
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "workbench.intro.title", defaultValue: "Ask K9 Agent"))
                            .font(.k9(.title, weight: .semibold))
                            .foregroundStyle(K9TextColor.primary)
                        Text(String(localized: "Ask about any task, run or log, or tell it what to start. Before it merges, closes, publishes or removes anything, it asks you to confirm."))
                            .font(.k9(.body))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 560, alignment: .leading)
                    }
                    if lacksModel {
                        missingModelCallout
                            .padding(.top, 20)
                    }
                    composer
                        .padding(.top, lacksModel ? 8 : 20)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(suggestions) { item in
                            WorkbenchSuggestionRow(title: suggestionTitle(item), symbolName: item.symbolName) {
                                useSuggestion(item)
                            }
                            .k9Disabled(store.offlineReason, when: store.isSendingWorkbenchMessage, help: item.subtitle)
                        }
                    }
                    .padding(.horizontal, -WorkbenchSuggestionRow.inset)
                    .padding(.top, 16)
                }
                .frame(maxWidth: Self.columnWidth)
                .padding(.horizontal, contentHorizontalPadding)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .coordinateSpace(.named(WorkbenchComposer.popupSpace))
        }
    }

    private func suggestionTitle(_ item: WorkbenchSuggestion) -> String {
        let title = item.title.trimmingCharacters(in: .whitespaces)
        guard !item.sendsImmediately else { return title }
        let stem = title.hasSuffix(":") || title.hasSuffix("：") ? String(title.dropLast()) : title
        return stem + "…"
    }

    private func monitorStrip(_ tasks: [TaskRecord]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                Text(String(localized: "Monitoring"))
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                Text(String(localized: "K9 Agent reports back when these finish."))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.bottom, 2)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tasks.prefix(4)) { task in
                    WorkbenchMonitorRowView(task: task, colorScheme: colorScheme) {
                        store.openWorkbenchTask(task.id)
                    }
                    .contextMenu {
                        WorkbenchTaskMenuItems(store: store, task: task)
                    }
                }
            }
            .padding(.horizontal, -10)
        }
    }

    private var archivedBar: some View {
        K9Callout(
            hue: nil,
            symbolName: "archivebox",
            message: String(localized: "This conversation is archived. Restore it to continue.")
        ) {
            if let session {
                Button {
                    Task { await store.setWorkbenchSessionArchived(session.id, archived: false) }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Restore"), symbolName: "arrow.uturn.backward.circle")
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
                .k9Disabled(store.offlineReason)
            }
        }
        .frame(maxWidth: Self.columnWidth)
        .padding(.horizontal, contentHorizontalPadding)
        .padding(.top, 8)
        .padding(.bottom, 20)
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
                    let state = action.resolvedState(at: Date()).displayLabel
                    lines.append("- \(WorkbenchFormat.toolTitle(action.tool)) (\(action.summary)) · \(state)")
                }
            case "question":
                if let question = message.question {
                    lines.append("> \(String(localized: "Waiting for You")): \(question.title)")
                    lines += question.items.enumerated().map { "> \($0.offset + 1). \($0.element.text)" }
                }
            case "event":
                let reference = message.taskId.map { store.task(for: $0)?.workbenchReferenceLabel ?? $0 }
                lines.append("> " + [reference, message.eventCode.displayLabel].compactMap { $0 }.joined(separator: " "))
            default:
                if !message.text.isEmpty {
                    lines.append("> \(message.text)")
                }
            }
            lines.append("")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}

struct WorkbenchTranscriptView: View, Equatable {
    @Bindable var store: K9Store
    let sessionId: String?
    var compact: Bool = false
    var suppressInlineApprovals: Bool = false
    var workingDirectory: String? = nil
    var columnWidth: CGFloat = K9Layout.readingWidth
    var horizontalPadding: CGFloat = 20
    var topPadding: CGFloat = 12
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
    @State private var confirmingActionId: String?
    @State private var lastScrolledSessionId: String?
    @State private var landingTask: Task<Void, Never>?
    @State private var readingPlace = WorkbenchReadingPlace()
    @State private var links = WorkbenchTaskLinks()
    @State private var firstShownTurnId: String?
    @State private var isUserScrolling = false
    @State private var expandedUserMessages: Set<String> = []
    @State private var openedReports: Set<String> = []
    @State private var visibleQuestions: Set<String> = []
    @State private var isFollowing = true
    @State private var isFarFromEnd = false
    @State private var isAppActive = NSApp.isActive

    private static let turnPage = 60
    private static let compactTurnPage = 8
    private static let bottomAnchor = "workbench-bottom"
    private static let destructiveTools: Set<String> = ["close_task", "clean_disk"]
    private static let markdownPreviewTools: Set<String> = [
        "create_issue", "create_pr", "close_task", "publish_draft", "reply_review_thread"
    ]

    private var session: WorkbenchSessionSummary? {
        guard let sessionId else { return nil }
        return store.workbench.sessions.first(where: { $0.id == sessionId })
    }

    private var messages: [WorkbenchMessage] {
        sessionId.flatMap { store.workbenchMessagesBySessionId[$0] } ?? []
    }

    private var missingContent: WorkbenchMissingContent? {
        guard let session,
              session.messageCount > 0,
              store.workbenchMessagesBySessionId[session.id] == nil
        else { return nil }
        switch store.connectionState {
        case .serverStopped: return .stopped
        case .connecting, .disconnected: return .loading
        case .connected:
            return store.workbenchSessionLoadErrors[session.id].map { .failed($0) } ?? .loading
        }
    }

    private var refreshError: String? {
        guard store.connectionState.isConnected, !messages.isEmpty else { return nil }
        return sessionId.flatMap { store.workbenchSessionLoadErrors[$0] }
    }

    private var isCompacting: Bool {
        sessionId.map { store.compactingWorkbenchSessionIds.contains($0) } ?? false
    }

    private var isBusy: Bool {
        ((session?.busy ?? false) || isCompacting) && store.connectionState != .serverStopped
    }

    private var effectiveActivity: WorkbenchActivity? {
        if let activity = session?.activity {
            return activity
        }
        if isCompacting {
            return WorkbenchActivity(
                phase: "compacting",
                toolName: nil,
                detail: nil,
                step: 0,
                startedAt: "",
                turnStartedAt: ""
            )
        }
        return nil
    }

    private var isArchived: Bool {
        session?.isArchived ?? false
    }

    private var answerDisabledReason: String? {
        if isArchived {
            return String(localized: "This conversation is archived.")
        }
        return store.offlineReason ?? (isBusy ? String(localized: "K9 Agent is still working.") : nil)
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

    private func hiddenTurnCount(in all: [WorkbenchTurn]) -> Int {
        let beyondPage = max(0, all.count - (compact ? Self.compactTurnPage : Self.turnPage))
        guard let firstShownTurnId, let index = all.firstIndex(where: { $0.id == firstShownTurnId }) else {
            return beyondPage
        }
        return min(index, beyondPage)
    }

    private func showTurns(from index: Int, in all: [WorkbenchTurn]) {
        guard !all.isEmpty else { return }
        firstShownTurnId = all[max(0, min(index, hiddenTurnCount(in: all)))].id
    }

    private var watchedSessionId: String? {
        guard isAppActive, !messages.isEmpty, store.activeViewedWorkbenchSessionId == sessionId else { return nil }
        return sessionId
    }

    private var awayMark: WorkbenchAwayMark? {
        compact ? nil : sessionId.flatMap { store.workbenchAwayMarks[$0] }
    }

    static func == (lhs: WorkbenchTranscriptView, rhs: WorkbenchTranscriptView) -> Bool {
        lhs.store === rhs.store
            && lhs.sessionId == rhs.sessionId
            && lhs.compact == rhs.compact
            && lhs.suppressInlineApprovals == rhs.suppressInlineApprovals
            && lhs.workingDirectory == rhs.workingDirectory
            && lhs.columnWidth == rhs.columnWidth
            && lhs.horizontalPadding == rhs.horizontalPadding
            && lhs.topPadding == rhs.topPadding
    }

    private var sessionBaseRoots: [URL] {
        var taskIds: [String] = []
        if compact, let contextTaskId = store.activeSideChatContext?.taskId {
            taskIds.append(contextTaskId)
        }
        if let selectedTaskId = store.selectedWorkbenchTaskId {
            taskIds.append(selectedTaskId)
        }
        if let watched = session?.watchedTaskIds {
            taskIds.append(contentsOf: watched)
        }
        return store.candidateFileRoots(
            taskIds: taskIds,
            projectId: session?.projectId,
            workingDirectory: workingDirectory
        )
    }

    private func baseRoots(for taskId: String?) -> [URL] {
        guard let taskId else { return sessionBaseRoots }
        var taskIds = [taskId]
        if let watched = session?.watchedTaskIds {
            taskIds.append(contentsOf: watched)
        }
        return store.candidateFileRoots(
            taskIds: taskIds,
            projectId: session?.projectId,
            workingDirectory: workingDirectory
        )
    }

    var body: some View {
        let allTurns = turns
        let superseded = supersededReportIds(allTurns)
        let hiddenCount = hiddenTurnCount(in: allTurns)
        let askId = primaryAskId(in: allTurns, superseded: superseded)
        VStack(spacing: 0) {
            if let refreshError {
                refreshCallout(refreshError)
            }
            transcript(allTurns, superseded: superseded, hiddenCount: hiddenCount, primaryAskId: askId)
        }
    }

    private func transcript(
        _ allTurns: [WorkbenchTurn],
        superseded: Set<String>,
        hiddenCount: Int,
        primaryAskId: String?
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 14 : 20) {
                    if hiddenCount > 0 {
                        K9TextButton(title: String(localized: "Show Earlier Messages")) {
                            showEarlier(than: allTurns[hiddenCount].id, proxy: proxy)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    ForEach(Array(allTurns.enumerated().dropFirst(hiddenCount)), id: \.element.id) { index, turn in
                        turnView(
                            turn,
                            previous: index > 0 ? allTurns[index - 1] : nil,
                            isLast: index == allTurns.count - 1,
                            isSuperseded: superseded.contains(turn.id),
                            primaryAskId: primaryAskId
                        )
                    }
                    if let pendingMessage {
                        VStack(alignment: .leading, spacing: 10) {
                            userBubble(text: pendingMessage, createdAt: nil, id: "pending", images: store.pendingWorkbenchImages)
                            liveActivityRow(nil)
                        }
                    } else if (isBusy || liveStream != nil) && allTurns.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            if let stream = liveStream, !stream.text.isEmpty {
                                K9MarkdownBody(markdown: linkingTaskIds(stream.text))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if isBusy {
                                liveActivityRow(
                                    effectiveActivity,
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
            .k9ScrollEdgeFade(K9Surface.panelBackground(colorScheme), bottom: 40)
            .overlay {
                if let missingContent {
                    placeholder(for: missingContent)
                }
            }
            .overlay(alignment: .bottom) {
                floatingControls(allTurns, proxy: proxy)
            }
            .environment(\.openURL, links.action(
                store: store,
                baseRoots: sessionBaseRoots,
                onOpenTask: onOpenTask,
                onOpenTaskView: onOpenTaskView
            ))
            .environment(\.k9MarkdownLinkContext, K9MarkdownLinkContext(
                baseRoots: sessionBaseRoots,
                onOpenFileInK9: { target in
                    store.openFileInK9(target)
                },
                onNotice: { message in
                    store.noticeMessage = message
                }
            ))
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
                firstShownTurnId = nil
                land(proxy)
            }
            .onChange(of: isFollowing) {
                if !isFollowing {
                    showTurns(from: hiddenCount, in: allTurns)
                }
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

    @ViewBuilder
    private func placeholder(for missing: WorkbenchMissingContent) -> some View {
        switch missing {
        case .loading:
            K9Spinner(size: .area)
        case .stopped:
            K9EmptyState(
                symbolName: "server.rack",
                title: String(localized: "K9 server is stopped"),
                message: String(localized: "Messages load once the K9 server is running.")
            )
        case .failed(let reason):
            K9EmptyState(
                symbolName: "exclamationmark.triangle.fill",
                hue: .red,
                title: String(localized: "Couldn't load this conversation"),
                message: reason
            ) {
                Button(action: reload) {
                    K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
                }
            }
        }
    }

    private func refreshCallout(_ reason: String) -> some View {
        K9Callout(
            hue: .red,
            symbolName: "exclamationmark.triangle.fill",
            title: String(localized: "Couldn't load new messages"),
            message: reason
        ) {
            noticeButton(String(localized: "Retry"), symbolName: "arrow.clockwise", action: reload)
        }
        .lineLimit(4)
        .frame(maxWidth: columnWidth)
        .padding(.horizontal, horizontalPadding)
        .padding(.top, 12)
        .frame(maxWidth: .infinity)
    }

    private func reload() {
        guard let sessionId else { return }
        store.reloadWorkbenchSession(sessionId)
    }

    private func primaryAskId(in turns: [WorkbenchTurn], superseded: Set<String>) -> String? {
        let now = Date()
        for turn in turns.reversed() {
            if let question = turn.question {
                return question.id
            }
            let isFolded = superseded.contains(turn.id) && !openedReports.contains(turn.id)
            guard !suppressInlineApprovals, !isFolded else { continue }
            let actions = turn.replies.compactMap(\.action)
            if let pending = actions.last(where: { $0.resolvedState(at: now) == .pending }) {
                return pending.id
            }
        }
        return nil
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
        showTurns(from: index - 1, in: all)
    }

    private func showEarlier(than turnId: String, proxy: ScrollViewProxy) {
        isFollowing = false
        let all = turns
        showTurns(from: hiddenTurnCount(in: all) - Self.turnPage, in: all)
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
            if let asking, let question = hiddenQuestion, missingContent == nil {
                K9FloatingButton(
                    title: String(localized: "Go to Question"),
                    detail: waitingText(question),
                    tone: .amber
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
                K9FloatingButton(
                    title: String(localized: "Jump to Latest"),
                    symbolName: "arrow.down",
                    showsTitle: !compact && hiddenQuestion == nil
                ) {
                    isFollowing = true
                    settleAtEnd(proxy)
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: hiddenQuestion?.id)
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: isFarFromEnd && !isFollowing)
    }

    private func waitingText(_ question: WorkbenchQuestion) -> String {
        if let task = question.taskId.flatMap({ store.task(for: $0) }) {
            return String(localized: "\(task.workbenchReferenceLabel) is waiting for your answer")
        }
        return String(localized: "K9 is waiting for your answer")
    }

    private func turnView(
        _ turn: WorkbenchTurn,
        previous: WorkbenchTurn?,
        isLast: Bool,
        isSuperseded: Bool,
        primaryAskId: String?
    ) -> some View {
        let isLive = isLast && isBusy
        let stream = isLast ? liveStream : nil
        let away = awayMark.flatMap { mark in previous?.lastMessageId == mark.messageId ? mark : nil }
        return VStack(alignment: .leading, spacing: 14) {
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
                .padding(.bottom, -14)
            if let away {
                WorkbenchTranscriptDivider(
                    text: String(localized: "While you were away · \(WorkbenchFormat.absence(away.seconds))"),
                    showsLine: true
                )
                .padding(.vertical, 4)
            } else if let day = WorkbenchFormat.dayLabel(turn.startedAt, after: previous?.startedAt) {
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
                    reportBlock(
                        turn,
                        event: event,
                        isLast: isLast,
                        isLive: isLive,
                        isSuperseded: isSuperseded,
                        primaryAskId: primaryAskId,
                        stream: stream
                    )
                } else {
                    eventRow(event)
                    if !turn.replies.isEmpty || isLive || stream != nil {
                        agentBlock(turn, isLast: isLast, isLive: isLive, primaryAskId: primaryAskId, liveStream: stream)
                    }
                }
            } else if !turn.replies.isEmpty || isLive || stream != nil {
                agentBlock(turn, isLast: isLast, isLive: isLive, primaryAskId: primaryAskId, liveStream: stream)
            }
        }
    }

    private func reportBlock(
        _ turn: WorkbenchTurn,
        event: WorkbenchMessage,
        isLast: Bool,
        isLive: Bool,
        isSuperseded: Bool,
        primaryAskId: String?,
        stream: WorkbenchLiveStream?
    ) -> some View {
        let report = WorkbenchDerivedCache.shared.reportText(for: turn.finalReply?.text ?? "")
        let isFolded = isSuperseded && !openedReports.contains(turn.id)
        return VStack(alignment: .leading, spacing: 8) {
            reportMeta(event, showsLiveStatus: !isFolded && !isSuperseded)
            if isSuperseded {
                WorkbenchFoldedReport(
                    title: WorkbenchReportText.inline(linkingTaskIds(report.summary, taskId: event.taskId)),
                    isExpanded: !isFolded,
                    compact: compact,
                    gutter: horizontalPadding
                ) {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        toggle(&openedReports, turn.id)
                    }
                }
            } else if let headline = report.headline {
                Text(WorkbenchReportText.inline(
                    linkingTaskIds(headline, taskId: event.taskId),
                    codeFont: .k9(compact ? .caption : .headline, weight: .semibold, design: .monospaced)
                ))
                    .font(.k9(compact ? .body : .title, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .tint(K9Hue.blue.textColor)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            if !isFolded {
                agentBlock(
                    turn,
                    isLast: isLast,
                    isLive: isLive,
                    primaryAskId: primaryAskId,
                    liveStream: stream,
                    report: report
                )
            } else {
                ForEach(turn.replies.filter { $0.question?.isOpen == true }) { message in
                    if let question = message.question {
                        questionCard(question, isPrimaryAsk: question.id == primaryAskId)
                    }
                }
            }
        }
    }

    private func reportMeta(_ event: WorkbenchMessage, showsLiveStatus: Bool) -> some View {
        let engines = (event.engines ?? []).map { K9HarnessMark.displayTitle(for: $0) }
        let facts = [
            engines.isEmpty ? nil : ListFormatter.localizedString(byJoining: engines),
            event.durationMs.map { K9Formatter.formatDuration(milliseconds: $0) },
            K9Formatter.formatTime(event.createdAt)
        ].compactMap { $0 }.filter { !$0.isEmpty }
        return K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 4) {
            taskReference(event)
            if event.eventCode.tone != .green {
                eventBadge(event)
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
            if showsLiveStatus {
                liveStatus(event)
            }
        }
    }

    private func eventBadge(_ event: WorkbenchMessage) -> some View {
        let code = event.eventCode
        let task = event.taskId.flatMap { store.task(for: $0) }
        let needsInput = code == .needsInput
        let isWaiting = needsInput && task?.status == .awaitingInput
        return K9StatusBadge(
            text: code.displayLabel,
            tone: needsInput && !isWaiting ? .gray : code.tone,
            symbolName: code.symbolName,
            tintsText: isWaiting
        )
        .fixedSize()
    }

    @ViewBuilder
    private func taskReference(_ message: WorkbenchMessage) -> some View {
        if let task = message.taskId.flatMap({ store.task(for: $0) }) {
            WorkbenchTaskPill(task: task, isOpen: !compact && store.selectedWorkbenchTaskId == task.id) {
                onOpenTask(task)
            }
        } else if let taskId = message.taskId {
            K9MetaTag(text: String(localized: "Removed Task"))
                .fixedSize()
                .help(taskId)
        }
    }

    @ViewBuilder
    private func liveStatus(_ event: WorkbenchMessage) -> some View {
        if let task = event.taskId.flatMap({ store.task(for: $0) }),
           let reported = event.taskStatus,
           task.status.rawValue != reported {
            K9StatusBadge(
                text: String(localized: "Now: \(task.workbenchStatusText)"),
                tone: task.workbenchStatusTone,
                style: .subtleDot,
                textStyle: .caption
            )
            .fixedSize()
        }
    }

    private func questionCard(_ question: WorkbenchQuestion, isPrimaryAsk: Bool) -> some View {
        WorkbenchQuestionCard(
            store: store,
            question: question,
            sessionId: sessionId ?? "",
            disabledReason: answerDisabledReason,
            isSending: store.isSendingWorkbenchMessage,
            isPrimaryAsk: isPrimaryAsk,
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
                            Text(WorkbenchReportText.inline(linkingTaskIds(parts.text, taskId: taskIds.first)))
                                .font(.k9(compact ? .caption : .body))
                                .lineSpacing(compact ? 2.5 : 3)
                                .foregroundStyle(K9TextColor.primary)
                                .tint(K9Hue.blue.textColor)
                                .lineLimit(isLong && !isExpanded ? 12 : nil)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if isLong {
                                K9TextButton(
                                    title: isExpanded ? String(localized: "Show Less") : String(localized: "Show More")
                                ) {
                                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                                        toggle(&expandedUserMessages, id)
                                    }
                                }
                                .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
                            }
                        }
                        .padding(.horizontal, compact ? 12 : 14)
                        .padding(.vertical, compact ? 8 : 10)
                        .background(
                            RoundedRectangle(cornerRadius: K9Radius.bubble, style: .continuous)
                                .fill(K9Surface.userMessageBubbleFill(colorScheme))
                        )
                    }

                    if !tasks.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .center, spacing: 20) {
                                attachedTasks(tasks)
                            }
                            VStack(alignment: .trailing, spacing: 6) {
                                attachedTasks(tasks)
                            }
                        }
                        .padding(.top, 2)
                    }
                } pinned: {
                    EmptyView()
                } footer: {
                    HStack(alignment: .center, spacing: 8) {
                        if let createdAt {
                            Text(K9Formatter.formatStamp(createdAt))
                                .font(.k9(.meta))
                                .monospacedDigit()
                                .foregroundStyle(K9TextColor.tertiary)
                        }
                        if hasCopyableText {
                            K9MessageCopyButton(
                                text: text,
                                compact: compact,
                                helpText: String(localized: "Copy Message"),
                                isCopied: copiedBinding(id),
                                onCopy: { copy(text, id: id) }
                            )
                        }
                    }
                    .padding(.trailing, 4)
                    .frame(minHeight: 24)
                }
            }
        }
    }

    private func copiedBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { copiedItemId == id },
            set: { isCopied in
                if !isCopied && copiedItemId == id {
                    copiedItemId = nil
                }
            }
        )
    }

    private func eventRow(_ event: WorkbenchMessage) -> some View {
        let isTrouble = event.eventCode.tone != .green
        let title = [isTrouble ? nil : event.eventCode.displayLabel, event.toolName.map(WorkbenchFormat.toolTitle)]
            .compactMap { $0 }
            .joined(separator: " · ")
        return HStack(alignment: .center, spacing: K9Layout.factGap) {
            taskReference(event)
            if isTrouble {
                eventBadge(event)
            }
            Text(title)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(K9Formatter.formatTime(event.createdAt))
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize()
        }
    }

    private func dispatchRow(_ message: WorkbenchMessage) -> some View {
        HStack(alignment: .center, spacing: K9Layout.factGap) {
            taskReference(message)
            Text(WorkbenchFormat.dispatchTitle(message))
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(K9Formatter.formatTime(message.createdAt))
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize()
        }
    }

    private func attachedTasks(_ tasks: [TaskRecord]) -> some View {
        ForEach(tasks) { task in
            WorkbenchTaskPill(task: task, showsStatus: true) {
                onOpenTask(task)
            }
        }
    }

    private func agentBlock(
        _ turn: WorkbenchTurn,
        isLast: Bool,
        isLive: Bool,
        primaryAskId: String?,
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

        return VStack(alignment: .leading, spacing: 4) {
            WorkbenchHoverFooterContainer(
                alignment: .leading,
                spacing: compact ? 8 : 10,
                hasFooter: hasFooter,
                overlapsNext: steps.isEmpty && hasFooter,
                forceShowFooter: copiedItemId == replyId,
                reduceMotion: reduceMotion
            ) {
                ForEach(segments) { segment in
                    segmentView(segment, turn: turn, isLast: isLast, primaryAskId: primaryAskId, report: report)
                }
                if let liveStream, !liveStream.text.isEmpty {
                    K9MarkdownBody(markdown: linkingTaskIds(liveStream.text))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if isLive {
                    liveActivityRow(effectiveActivity, isStreamingResponse: isStreamingResponse)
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
                            helpText: String(localized: "Copy Response"),
                            isCopied: copiedBinding(replyId),
                            onCopy: { copy(replyText, id: replyId) }
                        )
                        if report == nil {
                            Text(
                                [
                                    turn.replies.last.map { K9Formatter.formatStamp($0.createdAt) },
                                    duration.map { String(localized: "Took \(K9Formatter.formatDuration(milliseconds: $0))") }
                                ]
                                .compactMap { $0 }
                                .joined(separator: " · ")
                            )
                            .font(.k9(.meta))
                            .monospacedDigit()
                            .foregroundStyle(K9TextColor.tertiary)
                        }
                    }
                    .frame(minHeight: 24)
                    .padding(.leading, steps.isEmpty ? -4 : 0)
                }
            }
            if expandedSteps.contains(stepsKey) {
                stepsList(steps)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func linkingTaskIds(_ markdown: String, taskId: String? = nil) -> String {
        WorkbenchDerivedCache.shared.linkedMarkdown(
            for: markdown,
            tasks: store.allTasks,
            version: store.tasksVersion,
            baseRoots: baseRoots(for: taskId)
        )
    }

    private func segments(for turn: WorkbenchTurn, report: WorkbenchReportText?) -> [WorkbenchSegment] {
        var result: [WorkbenchSegment] = []
        for message in turn.replies {
            switch message.role {
            case "tool":
                if isDispatch(message) {
                    result.append(.dispatch(message))
                }
            case "error", "notice":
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
            case .action(let message) where message.action?.resolvedState(at: now) == .pending: return 2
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
    private func segmentView(
        _ segment: WorkbenchSegment,
        turn: WorkbenchTurn,
        isLast: Bool,
        primaryAskId: String?,
        report: WorkbenchReportText?
    ) -> some View {
        switch segment {
        case .dispatch(let message):
            dispatchRow(message)
        case .text(let message):
            let text = report?.body ?? message.text
            if !text.isEmpty {
                let messageTaskId = turn.event?.taskId ?? turn.user?.taskIds?.first
                K9MarkdownBody(markdown: linkingTaskIds(text, taskId: messageTaskId))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if message.code == "interrupted" {
                Text(String(localized: "Stopped here to read your next message."))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        case .notice(let message):
            if message.noticeCode == .compacted {
                WorkbenchTranscriptDivider(
                    text: WorkbenchNoticeCode.compacted.displayLabel,
                    showsLine: true
                )
                .padding(.vertical, 4)
            } else {
                noticeCard(message, turn: turn, canAct: isLast && !isBusy && !isArchived)
            }
        case .action(let message):
            if let action = message.action {
                actionCard(action, messageId: message.id, isPrimaryAsk: action.id == primaryAskId)
            }
        case .question(let message):
            if let question = message.question {
                questionCard(question, isPrimaryAsk: question.id == primaryAskId)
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
                        .padding(.leading, 14)
                        .padding(.vertical, 6)
                }
            }
        }
        .padding(.vertical, 2)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(K9Surface.hairlineBorder(colorScheme))
                .frame(width: 0.5)
                .padding(.leading, 5)
        }
        .transition(.opacity)
    }

    private func stepRow(_ tool: WorkbenchMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    stepTitle(tool, showsText: true)
                    stepFacts(tool)
                    stepToggle(tool)
                }
                HStack(alignment: .center, spacing: 8) {
                    stepTitle(tool, showsText: false)
                    stepFacts(tool)
                    stepToggle(tool)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        stepTitle(tool, showsText: false)
                        stepToggle(tool)
                    }
                    HStack(alignment: .center, spacing: 8) {
                        stepFacts(tool)
                    }
                    .padding(.leading, 24)
                }
            }
            if expandedDetails.contains(tool.id), let detail = tool.detail {
                detailBox(detail, id: "detail-\(tool.id)", roots: baseRoots(for: tool.taskId))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func stepTitle(_ tool: WorkbenchMessage, showsText: Bool) -> some View {
        let ok = tool.toolOk != false
        let name = tool.toolName ?? ""
        let isAction = WorkbenchFormat.actionTools.contains(name)
        let textWidth = K9TextScale.shared.scaled(72)
        let toolRoots = baseRoots(for: tool.taskId)
        let directFile = showsText && !tool.text.isEmpty
            ? K9AgentLinkResolver.resolvePathString(tool.text, baseRoots: toolRoots, requireExisting: true)
            : nil
        let extractedFiles = showsText && !tool.text.isEmpty && directFile == nil
            ? K9AgentLinkResolver.extractFilePaths(in: tool.text, baseRoots: toolRoots)
            : []
        Image(systemName: WorkbenchFormat.toolSymbol(name))
            .font(.k9Icon(K9IconSize.compact, weight: .medium))
            .foregroundStyle(ok ? (isAction ? K9TextColor.primary : K9TextColor.secondary) : K9Hue.red.symbolColor)
            .k9IconSlot(16)
        Text(WorkbenchFormat.toolTitle(name))
            .font(.k9(.caption, weight: .medium))
            .foregroundStyle(ok ? K9TextColor.primary : K9Hue.red.textColor)
            .lineLimit(1)
            .k9Help(showsText || tool.text.isEmpty ? nil : tool.text)
            .layoutPriority(1)
        if showsText, !tool.text.isEmpty {
            if let directFile {
                Button {
                    store.openFileInK9(directFile)
                } label: {
                    Text(verbatim: tool.text)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(ok ? K9Hue.blue.textColor : K9Hue.red.textColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: textWidth, idealWidth: textWidth, maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(K9BareButtonStyle())
                .help(directFile.url.path)
                .contextMenu {
                    K9FileTargetMenuItems(target: directFile) {
                        store.openFileInK9(directFile)
                    }
                }
            } else if let primaryFile = extractedFiles.first {
                Text(WorkbenchReportText.inline(linkingTaskIds(tool.text, taskId: tool.taskId)))
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(ok ? K9TextColor.tertiary : K9Hue.red.textColor)
                    .tint(K9Hue.blue.textColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(tool.text)
                    .frame(minWidth: textWidth, idealWidth: textWidth, maxWidth: .infinity, alignment: .leading)
                    .contextMenu {
                        K9FileTargetMenuItems(target: primaryFile) {
                            store.openFileInK9(primaryFile)
                        }
                    }
            } else {
                Text(tool.text)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(ok ? K9TextColor.tertiary : K9Hue.red.textColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(tool.text)
                    .frame(minWidth: textWidth, idealWidth: textWidth, maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Spacer(minLength: 6)
        }
    }

    @ViewBuilder
    private func stepFacts(_ tool: WorkbenchMessage) -> some View {
        let ok = tool.toolOk != false
        if ok, WorkbenchFormat.actionTools.contains(tool.toolName ?? "") {
            K9MetaTag(text: String(localized: "Changed"))
                .fixedSize()
        }
        if !ok {
            K9StatusBadge(text: String(localized: "Failed"), tone: .red, symbolName: "xmark.circle.fill")
                .fixedSize()
        }
        if let durationMs = tool.durationMs, durationMs >= 100 {
            Text(K9Formatter.formatDuration(milliseconds: durationMs))
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize()
        }
        if let linkedTask = tool.taskId.flatMap({ store.task(for: $0) }) {
            K9TextButton(title: String(localized: "Open Task"), style: .meta) {
                onOpenTask(linkedTask)
            }
            .fixedSize()
            .help(String(localized: "Show \(linkedTask.workbenchReferenceLabel)"))
        }
    }

    @ViewBuilder
    private func stepToggle(_ tool: WorkbenchMessage) -> some View {
        if tool.detail != nil {
            WorkbenchResultToggle(isExpanded: expandedDetails.contains(tool.id)) {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    toggle(&expandedDetails, tool.id)
                }
            }
        }
    }

    private func detailBox(_ text: String, id: String, inset: CGFloat = 24, roots: [URL]? = nil) -> some View {
        let resolvedRoots = roots ?? sessionBaseRoots
        let extractedFiles = Array(K9AgentLinkResolver.extractFilePaths(in: text, baseRoots: resolvedRoots).prefix(8))
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                ScrollView {
                    Text(text)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(K9Layout.wellInset)
                }
                .frame(maxHeight: 220)
                K9MessageCopyButton(text: text, compact: true, isCopied: copiedBinding(id), onCopy: { copy(text, id: id) })
                    .padding(6)
            }
            .k9WellSurface()
            if !extractedFiles.isEmpty {
                K9FlowLayout(spacing: 12, lineSpacing: 4) {
                    ForEach(extractedFiles) { target in
                        K9FileLinkButton(target: target) {
                            store.openFileInK9(target)
                        }
                    }
                }
            }
        }
        .padding(.leading, inset)
        .transition(.opacity)
    }

    @ViewBuilder
    private func actionCard(_ action: WorkbenchAction, messageId: String, isPrimaryAsk: Bool) -> some View {
        let state = WorkbenchActionState(action.state)
        if state == .pending, let expiry = action.expiryDate {
            TimelineView(.explicit([expiry])) { _ in
                let resolvedState = action.resolvedState(at: Date())
                if suppressInlineApprovals {
                    sideChatActionRow(action, state: resolvedState)
                } else {
                    actionCardBody(action, state: resolvedState, messageId: messageId, isPrimaryAsk: isPrimaryAsk)
                }
            }
        } else if suppressInlineApprovals {
            sideChatActionRow(action, state: state)
        } else if state == .running || state == .failed {
            actionCardBody(action, state: state, messageId: messageId, isPrimaryAsk: isPrimaryAsk)
        } else {
            settledActionRow(action, state: state, messageId: messageId)
        }
    }

    private func readableSummary(_ action: WorkbenchAction) -> String {
        guard let taskId = action.taskId, action.summary.hasPrefix(taskId) else { return action.summary }
        return String(action.summary.dropFirst(taskId.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ·"))
    }

    private func settledActionRow(_ action: WorkbenchAction, state: WorkbenchActionState, messageId: String) -> some View {
        let showsDetail = expandedDetails.contains(messageId)
        let task = action.taskId.flatMap { store.task(for: $0) }
        let summary = readableSummary(action)
        let result = action.result?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: K9Layout.factGap) {
                if let task {
                    WorkbenchTaskPill(task: task, isOpen: !compact && store.selectedWorkbenchTaskId == task.id) {
                        onOpenTask(task)
                    }
                }
                K9DisclosureButton(
                    title: "\(WorkbenchFormat.toolTitle(action.tool)) · \(state.displayLabel)",
                    isExpanded: showsDetail,
                    hidesChevronAtRest: task != nil
                ) {
                    toggleDetails(messageId)
                }
                .help(showsDetail ? String(localized: "Hide Result") : String(localized: "Show Result"))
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

    private func toggleDetails(_ messageId: String) {
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            toggle(&expandedDetails, messageId)
        }
    }

    private func sideChatActionRow(_ action: WorkbenchAction, state: WorkbenchActionState) -> some View {
        K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 8) {
            Text(WorkbenchFormat.toolTitle(action.tool))
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(state == .pending ? K9TextColor.primary : K9TextColor.secondary)
                .lineLimit(1)
                .fixedSize()
            K9StatusBadge(
                text: state.displayLabel,
                tone: state.tone,
                symbolName: state.symbolName,
                tintsText: state == .pending
            )
            .fixedSize()
        } trailing: {
            if state == .pending {
                Button {
                    onOpenInWorkbench?()
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Open in Workbench"), symbolName: "arrow.right.circle")
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
            }
        }
    }

    private func actionCardBody(
        _ action: WorkbenchAction,
        state: WorkbenchActionState,
        messageId: String,
        isPrimaryAsk: Bool
    ) -> some View {
        let task = action.taskId.flatMap { store.task(for: $0) }
        let result = action.result?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subtitle = task?.title ?? action.label

        return K9Card(padding: K9Layout.raisedInset) {
            HStack(alignment: .center, spacing: 8) {
                K9StatusBadge(
                    text: state.displayLabel,
                    tone: state.tone,
                    symbolName: state.symbolName,
                    tintsText: state == .pending
                )
                .fixedSize()
                Spacer(minLength: 6)
                if state == .running {
                    K9Spinner()
                }
                if state == .pending {
                    Text(String(localized: "Expires \(K9Formatter.formatStamp(action.expiresAt))"))
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                }
            }
            HStack(alignment: .center, spacing: K9Layout.factGap) {
                Text(WorkbenchFormat.toolTitle(action.tool))
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if let task {
                    WorkbenchTaskPill(task: task, isOpen: !compact && store.selectedWorkbenchTaskId == task.id) {
                        onOpenTask(task)
                    }
                }
            }
            .padding(.top, 6)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
            actionCardText(action, state: state, result: result, messageId: messageId)
                .padding(.top, 10)
            actionCardButtons(action, state: state, messageId: messageId, isPrimaryAsk: isPrimaryAsk)
                .padding(.top, 14)
        }
        .padding(.horizontal, -K9Layout.raisedInset)
    }

    private func actionCardText(
        _ action: WorkbenchAction,
        state: WorkbenchActionState,
        result: String,
        messageId: String
    ) -> some View {
        let preview = action.preview ?? ""
        let summary = preview.isEmpty ? readableSummary(action) : ""
        return VStack(alignment: .leading, spacing: 10) {
            if !result.isEmpty, state == .failed {
                K9AdaptiveRow(alignment: .center, horizontalSpacing: 16, verticalSpacing: 8) {
                    Text(result)
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.primary)
                        .textSelection(.enabled)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    copyErrorButton(result, id: "error-\(messageId)")
                }
            }
            if !summary.isEmpty {
                Text(summary)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !preview.isEmpty {
                ScrollView {
                    previewText(preview, tool: action.tool)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(K9Layout.wellInset)
                }
                .frame(maxHeight: 160)
                .k9WellSurface()
            }
            if !result.isEmpty, state == .expired || state == .cancelled {
                Text(result)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
                    .textSelection(.enabled)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if expandedDetails.contains(messageId) {
                detailBox(action.detail, id: "detail-\(messageId)", inset: 0)
                if state == .confirmed, !result.isEmpty {
                    detailBox(result, id: "result-\(messageId)", inset: 0)
                }
            }
        }
    }

    @ViewBuilder
    private func previewText(_ preview: String, tool: String) -> some View {
        if Self.markdownPreviewTools.contains(tool) {
            K9MarkdownBody(markdown: linkingTaskIds(preview))
        } else {
            Text(preview)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.primary)
        }
    }

    private func actionCardButtons(
        _ action: WorkbenchAction,
        state: WorkbenchActionState,
        messageId: String,
        isPrimaryAsk: Bool
    ) -> some View {
        let isResolving = store.resolvingWorkbenchActionIds.contains(action.id)
        let reason = isArchived ? String(localized: "This conversation is archived.") : store.offlineReason
        return HStack(alignment: .center, spacing: 8) {
            K9DisclosureButton(
                title: String(localized: "Details"),
                isExpanded: expandedDetails.contains(messageId)
            ) {
                toggleDetails(messageId)
            }
            Spacer(minLength: 6)
            if state == .pending {
                Button {
                    resolveAction(action, confirm: false)
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Cancel"))
                }
                .buttonStyle(.k9Filled)
                .controlSize(.small)
                .k9Disabled(reason, when: isResolving, help: String(localized: "Don't run this action."))
                confirmButton(
                    action,
                    isFilled: isPrimaryAsk && !Self.destructiveTools.contains(action.tool),
                    isLoading: isResolving && confirmingActionId == action.id
                )
                .controlSize(.small)
                .k9Disabled(reason, when: isResolving, help: String(localized: "Run this action now."))
            }
        }
    }

    @ViewBuilder
    private func confirmButton(_ action: WorkbenchAction, isFilled: Bool, isLoading: Bool) -> some View {
        let button = Button(role: Self.destructiveTools.contains(action.tool) ? .destructive : nil) {
            resolveAction(action, confirm: true)
        } label: {
            K9ActionButtonLabel(
                title: WorkbenchFormat.toolTitle(action.tool),
                symbolName: WorkbenchFormat.toolSymbol(action.tool),
                weight: isFilled ? .semibold : .medium,
                isLoading: isLoading
            )
        }
        if isFilled {
            button.buttonStyle(.k9Primary)
        } else {
            button.buttonStyle(.k9Filled)
        }
    }

    private func resolveAction(_ action: WorkbenchAction, confirm: Bool) {
        guard let sessionId else { return }
        confirmingActionId = confirm ? action.id : nil
        Task { await store.resolveWorkbenchAction(action.id, in: sessionId, confirm: confirm) }
    }

    private func liveActivityRow(_ activity: WorkbenchActivity?, isStreamingResponse: Bool = false) -> some View {
        WorkbenchActivityRow(activity: activity, isStreamingResponse: isStreamingResponse)
    }

    private func noticeCard(_ message: WorkbenchMessage, turn: WorkbenchTurn, canAct: Bool) -> some View {
        let notice = message.noticeCode
        let hue = notice?.tone.hue
        let label = notice?.displayLabel ?? message.text
        let isFailure = notice == .failed && !message.text.isEmpty
        let resumes = notice == .stepLimit
        let next = canAct && notice != .truncated && notice != .compacted
            ? outgoing(repeating: turn.user, text: resumes ? String(localized: "Continue") : nil)
            : nil

        return K9Callout(
            hue: hue == .amber && !canAct ? nil : hue,
            symbolName: notice?.symbolName ?? "info.circle",
            title: isFailure ? label : nil,
            message: isFailure ? message.text : label
        ) {
            if let next {
                noticeButton(
                    resumes ? String(localized: "Continue") : String(localized: "Retry"),
                    symbolName: resumes ? "play.fill" : "arrow.clockwise"
                ) {
                    submit(next)
                }
                .k9Disabled(store.offlineReason, when: store.isSendingWorkbenchMessage)
            }
            if canAct, isFailure {
                copyErrorButton(message.text, id: message.id)
            }
        }
        .lineLimit(4)
    }

    private func copyErrorButton(_ text: String, id: String) -> some View {
        noticeButton(
            String(localized: "Copy Error"),
            symbolName: copiedItemId == id ? "checkmark" : "doc.on.doc"
        ) {
            copy(text, id: id)
        }
    }

    private func noticeButton(_ title: String, symbolName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            K9ActionButtonLabel(title: title, symbolName: symbolName)
        }
        .buttonStyle(.k9Filled)
        .controlSize(.small)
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

private enum WorkbenchMissingContent: Equatable {
    case loading
    case stopped
    case failed(String)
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
private final class WorkbenchTaskLinks {
    private var baseRoots: [URL] = []
    private var onOpenTask: (TaskRecord) -> Void = { _ in }
    private var onOpenTaskView: ((String, WorkbenchTaskView) -> Void)?
    private var cached: OpenURLAction?

    func action(
        store: K9Store,
        baseRoots: [URL],
        onOpenTask: @escaping (TaskRecord) -> Void,
        onOpenTaskView: ((String, WorkbenchTaskView) -> Void)?
    ) -> OpenURLAction {
        self.baseRoots = baseRoots
        self.onOpenTask = onOpenTask
        self.onOpenTaskView = onOpenTaskView
        if let cached {
            return cached
        }
        let action = OpenURLAction { [weak self, weak store] url in
            guard let self, let store else { return .systemAction }
            let handled = store.openAgentURL(
                url,
                baseRoots: self.baseRoots,
                onOpenTask: { taskId in
                    if let task = store.task(for: taskId) {
                        self.onOpenTask(task)
                    }
                },
                onOpenView: { viewRaw in
                    if let view = WorkbenchTaskView(rawValue: viewRaw),
                       let taskId = store.selectedWorkbenchTaskId
                    {
                        self.onOpenTaskView?(taskId, view)
                    }
                }
            )
            return handled ? .handled : .systemAction
        }
        cached = action
        return action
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
    let gutter: CGFloat
    let onToggle: () -> Void

    @State private var isHovered = false

    var body: some View {
        let hang = K9TextScale.shared.scaled(12) + 6
        Button(action: onToggle) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHovered || isExpanded)
                    .padding(.leading, gutter >= hang ? -hang : 0)
                Text(title)
                    .font(.k9(compact ? .caption : .body, weight: .medium))
                    .tint(K9Hue.blue.textColor)
                    .lineLimit(isExpanded ? 2 : 1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(isHovered || isExpanded ? K9TextColor.primary : K9TextColor.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(isExpanded ? String(localized: "Hide Earlier Report") : String(localized: "Show Earlier Report"))
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
    }
}

private struct WorkbenchResultToggle: View {
    let isExpanded: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let label = isExpanded ? String(localized: "Hide Result") : String(localized: "Show Result")
        Button(action: action) {
            K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHovered)
                .frame(minWidth: 20, minHeight: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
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
                    .accessibilityHidden(!hasFooter)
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
        private static weak var hovered: TrackingView?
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
            setHovering(isUnderPointer, async: true)
        }

        private var isUnderPointer: Bool {
            guard let window, window.isKeyWindow else { return false }
            return visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }

        private func setHovering(_ next: Bool, async: Bool) {
            guard isHovering != next else { return }
            isHovering = next
            if next {
                Self.hovered?.setHovering(false, async: async)
                Self.hovered = self
            } else if Self.hovered === self {
                Self.hovered = nil
            }
            if async {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isHovering == next else { return }
                    guard !next || self.isUnderPointer else {
                        self.isHovering = false
                        return
                    }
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
        let isWorking = task.status == .triaging || task.status == .running
        let step = isWorking || task.status == .queued
            ? task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 8) {
                Group {
                    if isWorking {
                        K9Spinner()
                    } else {
                        Image(systemName: task.workbenchStatusSymbolName)
                            .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                            .foregroundStyle(task.workbenchStatusTone.symbolColor)
                    }
                }
                .k9IconSlot(16, height: 16)
                Text(task.workbenchReferenceLabel)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                Text(task.title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                if let step, !step.isEmpty {
                    Text(step)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 280, alignment: .trailing)
                        .help(step)
                }
                Text(task.workbenchStatusText)
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(task.workbenchStatusTone == .red ? K9Hue.red.textColor : K9TextColor.secondary)
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: "chevron.right")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                K9RowBackground(isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(String(localized: "Show \(task.workbenchReferenceLabel)"))
    }
}

struct WorkbenchSuggestionRow: View {
    let title: String
    let symbolName: String
    let action: () -> Void

    static let inset: CGFloat = 12

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        let isHighlighted = isHovered && isEnabled
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbolName)
                    .font(.k9Icon(K9IconSize.standard, weight: .regular))
                    .foregroundStyle(tone(isHighlighted ? K9TextColor.secondary : K9TextColor.tertiary))
                    .k9IconSlot(18)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.k9(.body))
                    .foregroundStyle(tone(isHighlighted ? K9TextColor.primary : K9TextColor.secondary))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 7)
            .background(
                K9RowBackground(isSelected: false, isHovered: isHighlighted, colorScheme: colorScheme)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(K9BareButtonStyle())
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func tone(_ color: Color) -> Color {
        isEnabled ? color : K9TextColor.disabled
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
                Text(String(localized: "\(stepCount) steps"))
                    .fixedSize()
                if failures > 0 {
                    Text(String(localized: "\(failures) failed"))
                        .fontWeight(.medium)
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize()
                }
                if totalMs >= 100 {
                    Text(K9Formatter.formatDuration(milliseconds: totalMs))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .fixedSize()
                }
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHovered)
            }
            .font(.k9(.meta))
            .foregroundStyle(isHovered ? K9TextColor.primary : K9TextColor.secondary)
            .frame(minHeight: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(isExpanded ? String(localized: "Hide Steps") : String(localized: "Show Steps"))
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
    }
}
