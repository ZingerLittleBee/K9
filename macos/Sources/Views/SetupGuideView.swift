import AppKit
import SwiftUI

struct SetupConnectionTest: Equatable {
    let channel: String
    let ok: Bool
    let latencyMs: Int
    let error: String?
}

@MainActor
@Observable
final class SetupGuideModel {
    var visited: Set<SetupGuideStep> = []
    var movesForward = true
    var checkError: String?
    var loginFlowId: String?
    var keyProvider = "anthropic"
    var keyValue = ""
    var isSavingKey = false
    var keyError: String?
    var isTesting = false
    var testOutcome: SetupConnectionTest?
    var repoPath = ""
    var repoPathError: String?
    var projectName = ""
    var autoProjectName = ""
    var platform = "generic"
    var githubSync = true
    var didUserEditWorkflow = false
    var isAddingRepository = false
    var repositoryError: String?
    var showsRepositoryForm = false
    var pendingLevel: String?
    var levelError: String?

    private var trimmedProjectName: String {
        projectName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func existingProject(in projects: [ProjectSummary]) -> ProjectSummary? {
        let name = trimmedProjectName
        guard !name.isEmpty else { return nil }
        let slug = SettingsSlugRule.slug(from: name)
        return projects.first { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame }
            ?? projects.first { $0.id == slug }
    }

    func resolvedProjectId(in projects: [ProjectSummary]) -> String? {
        if let existing = existingProject(in: projects) {
            return existing.id
        }
        let slug = SettingsSlugRule.slug(from: trimmedProjectName)
        return SettingsSlugRule.isValid(slug) ? slug : nil
    }

    func projectNameError(in projects: [ProjectSummary]) -> String? {
        guard !trimmedProjectName.isEmpty, resolvedProjectId(in: projects) == nil else { return nil }
        return SettingsSlugRule.formatMessage
    }

    func resetRepositoryForm() {
        repoPath = ""
        repoPathError = nil
        projectName = ""
        autoProjectName = ""
        platform = "generic"
        githubSync = true
        didUserEditWorkflow = false
        repositoryError = nil
        showsRepositoryForm = false
    }

    func runEnvironmentCheck(_ store: K9Store) async {
        checkError = nil
        if await store.checkEnvironment() == nil, !store.setupCenter.isCheckingEnvironment {
            checkError = settingsConsumeError(store, fallback: String(localized: "Couldn't check this Mac."))
        }
    }
}

struct SetupGuideView: View {
    @Bindable var store: K9Store

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model = SetupGuideModel()

    private var step: SetupGuideStep {
        store.setupGuideStep
    }

    private var isConnected: Bool {
        store.connectionState.isConnected
    }

    private var showsRepositoryForm: Bool {
        store.allRepos.isEmpty || model.showsRepositoryForm
    }

    private var knownProjects: [ProjectSummary] {
        store.settings?.projects ?? store.projects
    }

    private var canAddRepository: Bool {
        isConnected
            && !model.isAddingRepository
            && !model.repoPath.isEmpty
            && model.resolvedProjectId(in: knownProjects) != nil
    }

    var body: some View {
        HStack(spacing: 0) {
            SetupGuideRail(store: store, model: model, onSelect: go(to:), onSkip: { store.finishSetupGuide() })
                .frame(width: 200)
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(width: 0.5)
            VStack(spacing: 0) {
                if isConnected, let outdated = store.outdatedServer {
                    OutdatedServerBanner(store: store, outdated: outdated)
                    Rectangle()
                        .fill(K9Surface.columnSeam(colorScheme))
                        .frame(height: 0.5)
                }
                ZStack(alignment: .topLeading) {
                    stepContent
                        .id(step)
                        .transition(stepTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                footer
            }
        }
        .frame(width: 760, height: 560)
        .background(K9Surface.canvasBackground(colorScheme))
        .interactiveDismissDisabled()
        .k9PreventInitialAutoFocus()
        .onAppear {
            model.visited.insert(step)
            Task { await store.loadSettings() }
        }
        .onChange(of: store.setupGuideStep) { _, newValue in
            model.visited.insert(newValue)
        }
    }

    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let distance: CGFloat = model.movesForward ? 28 : -28
        return .asymmetric(
            insertion: .offset(x: distance).combined(with: .opacity),
            removal: .offset(x: -distance).combined(with: .opacity)
        )
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .welcome:
            SetupWelcomeStep()
        case .checkMac:
            SetupCheckStep(store: store, model: model)
        case .connectModel:
            SetupConnectStep(store: store, model: model)
        case .addRepository:
            SetupRepositoryStep(store: store, model: model)
        case .ready:
            SetupReadyStep(store: store, model: model, onGo: go(to:))
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            HStack(alignment: .center, spacing: 8) {
                if let previous = SetupGuideStep(rawValue: step.rawValue - 1) {
                    Button {
                        go(to: previous)
                    } label: {
                        HStack(alignment: .center, spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.k9Icon(10.5, weight: .semibold))
                            Text("Back")
                                .font(.k9(.body, weight: .medium))
                        }
                        .foregroundStyle(K9TextColor.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 8)
                footerActions
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    @ViewBuilder
    private var footerActions: some View {
        switch step {
        case .welcome:
            primaryButton(String(localized: "Get Started"), symbolName: "arrow.right") {
                go(to: .checkMac)
            }
        case .checkMac:
            let checking = store.setupCenter.isCheckingEnvironment
            Button(checking ? String(localized: "Checking…") : String(localized: "Check Again")) {
                Task { await model.runEnvironmentCheck(store) }
            }
            .disabled(checking || !isConnected)
            primaryButton(
                store.setupEnvironment?.hasMissingRequired == true
                    ? String(localized: "Continue Anyway")
                    : String(localized: "Continue"),
                symbolName: "arrow.right"
            ) {
                go(to: .connectModel)
            }
        case .connectModel:
            if !store.setupHasReadyChannel {
                Button(String(localized: "Skip for Now")) {
                    go(to: .addRepository)
                }
            }
            primaryButton(String(localized: "Continue"), symbolName: "arrow.right", isEnabled: store.setupHasReadyChannel) {
                go(to: .addRepository)
            }
        case .addRepository:
            if showsRepositoryForm {
                if store.allRepos.isEmpty {
                    Button(String(localized: "Skip for Now")) {
                        go(to: .ready)
                    }
                    .disabled(model.isAddingRepository)
                } else {
                    Button(String(localized: "Cancel")) {
                        model.resetRepositoryForm()
                    }
                    .disabled(model.isAddingRepository)
                }
                primaryButton(
                    String(localized: "Add Repository"),
                    symbolName: "plus",
                    isEnabled: canAddRepository,
                    isLoading: model.isAddingRepository,
                    action: addRepository
                )
            } else {
                primaryButton(String(localized: "Continue"), symbolName: "arrow.right") {
                    go(to: .ready)
                }
            }
        case .ready:
            primaryButton(String(localized: "Start Using K9"), symbolName: "checkmark") {
                store.finishSetupGuide()
                store.selectTab(store.scopeHasGitHubRepo ? .prs : .local)
            }
        }
    }

    private func primaryButton(
        _ title: String,
        symbolName: String,
        isEnabled: Bool = true,
        isLoading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            K9ActionButtonLabel(
                title: title,
                symbolName: symbolName,
                iconSize: 11.5,
                textStyle: .body,
                weight: .semibold,
                isLoading: isLoading
            )
        }
        .buttonStyle(.borderedProminent)
        .fixedSize()
        .keyboardShortcut(.defaultAction)
        .disabled(!isEnabled || isLoading)
    }

    private func go(to target: SetupGuideStep) {
        guard target != step else { return }
        model.movesForward = target.rawValue > step.rawValue
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            store.setupGuideStep = target
        }
    }

    private func uniqueRepoKey(for path: String) -> String {
        let folder = (SettingsPath.expanded(path) as NSString).lastPathComponent
        let base = SettingsSlugRule.slug(from: folder).isEmpty ? "repo" : SettingsSlugRule.slug(from: folder)
        let taken = Set(store.allRepos.map(\.key))
        guard taken.contains(base) else { return base }
        var index = 2
        while true {
            let suffix = "-\(index)"
            let candidate = String(base.prefix(32 - suffix.count)) + suffix
            if !taken.contains(candidate) {
                return candidate
            }
            index += 1
        }
    }

    private func addRepository() {
        let projects = knownProjects
        guard canAddRepository, let projectId = model.resolvedProjectId(in: projects) else { return }
        let createsProject = model.existingProject(in: projects) == nil
        let path = model.repoPath
        let name = model.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = uniqueRepoKey(for: path)
        let platform = model.platform
        let githubSync = model.githubSync
        model.repositoryError = nil
        model.isAddingRepository = true
        Task {
            if createsProject {
                let created = await store.upsertProject(
                    id: projectId,
                    create: true,
                    fields: ["name": .string(name), "description": .string("")]
                )
                guard created else {
                    model.isAddingRepository = false
                    model.repositoryError = settingsConsumeError(store, fallback: String(localized: "Failed to save project"))
                    return
                }
            }
            var fields: [String: JSONValue] = [
                "repo_path": .string(path),
                "repo": .string(""),
                "platform": .string(platform),
                "github_sync": .bool(githubSync),
                "role": .string(""),
                "description": .string(""),
                "base_branch": .string(""),
                "worktree_root": .string("")
            ]
            if platform == "ios" {
                fields["device_install_command"] = .string("")
            }
            if platform == "web" {
                fields["preview_command"] = .string("")
            }
            let added = await store.upsertRepo(projectId: projectId, key: key, create: true, fields: fields)
            model.isAddingRepository = false
            if added {
                model.resetRepositoryForm()
            } else {
                model.repositoryError = settingsConsumeError(store, fallback: String(localized: "Failed to save repository"))
            }
        }
    }
}

private struct SetupGuideRail: View {
    let store: K9Store
    let model: SetupGuideModel
    let onSelect: (SetupGuideStep) -> Void
    let onSkip: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered: SetupGuideStep?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 9) {
                K9BrandGlyph(size: 28)
                Text("Setup")
                    .font(.k9(.body, weight: .semibold))
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 16)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(SetupGuideStep.allCases) { step in
                    row(step)
                }
            }
            .padding(.horizontal, 10)

            Spacer(minLength: 0)

            if store.setupGuideStep != .ready {
                Button(action: onSkip) {
                    Text("Skip Setup")
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(K9Surface.sidebarBackground(colorScheme))
    }

    private func isDone(_ step: SetupGuideStep) -> Bool {
        switch step {
        case .welcome:
            return model.visited.contains(.welcome) && store.setupGuideStep != .welcome
        case .checkMac:
            return store.setupEnvironment.map { !$0.hasMissingRequired } == true
        case .connectModel:
            return store.setupHasReadyChannel
        case .addRepository:
            return store.setupHasRepository
        case .ready:
            return false
        }
    }

    private func row(_ step: SetupGuideStep) -> some View {
        let isCurrent = store.setupGuideStep == step
        let isHovered = hovered == step
        return Button {
            onSelect(step)
        } label: {
            HStack(alignment: .center, spacing: 9) {
                indicator(step, isCurrent: isCurrent)
                    .frame(width: 18, height: 18)
                Text(step.title)
                    .font(.k9(.body, weight: .medium))
                    .foregroundStyle(isCurrent ? Color.primary : Color.primary.opacity(0.84))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(
                        isCurrent
                            ? K9Surface.sidebarSelectedFill(colorScheme)
                            : (isHovered ? K9Surface.sidebarHoverFill(colorScheme) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hovered = hovering ? step : (hovered == step ? nil : hovered)
            }
        }
    }

    @ViewBuilder
    private func indicator(_ step: SetupGuideStep, isCurrent: Bool) -> some View {
        if isDone(step) {
            Image(systemName: "checkmark.circle.fill")
                .font(.k9Icon(15, weight: .medium))
                .foregroundStyle(K9Hue.green.symbolColor)
        } else {
            ZStack {
                Circle()
                    .strokeBorder(
                        isCurrent ? Color.primary.opacity(0.55) : K9Surface.strongBorder(colorScheme),
                        lineWidth: 1
                    )
                Text(verbatim: String(step.rawValue + 1))
                    .font(.k9(.micro, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isCurrent ? Color.primary : K9TextColor.tertiary)
            }
            .frame(width: 16, height: 16)
        }
    }
}
