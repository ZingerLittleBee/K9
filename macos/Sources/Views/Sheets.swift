import AppKit
import SwiftUI

struct EnqueueTaskSheet: View {
    @Bindable var store: K9Store
    @Environment(\.dismiss) private var dismiss

    @State private var targetKind: EnqueueKind = .pr
    @State private var numberText: String = ""
    @State private var selectedEngine: String = ""
    @State private var validationError: String?
    @State private var isSubmitting: Bool = false

    enum EnqueueKind: String, CaseIterable, Identifiable {
        case pr
        case issue
        var id: String { rawValue }
        var title: String {
            switch self {
            case .pr: return String(localized: "Pull Request")
            case .issue: return String(localized: "Issue")
            }
        }
    }

    init(store: K9Store, initialTab: K9Tab) {
        self.store = store
        _targetKind = State(initialValue: initialTab == .issues ? .issue : .pr)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                K9BrandGlyph(size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enqueue PR or Issue")
                        .font(.system(size: 15, weight: .bold))
                    Text("Fetch from GitHub and run through K9's verification pipeline.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            Picker("Type", selection: $targetKind) {
                ForEach(EnqueueKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                Text(targetKind == .pr ? String(localized: "Pull Request Number") : String(localized: "Issue Number"))
                    .font(.system(size: 12, weight: .semibold))
                TextField("e.g. 1162", text: $numberText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .monospaced))
                    .onSubmit { submit() }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Rex Engine")
                    .font(.system(size: 12, weight: .semibold))
                Picker("Rex Engine", selection: $selectedEngine) {
                    Text(String(localized: "Default (\(store.snapshot?.activeEngine ?? "auto"))")).tag("")
                    ForEach(store.snapshot?.availableEngines ?? [], id: \.self) { engine in
                        Text(engine).tag(engine)
                    }
                }
                .labelsHidden()
            }

            if let validationError {
                HStack(alignment: .top, spacing: 7) {
                    K9LineAlignedIcon(
                        symbolName: "exclamationmark.triangle.fill",
                        color: Color(nsColor: .systemRed),
                        iconSize: 12,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(validationError)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: .systemRed))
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
                        title: String(localized: "Enqueue"),
                        symbolName: "plus.circle.fill",
                        iconSize: 11.5,
                        fontSize: 12,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isSubmitting || parsedNumber == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private var parsedNumber: Int? {
        let trimmed = numberText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard let value = Int(trimmed), value > 0 else { return nil }
        return value
    }

    private func submit() {
        guard let number = parsedNumber else {
            validationError = String(localized: "Enter a valid positive PR or Issue number.")
            return
        }
        validationError = nil
        isSubmitting = true
        let engineOverride = selectedEngine.isEmpty ? nil : selectedEngine
        Task {
            let ok: Bool
            if targetKind == .pr {
                ok = await store.enqueuePR(number: number, engine: engineOverride)
            } else {
                ok = await store.enqueueIssue(number: number, engine: engineOverride)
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

struct DraftPublishConfirmationSheet: View {
    let draft: DraftRecord
    let relatedTask: TaskRecord?
    var onConfirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editedBody: String

    init(
        draft: DraftRecord,
        relatedTask: TaskRecord?,
        onConfirm: @escaping (String) -> Void
    ) {
        self.draft = draft
        self.relatedTask = relatedTask
        self.onConfirm = onConfirm
        _editedBody = State(initialValue: draft.body)
    }

    private var trimmedBody: String {
        editedBody.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                K9SheetHeaderIcon(
                    symbolName: "paperplane.fill",
                    color: Color.accentColor
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Publish Draft #\(String(draft.id)) to GitHub?"))
                        .font(.system(size: 15, weight: .bold))
                    Text("\(draft.targetLabel) · \(draft.kind.rawValue.capitalized)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let relatedTask {
                Text(relatedTask.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
            }

            HStack(alignment: .top, spacing: 8) {
                K9LineAlignedIcon(
                    symbolName: "exclamationmark.triangle.fill",
                    color: Color(nsColor: .systemOrange),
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
                    .font(.system(size: 12.5))
                    .frame(minHeight: 130, maxHeight: 240)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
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
        let defaultWait = context.defaultWaitForCI
            ?? (context.pushFixes || context.task.ciStatus != .passing)
        _waitForCI = State(initialValue: defaultWait)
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
            HStack(alignment: .center, spacing: 12) {
                K9SheetHeaderIcon(
                    symbolName: context.pushFixes ? "arrow.up.circle.fill" : "arrow.triangle.merge",
                    color: Color(nsColor: .systemGreen)
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        context.pushFixes
                            ? String(localized: "Push Fixes & Merge PR #\(String(context.task.number))")
                            : String(localized: "Merge PR #\(String(context.task.number))")
                    )
                    .font(.system(size: 15, weight: .bold))
                    Text(context.task.title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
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
                        tone: card.riskLevel.tone
                    )
                }
                if let stat = context.diffSummary?.statLabel {
                    K9MetaTag(text: stat, symbolName: "doc.badge.plus", monospaced: true)
                }
                Spacer()
            }

            if let ciStatus = context.task.ciStatus, ciStatus != .none {
                mergeCIBanner(status: ciStatus)
            }

            if conflictState == .conflicting || conflictState == .resolvedLocally {
                mergeConflictSheetBanner(state: conflictState)
            }

            if context.task.status == .needsDevice || context.task.needsDevice {
                HStack(alignment: .top, spacing: bannerSpacing) {
                    K9LineAlignedIcon(
                        symbolName: "iphone.gen3.radiowaves.left.and.right",
                        color: Color(nsColor: .systemOrange),
                        iconSize: 13,
                        boxWidth: bannerLeadingWidth,
                        lineHeight: bannerLineHeight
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
                .frame(maxWidth: .infinity)
            }

            if context.pushFixes {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: bannerSpacing) {
                        Toggle("", isOn: $pushFixes)
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                            .frame(width: bannerLeadingWidth, height: bannerLineHeight, alignment: .center)
                            .accessibilityLabel(Text("Push local Agent fix commits to PR head branch first"))

                        Text("Push local Agent fix commits to PR head branch first")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                pushFixes.toggle()
                            }

                        Spacer(minLength: 8)

                        K9MetaTag(
                            text: commitsToShow.count == 1
                                ? String(localized: "1 commit")
                                : String(localized: "\(String(commitsToShow.count)) commits"),
                            symbolName: "arrow.up",
                            tint: Color(nsColor: .systemPurple)
                        )
                    }

                    if !commitsToShow.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(commitsToShow.enumerated()), id: \.offset) { idx, item in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(String(idx + 1))
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .foregroundStyle(Color(nsColor: .systemPurple))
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
                Toggle("", isOn: $waitForCI)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .frame(width: bannerLeadingWidth, height: bannerLineHeight, alignment: .center)
                    .accessibilityLabel(Text("Auto-merge after CI passes"))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Auto-merge after CI passes")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: bannerLineHeight, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            waitForCI.toggle()
                        }

                    if waitForCI {
                        Text(
                            pushFixes
                                ? String(localized: "K9 will push your local commits, check GitHub CI every 20s, merge and clean up automatically when all checks pass, or cancel with a notification if CI fails.")
                                : String(localized: "K9 will monitor GitHub CI every 20s, merge and clean up automatically when all checks pass, or cancel with a notification if CI fails.")
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    } else if pushFixes || context.task.ciStatus != .passing {
                        HStack(alignment: .top, spacing: 6) {
                            K9LineAlignedIcon(
                                symbolName: "exclamationmark.triangle.fill",
                                color: Color(nsColor: .systemOrange),
                                iconSize: 12,
                                boxWidth: 14,
                                lineHeight: 16
                            )
                            Text("Will merge immediately without waiting for CI to finish.")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color(nsColor: .systemOrange))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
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
                Text("After merging on GitHub, K9 will automatically stop the Rex session, release the simulator, remove the local worktree and k9/* branch, and archive this task.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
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
                        color: Color(nsColor: .systemRed),
                        iconSize: 13,
                        boxWidth: bannerLeadingWidth,
                        lineHeight: bannerLineHeight
                    )
                    Text(submitError)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: .systemRed))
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
                        title: primaryButtonTitle,
                        symbolName: primaryButtonSymbol,
                        iconSize: 11.5,
                        fontSize: 12,
                        weight: .semibold,
                        isLoading: isSubmitting
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(nsColor: .systemGreen))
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
            ? String(localized: "This PR has unresolved merge conflicts with the latest origin/main. Resolve conflicts in Rex before merging.")
            : String(localized: "GitHub reports a remote conflict, but your local takeover commit merges cleanly with the latest main. Push to resolve and merge.")

        return HStack(alignment: .top, spacing: bannerSpacing) {
            K9LineAlignedIcon(
                symbolName: symbol,
                color: tone.foregroundColor,
                iconSize: 13,
                boxWidth: bannerLeadingWidth,
                lineHeight: bannerLineHeight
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

    private func mergeCIBanner(status: CIStatus) -> some View {
        let tone: K9StatusTone = {
            switch status {
            case .passing: return .green
            case .pending: return .amber
            case .failing: return .red
            case .none: return .gray
            }
        }()
        let symbol: String = {
            switch status {
            case .passing: return "checkmark.circle.fill"
            case .pending: return "clock.fill"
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
                return String(localized: "GitHub CI is still running (\(pending) pending). Consider waiting for checks to finish before merging.")
            case .failing:
                return String(localized: "GitHub CI has failing checks (\(failed) failed). Verify failures before merging.")
            case .none:
                return String(localized: "No CI Checks")
            }
        }()

        return HStack(alignment: .top, spacing: bannerSpacing) {
            K9LineAlignedIcon(
                symbolName: symbol,
                color: tone.foregroundColor,
                iconSize: 13,
                boxWidth: bannerLeadingWidth,
                lineHeight: bannerLineHeight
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
            HStack(alignment: .center, spacing: 12) {
                K9SheetHeaderIcon(
                    symbolName: "arrow.up.doc.fill",
                    color: Color(nsColor: .systemGreen)
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(localized: "Create Pull Request · Issue #\(String(context.task.number))"))
                        .font(.system(size: 15, weight: .bold))
                    Text("\(context.branchName) → main")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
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
                        tone: card.riskLevel.tone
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
                        tint: Color(nsColor: .systemPurple)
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
                                        .foregroundStyle(Color(nsColor: .systemPurple))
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
                Toggle("", isOn: $isDraft)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .frame(width: bannerLeadingWidth, height: bannerLineHeight, alignment: .center)
                    .accessibilityLabel(Text("Create as Draft PR"))
                    .disabled(isSubmitting)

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
                        .foregroundStyle(.secondary)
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
                Text("K9 will push this branch, open the PR on GitHub, and seamlessly hand off the verified worktree and Simulator screenshots to the Pull Requests tab without re-running Simulator.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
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
                        color: Color(nsColor: .systemRed),
                        iconSize: 13,
                        boxWidth: bannerLeadingWidth,
                        lineHeight: bannerLineHeight
                    )
                    Text(submitError)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: .systemRed))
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
                .tint(Color(nsColor: .systemGreen))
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
                submitError = store.errorMessage ?? String(localized: "Failed to create PR for Issue #\(String(context.task.number)).")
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

    init(store: K9Store, context: CloseTaskContext) {
        self.store = store
        self.context = context
        _commentText = State(initialValue: context.defaultComment)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                K9SheetHeaderIcon(
                    symbolName: "xmark.octagon.fill",
                    color: Color(nsColor: .systemRed)
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(
                        context.task.isPR
                            ? String(localized: "Close PR #\(String(context.task.number)) on GitHub?")
                            : String(localized: "Close Issue #\(String(context.task.number)) on GitHub?")
                    )
                        .font(.system(size: 15, weight: .bold))
                    Text(context.task.title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Closing Comment (Optional)")
                    .font(.system(size: 12, weight: .semibold))
                TextEditor(text: $commentText)
                    .font(.system(size: 12.5))
                    .frame(minHeight: 110, maxHeight: 190)
                    .padding(6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
                    )
            }

            HStack(alignment: .top, spacing: 8) {
                K9LineAlignedIcon(
                    symbolName: "exclamationmark.triangle.fill",
                    color: Color(nsColor: .systemOrange),
                    iconSize: 13,
                    boxWidth: 16,
                    lineHeight: 16
                )
                Text("Closing will update GitHub and automatically clean up the local K9 worktree and Rex session.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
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
                        color: Color(nsColor: .systemRed),
                        iconSize: 12,
                        boxWidth: 15,
                        lineHeight: 16
                    )
                    Text(submitError)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(nsColor: .systemRed))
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
                .tint(Color(nsColor: .systemRed))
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

struct ScreenshotLightboxSheet: View {
    let context: ScreenshotLightboxContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var currentIndex: Int
    @State private var navigationDirection: Int = 1
    @State private var zoomScale: CGFloat = 1.0
    @State private var loadedImage: NSImage?
    @State private var hoveredThumbIndex: Int?

    init(context: ScreenshotLightboxContext) {
        self.context = context
        let clamped = min(max(0, context.initialIndex), max(0, context.screenshots.count - 1))
        _currentIndex = State(initialValue: clamped)
    }

    private var currentShot: TaskScreenshot? {
        guard currentIndex >= 0 && currentIndex < context.screenshots.count else { return nil }
        return context.screenshots[currentIndex]
    }

    private var matchingCheck: RunCheckItem? {
        guard let shot = currentShot else { return nil }
        return context.checks.first { $0.screenshot == shot.filename }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "iphone")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16, alignment: .center)
                Text("\(context.task.kind.shortLabel) #\(String(context.task.number)) · \(currentShot?.filename ?? "Screenshot")")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                K9MetaTag(text: "\(currentIndex + 1) / \(max(1, context.screenshots.count))", monospaced: true)

                HStack(spacing: 4) {
                    Button {
                        adjustZoom(to: max(0.75, zoomScale - 0.25))
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(zoomScale <= 0.75)
                    .keyboardShortcut("-", modifiers: [])

                    Button {
                        adjustZoom(to: 1.0)
                    } label: {
                        Text("\(Int(zoomScale * 100))%")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .frame(width: 42)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .keyboardShortcut("0", modifiers: [])

                    Button {
                        adjustZoom(to: min(3.0, zoomScale + 0.25))
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(zoomScale >= 3.0)
                    .keyboardShortcut("=", modifiers: [])
                }

                HStack(spacing: 4) {
                    Button {
                        step(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(currentIndex <= 0)
                    .keyboardShortcut(.leftArrow, modifiers: [])

                    Button {
                        step(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(currentIndex >= context.screenshots.count - 1)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                }

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.8))

            Divider()

            HStack(spacing: 0) {
                ZStack {
                    Color(nsColor: .underPageBackgroundColor)

                    if let loadedImage {
                        ScrollView([.horizontal, .vertical]) {
                            VStack {
                                Image(nsImage: loadedImage)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(
                                        maxWidth: 330 * zoomScale,
                                        maxHeight: 540 * zoomScale
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                                    .padding(7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                                            .fill(Color(red: 0.08, green: 0.085, blue: 0.1))
                                            .shadow(color: .black.opacity(0.32), radius: 22, y: 10)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                                    )
                                    .id(currentIndex)
                                    .transition(imageSlideTransition)
                                    .onTapGesture {
                                        adjustZoom(to: zoomScale > 1.01 ? 1.0 : 1.75)
                                    }
                            }
                            .frame(minWidth: 500, minHeight: 520)
                            .padding(24)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                Divider()

                VStack(alignment: .leading, spacing: 14) {
                    if let check = matchingCheck {
                        K9StatusBadge(
                            text: check.passed ? String(localized: "Check Passed") : String(localized: "Check Flagged"),
                            tone: check.passed ? .green : .amber,
                            symbolName: check.passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                        )
                        Text(check.name)
                            .font(.system(size: 15, weight: .bold))
                        if let notes = check.notes, !notes.isEmpty {
                            Text(notes)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    } else if let caption = currentShot?.caption, !caption.isEmpty {
                        Text(caption)
                            .font(.system(size: 14, weight: .semibold))
                            .textSelection(.enabled)
                    } else {
                        Text(currentShot?.filename ?? String(localized: "Simulator Capture"))
                            .font(.system(size: 15, weight: .bold))
                    }

                    K9SectionCard(title: String(localized: "Capture Metadata"), symbolName: "info.circle") {
                        EmptyView()
                    } content: {
                        VStack(alignment: .leading, spacing: 7) {
                            metadataRow(String(localized: "File"), currentShot?.filename ?? "-")
                            if let img = loadedImage {
                                metadataRow(String(localized: "Resolution"), "\(String(Int(img.size.width))) × \(String(Int(img.size.height)))")
                            }
                            if let simName = context.simulatorName {
                                metadataRow(String(localized: "Simulator"), simName)
                            }
                            if let simUdid = context.task.simulatorUdid {
                                metadataRow("UDID", String(simUdid.prefix(12)))
                            }
                        }
                        .padding(12)
                    }

                    if let shot = currentShot {
                        HStack(spacing: 8) {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([shot.url])
                            } label: {
                                K9ActionButtonLabel(title: String(localized: "Reveal PNG"), symbolName: "folder", iconSize: 11, fontSize: 11.5)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button {
                                NSWorkspace.shared.open(shot.url)
                            } label: {
                                K9ActionButtonLabel(title: String(localized: "Open in Preview"), symbolName: "arrow.up.right.square", iconSize: 11, fontSize: 11.5)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    Spacer()

                    Text("Use Left/Right arrow keys to navigate, +/-/0 or click image to zoom, or press Esc to close.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .padding(18)
                .frame(width: 310)
                .background(Color(nsColor: .windowBackgroundColor))
            }

            if context.screenshots.count > 1 {
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(context.screenshots.enumerated()), id: \.element.id) { idx, shot in
                            let isCurrent = idx == currentIndex
                            let isHovered = hoveredThumbIndex == idx

                            Button {
                                jump(to: idx)
                            } label: {
                                VStack(spacing: 3) {
                                    K9AsyncThumbnailImage(url: shot.url)
                                        .frame(width: 38, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .strokeBorder(
                                                    isCurrent
                                                        ? Color.accentColor
                                                        : (isHovered ? Color.accentColor.opacity(0.5) : Color(nsColor: .separatorColor)),
                                                    lineWidth: isCurrent ? 2 : 0.75
                                                )
                                        )
                                        .scaleEffect(isHovered && !isCurrent ? 1.04 : 1.0)
                                    Text("\(idx + 1)")
                                        .font(.system(size: 10, weight: isCurrent ? .bold : .medium, design: .monospaced))
                                        .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                                }
                            }
                            .buttonStyle(K9PressableStyle(pressedScale: 0.96))
                            .onHover { hovering in
                                withAnimation(K9Motion.hoverEase) {
                                    hoveredThumbIndex = hovering ? idx : (hoveredThumbIndex == idx ? nil : hoveredThumbIndex)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
            }
        }
        .frame(minWidth: 920, minHeight: 680)
        .task(id: currentShot?.url) {
            guard let url = currentShot?.url else {
                loadedImage = nil
                return
            }
            let image = await Task.detached(priority: .userInitiated) {
                NSImage(contentsOf: url)
            }.value
            await MainActor.run {
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    loadedImage = image
                }
            }
        }
    }

    private var imageSlideTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        let insertionEdge: Edge = navigationDirection >= 0 ? .trailing : .leading
        let removalEdge: Edge = navigationDirection >= 0 ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    private func adjustZoom(to value: CGFloat) {
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            zoomScale = value
        }
    }

    private func step(_ delta: Int) {
        jump(to: currentIndex + delta)
    }

    private func jump(to index: Int) {
        guard index >= 0 && index < context.screenshots.count && index != currentIndex else { return }
        navigationDirection = index > currentIndex ? 1 : -1
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            currentIndex = index
            zoomScale = 1.0
        }
    }

    private func metadataRow(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .lineLimit(2)
        }
    }
}
