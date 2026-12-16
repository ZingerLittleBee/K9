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
                    .font(K9Type.heroTitle)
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
                    .font(K9Type.subhead)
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
                            .font(K9Type.subhead)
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
                            .font(K9Type.subhead)
                        TextField("e.g. Fix login validation edge cases", text: $taskTitleText)
                            .textFieldStyle(.roundedBorder)
                            .font(K9Type.body)
                            .onChange(of: taskTitleText) {
                                if validationError != nil {
                                    validationError = nil
                                }
                            }
                            .onSubmit { submit() }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Instructions")
                            .font(K9Type.subhead)
                        TextEditor(text: $taskInstructionsText)
                            .font(K9Type.body)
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
                            .font(K9Type.subhead)
                        TextField(selectedRepo?.baseBranch ?? "main", text: $taskBaseBranchText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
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
                                .font(.system(size: 12))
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
                            .font(K9Type.subhead)
                        TextField("e.g. feat/stacked-pr-qa", text: $branchText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
                            .onChange(of: branchText) {
                                if validationError != nil {
                                    validationError = nil
                                }
                            }
                            .onSubmit { submit() }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("QA Focus / Guidance (Optional)")
                            .font(K9Type.subhead)
                        TextField("e.g. Verify onboarding and dark mode layout", text: $guidanceText)
                            .textFieldStyle(.roundedBorder)
                            .font(K9Type.body)
                            .onSubmit { submit() }
                    }
                } else if targetKind == .featureEval {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Feature Title")
                            .font(K9Type.subhead)
                        TextField("e.g. Support keyboard shortcut for quick filter", text: $evalTitleText)
                            .textFieldStyle(.roundedBorder)
                            .font(K9Type.body)
                            .onChange(of: evalTitleText) {
                                if validationError != nil {
                                    validationError = nil
                                }
                            }
                            .onSubmit { submit() }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Requirement Details (Optional)")
                            .font(K9Type.subhead)
                        TextEditor(text: $evalDescriptionText)
                            .font(K9Type.body)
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
                                .font(K9Type.subhead)
                            TextField("Leave empty for a standalone idea, or e.g. 1162", text: $numberText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 13, design: .monospaced))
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
                            .font(K9Type.subhead)
                        TextField("e.g. 1162", text: $numberText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13, design: .monospaced))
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
                        .font(K9Type.subhead)
                    Picker("Rex Engine", selection: $selectedEngine) {
                        Text(String(localized: "Default (\(K9HarnessMark.displayTitle(for: store.snapshot?.activeEngine)))")).tag("")
                        ForEach(store.snapshot?.availableEngines ?? [], id: \.self) { engine in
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
                        .font(.system(size: 11.5, weight: .medium))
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
                        fontSize: 12,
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
                .font(K9Type.code)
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
                    .font(K9Type.code)
                    .foregroundStyle(K9TextColor.secondary)
                K9SheetRepositoryLine(slug: repoSlug)
            }

            if let relatedTask {
                Text(relatedTask.title)
                    .font(.system(size: 12.5, weight: .semibold))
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
                    .font(.system(size: 12))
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
                    .font(.system(size: 12, weight: .semibold))
                TextEditor(text: $editedBody)
                    .font(K9Type.body)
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
                        fontSize: 12,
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
                    .font(K9Type.subhead)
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
                        .font(.system(size: 11.5, weight: .medium))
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
                    .font(.system(size: 12, weight: .semibold))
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
                            .font(.system(size: 12, weight: .semibold))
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
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .foregroundStyle(K9Hue.purple.textColor)
                                            .frame(width: 16, height: 16, alignment: .center)
                                            .background(Circle().fill(Color(nsColor: .systemPurple).opacity(0.15)))
                                            .frame(width: 18, height: bannerLineHeight, alignment: .center)
                                        Text(item)
                                            .font(.system(size: 11.5, design: .monospaced))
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
                        .font(.system(size: 12, weight: .semibold))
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
                            .font(.system(size: 11.5))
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
                                Text("Will merge immediately without waiting for CI to finish.")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(K9Hue.amber.textColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text("All CI checks are already passing; PR will merge immediately.")
                                .font(.system(size: 11.5))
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
                .font(.system(size: 11.5))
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
                HStack(alignment: .firstTextBaseline, spacing: bannerSpacing) {
                    bannerIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: K9Hue.red.symbolColor
                    )
                    Text(submitError)
                        .font(.system(size: 11.5, weight: .medium))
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
                            fontSize: 12,
                            weight: .semibold
                        )
                        .hidden()
                        K9ActionButtonLabel(
                            title: String(localized: "Arm Auto-Merge"),
                            symbolName: "clock.badge.checkmark",
                            iconSize: 11.5,
                            fontSize: 12,
                            weight: .semibold
                        )
                        .hidden()
                        K9ActionButtonLabel(
                            title: String(localized: "Push & Merge Now"),
                            symbolName: "arrow.up.circle.fill",
                            iconSize: 11.5,
                            fontSize: 12,
                            weight: .semibold
                        )
                        .hidden()
                        K9ActionButtonLabel(
                            title: String(localized: "Merge Now"),
                            symbolName: "arrow.triangle.merge",
                            iconSize: 11.5,
                            fontSize: 12,
                            weight: .semibold
                        )
                        .hidden()
                        K9ActionButtonLabel(
                            title: primaryButtonTitle,
                            symbolName: primaryButtonSymbol,
                            iconSize: 11.5,
                            fontSize: 12,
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
                .font(.system(size: 11.5, weight: .medium))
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
                .font(.system(size: 11.5, weight: .medium))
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
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: boxWidth ?? bannerLeadingWidth, alignment: .center)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
    }

    private func submit() {
        submitError = nil
        isSubmitting = true
        Task {
            let ok = await store.mergePR(
                context.task,
                method: method,
                pushFixes: pushFixes,
                waitForCI: waitForCI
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
                    .font(K9Type.code)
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
                    .font(.system(size: 12, weight: .semibold))
                TextField("Pull request title", text: $titleText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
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
                    .font(.system(size: 12, weight: .semibold))
                TextEditor(text: $bodyText)
                    .font(.system(size: 12))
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
                        .font(.system(size: 12, weight: .semibold))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(commitsToShow.enumerated()), id: \.offset) { idx, item in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(String(idx + 1))
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundStyle(K9Hue.purple.textColor)
                                        .frame(width: 16, height: 16, alignment: .center)
                                        .background(Circle().fill(Color(nsColor: .systemPurple).opacity(0.15)))
                                        .frame(width: 18, height: bannerLineHeight, alignment: .center)
                                    Text(item)
                                        .font(.system(size: 11.5, design: .monospaced))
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
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: bannerLineHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !isSubmitting {
                                isDraft.toggle()
                            }
                        }
                    Text("Open as a GitHub Draft PR if you want extra review before marking it ready for merge.")
                        .font(.system(size: 11.5))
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
                .font(.system(size: 11.5))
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
                        .font(.system(size: 11.5, weight: .medium))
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
                        fontSize: 12,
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
                    .font(K9Type.code)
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
                    .font(.system(size: 12, weight: .semibold))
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
                        .font(.system(size: 12, weight: .semibold))
                    TextField("Commit message", text: $commitMessage)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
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
                        .font(.system(size: 12, weight: .semibold))
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(commitsToShow.enumerated()), id: \.offset) { idx, item in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(String(idx + 1))
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundStyle(K9Hue.purple.textColor)
                                        .frame(width: 16, height: 16, alignment: .center)
                                        .background(Circle().fill(Color(nsColor: .systemPurple).opacity(0.15)))
                                        .frame(width: 18, height: bannerLineHeight, alignment: .center)
                                    Text(item)
                                        .font(.system(size: 11.5, design: .monospaced))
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
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: bannerLineHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if !isSubmitting {
                                deleteBranch.toggle()
                            }
                        }
                    Text("K9 merges into \(context.task.effectiveBaseBranch) locally, cleans up the worktree and Rex tab, and archives this task.")
                        .font(.system(size: 11.5))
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
                            .font(.system(size: 11.5, weight: .medium))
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
                                    iconSize: 11,
                                    fontSize: 11.5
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
                        fontSize: 12,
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
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Closing Comment (Optional)")
                    .font(K9Type.subhead)
                TextEditor(text: $commentText)
                    .font(K9Type.body)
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
                    .font(.system(size: 11.5))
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
                        .font(.system(size: 11.5, weight: .medium))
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
                        fontSize: 12,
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
                    .font(K9Type.subhead)
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                K9SheetRepositoryLine(slug: store.repoSlug(for: context.task))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Rejection Reason (Required)")
                    .font(K9Type.subhead)
                TextEditor(text: $reasonText)
                    .font(K9Type.body)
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
                    .font(.system(size: 11))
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
                .font(.system(size: 11.5))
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
                        .font(.system(size: 11.5, weight: .medium))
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
                        fontSize: 12,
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
                    .font(K9Type.subhead)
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
                    .font(.system(size: 12))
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
                    .font(.system(size: 12, weight: .semibold))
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
                                        .font(K9Type.code)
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
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Spacer(minLength: 4)

                                    Image(systemName: isLocalPR ? "arrow.right.circle" : "arrow.up.right.square")
                                        .font(.system(size: 11, weight: .medium))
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
                                        .font(K9Type.code)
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
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Spacer(minLength: 4)

                                    Image(systemName: isLocalPR ? "arrow.right.circle" : "arrow.up.right.square")
                                        .font(.system(size: 11, weight: .medium))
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
                        .font(.system(size: 11.5, weight: .medium))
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
                        fontSize: 12,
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

struct ScreenshotLightboxSheet: View {
    @Bindable var store: K9Store
    let context: ScreenshotLightboxContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum LightboxViewMode: String, CaseIterable, Identifiable {
        case single
        case compare

        var id: String { rawValue }

        var title: String {
            switch self {
            case .single: return String(localized: "Single")
            case .compare: return String(localized: "Compare")
            }
        }
    }

    @State private var viewMode: LightboxViewMode
    @State private var currentIndex: Int
    @Environment(\.colorScheme) private var colorScheme
    @State private var compareLeftIndex: Int
    @State private var compareRightIndex: Int
    @State private var zoomScale: CGFloat = 1.0
    @State private var imageCache: [String: NSImage]
    @State private var hoveredThumbIndex: Int?
    @State private var selectedPaths: Set<String>
    @State private var hasManualSelection: Bool = false
    @State private var messageText: String = ""
    @State private var openInRex: Bool = false
    @State private var submitError: String?
    private let comparePairs: [(before: Int, after: Int)]

    init(store: K9Store, context: ScreenshotLightboxContext) {
        self.store = store
        self.context = context
        let count = context.screenshots.count
        let clamped = min(max(0, context.initialIndex), max(0, count - 1))

        var indexById: [String: Int] = [:]
        for (index, shot) in context.screenshots.enumerated() where indexById[shot.id] == nil {
            indexById[shot.id] = index
        }
        let pairIndices: [(before: Int, after: Int)] = context.pairs.compactMap { pair in
            guard let beforeIndex = indexById[pair.before.id],
                  let afterIndex = indexById[pair.after.id],
                  beforeIndex != afterIndex else {
                return nil
            }
            return (before: beforeIndex, after: afterIndex)
        }
        comparePairs = pairIndices

        let startCompare = context.initialCompareMode && !pairIndices.isEmpty
        _viewMode = State(initialValue: startCompare ? .compare : .single)
        _currentIndex = State(initialValue: clamped)

        let defaultLeft = context.initialCompareLeftIndex
            .map { min(max(0, $0), max(0, count - 1)) }
            ?? pairIndices.first?.before
            ?? 0
        var defaultRight = context.initialCompareRightIndex
            .map { min(max(0, $0), max(0, count - 1)) }
            ?? pairIndices.first?.after
            ?? min(1, max(0, count - 1))
        if count >= 2 && defaultRight == defaultLeft {
            defaultRight = defaultLeft == 0 ? 1 : 0
        }
        _compareLeftIndex = State(initialValue: min(defaultLeft, max(0, count - 1)))
        _compareRightIndex = State(initialValue: min(defaultRight, max(0, count - 1)))

        var initialSelected: Set<String> = []
        if startCompare && count >= 2 {
            initialSelected.insert(context.screenshots[min(defaultLeft, count - 1)].id)
            initialSelected.insert(context.screenshots[min(defaultRight, count - 1)].id)
            _hasManualSelection = State(initialValue: true)
        } else if context.screenshots.indices.contains(clamped) {
            initialSelected.insert(context.screenshots[clamped].id)
        }
        _selectedPaths = State(initialValue: initialSelected)

        var initialCache: [String: NSImage] = [:]
        let eagerIndices = Set([clamped, defaultLeft, defaultRight].filter { $0 >= 0 && $0 < count })
        for idx in eagerIndices {
            let url = context.screenshots[idx].url
            let key = K9ImageCache.cacheKey(for: url)
            if let cached = K9ImageCache.shared.image(forKey: key) {
                initialCache[key] = cached
            } else if let img = NSImage(contentsOf: url) {
                K9ImageCache.shared.store(img, forKey: key)
                initialCache[key] = img
            }
        }
        _imageCache = State(initialValue: initialCache)
    }

    private var currentShot: TaskScreenshot? {
        guard currentIndex >= 0 && currentIndex < context.screenshots.count else { return nil }
        return context.screenshots[currentIndex]
    }

    private var compareLeftShot: TaskScreenshot? {
        guard compareLeftIndex >= 0 && compareLeftIndex < context.screenshots.count else { return nil }
        return context.screenshots[compareLeftIndex]
    }

    private var compareRightShot: TaskScreenshot? {
        guard compareRightIndex >= 0 && compareRightIndex < context.screenshots.count else { return nil }
        return context.screenshots[compareRightIndex]
    }

    private var currentImage: NSImage? {
        guard let url = currentShot?.url else { return nil }
        let key = K9ImageCache.cacheKey(for: url)
        return imageCache[key] ?? K9ImageCache.shared.image(forKey: key)
    }

    private func image(for shot: TaskScreenshot?) -> NSImage? {
        guard let url = shot?.url else { return nil }
        let key = K9ImageCache.cacheKey(for: url)
        return imageCache[key] ?? K9ImageCache.shared.image(forKey: key)
    }

    private func shotLabel(_ shot: TaskScreenshot) -> String {
        context.screenshots.contains { $0.id != shot.id && $0.filename == shot.filename } ? shot.path : shot.filename
    }

    private func matchingCheck(for shot: TaskScreenshot?) -> RunCheckItem? {
        guard let shot else { return nil }
        return context.checks.first { check in
            guard let reference = check.screenshot,
                  let index = context.screenshots.index(matchingReference: reference) else {
                return false
            }
            return context.screenshots[index].id == shot.id
        }
    }

    private var canCompare: Bool {
        !comparePairs.isEmpty
    }

    private var matchingCheck: RunCheckItem? {
        matchingCheck(for: currentShot)
    }

    private var areBothCompareSelected: Bool {
        guard let left = compareLeftShot, let right = compareRightShot else { return false }
        return selectedPaths.contains(left.id) && selectedPaths.contains(right.id)
    }

    private var selectedOrderedShots: [(index: Int, shot: TaskScreenshot)] {
        context.screenshots.enumerated()
            .filter { selectedPaths.contains($0.element.id) }
            .map { (index: $0.offset, shot: $0.element) }
    }

    private var isCurrentSelected: Bool {
        guard let shot = currentShot else { return false }
        return selectedPaths.contains(shot.id)
    }

    private var isSending: Bool {
        store.sendingFollowupTaskId == context.task.id
    }

    private var trimmedMessage: String {
        messageText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var liveTask: TaskRecord {
        store.task(for: context.task.id) ?? context.task
    }

    private var liveMessages: [FollowupMessage] {
        store.followupMessages(for: liveTask)
    }

    private var canSend: Bool {
        !trimmedMessage.isEmpty && !isSending && store.connectionState.isConnected && !liveTask.isRunningInRex
    }

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Divider()

            HStack(spacing: 0) {
                if context.screenshots.count > 1 {
                    leftThumbnailRail
                    Divider()
                }

                centerPreviewStage
                Divider()
                rightInspectorAndComposer
            }
        }
        .frame(minWidth: 980, idealWidth: 1080, minHeight: 700, idealHeight: 740)
        .task(id: context.screenshots.map { K9ImageCache.cacheKey(for: $0.url) }.joined(separator: ";")) {
            let entries = context.screenshots.map { (url: $0.url, key: K9ImageCache.cacheKey(for: $0.url)) }
            let preloaded = await Task.detached(priority: .userInitiated) {
                var loaded: [String: NSImage] = [:]
                for entry in entries {
                    if let cached = K9ImageCache.shared.image(forKey: entry.key) {
                        loaded[entry.key] = cached
                    } else if let img = NSImage(contentsOf: entry.url) {
                        K9ImageCache.shared.store(img, forKey: entry.key)
                        loaded[entry.key] = img
                    }
                }
                return loaded
            }.value
            await MainActor.run {
                for (key, img) in preloaded {
                    imageCache[key] = img
                }
            }
        }
        .task(id: context.task.id) {
            if store.taskConversationByTaskId[context.task.id] == nil {
                await store.fetchTaskConversation(for: context.task.id)
            }
        }
    }

    private func screenshotLayout(for shot: TaskScreenshot?, image: NSImage? = nil) -> K9ScreenshotLayout {
        let size = shot.flatMap { K9ImageCache.shared.pixelSize(for: $0.url) } ?? image?.size
        return K9ScreenshotLayout(
            task: context.task,
            simulatorName: context.simulatorName,
            url: shot?.url,
            imageSize: size
        )
    }

    private var toolbarSymbolName: String {
        if viewMode == .compare && context.screenshots.count >= 2 {
            let layouts = [compareLeftShot, compareRightShot].compactMap { $0 }.map { screenshotLayout(for: $0) }
            return K9ScreenshotLayout.collectionSymbolName(
                task: context.task,
                simulatorName: context.simulatorName,
                layouts: layouts
            )
        }
        return screenshotLayout(for: currentShot, image: currentImage).symbolName
    }

    private var taskTag: String {
        let task = context.task
        return (task.isLocal || task.isFeatureEval) ? task.displayBadgeTag : "\(task.kind.shortLabel) #\(String(task.number))"
    }

    private var topToolbar: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: toolbarSymbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .frame(width: 16, height: 16, alignment: .center)
            Text(
                viewMode == .compare
                    ? "\(taskTag) · \(String(localized: "Before / After Compare"))"
                    : "\(taskTag) · \(currentShot.map(shotLabel) ?? String(localized: "Screenshot"))"
            )
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)

            Text(
                viewMode == .compare
                    ? "\(String(compareLeftIndex + 1)) ↔ \(String(compareRightIndex + 1))"
                    : "\(String(currentIndex + 1)) / \(String(max(1, context.screenshots.count)))"
            )
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .frame(minWidth: 56, alignment: .center)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

            Spacer(minLength: 8)

            if canCompare {
                Picker("View Mode", selection: $viewMode) {
                    ForEach(LightboxViewMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 112)
                .onChange(of: viewMode) {
                    zoomScale = 1.0
                }
            }

            if let shot = currentShot {
                lightboxToolbarGroup {
                    lightboxIconButton(
                        symbolName: "folder",
                        helpText: String(localized: "Reveal PNG"),
                        accessibilityLabelText: String(localized: "Reveal screenshot in Finder")
                    ) {
                        NSWorkspace.shared.activateFileViewerSelecting([shot.url])
                    }
                    lightboxGroupDivider
                    lightboxIconButton(
                        symbolName: "arrow.up.right.square",
                        helpText: String(localized: "Open in Preview"),
                        accessibilityLabelText: String(localized: "Open screenshot in Preview")
                    ) {
                        NSWorkspace.shared.open(shot.url)
                    }
                }
            }

            lightboxToolbarGroup {
                lightboxIconButton(
                    symbolName: "minus.magnifyingglass",
                    helpText: String(localized: "Zoom Out (⌘-)"),
                    accessibilityLabelText: String(localized: "Zoom Out"),
                    disabled: zoomScale <= 0.75
                ) {
                    adjustZoom(to: max(0.75, zoomScale - 0.25))
                }
                .keyboardShortcut("-", modifiers: .command)

                lightboxGroupDivider

                Button {
                    adjustZoom(to: 1.0)
                } label: {
                    Text("\(String(Int(zoomScale * 100)))%")
                        .font(K9Type.microMono)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 24, alignment: .center)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("0", modifiers: .command)
                .accessibilityLabel(String(localized: "Reset Zoom"))
                .help(String(localized: "Reset Zoom (⌘0)"))

                lightboxGroupDivider

                lightboxIconButton(
                    symbolName: "plus.magnifyingglass",
                    helpText: String(localized: "Zoom In (⌘=)"),
                    accessibilityLabelText: String(localized: "Zoom In"),
                    disabled: zoomScale >= 3.0
                ) {
                    adjustZoom(to: min(3.0, zoomScale + 0.25))
                }
                .keyboardShortcut("=", modifiers: .command)
            }

            lightboxToolbarGroup {
                lightboxIconButton(
                    symbolName: "chevron.left",
                    helpText: String(localized: "Previous Screenshot (⌘[)"),
                    accessibilityLabelText: String(localized: "Previous Screenshot"),
                    disabled: !canStepBackward
                ) {
                    step(-1)
                }
                .keyboardShortcut("[", modifiers: .command)

                lightboxGroupDivider

                lightboxIconButton(
                    symbolName: "chevron.right",
                    helpText: String(localized: "Next Screenshot (⌘])"),
                    accessibilityLabelText: String(localized: "Next Screenshot"),
                    disabled: !canStepForward
                ) {
                    step(1)
                }
                .keyboardShortcut("]", modifiers: .command)
            }

            K9SheetCloseButton {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .padding(.leading, 4)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(.bar)
    }

    private var lightboxGroupDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor).opacity(0.5))
            .frame(width: 0.5, height: 14)
    }

    private func lightboxToolbarGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 0) {
            content()
        }
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5)
        )
    }

    private func lightboxIconButton(
        symbolName: String,
        helpText: String,
        accessibilityLabelText: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? K9TextColor.secondary.opacity(0.4) : Color.primary)
                .frame(width: 28, height: 24, alignment: .center)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text(accessibilityLabelText))
        .help(helpText)
    }

    private var leftThumbnailRail: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text(
                    context.screenshots.count == 1
                        ? String(localized: "1 shot")
                        : String(localized: "\(String(context.screenshots.count)) shots")
                )
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                Spacer()
            }
            .frame(height: 28)

            Divider()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(Array(context.screenshots.enumerated()), id: \.element.id) { idx, shot in
                        let isCurrent = viewMode == .single && idx == currentIndex
                        let isCompareLeft = viewMode == .compare && idx == compareLeftIndex
                        let isCompareRight = viewMode == .compare && idx == compareRightIndex
                        let isViewing = isCurrent || isCompareLeft || isCompareRight
                        let isSelected = selectedPaths.contains(shot.id)
                        let isHovered = hoveredThumbIndex == idx
                        let borderColor: Color = isViewing
                            ? Color.primary.opacity(0.85)
                            : (isHovered ? Color.primary.opacity(0.32) : Color.primary.opacity(0.14))
                        let borderWidth: CGFloat = isViewing ? 1.5 : 0.75

                        let thumbLayout = screenshotLayout(for: shot)
                        let thumbSize = thumbLayout.railThumbnailSize
                        let thumbRadius = thumbLayout.railCornerRadius

                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                Button {
                                    handleRailTap(index: idx, shot: shot)
                                } label: {
                                    ZStack(alignment: .bottomLeading) {
                                        K9AsyncThumbnailImage(url: shot.url, contentMode: thumbLayout.thumbnailContentMode)
                                            .frame(
                                                width: thumbSize.width,
                                                height: thumbSize.height,
                                                alignment: .center
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: thumbRadius, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: thumbRadius, style: .continuous)
                                                    .strokeBorder(borderColor, lineWidth: borderWidth)
                                            )

                                        if let phase = shot.phase {
                                            Text(phase == .before ? String(localized: "B") : String(localized: "A"))
                                                .font(.system(size: 8.5, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 4.5)
                                                .padding(.vertical, 1.5)
                                                .background(
                                                    Capsule()
                                                        .fill(
                                                            phase == .before
                                                                ? K9Hue.amber.solidFillColor
                                                                : K9Hue.green.solidFillColor
                                                        )
                                                )
                                                .padding(4)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    toggleSelection(for: shot.id)
                                } label: {
                                    ZStack {
                                        if isSelected {
                                            Circle()
                                                .fill(Color.accentColor)
                                                .frame(width: 18, height: 18)
                                                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(.white)
                                        } else {
                                            Circle()
                                                .fill(Color.black.opacity(0.35))
                                                .frame(width: 18, height: 18)
                                            Circle()
                                                .strokeBorder(Color.white.opacity(0.8), lineWidth: 1.1)
                                                .frame(width: 18, height: 18)
                                        }
                                    }
                                    .opacity(isSelected ? 1 : (isHovered ? 0.9 : 0.3))
                                    .frame(width: 22, height: 22, alignment: .center)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .padding(2)
                                .accessibilityLabel(
                                    isSelected
                                        ? String(localized: "Deselect screenshot \(String(idx + 1))")
                                        : String(localized: "Select screenshot \(String(idx + 1))")
                                )
                            }

                            Text(String(idx + 1))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(isViewing ? Color.primary : K9TextColor.secondary)
                        }
                        .onHover { hovering in
                            hoveredThumbIndex = hovering ? idx : (hoveredThumbIndex == idx ? nil : hoveredThumbIndex)
                        }
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
            }
        }
        .frame(width: 88)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private var centerPreviewStage: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack {
                    Color(nsColor: .underPageBackgroundColor)

                    if viewMode == .compare && context.screenshots.count >= 2 {
                        let slotMaxWidth = max(140, (geo.size.width - 56) / 2)
                        let slotMaxHeight = max(180, geo.size.height - 96)
                        if zoomScale <= 1.01 {
                            HStack(alignment: .center, spacing: 16) {
                                compareSlotView(
                                    slotLabel: String(localized: "Before"),
                                    hue: .amber,
                                    selectedIndex: $compareLeftIndex,
                                    shot: compareLeftShot,
                                    maxWidth: slotMaxWidth,
                                    maxHeight: slotMaxHeight
                                )
                                compareSlotView(
                                    slotLabel: String(localized: "After"),
                                    hue: .green,
                                    selectedIndex: $compareRightIndex,
                                    shot: compareRightShot,
                                    maxWidth: slotMaxWidth,
                                    maxHeight: slotMaxHeight
                                )
                            }
                            .padding(.horizontal, 16)
                            .frame(width: geo.size.width, height: geo.size.height)
                        } else {
                            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                                HStack(alignment: .center, spacing: 18) {
                                    compareSlotView(
                                        slotLabel: String(localized: "Before"),
                                        hue: .amber,
                                        selectedIndex: $compareLeftIndex,
                                        shot: compareLeftShot,
                                        maxWidth: slotMaxWidth * zoomScale,
                                        maxHeight: slotMaxHeight * zoomScale
                                    )
                                    compareSlotView(
                                        slotLabel: String(localized: "After"),
                                        hue: .green,
                                        selectedIndex: $compareRightIndex,
                                        shot: compareRightShot,
                                        maxWidth: slotMaxWidth * zoomScale,
                                        maxHeight: slotMaxHeight * zoomScale
                                    )
                                }
                                .padding(20)
                                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                            }
                        }
                    } else {
                        let fitMaxHeight = max(220, geo.size.height - 44)
                        let fitMaxWidth = max(180, geo.size.width - 48)
                        if let img = currentImage {
                            if zoomScale <= 1.01 {
                                screenshotBezel(
                                    image: img,
                                    shot: currentShot,
                                    maxWidth: fitMaxWidth,
                                    maxHeight: fitMaxHeight
                                )
                                    .frame(width: geo.size.width, height: geo.size.height)
                            } else {
                                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                                    screenshotBezel(
                                        image: img,
                                        shot: currentShot,
                                        maxWidth: fitMaxWidth * zoomScale,
                                        maxHeight: fitMaxHeight * zoomScale
                                    )
                                    .padding(20)
                                    .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                                }
                            }
                        } else {
                            ProgressView()
                                .frame(width: geo.size.width, height: geo.size.height)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Divider()

            HStack(spacing: 10) {
                Spacer()
                if viewMode == .compare && context.screenshots.count >= 2 {
                    Button {
                        swap(&compareLeftIndex, &compareRightIndex)
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Swap"),
                            symbolName: "arrow.left.arrow.right",
                            iconSize: 10.5,
                            fontSize: 11.5
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)

                    Button {
                        attachComparePairToChat()
                    } label: {
                        HStack(alignment: .center, spacing: 6) {
                            Image(systemName: areBothCompareSelected ? "checkmark.circle.fill" : "plus.circle")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(areBothCompareSelected ? Color.white : Color.primary)
                                .frame(width: 14, height: 14, alignment: .center)
                            Text(
                                areBothCompareSelected
                                    ? String(localized: "Both in chat")
                                    : String(localized: "Attach both to chat")
                            )
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(areBothCompareSelected ? Color.white : Color.primary)
                            .lineLimit(1)
                        }
                        .frame(width: 176, height: 28, alignment: .center)
                        .background(
                            Capsule()
                                .fill(
                                    areBothCompareSelected
                                        ? Color.accentColor
                                        : Color(nsColor: .windowBackgroundColor)
                                )
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    areBothCompareSelected
                                        ? Color.white.opacity(0.22)
                                        : Color(nsColor: .separatorColor).opacity(0.8),
                                    lineWidth: 0.5
                                )
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else if let shot = currentShot {
                    Button {
                        toggleSelection(for: shot.id)
                    } label: {
                        HStack(alignment: .center, spacing: 6) {
                            Image(systemName: isCurrentSelected ? "checkmark.circle.fill" : "plus.circle")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(isCurrentSelected ? Color.white : Color.primary)
                                .frame(width: 14, height: 14, alignment: .center)
                            Text(
                                isCurrentSelected
                                    ? String(localized: "Included in chat")
                                    : String(localized: "Add to chat")
                            )
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(isCurrentSelected ? Color.white : Color.primary)
                            .lineLimit(1)
                        }
                        .frame(width: 136, height: 28, alignment: .center)
                        .background(
                            Capsule()
                                .fill(
                                    isCurrentSelected
                                        ? Color.accentColor
                                        : Color(nsColor: .windowBackgroundColor)
                                )
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isCurrentSelected
                                        ? Color.white.opacity(0.22)
                                        : Color(nsColor: .separatorColor).opacity(0.8),
                                    lineWidth: 0.5
                                )
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .frame(height: 44)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func compareSlotView(
        slotLabel: String,
        hue: K9Hue,
        selectedIndex: Binding<Int>,
        shot: TaskScreenshot?,
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> some View {
        let phaseBadgeText = shot?.phase?.shortLabel ?? slotLabel
        let phaseColor = (shot?.phase?.tone.hue ?? hue).solidFillColor

        return VStack(spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text(phaseBadgeText)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(phaseColor))

                Menu {
                    ForEach(Array(context.screenshots.enumerated()), id: \.element.id) { idx, item in
                        Button {
                            selectedIndex.wrappedValue = idx
                        } label: {
                            let phaseTag = item.phase.map { " [\($0.shortLabel)]" } ?? ""
                            Text("\(String(localized: "Shot \(String(idx + 1))"))\(phaseTag) · \(shotLabel(item))")
                        }
                    }
                } label: {
                    Text(
                        shot.map { "\(String(localized: "Shot \(String(selectedIndex.wrappedValue + 1))")) · \(shotLabel($0))" }
                            ?? String(localized: "Select Screenshot")
                    )
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.75), lineWidth: 0.5)
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(height: 26)

            if let img = image(for: shot) {
                screenshotBezel(image: img, shot: shot, maxWidth: maxWidth, maxHeight: maxHeight)
            } else {
                ProgressView()
                    .frame(width: min(220, maxWidth), height: min(380, maxHeight))
            }

            Text(matchingCheck(for: shot)?.name ?? shot?.caption ?? shot.map(shotLabel) ?? "")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: maxWidth, minHeight: 16, maxHeight: 16)
        }
    }

    private func screenshotBezel(
        image: NSImage,
        shot: TaskScreenshot?,
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> some View {
        let layout = screenshotLayout(for: shot, image: image)
        let metrics = layout.lightboxMetrics(maxWidth: maxWidth, maxHeight: maxHeight)
        return Image(nsImage: image)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: metrics.imageSize.width, height: metrics.imageSize.height)
            .clipShape(RoundedRectangle(cornerRadius: metrics.innerRadius, style: .continuous))
            .padding(metrics.bezelPadding)
            .background(
                RoundedRectangle(cornerRadius: metrics.outerRadius, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.085, blue: 0.1))
                    .shadow(color: .black.opacity(0.30), radius: 18, y: 8)
            )
            .overlay(
                RoundedRectangle(cornerRadius: metrics.outerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
            .onTapGesture {
                adjustZoom(to: zoomScale > 1.01 ? 1.0 : 1.75)
            }
    }

    private var rightInspectorAndComposer: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        if viewMode == .compare && context.screenshots.count >= 2 {
                            compareDetailSummaryRow(
                                label: compareLeftShot?.phase?.shortLabel ?? String(localized: "Before"),
                                tone: compareLeftShot?.phase?.tone ?? .amber,
                                index: compareLeftIndex,
                                shot: compareLeftShot
                            )
                            Divider()
                            compareDetailSummaryRow(
                                label: compareRightShot?.phase?.shortLabel ?? String(localized: "After"),
                                tone: compareRightShot?.phase?.tone ?? .green,
                                index: compareRightIndex,
                                shot: compareRightShot
                            )
                        } else if let check = matchingCheck {
                            HStack(alignment: .center, spacing: 6) {
                                if let phase = currentShot?.phase {
                                    K9StatusBadge(text: phase.detailedLabel, tone: phase.tone)
                                }
                                K9StatusBadge(
                                    text: check.passed ? String(localized: "Check Passed") : String(localized: "Check Flagged"),
                                    tone: check.passed ? .green : .amber,
                                    symbolName: check.passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                                )
                            }
                            Text(check.name)
                                .font(.system(size: 14, weight: .bold))
                                .fixedSize(horizontal: false, vertical: true)
                            if let notes = check.notes, !notes.isEmpty {
                                Text(notes)
                                    .font(.system(size: 12))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .lineSpacing(2.5)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else if let caption = currentShot?.caption {
                            if let phase = currentShot?.phase {
                                K9StatusBadge(text: phase.detailedLabel, tone: phase.tone)
                            }
                            Text(caption)
                                .font(.system(size: 14, weight: .semibold))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if let notes = currentShot?.notes {
                                Text(notes)
                                    .font(.system(size: 12))
                                    .foregroundStyle(K9TextColor.secondary)
                                    .lineSpacing(2.5)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            if let phase = currentShot?.phase {
                                K9StatusBadge(text: phase.detailedLabel, tone: phase.tone)
                            }
                            Text(currentShot.map(shotLabel) ?? String(localized: "Simulator Capture"))
                                .font(.system(size: 14, weight: .bold))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: .infinity)

                if viewMode == .single {
                    HStack(alignment: .center, spacing: 6) {
                        if let path = currentShot?.path {
                            K9MetaTag(text: path, symbolName: "doc.text", monospaced: true)
                                .layoutPriority(1)
                                .help(path)
                        }
                        if let img = currentImage {
                            K9MetaTag(
                                text: "\(String(Int(img.size.width))) × \(String(Int(img.size.height)))",
                                symbolName: "aspectratio",
                                monospaced: true
                            )
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        if let simName = context.simulatorName {
                            HStack(alignment: .center, spacing: 4) {
                                Image(systemName: K9ScreenshotFrame.symbolName(forSimulatorName: simName))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .frame(height: 14, alignment: .center)
                                Text(simName)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .foregroundStyle(K9TextColor.secondary)
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                            .layoutPriority(-1)
                            .help(simName)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
            }
            .frame(height: 152)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "bubble.left.and.text.bubble.right.fill",
                        color: Color.accentColor,
                        iconSize: 13.5,
                        boxWidth: 16,
                        lineHeight: 17
                    )
                    Text("Follow Up with Agent")
                        .font(.system(size: 13, weight: .bold))
                    Spacer(minLength: 6)
                    if !liveMessages.isEmpty {
                        K9MetaTag(
                            text: String(liveMessages.count),
                            monospaced: true
                        )
                    }
                    K9MetaTag(
                        text: "k9 / \(context.task.rexDisplayTabLabel)",
                        symbolName: "terminal",
                        monospaced: true
                    )
                }

                if !liveMessages.isEmpty {
                    FollowupThreadListView(
                        store: store,
                        taskId: liveTask.id,
                        messages: liveMessages,
                        liveActivity: liveTask.liveActivity,
                        progressStep: liveTask.progressStep,
                        compact: true,
                        onSelectScreenshot: { filename in
                            if let idx = context.screenshots.index(matchingReference: filename) {
                                viewMode = .single
                                jump(to: idx)
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    let canSelectAll = context.screenshots.count > 1 && selectedOrderedShots.count < context.screenshots.count
                    let canSelectCurrentOnly: Bool = {
                        guard let cur = currentShot else { return false }
                        return selectedOrderedShots.count != 1 || selectedOrderedShots.first?.shot.id != cur.id
                    }()

                    HStack(alignment: .center, spacing: 8) {
                        Text(String(localized: "Attached Screenshots (\(String(selectedOrderedShots.count)))"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(K9TextColor.secondary)
                        Spacer(minLength: 4)
                        if context.screenshots.count > 1 {
                            Button(String(localized: "Select All")) {
                                selectAllScreenshots()
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11, weight: .medium))
                            .disabled(!canSelectAll)
                            .opacity(canSelectAll ? 1 : 0.35)

                            Button(String(localized: "Current Only")) {
                                selectCurrentOnly()
                            }
                            .buttonStyle(.borderless)
                            .font(.system(size: 11, weight: .medium))
                            .disabled(!canSelectCurrentOnly)
                            .opacity(canSelectCurrentOnly ? 1 : 0.35)
                        }
                    }
                    .frame(height: 20)

                    Group {
                        if selectedOrderedShots.isEmpty {
                            Text("No screenshots attached (text-only follow-up)")
                                .font(.system(size: 11))
                                .foregroundStyle(K9TextColor.tertiary)
                                .lineLimit(1)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .center, spacing: 6) {
                                    ForEach(selectedOrderedShots, id: \.shot.id) { item in
                                        HStack(alignment: .center, spacing: 4) {
                                            Button {
                                                handleRailTap(index: item.index, shot: item.shot)
                                            } label: {
                                                Text(String(localized: "Shot \(String(item.index + 1))"))
                                                    .font(.system(size: 11, weight: .medium))
                                                    .monospacedDigit()
                                                    .foregroundStyle(Color.primary)
                                                    .lineLimit(1)
                                            }
                                            .buttonStyle(.plain)

                                            Button {
                                                toggleSelection(for: item.shot.id)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 8.5, weight: .bold))
                                                    .foregroundStyle(K9TextColor.secondary)
                                                    .frame(width: 14, height: 14, alignment: .center)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(String(localized: "Remove \(shotLabel(item.shot))"))
                                        }
                                        .padding(.leading, 9)
                                        .padding(.trailing, 5)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule()
                                                .fill(Color.primary.opacity(0.08))
                                        )
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(
                                                    Color(nsColor: .separatorColor).opacity(0.6),
                                                    lineWidth: 0.5
                                                )
                                        )
                                        .help(item.shot.path)
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: 30, alignment: .leading)
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $messageText)
                        .font(.system(size: 12.5))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .disabled(isSending)

                    if messageText.isEmpty {
                        Text(
                            context.task.isWebRepo
                                ? String(localized: "Describe an issue in the selected screenshots, ask a question, or request a UI fix and new browser capture...")
                                : String(localized: "Describe an issue in the selected screenshots, ask a question, or request a UI fix and new simulator capture...")
                        )
                            .font(.system(size: 12))
                            .foregroundStyle(K9TextColor.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                .frame(
                    minHeight: liveMessages.isEmpty ? 120 : 72,
                    maxHeight: liveMessages.isEmpty ? .infinity : 96
                )
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            Color(nsColor: .separatorColor).opacity(0.75),
                            lineWidth: 0.5
                        )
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
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(K9Hue.red.textColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(alignment: .center, spacing: 8) {
                    HStack(alignment: .center, spacing: 6) {
                        K9Checkbox(
                            isOn: $openInRex,
                            boxWidth: 16,
                            lineHeight: 16,
                            isDisabled: isSending,
                            accessibilityTitle: String(localized: "Open in Rex after sending")
                        )

                        Text("Open in Rex after sending")
                            .font(.system(size: 11.5))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(1)
                            .frame(minHeight: 16, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if !isSending {
                                    openInRex.toggle()
                                }
                            }
                    }

                    Spacer(minLength: 4)

                    Button {
                        sendFollowup()
                    } label: {
                        K9ActionButtonLabel(
                            title: String(localized: "Send to Agent"),
                            symbolName: "paperplane.fill",
                            iconSize: 11,
                            fontSize: 12,
                            weight: .semibold,
                            isLoading: isSending
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(!canSend)
                    .keyboardShortcut(.return, modifiers: .command)
                }

                Group {
                    if liveTask.isRunningInRex {
                        Text("Task is currently running in Rex. Wait for it to finish before sending a follow-up.")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(K9Hue.amber.textColor)
                            .lineLimit(2)
                    } else {
                        Text("Agent will inspect the selected screenshots, continue in the worktree, and update the report (⌘↩ to send).")
                            .font(.system(size: 10.5))
                            .foregroundStyle(K9TextColor.tertiary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .topLeading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 360)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func compareDetailSummaryRow(
        label: String,
        tone: K9StatusTone,
        index: Int,
        shot: TaskScreenshot?
    ) -> some View {
        let check = matchingCheck(for: shot)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
                K9StatusBadge(text: label, tone: tone)
                Text("\(String(localized: "Shot \(String(index + 1))")) · \(shot.map(shotLabel) ?? "-")")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(check?.name ?? shot?.caption ?? shot.map(shotLabel) ?? "-")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var currentComparePairPosition: Int? {
        let pairs = comparePairs
        guard !pairs.isEmpty else { return nil }
        if let exact = pairs.firstIndex(where: { $0.before == compareLeftIndex && $0.after == compareRightIndex }) {
            return exact
        }
        if let byLeft = pairs.firstIndex(where: { $0.before == compareLeftIndex }) {
            return byLeft
        }
        if let byRight = pairs.firstIndex(where: { $0.after == compareRightIndex }) {
            return byRight
        }
        return nil
    }

    private var canStepBackward: Bool {
        if viewMode == .compare {
            let pairs = comparePairs
            guard pairs.count > 1, let pos = currentComparePairPosition else { return false }
            return pos > 0
        }
        return currentIndex > 0
    }

    private var canStepForward: Bool {
        if viewMode == .compare {
            let pairs = comparePairs
            guard pairs.count > 1, let pos = currentComparePairPosition else { return false }
            return pos < pairs.count - 1
        }
        return currentIndex < context.screenshots.count - 1
    }

    private func handleRailTap(index: Int, shot: TaskScreenshot) {
        if viewMode == .single {
            jump(to: index)
            return
        }
        let asBefore = comparePairs.first { $0.before == index }
        let asAfter = comparePairs.first { $0.after == index }
        if let pair = shot.phase == .before ? (asBefore ?? asAfter) : (asAfter ?? asBefore) {
            compareLeftIndex = pair.before
            compareRightIndex = pair.after
        } else if shot.phase == .before {
            compareLeftIndex = index
        } else if index != compareLeftIndex {
            compareRightIndex = index
        }
    }

    private func attachComparePairToChat() {
        guard let left = compareLeftShot, let right = compareRightShot else { return }
        hasManualSelection = true
        if areBothCompareSelected {
            selectedPaths.remove(left.id)
            selectedPaths.remove(right.id)
        } else {
            selectedPaths.insert(left.id)
            selectedPaths.insert(right.id)
        }
    }

    private func adjustZoom(to value: CGFloat) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.1) : .easeOut(duration: 0.14)) {
            zoomScale = value
        }
    }

    private func step(_ delta: Int) {
        if viewMode == .compare {
            let pairs = comparePairs
            guard pairs.count > 1, let pos = currentComparePairPosition else { return }
            let target = pos + delta
            guard pairs.indices.contains(target) else { return }
            compareLeftIndex = pairs[target].before
            compareRightIndex = pairs[target].after
            zoomScale = 1.0
            return
        }
        jump(to: currentIndex + delta)
    }

    private func jump(to index: Int) {
        guard index >= 0 && index < context.screenshots.count && index != currentIndex else { return }
        currentIndex = index
        zoomScale = 1.0
        if !hasManualSelection {
            selectedPaths = [context.screenshots[index].id]
        }
    }

    private func toggleSelection(for path: String) {
        hasManualSelection = true
        if selectedPaths.contains(path) {
            selectedPaths.remove(path)
        } else {
            selectedPaths.insert(path)
        }
    }

    private func selectAllScreenshots() {
        hasManualSelection = true
        selectedPaths = Set(context.screenshots.map(\.id))
    }

    private func selectCurrentOnly() {
        hasManualSelection = true
        if let shot = currentShot {
            selectedPaths = [shot.id]
        }
    }

    private func sendFollowup() {
        guard canSend else { return }
        submitError = nil
        let paths = selectedOrderedShots.map(\.shot.path)
        let message = trimmedMessage
        Task {
            let ok = await store.followupTask(
                liveTask,
                message: message,
                screenshots: paths,
                openInRex: openInRex,
                workbenchSessionId: context.workbenchSessionId
            )
            if ok {
                messageText = ""
                if openInRex {
                    dismiss()
                }
            } else {
                submitError = store.errorMessage ?? String(localized: "Failed to send follow-up to \(context.task.id).")
            }
        }
    }
}
