import AppKit
import SwiftUI

struct EnqueueTaskSheet: View {
    @Bindable var store: K9Store
    @Environment(\.dismiss) private var dismiss

    @State private var targetKind: EnqueueKind = .pr
    @State private var numberText: String = ""
    @State private var branchText: String = ""
    @State private var taskTitleText: String = ""
    @State private var taskInstructionsText: String = ""
    @State private var taskBaseBranchText: String = ""
    @State private var taskNeedsSimulator: Bool = false
    @State private var evalTitleText: String = ""
    @State private var evalDescriptionText: String = ""
    @State private var guidanceText: String = ""
    @State private var selectedEngine: String = ""
    @State private var repoKey: String?
    @State private var fieldError: FieldError?
    @State private var submitError: String?
    @State private var isClosed = false
    @State private var isSubmitting: Bool = false

    private enum Field {
        case repository
        case taskTitle
        case branch
        case evaluationTitle
        case number
    }

    private struct FieldError {
        let field: Field
        let message: String
    }

    enum EnqueueKind: String, CaseIterable, Identifiable {
        case pr
        case issue
        case task
        case featureEval
        case local
        var id: String { rawValue }
        var title: String {
            switch self {
            case .pr: return String(localized: "Pull Request")
            case .issue: return String(localized: "Issue")
            case .task: return String(localized: "Task")
            case .featureEval: return String(localized: "Evaluation")
            case .local: return String(localized: "Local Branch")
            }
        }

        var sheetTitle: String {
            switch self {
            case .pr, .issue, .task: return String(localized: "New Task")
            case .featureEval: return String(localized: "New Evaluation")
            case .local: return String(localized: "Add Local Branch")
            }
        }

        var submitTitle: String {
            switch self {
            case .pr: return String(localized: "Add PR")
            case .issue: return String(localized: "Add Issue")
            case .task: return String(localized: "Run Task")
            case .featureEval: return String(localized: "Create Evaluation")
            case .local: return String(localized: "Add Local Branch")
            }
        }
    }

    init(store: K9Store, initialTab: K9Tab) {
        self.store = store
        let defaultKey = store.defaultEnqueueRepoKey
        let initialRepo = defaultKey.flatMap { key in store.allRepos.first { $0.key == key } }
            ?? (store.scopeRepos.count == 1 ? store.scopeRepos[0] : nil)
        let githubSync = initialRepo?.githubSync ?? store.scopeHasGitHubRepo
        let initial: EnqueueKind
        switch initialTab {
        case .issues:
            initial = githubSync ? .issue : .task
        case .evaluations:
            initial = .featureEval
        case .local:
            initial = githubSync ? .local : .task
        default:
            initial = githubSync ? .pr : .task
        }
        _targetKind = State(initialValue: initial)
        _repoKey = State(initialValue: defaultKey)
    }

    private var showsRepoPicker: Bool {
        store.allRepos.count > 1
    }

    private var isRepoKeyValid: Bool {
        store.allRepos.contains { $0.key == repoKey }
    }

    private var selectedRepo: RepoSummary? {
        if let repoKey, let match = store.allRepos.first(where: { $0.key == repoKey }) {
            return match
        }
        return store.scopeRepos.count == 1 ? store.scopeRepos[0] : nil
    }

    private var selectedRepoGitHubSync: Bool {
        selectedRepo?.githubSync ?? store.scopeHasGitHubRepo
    }

    private var availableKinds: [EnqueueKind] {
        selectedRepoGitHubSync
            ? [.pr, .issue, .task, .featureEval, .local]
            : [.task, .featureEval, .local]
    }

    private var repoPickerProjects: [ProjectSummary] {
        let projects = store.projects.filter { !$0.repos.isEmpty }
        guard let scopeId = store.projectScopeId else { return projects }
        return projects.filter { $0.id == scopeId } + projects.filter { $0.id != scopeId }
    }

    private var subtitle: String {
        switch targetKind {
        case .pr, .issue:
            return String(localized: "Fetch from GitHub and run through K9's verification pipeline.")
        case .task:
            return String(localized: "An agent works on a new local branch: it implements, verifies and commits there.")
        case .featureEval:
            return String(localized: "Run a lightweight read-only evaluation on a new idea or GitHub issue before deciding to implement.")
        case .local:
            if let repo = store.allRepos.first(where: { $0.key == repoKey }), !repo.isIOS {
                return String(localized: "Run K9's pre-PR checks and quality gates on a local Git branch.")
            }
            return String(localized: "Run K9's pre-PR Simulator QA and quality gates on a local Git branch.")
        }
    }

    private func repoPickerTitle(_ repo: RepoSummary) -> String {
        guard !repo.repo.isEmpty else {
            return [repo.key, repo.role].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let isAmbiguous = store.allRepos.contains { $0.key != repo.key && $0.repo == repo.repo }
        return [repo.repo, repo.role, isAmbiguous ? repo.key : ""]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func error(for field: Field) -> String? {
        fieldError?.field == field ? fieldError?.message : nil
    }

    private func clearErrors() {
        if fieldError != nil {
            fieldError = nil
        }
        if submitError != nil {
            submitError = nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "plus",
                title: targetKind.sheetTitle,
                onClose: { dismiss() }
            ) {
                Text(subtitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: K9TextScale.shared.scaled(32), alignment: .topLeading)
            }

            K9FullWidthSegmentedControl(
                options: availableKinds,
                title: \.title,
                selection: $targetKind
            )
            .onChange(of: targetKind) { clearErrors() }

            VStack(alignment: .leading, spacing: 14) {
                if showsRepoPicker {
                    SettingsSheetField(title: String(localized: "Repository"), error: error(for: .repository)) {
                        Picker("", selection: $repoKey) {
                            if !isRepoKeyValid {
                                Text("Choose a Repository")
                                    .tag(repoKey)
                            }
                            ForEach(repoPickerProjects) { project in
                                Section {
                                    ForEach(project.repos) { repo in
                                        Text(verbatim: repoPickerTitle(repo))
                                            .tag(Optional(repo.key))
                                    }
                                } header: {
                                    Text(verbatim: project.name)
                                }
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onChange(of: repoKey) {
                            clearErrors()
                            if !availableKinds.contains(targetKind) {
                                targetKind = .task
                            }
                            if selectedRepo?.isIOS != true {
                                taskNeedsSimulator = false
                            }
                        }
                    }
                }

                switch targetKind {
                case .task:
                    taskFields
                case .local:
                    localBranchFields
                case .featureEval:
                    evaluationFields
                case .pr, .issue:
                    numberField(
                        title: targetKind == .pr
                            ? String(localized: "Pull Request Number")
                            : String(localized: "Issue Number"),
                        prompt: String(localized: "e.g. 1162")
                    )
                }

                SettingsSheetField(title: String(localized: "Engine")) {
                    Picker("", selection: $selectedEngine) {
                        Text(String(localized: "Default (\(K9HarnessMark.displayTitle(for: selectedRepo?.effectiveEngine ?? store.activeEngine)))")).tag("")
                        ForEach(store.availableEngines, id: \.self) { engine in
                            Text(K9HarnessMark.displayTitle(for: engine)).tag(engine)
                        }
                    }
                    .labelsHidden()
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            Spacer(minLength: 0)

            if let submitError {
                K9InlineError(message: submitError)
            }

            Divider()

            K9SheetFooter(
                primaryTitle: targetKind.submitTitle,
                primarySymbol: targetKind == .task ? "play.fill" : "plus",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: store.offlineReason == nil,
                primaryHelp: store.offlineReason,
                onCancel: { dismiss() },
                onPrimary: submit
            )
        }
        .frame(minHeight: 580, alignment: .topLeading)
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    @ViewBuilder
    private var taskFields: some View {
        SettingsSheetField(title: String(localized: "Task Title"), error: error(for: .taskTitle)) {
            TextField("e.g. Fix login validation edge cases", text: $taskTitleText)
                .textFieldStyle(.roundedBorder)
                .font(.k9(.body))
                .onChange(of: taskTitleText) { clearErrors() }
                .onSubmit { submit() }
        }

        SettingsSheetField(title: String(localized: "Instructions")) {
            editor($taskInstructionsText)
        }

        SettingsSheetField(title: String(localized: "Base Branch (Optional)")) {
            TextField(selectedRepo?.baseBranch ?? "main", text: $taskBaseBranchText)
                .textFieldStyle(.roundedBorder)
                .font(.k9(.body, design: .monospaced))
                .onSubmit { submit() }
        }

        if selectedRepo?.isIOS == true {
            K9CheckboxRow(
                title: String(localized: "Use an iOS Simulator for this task"),
                isOn: $taskNeedsSimulator,
                isDisabled: isSubmitting
            )
        }
    }

    @ViewBuilder
    private var localBranchFields: some View {
        SettingsSheetField(title: String(localized: "Local Git Branch"), error: error(for: .branch)) {
            TextField("e.g. feat/stacked-pr-qa", text: $branchText)
                .textFieldStyle(.roundedBorder)
                .font(.k9(.body, design: .monospaced))
                .onChange(of: branchText) { clearErrors() }
                .onSubmit { submit() }
        }

        SettingsSheetField(title: String(localized: "QA Focus / Guidance (Optional)")) {
            TextField("e.g. Verify onboarding and dark mode layout", text: $guidanceText)
                .textFieldStyle(.roundedBorder)
                .font(.k9(.body))
                .onSubmit { submit() }
        }
    }

    @ViewBuilder
    private var evaluationFields: some View {
        SettingsSheetField(title: String(localized: "Feature Title"), error: error(for: .evaluationTitle)) {
            TextField("e.g. Support keyboard shortcut for quick filter", text: $evalTitleText)
                .textFieldStyle(.roundedBorder)
                .font(.k9(.body))
                .onChange(of: evalTitleText) { clearErrors() }
                .onSubmit { submit() }
        }

        SettingsSheetField(title: String(localized: "Requirement Details (Optional)")) {
            editor($evalDescriptionText)
        }

        if selectedRepoGitHubSync {
            numberField(
                title: String(localized: "GitHub Issue Number (Optional)"),
                prompt: String(localized: "Leave empty for a standalone idea, or e.g. 1162")
            )
        }
    }

    private func numberField(title: String, prompt: String) -> some View {
        SettingsSheetField(title: title, error: error(for: .number)) {
            TextField("", text: $numberText, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .font(.k9(.body))
                .monospacedDigit()
                .onChange(of: numberText) { clearErrors() }
                .onSubmit { submit() }
        }
    }

    private func editor(_ text: Binding<String>) -> some View {
        TextEditor(text: text)
            .font(.k9(.body))
            .frame(minHeight: 86, maxHeight: 160)
            .padding(6)
            .scrollContentBackground(.hidden)
            .k9InputSurface(isEditor: true)
    }

    private var parsedNumber: Int? {
        let trimmed = numberText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard let value = Int(trimmed), value > 0 else { return nil }
        return value
    }

    private func submit() {
        guard store.offlineReason == nil, !isSubmitting else { return }
        if store.isProjectAware && store.allRepos.isEmpty {
            submitError = String(localized: "Add a repository in Settings › Projects first.")
            return
        }
        if showsRepoPicker && !isRepoKeyValid {
            fieldError = FieldError(field: .repository, message: String(localized: "Choose a repository."))
            return
        }
        let engineOverride = selectedEngine.isEmpty ? nil : selectedEngine
        if targetKind == .task {
            let trimmedTitle = taskTitleText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTitle.isEmpty else {
                fieldError = FieldError(field: .taskTitle, message: String(localized: "Enter a task title."))
                return
            }
            let trimmedInstructions = taskInstructionsText.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedBase = taskBaseBranchText.trimmingCharacters(in: .whitespacesAndNewlines)
            clearErrors()
            isSubmitting = true
            Task {
                let taskId = await store.dispatchAdhocTask(
                    title: trimmedTitle,
                    instructions: trimmedInstructions,
                    repoKey: repoKey,
                    engine: engineOverride,
                    baseBranch: trimmedBase.isEmpty ? nil : trimmedBase,
                    needSimulator: selectedRepo?.isIOS == true ? taskNeedsSimulator : false
                )
                isSubmitting = false
                if taskId != nil {
                    dismiss()
                } else {
                    submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't start task \(trimmedTitle)."))
                }
            }
            return
        }

        if targetKind == .local {
            let trimmedBranch = branchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedBranch.isEmpty else {
                fieldError = FieldError(field: .branch, message: String(localized: "Enter a local Git branch name."))
                return
            }
            clearErrors()
            isSubmitting = true
            let guidance = guidanceText.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                let ok = await store.enqueueLocalBranch(
                    branch: trimmedBranch,
                    guidance: guidance.isEmpty ? nil : guidance,
                    repoKey: repoKey,
                    engine: engineOverride
                )
                isSubmitting = false
                if ok {
                    dismiss()
                } else {
                    submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't add branch \(trimmedBranch)."))
                }
            }
            return
        }

        if targetKind == .featureEval {
            let trimmedTitle = evalTitleText.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedDescription = evalDescriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawNumber = selectedRepoGitHubSync ? numberText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let issueNum = selectedRepoGitHubSync ? parsedNumber : nil
            if !rawNumber.isEmpty && issueNum == nil {
                fieldError = FieldError(
                    field: .number,
                    message: String(localized: "Enter a valid positive Issue number or leave it blank.")
                )
                return
            }
            guard !trimmedTitle.isEmpty || issueNum != nil else {
                fieldError = FieldError(
                    field: .evaluationTitle,
                    message: selectedRepoGitHubSync
                        ? String(localized: "Enter a feature title or a GitHub issue number.")
                        : String(localized: "Enter a feature title.")
                )
                return
            }
            clearErrors()
            isSubmitting = true
            Task {
                let ok = await store.createFeatureEval(
                    title: trimmedTitle.isEmpty ? nil : trimmedTitle,
                    description: trimmedDescription.isEmpty ? nil : trimmedDescription,
                    issueNumber: issueNum,
                    repoKey: repoKey,
                    engine: engineOverride
                )
                isSubmitting = false
                if ok {
                    dismiss()
                } else {
                    submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't create the evaluation."))
                }
            }
            return
        }

        guard let number = parsedNumber else {
            fieldError = FieldError(
                field: .number,
                message: String(localized: "Enter a valid positive PR or Issue number.")
            )
            return
        }
        clearErrors()
        isSubmitting = true
        Task {
            let ok: Bool
            if targetKind == .pr {
                ok = await store.enqueuePR(number: number, repoKey: repoKey, engine: engineOverride)
            } else {
                ok = await store.enqueueIssue(number: number, repoKey: repoKey, engine: engineOverride)
            }
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't add #\(String(number))."))
            }
        }
    }
}

private struct K9FullWidthSegmentedControl<Option: Hashable>: NSViewRepresentable {
    let options: [Option]
    let title: (Option) -> String
    @Binding var selection: Option

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.segmentStyle = .automatic
        control.segmentDistribution = .fillEqually
        control.trackingMode = .selectOne
        control.target = context.coordinator
        control.action = #selector(Coordinator.selectionChanged(_:))
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sync(control)
        return control
    }

    func updateNSView(_ nsView: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        sync(nsView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSSegmentedControl, context: Context) -> CGSize? {
        let intrinsic = nsView.fittingSize
        let width = proposal.width.map { max($0, intrinsic.width) } ?? intrinsic.width
        return CGSize(width: width, height: intrinsic.height)
    }

    private func sync(_ control: NSSegmentedControl) {
        let labels = options.map(title)
        if control.segmentCount != labels.count {
            control.segmentCount = labels.count
        }
        for (index, label) in labels.enumerated() {
            if control.label(forSegment: index) != label {
                control.setLabel(label, forSegment: index)
            }
        }
        let targetIndex = options.firstIndex(of: selection) ?? -1
        if control.selectedSegment != targetIndex {
            control.selectedSegment = targetIndex
        }
    }

    final class Coordinator: NSObject {
        var parent: K9FullWidthSegmentedControl

        init(parent: K9FullWidthSegmentedControl) {
            self.parent = parent
        }

        @objc func selectionChanged(_ sender: NSSegmentedControl) {
            let index = sender.selectedSegment
            guard parent.options.indices.contains(index) else { return }
            let chosen = parent.options[index]
            if parent.selection != chosen {
                parent.selection = chosen
            }
        }
    }
}

@MainActor
private func sheetSubmitError(_ store: K9Store, isClosed: Bool, fallback: String) -> String? {
    isClosed ? nil : settingsConsumeError(store, fallback: fallback)
}

private struct K9SheetRepositoryLine: View {
    let slug: String?

    var body: some View {
        if let slug {
            Text(String(localized: "Repository: \(slug)"))
                .font(.k9(.meta, weight: .medium, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
        }
    }
}

struct DraftPublishConfirmationSheet: View {
    let store: K9Store
    let draft: DraftRecord
    let relatedTask: TaskRecord?
    let repoSlug: String?
    let onConfirm: (String) -> Task<Bool, Never>
    @Environment(\.dismiss) private var dismiss
    @State private var editedBody: String
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var isClosed = false

    init(
        store: K9Store,
        draft: DraftRecord,
        relatedTask: TaskRecord?,
        repoSlug: String?,
        onConfirm: @escaping (String) -> Task<Bool, Never>
    ) {
        self.store = store
        self.draft = draft
        self.relatedTask = relatedTask
        self.repoSlug = repoSlug
        self.onConfirm = onConfirm
        _editedBody = State(initialValue: draft.body)
    }

    private var trimmedBody: String {
        editedBody.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "paperplane.fill",
                title: String(localized: "Publish Draft #\(String(draft.id)) to GitHub?"),
                onClose: { dismiss() }
            ) {
                Text(verbatim: "\(draft.targetLabel + (relatedTask?.repoLabelSuffix ?? "")) · \(draft.kind.displayLabel)")
                K9SheetRepositoryLine(slug: repoSlug)
            }

            if let relatedTask {
                Text(relatedTask.title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(2)
            }

            K9Callout(
                hue: nil,
                symbolName: "info.circle",
                message: String(localized: "This action posts publicly to GitHub and cannot be undone from K9.")
            )

            SettingsSheetField(title: String(localized: "Comment Text (Editable)")) {
                TextEditor(text: $editedBody)
                    .font(.k9(.body))
                    .frame(minHeight: 130, maxHeight: 240)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .k9InputSurface(isEditor: true)
                    .disabled(isSubmitting)
            }

            if let submitError {
                K9InlineError(message: submitError)
            }

            Divider()

            K9SheetFooter(
                primaryTitle: String(localized: "Publish to GitHub"),
                primarySymbol: "paperplane.fill",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: !trimmedBody.isEmpty && store.offlineReason == nil,
                primaryHelp: store.offlineReason
                    ?? (trimmedBody.isEmpty ? String(localized: "Enter the comment text.") : nil),
                onCancel: { dismiss() },
                onPrimary: submit
            )
        }
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    private func submit() {
        submitError = nil
        isSubmitting = true
        let publishing = onConfirm(trimmedBody)
        Task {
            let isPublished = await publishing.value
            isSubmitting = false
            if isPublished {
                dismiss()
            } else {
                submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't publish draft #\(String(draft.id))."))
            }
        }
    }
}

private struct SheetCommitList: View {
    let commits: [String]
    let maxHeight: CGFloat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(commits.enumerated()), id: \.offset) { index, commit in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(index + 1))
                            .font(.k9(.meta, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(K9TextColor.tertiary)
                            .frame(minWidth: 16, alignment: .trailing)
                        Text(commit)
                            .font(.k9(.caption, design: .monospaced))
                            .foregroundStyle(K9TextColor.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(K9Layout.wellInset)
        }
        .frame(maxHeight: maxHeight)
        .k9WellSurface()
    }
}

struct MergePRSheet: View {
    @Bindable var store: K9Store
    let context: MergePRContext
    @Environment(\.dismiss) private var dismiss

    @State private var method: PRMergeMethod = .merge
    @State private var pushFixes: Bool
    @State private var ciWait: MergeCIWait
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var isClosed = false
    @State private var publishesReplies: Bool = true

    init(store: K9Store, context: MergePRContext) {
        self.store = store
        self.context = context
        _method = State(initialValue: context.task.autoMergeMethodEnum ?? .merge)
        _pushFixes = State(initialValue: context.pushFixes)
        _ciWait = State(initialValue: context.defaultCIWait ?? context.task.autoMergeCIWait ?? .required)
    }

    private var mergesAtOnce: Bool {
        mergesAtOnce(ciWait)
    }

    private func mergesAtOnce(_ option: MergeCIWait) -> Bool {
        context.task.mergesAtOnce(ciWait: option, pushFixes: pushFixes)
    }

    private var primaryButtonTitle: String {
        if mergesAtOnce {
            return pushFixes
                ? String(localized: "Push & Merge Now")
                : String(localized: "Merge Now")
        }
        return pushFixes
            ? String(localized: "Push & Auto-Merge")
            : String(localized: "Turn On Auto-Merge")
    }

    private var primaryButtonSymbol: String {
        mergesAtOnce ? "arrow.triangle.merge" : "clock.badge.checkmark"
    }

    private var commitsToShow: [String] {
        if let commits = context.diffSummary?.aheadCommits, !commits.isEmpty {
            return commits
        }
        return context.task.fixes
    }

    private var conflictState: MergeConflictState {
        context.task.mergeConflictState(diffSummary: context.diffSummary)
    }

    private var losesLocalCommits: Bool {
        context.pushFixes && !pushFixes && context.task.branchName?.hasPrefix("k9/") != false
    }

    private var cleanupMessage: String {
        let cleanup = context.task.isIOSRepo
            ? String(localized: "After merging on GitHub, K9 will automatically stop the Rex session, release the simulator, remove the local worktree and k9/* branch, and archive this task.")
            : String(localized: "After merging on GitHub, K9 will automatically stop the Rex session, remove the local worktree and k9/* branch, and archive this task.")
        guard losesLocalCommits else { return cleanup }
        return [cleanup, String(localized: "Commits you don't push are deleted with the worktree.")].joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "arrow.triangle.merge",
                title: context.pushFixes
                    ? String(localized: "Push Fixes & Merge PR #\(String(context.task.number))")
                    : String(localized: "Merge PR #\(String(context.task.number))"),
                onClose: { dismiss() }
            ) {
                Text(context.task.title)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            HStack(alignment: .center, spacing: 6) {
                if let card = context.decisionCard {
                    let concern = card.verdict.recommendsMerge ? context.task.qualityGateConcern : nil
                    K9StatusBadge(
                        text: concern?.verdictLabel ?? card.verdict.displayLabel,
                        tone: concern?.tone ?? card.verdict.tone,
                        symbolName: concern?.symbolName ?? card.verdict.symbolName
                    )
                    K9StatusBadge(
                        text: card.riskLevel.displayLabel,
                        tone: card.riskLevel.tone,
                        style: .subtleDot
                    )
                    .help(card.riskReason)
                }
                if let diff = context.diffSummary {
                    K9DiffStat(additions: diff.insertions, deletions: diff.deletions, changedFiles: diff.fileCount)
                }
                Spacer()
            }

            if conflictState == .conflicting || conflictState == .resolvedLocally {
                mergeConflictSheetBanner(state: conflictState)
            }

            if let ciStatus = context.task.ciStatus, ciStatus != .none {
                mergeCIBanner(status: ciStatus, isConflicting: conflictState == .conflicting)
            }

            if context.task.status == .needsDevice || context.task.needsDevice {
                K9Callout(
                    hue: .amber,
                    symbolName: TaskStatus.needsDevice.symbolName,
                    message: String(localized: "This PR recommends physical iPhone verification. Confirm device behavior before merging.")
                )
            }

            SettingsSheetField(title: String(localized: "Merge Method")) {
                Picker("", selection: $method) {
                    ForEach(PRMergeMethod.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(isSubmitting)
            }

            if context.pushFixes {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 8) {
                        K9CheckboxRow(
                            title: String(localized: "Push the agent's local fixes to the PR branch first"),
                            isOn: $pushFixes,
                            isDisabled: isSubmitting
                        )
                        Spacer(minLength: 8)
                        K9MetaTag(text: String(localized: "\(commitsToShow.count) commits"), symbolName: "arrow.up")
                            .fixedSize()
                    }

                    if !commitsToShow.isEmpty {
                        SheetCommitList(commits: commitsToShow, maxHeight: 130)
                            .opacity(pushFixes ? 1 : K9Layout.disabledOpacity)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SettingsSheetField(title: String(localized: "When to Merge")) {
                    Picker("", selection: $ciWait) {
                        ForEach(MergeCIWait.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .disabled(isSubmitting)
                }

                ZStack(alignment: .topLeading) {
                    ForEach(MergeCIWait.allCases) { option in
                        ciWaitDetail(option)
                            .opacity(option == ciWait ? 1 : 0)
                            .accessibilityHidden(option != ciWait)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(K9Layout.wellInset)
                .k9WellSurface()
            }

            K9Callout(hue: nil, symbolName: "info.circle", message: cleanupMessage)

            if !pendingReplies.isEmpty {
                K9CheckboxRow(
                    title: String(localized: "Publish \(pendingReplies.count) pending replies on GitHub first"),
                    isOn: $publishesReplies,
                    isDisabled: isSubmitting
                )
            }

            if let submitError {
                K9InlineError(message: submitError)
            }

            Divider()

            K9SheetFooter(
                primaryTitle: primaryButtonTitle,
                primarySymbol: primaryButtonSymbol,
                isSubmitting: isSubmitting,
                isPrimaryEnabled: conflictState != .conflicting && store.offlineReason == nil,
                primaryHelp: store.offlineReason
                    ?? (conflictState == .conflicting ? String(localized: "Resolve the merge conflicts first.") : nil),
                onCancel: { dismiss() },
                onPrimary: submit
            )
        }
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    private func ciWaitExplanation(_ option: MergeCIWait) -> String {
        let task = context.task
        if task.ciStatus == .passing && mergesAtOnce(option) {
            return String(localized: "All CI checks are already passing. The PR merges right away.")
        }
        if task.hasNoCIChecks && !pushFixes {
            return String(localized: "This PR has no CI checks so far. K9 merges and cleans up once none have shown up for 5 minutes. If some do, K9 waits for them.")
        }
        guard option == .required else {
            return pushFixes
                ? String(localized: "K9 will push your local commits, check GitHub CI every 20s, merge and clean up automatically when all checks pass, or cancel with a notification if CI fails.")
                : String(localized: "K9 will monitor GitHub CI every 20s, merge and clean up automatically when all checks pass, or cancel with a notification if CI fails.")
        }
        if !task.ciChecks.isEmpty && !task.hasRequiredCI {
            return String(localized: "K9 found no required CI checks for \(task.effectiveBaseBranch) on GitHub, so it merges after all checks pass and cancels with a notification if one fails.")
        }
        if mergesAtOnce(option) {
            return String(localized: "The required CI checks have passed. The PR merges right away, even if other checks are still running or failed.")
        }
        return pushFixes
            ? String(localized: "K9 will push your local commits and check GitHub CI every 20s. It merges and cleans up once the required checks pass, even if others are still running or failed, and cancels with a notification if a required check fails.")
            : String(localized: "K9 will check GitHub CI every 20s. It merges and cleans up once the required checks pass, even if others are still running or failed, and cancels with a notification if a required check fails.")
    }

    @ViewBuilder
    private func ciWaitDetail(_ option: MergeCIWait) -> some View {
        if option != .nothing {
            VStack(alignment: .leading, spacing: 4) {
                Text(ciWaitExplanation(option))
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                if option == .required && !context.task.requiredCIChecks.isEmpty {
                    Text("Required: \(context.task.requiredCIChecks.map(\.name).joined(separator: ", "))")
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9TextColor.primary)
                }
            }
        } else if pushFixes || context.task.ciStatus != .passing {
            HStack(alignment: .top, spacing: 6) {
                K9LineAlignedIcon(
                    symbolName: "exclamationmark.triangle.fill",
                    color: K9Hue.amber.symbolColor,
                    boxWidth: 15
                )
                Text("Won't wait for CI. If GitHub requires checks that are still running, K9 merges as soon as they pass.")
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9Hue.amber.textColor)
            }
        } else {
            Text("All CI checks are already passing. The PR merges right away.")
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
        }
    }

    private func mergeConflictSheetBanner(state: MergeConflictState) -> some View {
        let message: String = state == .conflicting
            ? String(localized: "This PR has unresolved merge conflicts with the latest \(context.task.baseRef). Resolve conflicts in Rex before merging.")
            : String(localized: "GitHub reports a conflict, but the agent's local commit merges cleanly with the latest \(context.task.effectiveBaseBranch). Push it to resolve the conflict and merge.")

        return K9Callout(hue: state.tone.hue, symbolName: state.symbolName, message: message)
    }

    private func mergeCIBanner(status: CIStatus, isConflicting: Bool) -> some View {
        let message: String = {
            let total = String(context.task.ciChecks.count)
            let passed = String(context.task.ciPassedCount)
            let pending = String(context.task.ciPendingCount)
            let failed = String(context.task.ciFailedCount)
            switch status {
            case .passing:
                return String(localized: "All GitHub CI checks passed (\(passed)/\(total)).")
            case .pending:
                if isConflicting {
                    return String(localized: "GitHub CI is running (\(pending) pending), and will re-run after merge conflicts are resolved.")
                }
                return String(localized: "GitHub CI is still running (\(pending) pending).")
            case .actionRequired:
                if isConflicting {
                    return String(localized: "A GitHub Actions workflow awaits approval; resolve merge conflicts first so CI runs on the merged commit.")
                }
                return String(localized: "A GitHub Actions workflow awaits maintainer approval. Continuing will approve and run CI automatically.")
            case .failing:
                if isConflicting {
                    return String(localized: "GitHub CI has failing checks (\(failed) failed). Resolve merge conflicts first, then re-check CI.")
                }
                return String(localized: "GitHub CI has failing checks (\(failed) failed). Verify failures before merging.")
            case .none:
                return String(localized: "No CI Checks")
            }
        }()

        return K9Callout(hue: status.tone.hue, symbolName: status.symbolName, message: message)
    }

    private var pendingReplies: [DraftRecord] {
        store.drafts(for: context.task.id)
    }

    private func submit() {
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.mergePR(
                context.task,
                method: method,
                pushFixes: pushFixes,
                ciWait: ciWait,
                publishingDrafts: publishesReplies ? pendingReplies : []
            )
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't merge PR #\(String(context.task.number))."))
            }
        }
    }
}

struct MergeStackContext: Identifiable, Equatable {
    let id = UUID()
    let task: TaskRecord
}

struct MergeStackSheet: View {
    let store: K9Store
    let context: MergeStackContext
    @Environment(\.dismiss) private var dismiss

    @State private var method: PRMergeMethod
    @State private var submittedTasks: [TaskRecord]?
    @State private var submitError: String?
    @State private var isClosed = false

    init(store: K9Store, context: MergeStackContext) {
        self.store = store
        self.context = context
        _method = State(initialValue: context.task.autoMergeMethodEnum ?? .merge)
    }

    private var isSubmitting: Bool {
        submittedTasks != nil
    }

    private var stackTasks: [TaskRecord] {
        guard let stackId = context.task.stackId, !stackId.isEmpty else {
            return [context.task]
        }
        return store.allTasks
            .filter { $0.isPR && $0.stackId == stackId && $0.status != .archived }
            .sorted { ($0.stackOrder ?? Int.max, $0.number) < ($1.stackOrder ?? Int.max, $1.number) }
    }

    var body: some View {
        let tasks = submittedTasks ?? stackTasks
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "arrow.triangle.merge",
                title: String(localized: "Merge Stack"),
                onClose: { dismiss() }
            ) {
                if let base = tasks.first?.effectiveBaseBranch {
                    Text(String(localized: "\(tasks.count) PRs into \(base)"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            SettingsSheetField(title: String(localized: "Merge Order"), labelsContent: false) {
                taskList(tasks)
            }

            SettingsSheetField(title: String(localized: "Merge Method")) {
                Picker("", selection: $method) {
                    ForEach(PRMergeMethod.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(isSubmitting)
            }

            K9Callout(
                hue: nil,
                symbolName: "info.circle",
                message: String(localized: "K9 merges these PRs on GitHub from top to bottom and rebases the next one after each merge. It stops at the first PR that isn't ready, fails to merge, or needs new checks after the rebase. PRs merged before that stay merged, and K9 archives their tasks and removes their worktrees.")
            )

            if let submitError {
                K9InlineError(message: submitError)
            }

            Divider()

            K9SheetFooter(
                primaryTitle: String(localized: "Merge Stack"),
                primarySymbol: "arrow.triangle.merge",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: !tasks.isEmpty && store.offlineReason == nil && !store.isPerformingAction,
                primaryHelp: store.offlineReason,
                onCancel: { dismiss() },
                onPrimary: { submit(tasks) }
            )
        }
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    private func taskList(_ tasks: [TaskRecord]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                    taskRow(store.task(for: task.id) ?? task, position: index + 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(K9Layout.wellInset)
        }
        .frame(maxHeight: 240)
        .k9WellSurface()
    }

    private func taskRow(_ task: TaskRecord, position: Int) -> some View {
        K9AdaptiveRow(horizontalSpacing: 8, verticalSpacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(String(position))
                    .font(.k9(.meta, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    .frame(minWidth: 16, alignment: .trailing)
                Text(verbatim: "\(task.displayNumber) \(task.title)")
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(2)
            }
        } trailing: {
            if task.status == .archived {
                K9StatusBadge(
                    text: task.effectiveStatusDisplayLabel,
                    tone: task.effectiveStatusTone,
                    symbolName: task.effectiveStatusSymbolName
                )
            } else if let tier = task.blockerTierEnum {
                K9StatusBadge(
                    text: tier.displayLabel,
                    tone: tier.tone,
                    symbolName: tier.symbolName
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func submit(_ tasks: [TaskRecord]) {
        submitError = nil
        submittedTasks = tasks
        Task {
            let isDone = await store.shipStack(for: context.task, method: method)
            if isDone {
                dismiss()
            } else {
                submittedTasks = nil
                submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't merge the PR stack."))
            }
        }
    }
}

struct CreatePRSheet: View {
    @Bindable var store: K9Store
    let context: CreatePRContext
    @Environment(\.dismiss) private var dismiss

    @State private var titleText: String
    @State private var bodyText: String
    @State private var isDraft: Bool = false
    @State private var submitError: String?
    @State private var isClosed = false

    init(store: K9Store, context: CreatePRContext) {
        self.store = store
        self.context = context
        _titleText = State(initialValue: context.defaultTitle)
        _bodyText = State(initialValue: context.defaultBody)
    }

    private var isSubmitting: Bool {
        store.creatingPRTaskId == context.task.id
    }

    private var trimmedTitle: String {
        titleText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var commitsToShow: [String] {
        context.diffSummary?.aheadCommits ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "arrow.up.doc.fill",
                title: context.task.hasGitHubItem
                    ? String(localized: "Create Pull Request · Issue #\(String(context.task.number))")
                    : String(localized: "Create Pull Request"),
                onClose: { dismiss() }
            ) {
                Text(verbatim: "\(context.branchName) → \(context.task.effectiveBaseBranch)")
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            HStack(alignment: .center, spacing: 6) {
                if let card = context.decisionCard {
                    K9StatusBadge(
                        text: card.verdict.displayLabel,
                        tone: card.verdict.tone,
                        symbolName: card.verdict.symbolName
                    )
                    K9StatusBadge(
                        text: card.riskLevel.displayLabel,
                        tone: card.riskLevel.tone,
                        style: .subtleDot
                    )
                    .help(card.riskReason)
                }
                if let diff = context.diffSummary {
                    K9DiffStat(additions: diff.insertions, deletions: diff.deletions, changedFiles: diff.fileCount)
                }
                if !commitsToShow.isEmpty {
                    K9MetaTag(text: String(localized: "\(commitsToShow.count) commits"), symbolName: "arrow.up")
                }
                Spacer()
            }

            SettingsSheetField(title: String(localized: "PR Title")) {
                TextField("Pull request title", text: $titleText)
                    .textFieldStyle(.roundedBorder)
                    .font(.k9(.body))
                    .disabled(isSubmitting)
            }

            SettingsSheetField(title: String(localized: "PR Description")) {
                TextEditor(text: $bodyText)
                    .font(.k9(.body))
                    .frame(minHeight: 110, maxHeight: 160)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .k9InputSurface(isEditor: true)
                    .disabled(isSubmitting)
            }

            if !commitsToShow.isEmpty {
                SettingsSheetField(title: String(localized: "Local Commits to Push"), labelsContent: false) {
                    SheetCommitList(commits: commitsToShow, maxHeight: 110)
                }
            }

            K9CheckboxRow(
                title: String(localized: "Create as Draft PR"),
                isOn: $isDraft,
                isDisabled: isSubmitting
            ) {
                Text("Open as a GitHub Draft PR if you want extra review before marking it ready for merge.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(K9Layout.wellInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .k9WellSurface()

            K9Callout(
                hue: nil,
                symbolName: "info.circle",
                message: context.task.isIOSRepo
                    ? String(localized: "K9 pushes this branch, opens the PR on GitHub, and hands the verified worktree and Simulator screenshots to the Pull Requests page without running the Simulator again.")
                    : String(localized: "K9 pushes this branch, opens the PR on GitHub, and hands the verified worktree to the Pull Requests page without verifying again.")
            )

            if let submitError {
                K9InlineError(message: submitError)
            }

            Divider()

            K9SheetFooter(
                primaryTitle: String(localized: "Push & Create PR"),
                primarySymbol: "arrow.up.doc.fill",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: !trimmedTitle.isEmpty && store.offlineReason == nil,
                primaryHelp: store.offlineReason
                    ?? (trimmedTitle.isEmpty ? String(localized: "Enter a PR title.") : nil),
                onCancel: { dismiss() },
                onPrimary: submit
            )
        }
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    private func submit() {
        guard !trimmedTitle.isEmpty else { return }
        submitError = nil
        Task {
            let prTaskId = await store.createPRFromIssue(
                context.task,
                title: trimmedTitle,
                body: bodyText.trimmingCharacters(in: .whitespacesAndNewlines),
                isDraft: isDraft
            )
            if prTaskId != nil {
                dismiss()
            } else {
                submitError = sheetSubmitError(
                    store,
                    isClosed: isClosed,
                    fallback: context.task.hasGitHubItem
                        ? String(localized: "Couldn't create a PR for Issue #\(String(context.task.number)).")
                        : String(localized: "Couldn't create a PR for \(context.task.displayTag).")
                )
            }
        }
    }
}

struct MergeLocalTaskSheet: View {
    @Bindable var store: K9Store
    let context: MergeLocalContext
    @Environment(\.dismiss) private var dismiss

    @State private var method: LocalMergeMethod = .squash
    @State private var commitMessage: String
    @State private var deleteBranch: Bool
    @State private var submitError: String?
    @State private var isClosed = false

    init(store: K9Store, context: MergeLocalContext) {
        self.store = store
        self.context = context
        _commitMessage = State(initialValue: context.defaultMessage)
        _deleteBranch = State(initialValue: context.branchName.hasPrefix("k9/"))
    }

    private var isSubmitting: Bool {
        store.mergingLocalTaskId == context.task.id
    }

    private var commitsToShow: [String] {
        context.diffSummary?.aheadCommits ?? []
    }

    private var canOpenRex: Bool {
        context.task.worktreePath != nil || context.task.rexSessionId != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "arrow.triangle.merge",
                title: String(localized: "Merge into \(context.task.effectiveBaseBranch)"),
                onClose: { dismiss() }
            ) {
                Text(verbatim: "\(context.branchName) → \(context.task.effectiveBaseBranch)")
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            HStack(alignment: .center, spacing: 6) {
                if let card = context.decisionCard {
                    K9StatusBadge(
                        text: card.verdict.displayLabel,
                        tone: card.verdict.tone,
                        symbolName: card.verdict.symbolName
                    )
                    K9StatusBadge(
                        text: card.riskLevel.displayLabel,
                        tone: card.riskLevel.tone,
                        style: .subtleDot
                    )
                    .help(card.riskReason)
                }
                if let diff = context.diffSummary {
                    K9DiffStat(additions: diff.insertions, deletions: diff.deletions, changedFiles: diff.fileCount)
                }
                if !commitsToShow.isEmpty {
                    K9MetaTag(text: String(localized: "\(commitsToShow.count) commits"), symbolName: "arrow.up")
                }
                Spacer()
            }

            SettingsSheetField(title: String(localized: "Merge Method")) {
                Picker("", selection: $method) {
                    ForEach(LocalMergeMethod.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(isSubmitting)
            }

            if method != .rebase {
                SettingsSheetField(title: String(localized: "Commit Message")) {
                    TextField("Commit message", text: $commitMessage)
                        .textFieldStyle(.roundedBorder)
                        .font(.k9(.body))
                        .disabled(isSubmitting)
                }
            }

            if !commitsToShow.isEmpty {
                SettingsSheetField(title: String(localized: "Local Commits to Merge"), labelsContent: false) {
                    SheetCommitList(commits: commitsToShow, maxHeight: 110)
                }
            }

            K9CheckboxRow(
                title: String(localized: "Delete branch after merge"),
                isOn: $deleteBranch,
                isDisabled: isSubmitting
            ) {
                Text("K9 merges into \(context.task.effectiveBaseBranch) locally, cleans up the worktree and Rex tab, and archives this task.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(K9Layout.wellInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .k9WellSurface()

            if let submitError {
                K9InlineError(message: submitError)
                if canOpenRex {
                    Button {
                        store.openInRex(for: context.task)
                        dismiss()
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Open in Rex.app"),
                            symbolName: "arrow.up.forward.app"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Divider()

            K9SheetFooter(
                primaryTitle: String(localized: "Merge Locally"),
                primarySymbol: "arrow.triangle.merge",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: store.offlineReason == nil,
                primaryHelp: store.offlineReason,
                onCancel: { dismiss() },
                onPrimary: submit
            )
        }
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    private func submit() {
        submitError = nil
        let outgoingMessage = method == .rebase ? nil : commitMessage
        Task {
            let result = await store.mergeLocalTask(
                taskId: context.task.id,
                method: method,
                message: outgoingMessage,
                deleteBranch: deleteBranch
            )
            if result.ok {
                dismiss()
            } else {
                submitError = sheetSubmitError(
                    store,
                    isClosed: isClosed,
                    fallback: result.error
                        ?? String(localized: "Couldn't merge \(context.branchName) into \(context.task.effectiveBaseBranch).")
                )
            }
        }
    }
}

struct CloseTaskSheet: View {
    @Bindable var store: K9Store
    let context: CloseTaskContext
    @Environment(\.dismiss) private var dismiss

    @State private var commentText: String
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var isClosed = false

    init(store: K9Store, context: CloseTaskContext) {
        self.store = store
        self.context = context
        _commentText = State(initialValue: context.defaultComment)
    }

    private var lossMessage: String {
        [
            String(localized: "K9 closes it on GitHub, stops any run, and archives this task."),
            store.archiveConfirmationMessage(for: context.task),
        ]
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "xmark.octagon",
                isDestructive: true,
                title: context.task.isPR
                    ? String(localized: "Close PR #\(String(context.task.number)) on GitHub?")
                    : String(localized: "Close Issue #\(String(context.task.number)) on GitHub?"),
                onClose: { dismiss() }
            ) {
                Text(context.task.title)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            SettingsSheetField(title: String(localized: "Closing Comment (Optional)")) {
                TextEditor(text: $commentText)
                    .font(.k9(.body))
                    .frame(minHeight: 110, maxHeight: 190)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .k9InputSurface(isEditor: true)
                    .disabled(isSubmitting)
            }

            K9Callout(
                hue: nil,
                symbolName: "info.circle",
                message: lossMessage
            )

            if let submitError {
                K9InlineError(message: submitError)
            }

            Divider()

            K9SheetFooter(
                primaryTitle: String(localized: "Close on GitHub"),
                primarySymbol: "xmark.octagon",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: store.offlineReason == nil,
                primaryHelp: store.offlineReason,
                isDestructive: true,
                onCancel: { dismiss() },
                onPrimary: submit
            )
        }
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    private func submit() {
        submitError = nil
        isSubmitting = true
        Task {
            let trimmed = commentText.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = await store.closeTask(context.task, comment: trimmed.isEmpty ? nil : trimmed)
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't close \(context.task.displayTag)."))
            }
        }
    }
}

struct RejectEvaluationSheet: View {
    @Bindable var store: K9Store
    let context: RejectEvaluationContext
    @Environment(\.dismiss) private var dismiss

    @State private var reasonText: String
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var isClosed = false

    init(store: K9Store, context: RejectEvaluationContext) {
        self.store = store
        self.context = context
        _reasonText = State(initialValue: context.defaultReason)
    }

    private var trimmedReason: String {
        reasonText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var lossMessage: String {
        [
            String(localized: "K9 stops any run and archives this evaluation with your reason."),
            store.archiveConfirmationMessage(for: context.task),
            context.task.hasGitHubItem ? String(localized: "The GitHub issue stays open.") : "",
        ]
        .filter { !$0.isEmpty }
        .joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "xmark.circle",
                isDestructive: true,
                title: String(localized: "Reject & Archive This Evaluation?"),
                onClose: { dismiss() }
            ) {
                Text(context.task.title)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            SettingsSheetField(
                title: String(localized: "Rejection Reason (Required)"),
                hint: String(localized: "This reason will be saved and displayed on the archived evaluation.")
            ) {
                TextEditor(text: $reasonText)
                    .font(.k9(.body))
                    .frame(minHeight: 110, maxHeight: 190)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .k9InputSurface(isEditor: true)
                    .disabled(isSubmitting)
            }

            K9Callout(
                hue: nil,
                symbolName: "info.circle",
                message: lossMessage
            )

            if let submitError {
                K9InlineError(message: submitError)
            }

            Divider()

            K9SheetFooter(
                primaryTitle: String(localized: "Reject & Archive"),
                primarySymbol: "xmark.circle",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: !trimmedReason.isEmpty && store.offlineReason == nil,
                primaryHelp: store.offlineReason
                    ?? (trimmedReason.isEmpty ? String(localized: "Enter a rejection reason.") : nil),
                isDestructive: true,
                onCancel: { dismiss() },
                onPrimary: submit
            )
        }
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    private func submit() {
        let reason = trimmedReason
        guard !reason.isEmpty else { return }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.rejectEvaluation(context.task, reason: reason)
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't reject \(context.task.displayTag)."))
            }
        }
    }
}

private struct ExistingPRRow: View {
    let pr: RelatedPRRecord?
    let title: String
    let isInK9: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                if let pr {
                    Text(verbatim: "#\(pr.number)")
                        .font(.k9(.meta, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                    K9StatusBadge(text: pr.stateBadgeLabel, tone: pr.stateTone, symbolName: pr.stateSymbolName)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    K9Octicon(name: TaskKind.pr.octiconName)
                        .foregroundStyle(K9TextColor.secondary)
                }
                Text(title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: isInK9 ? "chevron.right" : "arrow.up.right.square")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, K9Layout.cardInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                K9RowBackground(kind: .place, isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
                    .padding(4)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(isInK9 ? String(localized: "Open Task") : String(localized: "Open on GitHub"))
    }
}

struct ForceApproveEvaluationSheet: View {
    @Bindable var store: K9Store
    let context: ForceApproveEvaluationContext
    @Environment(\.dismiss) private var dismiss

    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var isClosed = false

    private var blockingPRs: [RelatedPRRecord] {
        context.task.sortedRelatedPRs.filter(\.isBlocking)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "checkmark.circle.fill",
                title: String(localized: "Implement Anyway?"),
                onClose: { dismiss() }
            ) {
                Text(context.task.title)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            K9Callout(
                hue: .amber,
                symbolName: "exclamationmark.triangle.fill",
                message: String(localized: "An open or merged pull request already exists for this evaluation. Approving now will start implementation and may duplicate existing work.")
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("Existing Pull Requests")
                    .font(.k9(.meta, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                    .accessibilityAddTraits(.isHeader)

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(blockingPRs.enumerated()), id: \.element.id) { index, pr in
                            if index > 0 {
                                K9RowDivider()
                            }
                            ExistingPRRow(
                                pr: pr,
                                title: pr.title.isEmpty
                                    ? String(localized: "Pull Request #\(String(pr.number))")
                                    : pr.title,
                                isInK9: store.hasLocalPRTask(number: pr.number, repoKey: context.task.repoKey)
                            ) {
                                store.openRelatedPR(pr, for: context.task)
                                dismiss()
                            }
                        }

                        if blockingPRs.isEmpty, let prNumber = context.task.linkedPrNumber {
                            ExistingPRRow(
                                pr: nil,
                                title: String(localized: "Linked PR #\(String(prNumber))"),
                                isInK9: store.hasLocalPRTask(number: prNumber, repoKey: context.task.repoKey)
                            ) {
                                store.openLinkedPR(for: context.task)
                                dismiss()
                            }
                        }
                    }
                }
                .frame(maxHeight: 160)
                .k9WellSurface()
            }

            if let submitError {
                K9InlineError(message: submitError)
            }

            Divider()

            K9SheetFooter(
                primaryTitle: String(localized: "Implement Anyway"),
                primarySymbol: "checkmark.circle.fill",
                isSubmitting: isSubmitting,
                isPrimaryEnabled: store.offlineReason == nil,
                primaryHelp: store.offlineReason,
                onCancel: { dismiss() },
                onPrimary: submit
            )
        }
        .k9SheetFrame(.standard)
        .onDisappear { isClosed = true }
    }

    private func submit() {
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.approveEvaluation(
                context.task,
                guidance: context.guidance,
                force: true
            )
            isSubmitting = false
            if ok {
                context.onApproved?()
                dismiss()
            } else {
                submitError = sheetSubmitError(store, isClosed: isClosed, fallback: String(localized: "Couldn't approve \(context.task.displayTag)."))
            }
        }
    }
}
