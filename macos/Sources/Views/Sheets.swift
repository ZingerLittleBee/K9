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
    @State private var validationError: String?
    @State private var isSubmitting: Bool = false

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
            case .featureEval: return String(localized: "Feature Eval")
            case .local: return String(localized: "Local Branch")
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

    private var localBranchSubtitle: String {
        if let repo = store.allRepos.first(where: { $0.key == repoKey }), !repo.isIOS {
            return String(localized: "Run K9's pre-PR checks and quality gates on a local Git branch.")
        }
        return String(localized: "Run K9's pre-PR Simulator QA and quality gates on a local Git branch.")
    }

    private func repoPickerTitle(_ repo: RepoSummary) -> String {
        var parts = [repo.key]
        if !repo.repo.isEmpty {
            parts.append(repo.repo)
        }
        if !repo.role.isEmpty {
            parts.append(repo.role)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                K9BrandGlyph(size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        targetKind == .task
                            ? String(localized: "New Task")
                            : (targetKind == .local
                                ? String(localized: "Enqueue Local Branch")
                                : (targetKind == .featureEval
                                    ? String(localized: "New Feature Evaluation")
                                    : String(localized: "Enqueue PR or Issue")))
                    )
                    .font(.k9(.title, weight: .semibold))
                    .lineLimit(1)
                    Text(
                        targetKind == .task
                            ? String(localized: "Dispatch Rex on a fresh local branch to implement, verify, and commit locally.")
                            : (targetKind == .local
                                ? localBranchSubtitle
                                : (targetKind == .featureEval
                                    ? String(localized: "Run a lightweight read-only evaluation on a new idea or GitHub issue before deciding to implement.")
                                    : String(localized: "Fetch from GitHub and run through K9's verification pipeline.")))
                    )
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 32, alignment: .topLeading)
                }
                Spacer(minLength: 8)
                K9SheetCloseButton { dismiss() }
            }

            K9FullWidthSegmentedControl(
                options: availableKinds,
                title: \.title,
                selection: $targetKind
            )
            .onChange(of: targetKind) {
                if validationError != nil {
                    validationError = nil
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                if showsRepoPicker {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Repository")
                            .font(.k9(.caption, weight: .medium))
                        Picker("Repository", selection: $repoKey) {
                            if !isRepoKeyValid {
                                Text(String(localized: "Choose a repository."))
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
                            if validationError != nil {
                                validationError = nil
                            }
                            if !availableKinds.contains(targetKind) {
                                targetKind = .task
                            }
                            if selectedRepo?.isIOS != true {
                                taskNeedsSimulator = false
                            }
                        }
                    }
                }

                if targetKind == .task {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Task Title")
                            .font(.k9(.caption, weight: .medium))
                        TextField("e.g. Fix login validation edge cases", text: $taskTitleText)
                            .textFieldStyle(.roundedBorder)
                            .font(.k9(.body))
                            .onChange(of: taskTitleText) {
                                if validationError != nil {
                                    validationError = nil
                                }
                            }
                            .onSubmit { submit() }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Instructions")
                            .font(.k9(.caption, weight: .medium))
                        TextEditor(text: $taskInstructionsText)
                            .font(.k9(.body))
                            .frame(height: 86)
                            .padding(5)
                            .scrollContentBackground(.hidden)
                            .background(
                                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                                    .fill(Color(nsColor: .textBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.8), lineWidth: 0.5)
                            )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Base Branch (Optional)")
                            .font(.k9(.caption, weight: .medium))
                        TextField(selectedRepo?.baseBranch ?? "main", text: $taskBaseBranchText)
                            .textFieldStyle(.roundedBorder)
                            .font(.k9(.body, design: .monospaced))
                            .onSubmit { submit() }
                    }

                    if selectedRepo?.isIOS == true {
                        HStack(alignment: .center, spacing: 8) {
                            K9Checkbox(
                                isOn: $taskNeedsSimulator,
                                isDisabled: isSubmitting,
                                accessibilityTitle: String(localized: "Lease an iOS Simulator for this task")
                            )
                            Text("Lease an iOS Simulator for this task")
                                .font(.k9(.caption))
                                .foregroundStyle(.primary)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if !isSubmitting {
                                        taskNeedsSimulator.toggle()
                                    }
                                }
                        }
                    }
                } else if targetKind == .local {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Local Git Branch")
                            .font(.k9(.caption, weight: .medium))
                        TextField("e.g. feat/stacked-pr-qa", text: $branchText)
                            .textFieldStyle(.roundedBorder)
                            .font(.k9(.body, design: .monospaced))
                            .onChange(of: branchText) {
                                if validationError != nil {
                                    validationError = nil
                                }
                            }
                            .onSubmit { submit() }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("QA Focus / Guidance (Optional)")
                            .font(.k9(.caption, weight: .medium))
                        TextField("e.g. Verify onboarding and dark mode layout", text: $guidanceText)
                            .textFieldStyle(.roundedBorder)
                            .font(.k9(.body))
                            .onSubmit { submit() }
                    }
                } else if targetKind == .featureEval {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Feature Title")
                            .font(.k9(.caption, weight: .medium))
                        TextField("e.g. Support keyboard shortcut for quick filter", text: $evalTitleText)
                            .textFieldStyle(.roundedBorder)
                            .font(.k9(.body))
                            .onChange(of: evalTitleText) {
                                if validationError != nil {
                                    validationError = nil
                                }
                            }
                            .onSubmit { submit() }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Requirement Details (Optional)")
                            .font(.k9(.caption, weight: .medium))
                        TextEditor(text: $evalDescriptionText)
                            .font(.k9(.body))
                            .frame(height: 86)
                            .padding(5)
                            .scrollContentBackground(.hidden)
                            .background(
                                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                                    .fill(Color(nsColor: .textBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.8), lineWidth: 0.5)
                            )
                    }

                    if selectedRepoGitHubSync {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("GitHub Issue Number (Optional)")
                                .font(.k9(.caption, weight: .medium))
                            TextField("Leave empty for a standalone idea, or e.g. 1162", text: $numberText)
                                .textFieldStyle(.roundedBorder)
                                .font(.k9(.body, design: .monospaced))
                                .onChange(of: numberText) {
                                    if validationError != nil {
                                        validationError = nil
                                    }
                                }
                                .onSubmit { submit() }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(targetKind == .pr ? String(localized: "Pull Request Number") : String(localized: "Issue Number"))
                            .font(.k9(.caption, weight: .medium))
                        TextField("e.g. 1162", text: $numberText)
                            .textFieldStyle(.roundedBorder)
                            .font(.k9(.body, design: .monospaced))
                            .onChange(of: numberText) {
                                if validationError != nil {
                                    validationError = nil
                                }
                            }
                            .onSubmit { submit() }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Rex Engine")
                        .font(.k9(.caption, weight: .medium))
                    Picker("Rex Engine", selection: $selectedEngine) {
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

            if let validationError {
                HStack(alignment: .top, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor,
                        iconSize: 12,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(validationError)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    submit()
                } label: {
                    K9ActionButtonLabel(
                        title: targetKind == .task ? String(localized: "Dispatch Task") : String(localized: "Enqueue"),
                        symbolName: targetKind == .task ? "paperplane.fill" : "plus.circle.fill",
                        iconSize: 11.5,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isSubmitting)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 600, alignment: .topLeading)
    }

    private var parsedNumber: Int? {
        let trimmed = numberText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard let value = Int(trimmed), value > 0 else { return nil }
        return value
    }

    private func submit() {
        if store.isProjectAware && store.allRepos.isEmpty {
            validationError = String(localized: "Add a repository in Settings › Projects first.")
            return
        }
        if showsRepoPicker && !isRepoKeyValid {
            validationError = String(localized: "Choose a repository.")
            return
        }
        let engineOverride = selectedEngine.isEmpty ? nil : selectedEngine
        if targetKind == .task {
            let trimmedTitle = taskTitleText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTitle.isEmpty else {
                validationError = String(localized: "Enter a task title.")
                return
            }
            let trimmedInstructions = taskInstructionsText.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedBase = taskBaseBranchText.trimmingCharacters(in: .whitespacesAndNewlines)
            validationError = nil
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
                    validationError = store.errorMessage ?? String(localized: "Failed to dispatch task \(trimmedTitle).")
                }
            }
            return
        }

        if targetKind == .local {
            let trimmedBranch = branchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedBranch.isEmpty else {
                validationError = String(localized: "Enter a local Git branch name.")
                return
            }
            validationError = nil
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
                    validationError = store.errorMessage ?? String(localized: "Failed to enqueue branch \(trimmedBranch).")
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
                validationError = String(localized: "Enter a valid positive Issue number or leave it blank.")
                return
            }
            guard !trimmedTitle.isEmpty || issueNum != nil else {
                validationError = selectedRepoGitHubSync
                    ? String(localized: "Enter a feature title or a GitHub issue number.")
                    : String(localized: "Enter a feature title.")
                return
            }
            validationError = nil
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
                    validationError = store.errorMessage ?? String(localized: "Failed to create feature evaluation.")
                }
            }
            return
        }

        guard let number = parsedNumber else {
            validationError = String(localized: "Enter a valid positive PR or Issue number.")
            return
        }
        validationError = nil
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
                validationError = store.errorMessage ?? String(localized: "Failed to enqueue #\(String(number)).")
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
    let draft: DraftRecord
    let relatedTask: TaskRecord?
    let repoSlug: String?
    var onConfirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var editedBody: String

    init(
        draft: DraftRecord,
        relatedTask: TaskRecord?,
        repoSlug: String?,
        onConfirm: @escaping (String) -> Void
    ) {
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
                color: Color.accentColor,
                title: String(localized: "Publish Draft #\(String(draft.id)) to GitHub?"),
                onClose: { dismiss() }
            ) {
                Text("\(draft.targetLabel + (relatedTask?.repoLabelSuffix ?? "")) · \(draft.kind.rawValue.capitalized)")
                    .font(.k9(.meta, weight: .medium, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                K9SheetRepositoryLine(slug: repoSlug)
            }

            if let relatedTask {
                Text(relatedTask.title)
                    .font(.k9(.body, weight: .semibold))
                    .lineLimit(2)
            }

            HStack(alignment: .top, spacing: 8) {
                K9LineAlignedIcon(
                    symbolName: "exclamationmark.triangle.fill",
                    color: K9Hue.amber.symbolColor,
                    iconSize: 13,
                    boxWidth: 16,
                    lineHeight: 17
                )
                Text("This action posts publicly to GitHub and cannot be undone from K9.")
                    .font(.k9(.caption))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .systemOrange).opacity(0.13))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .systemOrange).opacity(0.32), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("Comment Text (Editable)")
                    .font(.k9(.caption, weight: .semibold))
                TextEditor(text: $editedBody)
                    .font(.k9(.body))
                    .frame(minHeight: 130, maxHeight: 240)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .background(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .fill(K9Surface.inputFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                    )
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    let finalBody = trimmedBody
                    dismiss()
                    onConfirm(finalBody)
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Publish to GitHub"),
                        symbolName: "paperplane.fill",
                        iconSize: 11,
                        weight: .semibold
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(trimmedBody.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}

struct MergePRSheet: View {
    @Bindable var store: K9Store
    let context: MergePRContext
    @Environment(\.dismiss) private var dismiss

    @State private var method: PRMergeMethod = .merge
    @State private var pushFixes: Bool
    @State private var waitForCI: Bool
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var publishesReplies: Bool = true

    private let bannerHorizontalPadding: CGFloat = 12
    private let bannerVerticalPadding: CGFloat = 10
    private let bannerLeadingWidth: CGFloat = 16
    private let bannerSpacing: CGFloat = 10
    private let bannerLineHeight: CGFloat = 17

    init(store: K9Store, context: MergePRContext) {
        self.store = store
        self.context = context
        _method = State(initialValue: context.task.autoMergeMethodEnum ?? .merge)
        _pushFixes = State(initialValue: context.pushFixes)
        _waitForCI = State(initialValue: context.defaultWaitForCI ?? true)
    }

    private var primaryButtonTitle: String {
        if waitForCI {
            return pushFixes
                ? String(localized: "Push & Auto-Merge")
                : String(localized: "Arm Auto-Merge")
        }
        return pushFixes
            ? String(localized: "Push & Merge Now")
            : String(localized: "Merge Now")
    }

    private var primaryButtonSymbol: String {
        if waitForCI {
            return pushFixes ? "arrow.up.circle.fill" : "clock.badge.checkmark"
        }
        return pushFixes ? "arrow.up.circle.fill" : "arrow.triangle.merge"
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

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            K9SheetHeader(
                symbolName: context.pushFixes ? "arrow.up.circle.fill" : "arrow.triangle.merge",
                color: K9Hue.green.symbolColor,
                title: context.pushFixes
                    ? String(localized: "Push Fixes & Merge PR #\(String(context.task.number))")
                    : String(localized: "Merge PR #\(String(context.task.number))"),
                onClose: { dismiss() }
            ) {
                Text(context.task.title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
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
                if let stat = context.diffSummary?.statLabel {
                    K9MetaTag(text: stat, symbolName: "doc.badge.plus", monospaced: true)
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
                HStack(alignment: .firstTextBaseline, spacing: bannerSpacing) {
                    bannerIcon(
                        symbolName: "iphone.gen3.radiowaves.left.and.right",
                        color: K9Hue.amber.symbolColor
                    )
                    Text("This PR recommends physical iPhone verification. Confirm device behavior before merging.")
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, bannerHorizontalPadding)
                .padding(.vertical, bannerVerticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .systemOrange).opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color(nsColor: .systemOrange).opacity(0.32), lineWidth: 0.5)
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Merge Strategy")
                    .font(.k9(.caption, weight: .semibold))
                Picker("Merge Strategy", selection: $method) {
                    ForEach(PRMergeMethod.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            if context.pushFixes {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: bannerSpacing) {
                        K9Checkbox(
                            isOn: $pushFixes,
                            boxWidth: bannerLeadingWidth,
                            lineHeight: bannerLineHeight,
                            isDisabled: isSubmitting,
                            accessibilityTitle: String(localized: "Push local Agent fix commits to PR head branch first")
                        )

                        Text("Push local Agent fix commits to PR head branch first")
                            .font(.k9(.caption, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(minHeight: bannerLineHeight, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if !isSubmitting {
                                    pushFixes.toggle()
                                }
                            }

                        Spacer(minLength: 8)

                        K9MetaTag(
                            text: commitsToShow.count == 1
                                ? String(localized: "1 commit")
                                : String(localized: "\(String(commitsToShow.count)) commits"),
                            symbolName: "arrow.up",
                            hue: .purple
                        )
                    }
                    .padding(.horizontal, bannerHorizontalPadding)

                    if !commitsToShow.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(commitsToShow.enumerated()), id: \.offset) { idx, item in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(String(idx + 1))
                                            .font(.k9(.micro, weight: .bold, design: .rounded))
                                            .foregroundStyle(K9Hue.purple.textColor)
                                            .frame(width: 16, height: 16, alignment: .center)
                                            .background(Circle().fill(Color(nsColor: .systemPurple).opacity(0.15)))
                                            .frame(width: 18, height: bannerLineHeight, alignment: .center)
                                        Text(item)
                                            .font(.k9(.caption, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, bannerHorizontalPadding)
                            .padding(.vertical, bannerVerticalPadding)
                        }
                        .frame(maxHeight: 130)
                        .opacity(pushFixes ? 1.0 : 0.48)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
                        )
                    }
                }
            }

            HStack(alignment: .top, spacing: bannerSpacing) {
                K9Checkbox(
                    isOn: $waitForCI,
                    boxWidth: bannerLeadingWidth,
                    lineHeight: bannerLineHeight,
                    isDisabled: isSubmitting,
                    accessibilityTitle: String(localized: "Auto-merge after CI passes")
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text("Auto-merge after CI passes")
                        .font(.k9(.caption, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: bannerLineHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !isSubmitting {
                                waitForCI.toggle()
                            }
                        }

                    ZStack(alignment: .topLeading) {
                        if waitForCI {
                            Text(
                                pushFixes
                                    ? String(localized: "K9 will push your local commits, check GitHub CI every 20s, merge and clean up automatically when all checks pass, or cancel with a notification if CI fails.")
                                    : String(localized: "K9 will monitor GitHub CI every 20s, merge and clean up automatically when all checks pass, or cancel with a notification if CI fails.")
                            )
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        } else if pushFixes || context.task.ciStatus != .passing {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                bannerIcon(
                                    symbolName: "exclamationmark.triangle.fill",
                                    color: K9Hue.amber.symbolColor,
                                    iconSize: 12,
                                    boxWidth: 14
                                )
                                Text("Won't wait for CI. If GitHub requires checks that are still running, K9 merges as soon as they pass.")
                                    .font(.k9(.caption, weight: .medium))
                                    .foregroundStyle(K9Hue.amber.textColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text("All CI checks are already passing; PR will merge immediately.")
                                .font(.k9(.caption))
                                .foregroundStyle(K9TextColor.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 46, maxHeight: 46, alignment: .topLeading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, bannerHorizontalPadding)
            .padding(.vertical, bannerVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
            )

            HStack(alignment: .firstTextBaseline, spacing: bannerSpacing) {
                bannerIcon(
                    symbolName: "sparkles",
                    color: Color.accentColor
                )
                Text(
                    context.task.isIOSRepo
                        ? String(localized: "After merging on GitHub, K9 will automatically stop the Rex session, release the simulator, remove the local worktree and k9/* branch, and archive this task.")
                        : String(localized: "After merging on GitHub, K9 will automatically stop the Rex session, remove the local worktree and k9/* branch, and archive this task.")
                )
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, bannerHorizontalPadding)
            .padding(.vertical, bannerVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.5)
            )

            if !pendingReplies.isEmpty {
                Toggle(isOn: $publishesReplies) {
                    Text(
                        pendingReplies.count == 1
                            ? String(localized: "Publish the pending reply on GitHub first")
                            : String(localized: "Publish the \(String(pendingReplies.count)) pending replies on GitHub first")
                    )
                    .font(.k9(.caption))
                }
                .toggleStyle(.checkbox)
                .padding(.horizontal, bannerHorizontalPadding)
            }

            if let submitError {
                HStack(alignment: .firstTextBaseline, spacing: bannerSpacing) {
                    bannerIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor
                    )
                    Text(submitError)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, bannerHorizontalPadding)
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)

                Button {
                    submit()
                } label: {
                    ZStack {
                        K9ActionButtonLabel(
                            title: String(localized: "Push & Auto-Merge"),
                            symbolName: "arrow.up.circle.fill",
                            iconSize: 11.5,
                            weight: .semibold
                        )
                        .hidden()
                        K9ActionButtonLabel(
                            title: String(localized: "Arm Auto-Merge"),
                            symbolName: "clock.badge.checkmark",
                            iconSize: 11.5,
                            weight: .semibold
                        )
                        .hidden()
                        K9ActionButtonLabel(
                            title: String(localized: "Push & Merge Now"),
                            symbolName: "arrow.up.circle.fill",
                            iconSize: 11.5,
                            weight: .semibold
                        )
                        .hidden()
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Now"),
                            symbolName: "arrow.triangle.merge",
                            iconSize: 11.5,
                            weight: .semibold
                        )
                        .hidden()
                        K9ActionButtonLabel(
                            title: primaryButtonTitle,
                            symbolName: primaryButtonSymbol,
                            iconSize: 11.5,
                            weight: .semibold,
                            isLoading: isSubmitting
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(K9Hue.green.solidFillColor)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isSubmitting || conflictState == .conflicting)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private func mergeConflictSheetBanner(state: MergeConflictState) -> some View {
        let isConflicting = state == .conflicting
        let tone: K9StatusTone = isConflicting ? .red : .amber
        let symbol = isConflicting ? "exclamationmark.triangle.fill" : "checkmark.shield.fill"
        let message: String = isConflicting
            ? String(localized: "This PR has unresolved merge conflicts with the latest \(context.task.baseRef). Resolve conflicts in Rex before merging.")
            : String(localized: "GitHub reports a remote conflict, but your local takeover commit merges cleanly with the latest \(context.task.effectiveBaseBranch). Push to resolve and merge.")

        return HStack(alignment: .firstTextBaseline, spacing: bannerSpacing) {
            bannerIcon(
                symbolName: symbol,
                color: tone.symbolColor
            )
            Text(message)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, bannerHorizontalPadding)
        .padding(.vertical, bannerVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tone.softBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tone.borderColor, lineWidth: 0.5)
        )
    }

    private func mergeCIBanner(status: CIStatus, isConflicting: Bool) -> some View {
        let tone: K9StatusTone = {
            switch status {
            case .passing: return .green
            case .pending: return .amber
            case .actionRequired: return .amber
            case .failing: return .red
            case .none: return .gray
            }
        }()
        let symbol: String = {
            switch status {
            case .passing: return "checkmark.circle.fill"
            case .pending: return "clock.fill"
            case .actionRequired: return "hand.raised.fill"
            case .failing: return "xmark.octagon.fill"
            case .none: return "minus.circle"
            }
        }()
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
                return String(localized: "GitHub CI is still running (\(pending) pending). Consider waiting for checks to finish before merging.")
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

        return HStack(alignment: .firstTextBaseline, spacing: bannerSpacing) {
            bannerIcon(
                symbolName: symbol,
                color: tone.symbolColor
            )
            Text(message)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, bannerHorizontalPadding)
        .padding(.vertical, bannerVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tone.softBackgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tone.borderColor, lineWidth: 0.5)
        )
    }

    private func bannerIcon(
        symbolName: String,
        color: Color,
        iconSize: CGFloat = 13,
        boxWidth: CGFloat? = nil
    ) -> some View {
        Image(systemName: symbolName)
            .font(.k9Icon(iconSize, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: boxWidth ?? bannerLeadingWidth, alignment: .center)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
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
                waitForCI: waitForCI,
                publishingDrafts: publishesReplies ? pendingReplies : []
            )
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = store.errorMessage ?? String(localized: "Failed to merge PR #\(String(context.task.number)).")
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

    private let bannerHorizontalPadding: CGFloat = 12
    private let bannerVerticalPadding: CGFloat = 10
    private let bannerLeadingWidth: CGFloat = 16
    private let bannerSpacing: CGFloat = 10
    private let bannerLineHeight: CGFloat = 17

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
                color: K9Hue.green.symbolColor,
                title: context.task.hasGitHubItem
                    ? String(localized: "Create Pull Request · Issue #\(String(context.task.number))")
                    : String(localized: "Create Pull Request · \(context.task.displayBadgeTag)"),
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
                if let stat = context.diffSummary?.statLabel {
                    K9MetaTag(text: stat, symbolName: "doc.badge.plus", monospaced: true)
                }
                if !commitsToShow.isEmpty {
                    K9MetaTag(
                        text: commitsToShow.count == 1
                            ? String(localized: "1 commit")
                            : String(localized: "\(String(commitsToShow.count)) commits"),
                        symbolName: "arrow.up",
                        hue: .purple
                    )
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("PR Title")
                    .font(.k9(.caption, weight: .semibold))
                TextField("Pull request title", text: $titleText)
                    .textFieldStyle(.plain)
                    .font(.k9(.body))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
                    )
                    .disabled(isSubmitting)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("PR Description")
                    .font(.k9(.caption, weight: .semibold))
                TextEditor(text: $bodyText)
                    .font(.k9(.caption))
                    .frame(minHeight: 110, maxHeight: 160)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
                    )
                    .disabled(isSubmitting)
            }

            if !commitsToShow.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Local Commits to Push")
                        .font(.k9(.caption, weight: .semibold))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(commitsToShow.enumerated()), id: \.offset) { idx, item in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(String(idx + 1))
                                        .font(.k9(.micro, weight: .bold, design: .rounded))
                                        .foregroundStyle(K9Hue.purple.textColor)
                                        .frame(width: 16, height: 16, alignment: .center)
                                        .background(Circle().fill(Color(nsColor: .systemPurple).opacity(0.15)))
                                        .frame(width: 18, height: bannerLineHeight, alignment: .center)
                                    Text(item)
                                        .font(.k9(.caption, design: .monospaced))
                                        .foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, bannerHorizontalPadding)
                        .padding(.vertical, bannerVerticalPadding)
                    }
                    .frame(maxHeight: 110)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
                    )
                }
            }

            HStack(alignment: .top, spacing: bannerSpacing) {
                K9Checkbox(
                    isOn: $isDraft,
                    boxWidth: bannerLeadingWidth,
                    lineHeight: bannerLineHeight,
                    isDisabled: isSubmitting,
                    accessibilityTitle: String(localized: "Create as Draft PR")
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Create as Draft PR")
                        .font(.k9(.caption, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: bannerLineHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !isSubmitting {
                                isDraft.toggle()
                            }
                        }
                    Text("Open as a GitHub Draft PR if you want extra review before marking it ready for merge.")
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, bannerHorizontalPadding)
            .padding(.vertical, bannerVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
            )

            HStack(alignment: .top, spacing: bannerSpacing) {
                K9LineAlignedIcon(
                    symbolName: "sparkles",
                    color: Color.accentColor,
                    iconSize: 13,
                    boxWidth: bannerLeadingWidth,
                    lineHeight: bannerLineHeight
                )
                Text(
                    context.task.isIOSRepo
                        ? String(localized: "K9 will push this branch, open the PR on GitHub, and seamlessly hand off the verified worktree and Simulator screenshots to the Pull Requests tab without re-running Simulator.")
                        : String(localized: "K9 will push this branch, open the PR on GitHub, and hand off the verified worktree to the Pull Requests tab without re-running verification.")
                )
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, bannerHorizontalPadding)
            .padding(.vertical, bannerVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.5)
            )

            if let submitError {
                HStack(alignment: .top, spacing: bannerSpacing) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor,
                        iconSize: 13,
                        boxWidth: bannerLeadingWidth,
                        lineHeight: bannerLineHeight
                    )
                    Text(submitError)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, bannerHorizontalPadding)
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)

                Button {
                    submit()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Push & Create PR"),
                        symbolName: "arrow.up.doc.fill",
                        iconSize: 11.5,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(K9Hue.green.solidFillColor)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isSubmitting || trimmedTitle.isEmpty || !store.connectionState.isConnected)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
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
                submitError = store.errorMessage ?? (
                    context.task.hasGitHubItem
                        ? String(localized: "Failed to create PR for Issue #\(String(context.task.number)).")
                        : String(localized: "Failed to create PR for \(context.task.displayBadgeTag).")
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

    private let bannerHorizontalPadding: CGFloat = 12
    private let bannerVerticalPadding: CGFloat = 10
    private let bannerLeadingWidth: CGFloat = 16
    private let bannerSpacing: CGFloat = 10
    private let bannerLineHeight: CGFloat = 17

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
                color: K9Hue.green.symbolColor,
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
                if let stat = context.diffSummary?.statLabel {
                    K9MetaTag(text: stat, symbolName: "doc.badge.plus", monospaced: true)
                }
                if !commitsToShow.isEmpty {
                    K9MetaTag(
                        text: commitsToShow.count == 1
                            ? String(localized: "1 commit")
                            : String(localized: "\(String(commitsToShow.count)) commits"),
                        symbolName: "arrow.up",
                        hue: .purple
                    )
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Merge Method")
                    .font(.k9(.caption, weight: .semibold))
                Picker("Merge Method", selection: $method) {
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
                VStack(alignment: .leading, spacing: 6) {
                    Text("Commit Message")
                        .font(.k9(.caption, weight: .semibold))
                    TextField("Commit message", text: $commitMessage)
                        .textFieldStyle(.plain)
                        .font(.k9(.body))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
                        )
                        .disabled(isSubmitting)
                }
            }

            if !commitsToShow.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Local Commits to Merge")
                        .font(.k9(.caption, weight: .semibold))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(commitsToShow.enumerated()), id: \.offset) { idx, item in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(String(idx + 1))
                                        .font(.k9(.micro, weight: .bold, design: .rounded))
                                        .foregroundStyle(K9Hue.purple.textColor)
                                        .frame(width: 16, height: 16, alignment: .center)
                                        .background(Circle().fill(Color(nsColor: .systemPurple).opacity(0.15)))
                                        .frame(width: 18, height: bannerLineHeight, alignment: .center)
                                    Text(item)
                                        .font(.k9(.caption, design: .monospaced))
                                        .foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, bannerHorizontalPadding)
                        .padding(.vertical, bannerVerticalPadding)
                    }
                    .frame(maxHeight: 110)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
                    )
                }
            }

            HStack(alignment: .top, spacing: bannerSpacing) {
                K9Checkbox(
                    isOn: $deleteBranch,
                    boxWidth: bannerLeadingWidth,
                    lineHeight: bannerLineHeight,
                    isDisabled: isSubmitting,
                    accessibilityTitle: String(localized: "Delete branch after merge")
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("Delete branch after merge")
                        .font(.k9(.caption, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: bannerLineHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !isSubmitting {
                                deleteBranch.toggle()
                            }
                        }
                    Text("K9 merges into \(context.task.effectiveBaseBranch) locally, cleans up the worktree and Rex tab, and archives this task.")
                        .font(.k9(.caption))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, bannerHorizontalPadding)
            .padding(.vertical, bannerVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.5)
            )

            if let submitError {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: bannerSpacing) {
                        K9LineAlignedIcon(
                            symbolName: "exclamationmark.triangle.fill",
                            color: K9Hue.red.symbolColor,
                            iconSize: 13,
                            boxWidth: bannerLeadingWidth,
                            lineHeight: bannerLineHeight
                        )
                        Text(submitError)
                            .font(.k9(.caption, weight: .medium))
                            .foregroundStyle(K9Hue.red.textColor)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if canOpenRex {
                        HStack {
                            Spacer()
                            Button {
                                store.openInRex(for: context.task)
                                dismiss()
                            } label: {
                                K9ActionButtonLabel(
                                    title: String(localized: "Open in Rex"),
                                    symbolName: "terminal",
                                    iconSize: 11
                                )
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, bannerHorizontalPadding)
                .padding(.vertical, bannerVerticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(K9Hue.red.softFillColor.opacity(0.55))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(K9Hue.red.borderColor.opacity(0.6), lineWidth: 0.5)
                )
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)

                Button {
                    submit()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Merge Locally"),
                        symbolName: "arrow.triangle.merge",
                        iconSize: 11.5,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(K9Hue.green.solidFillColor)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isSubmitting || !store.connectionState.isConnected)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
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
                submitError = result.error ?? String(localized: "Failed to merge \(context.branchName) into \(context.task.effectiveBaseBranch).")
            }
        }
    }
}

struct CloseTaskSheet: View {
    @Bindable var store: K9Store
    let context: CloseTaskContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var commentText: String
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?

    init(store: K9Store, context: CloseTaskContext) {
        self.store = store
        self.context = context
        _commentText = State(initialValue: context.defaultComment)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "xmark.octagon.fill",
                color: K9Hue.red.symbolColor,
                title: context.task.isPR
                    ? String(localized: "Close PR #\(String(context.task.number)) on GitHub?")
                    : String(localized: "Close Issue #\(String(context.task.number)) on GitHub?"),
                onClose: { dismiss() }
            ) {
                Text(context.task.title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Closing Comment (Optional)")
                    .font(.k9(.caption, weight: .medium))
                TextEditor(text: $commentText)
                    .font(.k9(.body))
                    .frame(minHeight: 110, maxHeight: 190)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .background(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .fill(K9Surface.inputFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                    )
            }

            HStack(alignment: .top, spacing: 8) {
                K9LineAlignedIcon(
                    symbolName: "exclamationmark.triangle.fill",
                    color: K9Hue.amber.symbolColor,
                    iconSize: 13,
                    boxWidth: 16,
                    lineHeight: 16
                )
                Text("Closing will update GitHub and automatically clean up the local K9 worktree and Rex session.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .systemOrange).opacity(0.12))
            )

            if let submitError {
                HStack(alignment: .top, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor,
                        iconSize: 12,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(submitError)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)

                Button(role: .destructive) {
                    submit()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Close on GitHub"),
                        symbolName: "xmark.octagon.fill",
                        iconSize: 11.5,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(K9Hue.red.solidFillColor)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isSubmitting)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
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
                submitError = store.errorMessage ?? String(localized: "Failed to close \(context.task.id).")
            }
        }
    }
}

struct RejectEvaluationSheet: View {
    @Bindable var store: K9Store
    let context: RejectEvaluationContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var reasonText: String
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?

    init(store: K9Store, context: RejectEvaluationContext) {
        self.store = store
        self.context = context
        _reasonText = State(initialValue: context.defaultReason)
    }

    private var trimmedReason: String {
        reasonText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "xmark.circle.fill",
                color: K9Hue.red.symbolColor,
                title: String(localized: "Reject & Archive Evaluation"),
                onClose: { dismiss() }
            ) {
                Text(context.task.title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Rejection Reason (Required)")
                    .font(.k9(.caption, weight: .medium))
                TextEditor(text: $reasonText)
                    .font(.k9(.body))
                    .frame(minHeight: 110, maxHeight: 190)
                    .padding(6)
                    .scrollContentBackground(.hidden)
                    .background(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .fill(K9Surface.inputFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                    )
                    .disabled(isSubmitting)
                Text("This reason will be saved and displayed on the archived evaluation.")
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
            }

            HStack(alignment: .top, spacing: 8) {
                K9LineAlignedIcon(
                    symbolName: "archivebox.fill",
                    color: K9Hue.amber.symbolColor,
                    iconSize: 13,
                    boxWidth: 16,
                    lineHeight: 16
                )
                Text(
                    context.task.hasGitHubItem
                        ? String(localized: "Archiving will stop any active runs, clean up local worktrees, and record the rejection reason. The GitHub issue remains open unless you close it separately.")
                        : String(localized: "Archiving will stop any active runs, clean up local worktrees, and record the rejection reason.")
                )
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .systemOrange).opacity(0.10))
            )

            if let submitError {
                HStack(alignment: .top, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor,
                        iconSize: 12,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(submitError)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)

                Button(role: .destructive) {
                    submit()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Reject & Archive"),
                        symbolName: "xmark.circle.fill",
                        iconSize: 11.5,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(K9Hue.red.solidFillColor)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isSubmitting || trimmedReason.isEmpty || !store.connectionState.isConnected)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private func submit() {
        let reason = trimmedReason
        guard !reason.isEmpty else {
            submitError = String(localized: "Please enter a rejection reason.")
            return
        }
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.rejectEvaluation(context.task, reason: reason)
            isSubmitting = false
            if ok {
                dismiss()
            } else {
                submitError = store.errorMessage ?? String(localized: "Failed to reject \(context.task.id).")
            }
        }
    }
}

struct ForceApproveEvaluationSheet: View {
    @Bindable var store: K9Store
    let context: ForceApproveEvaluationContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var isSubmitting: Bool = false
    @State private var submitError: String?

    private var blockingPRs: [RelatedPRRecord] {
        context.task.sortedRelatedPRs.filter(\.isBlocking)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            K9SheetHeader(
                symbolName: "exclamationmark.triangle.fill",
                color: K9Hue.amber.symbolColor,
                title: String(localized: "Existing PR Found"),
                onClose: { dismiss() }
            ) {
                Text(context.task.title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            HStack(alignment: .top, spacing: 8) {
                K9LineAlignedIcon(
                    symbolName: "exclamationmark.triangle.fill",
                    color: K9Hue.amber.symbolColor,
                    iconSize: 13,
                    boxWidth: 16,
                    lineHeight: 17
                )
                Text("An open or merged pull request already exists for this evaluation. Approving now will start implementation and may duplicate existing work.")
                    .font(.k9(.caption))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .systemOrange).opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(nsColor: .systemOrange).opacity(0.32), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("Existing Pull Requests")
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(blockingPRs) { pr in
                            let isLocalPR = store.hasLocalPRTask(number: pr.number, repoKey: context.task.repoKey)
                            Button {
                                store.openRelatedPR(pr, for: context.task)
                                dismiss()
                            } label: {
                                HStack(alignment: .center, spacing: 8) {
                                    Text("#\(String(pr.number))")
                                        .font(.k9(.meta, weight: .medium, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(K9TextColor.secondary)
                                        .fixedSize(horizontal: true, vertical: false)

                                    K9StatusBadge(
                                        text: pr.stateBadgeLabel,
                                        tone: pr.stateTone,
                                        symbolName: pr.stateSymbolName
                                    )
                                    .fixedSize(horizontal: true, vertical: false)

                                    Text(pr.title.isEmpty ? String(localized: "Pull Request #\(String(pr.number))") : pr.title)
                                        .font(.k9(.caption, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Spacer(minLength: 4)

                                    Image(systemName: isLocalPR ? "arrow.right.circle" : "arrow.up.right.square")
                                        .font(.k9Icon(11, weight: .medium))
                                        .foregroundStyle(K9TextColor.tertiary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(K9Surface.subtleFill(colorScheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        if blockingPRs.isEmpty, let prNumber = context.task.linkedPrNumber {
                            let isLocalPR = store.hasLocalPRTask(number: prNumber, repoKey: context.task.repoKey)
                            Button {
                                store.openLinkedPR(for: context.task)
                                dismiss()
                            } label: {
                                HStack(alignment: .center, spacing: 8) {
                                    Text("#\(String(prNumber))")
                                        .font(.k9(.meta, weight: .medium, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(K9TextColor.secondary)
                                        .fixedSize(horizontal: true, vertical: false)

                                    K9StatusBadge(
                                        text: String(localized: "relatedPR.state.open", defaultValue: "Open"),
                                        tone: .green,
                                        symbolName: "arrow.triangle.pull"
                                    )
                                    .fixedSize(horizontal: true, vertical: false)

                                    Text(String(localized: "Linked PR #\(String(prNumber))"))
                                        .font(.k9(.caption, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Spacer(minLength: 4)

                                    Image(systemName: isLocalPR ? "arrow.right.circle" : "arrow.up.right.square")
                                        .font(.k9Icon(11, weight: .medium))
                                        .foregroundStyle(K9TextColor.tertiary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(K9Surface.subtleFill(colorScheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 160)
            }

            if let submitError {
                HStack(alignment: .top, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor,
                        iconSize: 12,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(submitError)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSubmitting)

                Button {
                    submit()
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Implement Anyway"),
                        symbolName: "exclamationmark.triangle.fill",
                        iconSize: 11,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(K9Hue.amber.solidFillColor)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isSubmitting || !store.connectionState.isConnected)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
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
                submitError = store.errorMessage ?? String(localized: "Failed to approve \(context.task.id).")
            }
        }
    }
}
