import SwiftUI

struct WorkbenchProgressStep: Identifiable {
    enum State {
        case done
        case waiting
        case running
        case current
        case next
    }

    let id: String
    let title: String
    let state: State
    let trailing: String?
    let detail: String?
    let task: TaskRecord?
}

enum WorkbenchOutput: Identifiable {
    case screenshots(task: TaskRecord, shots: [TaskScreenshot], pairs: Int)
    case pullRequest(TaskRecord)

    var id: String {
        switch self {
        case .screenshots(let task, _, _): return "shots-\(task.id)"
        case .pullRequest(let task): return "pr-\(task.id)"
        }
    }

    var task: TaskRecord {
        switch self {
        case .screenshots(let task, _, _): return task
        case .pullRequest(let task): return task
        }
    }
}

struct WorkbenchThreadOverview {
    let steps: [WorkbenchProgressStep]
    let outputs: [WorkbenchOutput]
    let mentioned: [WorkbenchInvolvedTask]
    let trackedTaskIds: [String]
}

extension K9Store {
    func workbenchThreadOverview(for session: WorkbenchSessionSummary) -> WorkbenchThreadOverview {
        let messages = workbenchMessagesBySessionId[session.id] ?? []
        let plan = (workbenchPlansBySessionId[session.id] ?? []).filter { $0.state != "dropped" }
        let involved = workbenchInvolvedTasks(messages: messages, session: session)
        let questions = messages.compactMap(\.question).filter(\.isOpen)
        let asked = Set(questions.compactMap(\.taskId))
        let pending = Set(involved.filter { $0.pendingAction != nil }.map(\.task.id))
        let tracked = Self.trackedWorkbenchTaskIds(messages: messages, plan: plan, watched: session.watchedTaskIds)
            .compactMap { task(for: $0) }

        let steps = plan.isEmpty
            ? tracked.map { progressStep(for: $0, title: $0.title, planned: nil, id: $0.id, asked: asked, pending: pending) }
            : plannedSteps(plan, asked: asked, pending: pending, hasLooseQuestion: questions.contains { $0.taskId == nil })

        var outputs: [WorkbenchOutput] = []
        for task in tracked.reversed() {
            let artifacts = artifacts(for: task.id)
            if !artifacts.screenshots.isEmpty {
                outputs.append(.screenshots(task: task, shots: artifacts.screenshots, pairs: artifacts.screenshotPairs.count))
            }
        }
        if !plan.isEmpty {
            outputs += tracked.reversed().filter(\.isPR).map { .pullRequest($0) }
        }
        let trackedIds = Set(tracked.map(\.id))
        return WorkbenchThreadOverview(
            steps: steps,
            outputs: outputs,
            mentioned: involved.filter { !trackedIds.contains($0.task.id) },
            trackedTaskIds: tracked.map(\.id)
        )
    }

    private func plannedSteps(
        _ plan: [WorkbenchPlanStep],
        asked: Set<String>,
        pending: Set<String>,
        hasLooseQuestion: Bool
    ) -> [WorkbenchProgressStep] {
        let waits = plan.contains { step in step.taskId.map { asked.contains($0) || pending.contains($0) } ?? false }
        var looseQuestion = hasLooseQuestion && !waits
        return plan.enumerated().map { index, step in
            let id = "step-\(index)"
            if looseQuestion, step.state == "current" {
                looseQuestion = false
                return WorkbenchProgressStep(
                    id: id,
                    title: step.title,
                    state: .waiting,
                    trailing: String(localized: "Waiting for You"),
                    detail: nil,
                    task: step.taskId.flatMap { task(for: $0) }
                )
            }
            guard let task = step.taskId.flatMap({ task(for: $0) }) else {
                let state: WorkbenchProgressStep.State = step.state == "done" ? .done : step.state == "current" ? .current : .next
                return WorkbenchProgressStep(id: id, title: step.title, state: state, trailing: nil, detail: nil, task: nil)
            }
            return progressStep(for: task, title: step.title, planned: step.state, id: id, asked: asked, pending: pending)
        }
    }

    private func progressStep(
        for task: TaskRecord,
        title: String,
        planned: String?,
        id: String,
        asked: Set<String>,
        pending: Set<String>
    ) -> WorkbenchProgressStep {
        func step(_ state: WorkbenchProgressStep.State, _ trailing: String?, _ detail: String? = nil) -> WorkbenchProgressStep {
            WorkbenchProgressStep(id: id, title: title, state: state, trailing: trailing, detail: detail, task: task)
        }
        if planned == "done" {
            return step(.done, task.engine.map { K9HarnessMark.displayTitle(for: $0) })
        }
        if planned == "next" {
            return step(.next, nil)
        }
        if asked.contains(task.id) {
            return step(.waiting, String(localized: "Waiting for You"), task.workbenchStatusText)
        }
        if pending.contains(task.id) {
            return step(.waiting, WorkbenchActionState.pending.displayLabel, task.workbenchStatusText)
        }
        if task.status.isRunningLike {
            let live = task.status == .running ? task.progressStep?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
            return step(.running, task.workbenchStatusText, live.isEmpty ? nil : live)
        }
        if planned == nil, task.status == .archived {
            return step(.done, task.workbenchStatusText)
        }
        return step(.current, task.workbenchStatusText)
    }

    private static func trackedWorkbenchTaskIds(
        messages: [WorkbenchMessage],
        plan: [WorkbenchPlanStep],
        watched: [String]
    ) -> [String] {
        var seen: Set<String> = []
        var ids: [String] = []
        func add(_ id: String?) {
            guard let id, seen.insert(id).inserted else { return }
            ids.append(id)
        }
        for message in messages {
            switch message.role {
            case "event":
                add(message.taskId)
            case "tool" where message.toolOk == true && WorkbenchFormat.dispatchTools.contains(message.toolName ?? ""):
                add(message.taskId)
            case "action":
                if let action = message.action, action.state == "confirmed" {
                    add(action.taskId ?? message.taskId)
                }
            default:
                break
            }
        }
        plan.forEach { add($0.taskId) }
        watched.forEach { add($0) }
        return ids
    }
}
