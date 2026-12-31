import Observation
import SwiftUI

@MainActor
@Observable
final class ProjectSettingsModalState {
    var projectEditor: ProjectEditorContext?
    var repoEditor: RepoEditorContext?
    var repoRemoval: RepoSummary?
    var showsRepoRemoval: Bool = false
    var projectRemoval: ProjectSummary?
    var showsProjectRemoval: Bool = false
    var projectResume: ProjectSummary?
    var showsProjectResume: Bool = false
    var originUpdate: OriginUpdate?
    var rowErrors: [String: String] = [:]
    var busyRowID: String?

    var isBusy: Bool {
        busyRowID != nil
    }

    func repoRowID(_ key: String) -> String {
        "repo:\(key)"
    }

    func projectRowID(_ id: String) -> String {
        "project:\(id)"
    }

    func projectRemovalID(_ id: String) -> String {
        "project-removal:\(id)"
    }

    func isWorkingInMenu(on project: ProjectSummary) -> Bool {
        busyRowID == projectRemovalID(project.id)
            || (busyRowID == projectRowID(project.id) && !project.paused)
    }

    func openTaskCount(_ project: ProjectSummary) -> Int {
        project.repos.reduce(0) { $0 + ($1.openTaskCount ?? 0) }
    }

    private func archiveLine(_ count: Int) -> String {
        String(localized: "\(count) open tasks will be archived.")
    }

    func displayName(_ repo: RepoSummary) -> String {
        repo.repo.isEmpty ? repo.key : repo.shortName
    }

    func repoRemovalMessage(_ repo: RepoSummary) -> String {
        let target = repo.repo.isEmpty ? repo.key : repo.repo
        let message = String(localized: "K9 stops watching \(target). The local clone, worktrees and task history stay on disk.")
        let count = repo.openTaskCount ?? 0
        return count > 0 ? "\(message)\n\(archiveLine(count))" : message
    }

    func projectRemovalMessage(_ project: ProjectSummary) -> String {
        let message = String(localized: "K9 stops watching \(project.name) and all of its repositories. The shared document and all local clones stay on disk.")
        let count = openTaskCount(project)
        return count > 0 ? "\(message)\n\(archiveLine(count))" : message
    }

    func pausedAge(_ project: ProjectSummary) -> String? {
        guard let since = K9Formatter.parseISO(project.pausedSince) else { return nil }
        return K9Formatter.formatAge(since)
    }

    func projectResumeMessage(_ project: ProjectSummary) -> String {
        let message = String(localized: "K9 continues what it held back and handles the PRs, issues and comments that came in during the pause. You can skip those; new commits on PRs K9 already tracks are screened either way.")
        guard let age = pausedAge(project) else { return message }
        return "\(String(localized: "Paused for \(age)."))\n\(message)"
    }

    func presentOriginUpdate(store: K9Store) {
        guard let update = store.pendingOriginUpdate else { return }
        store.pendingOriginUpdate = nil
        originUpdate = update
    }

    func originUpdateProjectID(in projects: [ProjectSummary]) -> String? {
        guard let originUpdate else { return nil }
        return projects.first { project in
            project.repos.contains { $0.repo == originUpdate.repo }
        }?.id
    }

    func setPaused(_ paused: Bool, skipBacklog: Bool = false, for project: ProjectSummary, store: K9Store) {
        guard !isBusy else { return }
        let rowID = projectRowID(project.id)
        rowErrors[rowID] = nil
        busyRowID = rowID
        var fields: [String: JSONValue] = ["paused": .bool(paused)]
        if skipBacklog {
            fields["skip_backlog"] = .bool(true)
        }
        Task {
            let ok = await store.upsertProject(id: project.id, create: false, fields: fields)
            busyRowID = nil
            if !ok {
                rowErrors[rowID] = settingsConsumeError(store, fallback: String(localized: "Couldn't save the project."))
                await store.loadSettings()
            }
        }
    }

    func removeRepo(_ repo: RepoSummary, archiveOpenTasks: Bool, store: K9Store) {
        guard !isBusy else { return }
        let rowID = repoRowID(repo.key)
        rowErrors[rowID] = nil
        busyRowID = rowID
        Task {
            let ok = await store.removeRepo(key: repo.key, archiveOpenTasks: archiveOpenTasks)
            busyRowID = nil
            if !ok {
                rowErrors[rowID] = settingsConsumeError(store, fallback: String(localized: "Couldn't remove the repository."))
                await store.loadSettings()
            }
        }
    }

    func removeProject(_ project: ProjectSummary, archiveOpenTasks: Bool, store: K9Store) {
        guard !isBusy else { return }
        let rowID = projectRowID(project.id)
        rowErrors[rowID] = nil
        busyRowID = projectRemovalID(project.id)
        Task {
            let ok = await store.removeProject(id: project.id, archiveOpenTasks: archiveOpenTasks)
            busyRowID = nil
            if !ok {
                rowErrors[rowID] = settingsConsumeError(store, fallback: String(localized: "Couldn't remove the project."))
                await store.loadSettings()
            }
        }
    }
}

struct ProjectSettingsModalHost: ViewModifier {
    @Bindable var store: K9Store
    @Bindable var state: ProjectSettingsModalState

    func body(content: Content) -> some View {
        content
            .sheet(item: $state.projectEditor) { context in
                ProjectEditorSheet(store: store, project: context.project)
                    .focusEffectDisabled()
            }
            .sheet(item: $state.repoEditor, onDismiss: { state.presentOriginUpdate(store: store) }) { context in
                RepoEditorSheet(store: store, project: context.project, repo: context.repo)
                    .focusEffectDisabled()
            }
            .confirmationDialog(
                String(localized: "Remove \(state.repoRemoval.map { state.displayName($0) } ?? "")?"),
                isPresented: $state.showsRepoRemoval,
                presenting: state.repoRemoval
            ) { repo in
                if (repo.openTaskCount ?? 0) > 0 {
                    Button(String(localized: "Archive Tasks and Remove")) {
                        state.removeRepo(repo, archiveOpenTasks: true, store: store)
                    }
                    Button(String(localized: "Show Tasks")) {
                        store.showTasks(forRepoKey: repo.key)
                    }
                } else {
                    Button(String(localized: "Remove")) {
                        state.removeRepo(repo, archiveOpenTasks: false, store: store)
                    }
                }
            } message: { repo in
                Text(state.repoRemovalMessage(repo))
            }
            .confirmationDialog(
                String(localized: "Resume \(state.projectResume?.name ?? "")?"),
                isPresented: $state.showsProjectResume,
                presenting: state.projectResume
            ) { project in
                Button(String(localized: "Resume")) {
                    state.setPaused(false, for: project, store: store)
                }
                Button(String(localized: "Resume and Skip What Came In")) {
                    state.setPaused(false, skipBacklog: true, for: project, store: store)
                }
            } message: { project in
                Text(state.projectResumeMessage(project))
            }
            .confirmationDialog(
                String(localized: "Remove \(state.projectRemoval?.name ?? "")?"),
                isPresented: $state.showsProjectRemoval,
                presenting: state.projectRemoval
            ) { project in
                if state.openTaskCount(project) > 0 {
                    Button(String(localized: "Archive Tasks and Remove")) {
                        state.removeProject(project, archiveOpenTasks: true, store: store)
                    }
                } else {
                    Button(String(localized: "Remove")) {
                        state.removeProject(project, archiveOpenTasks: false, store: store)
                    }
                }
            } message: { project in
                Text(state.projectRemovalMessage(project))
            }
    }
}

struct ProjectSettingsView: View {
    @Bindable var store: K9Store
    let modalState: ProjectSettingsModalState

    private var canWrite: Bool {
        store.offlineReason == nil && !modalState.isBusy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if let settings = store.settings, let projects = settings.projects {
                if let problems = settings.configProblems, !problems.isEmpty {
                    problemsCallout(problems)
                }
                if projects.isEmpty {
                    SettingsGroup(kind: .projects, showsTitle: false) {
                        K9EmptyRow(String(localized: "No projects yet. Add a project, then add its repositories."))
                    }
                }
                let originUpdateProjectID = modalState.originUpdateProjectID(in: projects)
                ForEach(projects) { project in
                    projectCard(
                        project,
                        originUpdate: project.id == originUpdateProjectID ? modalState.originUpdate : nil
                    )
                }
            } else {
                SettingsGroup(kind: .projects, showsTitle: false) {
                    unavailableRow
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var unavailableRow: some View {
        if store.settings != nil {
            K9EmptyRow(String(localized: "Restart the K9 server to manage projects."))
        } else if store.connectionState == .serverStopped {
            K9EmptyRow(String(localized: "Projects show up here once the K9 server is running."))
        } else if store.settingsLoadError != nil {
            K9EmptyRow(String(localized: "Couldn't load settings"))
        } else {
            K9LoadingRow(message: String(localized: "Loading settings…"))
                .padding(K9Layout.cardInset)
        }
    }

    private func problemsCallout(_ problems: [String]) -> some View {
        K9Callout(
            hue: .amber,
            symbolName: "exclamationmark.triangle.fill",
            title: String(localized: "Configuration Problems"),
            message: ([String(localized: "K9 found these problems while loading config.toml. Fix them in the file.")] + problems)
                .joined(separator: "\n")
        ) {
            SettingsActionButton(title: String(localized: "Open config.toml"), symbolName: "arrow.up.forward.app", isQuiet: true) {
                store.openConfigFile()
            }
            .padding(.trailing, -K9QuietButtonStyle.inset)
        }
    }

    private func originUpdateCallout(_ update: OriginUpdate) -> some View {
        K9Callout(
            hue: nil,
            symbolName: "info.circle",
            title: String(localized: "The local clone still points to \(update.origin)"),
            message: String(localized: "K9 now uses \(update.repo). GitHub redirects the old name, so the clone keeps working. To update its origin, run this in Terminal."),
            content: {
                SettingsCommandLine(command: update.command)
            },
            actions: {
                K9IconButton(symbolName: "xmark", label: String(localized: "Close"), size: .compact) {
                    modalState.originUpdate = nil
                }
            }
        )
    }

    private func projectCard(_ project: ProjectSummary, originUpdate: OriginUpdate?) -> some View {
        let rowID = modalState.projectRowID(project.id)
        return K9Section(title: project.name) {
            SettingsActionButton(
                title: String(localized: "Add Repository…"),
                symbolName: "plus",
                isEnabled: canWrite,
                disabledReason: store.offlineReason
            ) {
                modalState.repoEditor = RepoEditorContext(project: project, repo: nil)
            }
            if modalState.isWorkingInMenu(on: project) {
                K9Spinner()
            }
            actionsMenu(project)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                descriptionRow(project)
                if let error = modalState.rowErrors[rowID] {
                    K9InlineError(message: error)
                        .padding(.horizontal, K9Layout.cardInset)
                        .padding(.top, 10)
                }
                if let originUpdate {
                    originUpdateCallout(originUpdate)
                        .padding(.horizontal, K9Layout.cardInset)
                        .padding(.vertical, 10)
                }
                if project.paused {
                    SettingsRow(
                        title: String(localized: "Paused"),
                        tone: .gray,
                        detail: pausedDetail(project)
                    ) {
                        SettingsActionButton(
                            title: String(localized: "Resume…"),
                            symbolName: "play.fill",
                            isEnabled: canWrite,
                            isLoading: modalState.busyRowID == rowID,
                            disabledReason: store.offlineReason
                        ) {
                            modalState.projectResume = project
                            modalState.showsProjectResume = true
                        }
                    }
                    K9RowDivider()
                }
                let policy = policyChips(project)
                if !policy.isEmpty {
                    SettingsRow(title: String(localized: "Project Policy"), chips: policy) {
                        EmptyView()
                    }
                    K9RowDivider()
                }
                ProjectDocumentRow(store: store, project: project, canWrite: canWrite)
                ForEach(project.repos) { repo in
                    K9RowDivider()
                    repoRow(repo, in: project)
                }
            }
        }
    }

    private func actionsMenu(_ project: ProjectSummary) -> some View {
        K9IconMenu(label: String(localized: "Project Actions"), disabledReason: store.offlineReason) {
            Button {
                modalState.projectEditor = ProjectEditorContext(project: project)
            } label: {
                Label(String(localized: "Edit Project…"), systemImage: "pencil")
            }
            if !project.paused {
                Button {
                    modalState.setPaused(true, for: project, store: store)
                } label: {
                    Label(String(localized: "Pause Project"), systemImage: "pause.fill")
                }
                .help(String(localized: "K9 stops polling, fixing, merging and learning in this project until you resume it. Runs you start still run."))
            }
            Divider()
            Button {
                modalState.projectRemoval = project
                modalState.showsProjectRemoval = true
            } label: {
                Label(String(localized: "Remove Project…"), systemImage: "xmark")
            }
        }
        .disabled(store.offlineReason != nil || modalState.isBusy)
    }

    private func pausedDetail(_ project: ProjectSummary) -> String {
        guard let age = modalState.pausedAge(project) else {
            return String(localized: "K9 starts, fixes and merges nothing here by itself. Runs you start still run.")
        }
        return String(localized: "Paused for \(age). K9 starts, fixes and merges nothing here by itself. Runs you start still run.")
    }

    private func descriptionRow(_ project: ProjectSummary) -> some View {
        let description = project.description.isEmpty
            ? String(localized: "No description yet. Agents and triage read this line.")
            : project.description
        return Text(verbatim: "\(project.id) · \(description)")
            .font(.k9(.caption))
            .foregroundStyle(K9TextColor.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, K9Layout.cardInset)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func policyChips(_ project: ProjectSummary) -> [SettingsChip] {
        var chips = overrideChips(autonomy: project.autonomyLevel, engine: project.engine, cloudTest: project.cloudTest)
        if let autoShip = project.autoShipAfterGates {
            let state = autoShip ? String(localized: "On") : String(localized: "Off")
            chips.append(SettingsChip(text: String(localized: "Auto-Ship: \(state)")))
        }
        return chips
    }

    private func overrideChips(autonomy: AutonomyLevel?, engine: String?, cloudTest: CloudTestSetting?) -> [SettingsChip] {
        var chips: [SettingsChip] = []
        if let autonomy {
            chips.append(SettingsChip(text: String(localized: "Autonomy: \(autonomy.displayLabel)")))
        }
        if let engine {
            let name = K9HarnessMark.displayTitle(for: engine)
            chips.append(SettingsChip(text: String(localized: "Engine: \(name)")))
        }
        if let cloudTest {
            chips.append(SettingsChip(text: String(localized: "Cloud Tests: \(cloudTest.displayLabel)")))
        }
        return chips
    }

    private func repoRow(_ repo: RepoSummary, in project: ProjectSummary) -> some View {
        var chips = [
            SettingsChip(text: repo.isIOS ? "iOS" : (repo.isWeb ? String(localized: "Web") : String(localized: "Generic")))
        ]
        if !repo.githubSync {
            chips.append(SettingsChip(text: String(localized: "Local Workflow")))
        }
        if !repo.role.isEmpty {
            chips.append(SettingsChip(text: repo.role))
        }
        chips += overrideChips(autonomy: repo.autonomyLevel, engine: repo.engine, cloudTest: repo.cloudTest)
        let openTasks = repo.openTaskCount ?? 0
        if openTasks > 0 {
            chips.append(SettingsChip(text: String(localized: "\(openTasks) open tasks")))
        }
        let detail = [repo.repo, repo.baseBranch, repo.repoPath]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        let missingClone = repo.repoPathOk == false ? String(localized: "Couldn't find the local clone.") : nil
        let rowID = modalState.repoRowID(repo.key)
        return SettingsRow(
            title: modalState.displayName(repo),
            detail: detail,
            chips: chips,
            error: modalState.rowErrors[rowID] ?? missingClone,
            hasQuietControls: true
        ) {
            SettingsActionButton(
                title: String(localized: "Edit…"),
                isQuiet: true,
                isEnabled: canWrite,
                disabledReason: store.offlineReason
            ) {
                modalState.repoEditor = RepoEditorContext(project: project, repo: repo)
            }
            SettingsActionButton(
                title: String(localized: "Remove…"),
                isQuiet: true,
                isEnabled: canWrite,
                isLoading: modalState.busyRowID == rowID,
                disabledReason: store.offlineReason
            ) {
                modalState.repoRemoval = repo
                modalState.showsRepoRemoval = true
            }
            .padding(.trailing, -K9QuietButtonStyle.inset)
        }
    }
}

private struct ProjectDocumentRow: View {
    let store: K9Store
    let project: ProjectSummary
    let canWrite: Bool

    var body: some View {
        let hasError = project.instructionsError?.isEmpty == false
        let draft = store.projectDraft(for: project.id)
        SettingsRow(
            title: String(localized: "Shared Document"),
            detail: hasError ? nil : documentDetail,
            chips: documentChips(draft),
            error: project.instructionsError,
            hasQuietControls: true
        ) {
            if draft == nil, (project.instructionsChars ?? 0) == 0 {
                SettingsActionButton(
                    title: String(localized: "Draft with Agent…"),
                    symbolName: "sparkles",
                    isQuiet: true,
                    isEnabled: canWrite,
                    disabledReason: store.offlineReason
                ) {
                    store.projectDraftCenter.openPanelRequest = project.id
                    store.editingDocumentProject = project
                }
            }
            SettingsActionButton(
                title: String(localized: "Edit Document…"),
                isQuiet: true,
                isEnabled: canWrite,
                disabledReason: store.offlineReason
            ) {
                store.editingDocumentProject = project
            }
            SettingsActionButton(
                title: String(localized: "Open in Editor"),
                symbolName: "arrow.up.forward.app",
                isQuiet: true,
                isEnabled: store.offlineReason == nil
            ) {
                showDocument(reveal: false)
            }
            .help(store.offlineReason ?? project.instructionsPath)
            SettingsActionButton(
                title: String(localized: "Reveal in Finder"),
                symbolName: "folder",
                isQuiet: true,
                isEnabled: store.offlineReason == nil
            ) {
                showDocument(reveal: true)
            }
            .help(store.offlineReason ?? project.instructionsPath)
            .padding(.trailing, -K9QuietButtonStyle.inset)
        }
    }

    private func documentChips(_ draft: ProjectDocumentDraft?) -> [SettingsChip] {
        guard let draft else { return [] }
        if draft.isRunning {
            return [SettingsChip(text: String(localized: "Drafting Document…"), tone: .blue)]
        }
        if draft.isReady {
            return [SettingsChip(text: String(localized: "Document Draft Ready"), tone: .amber)]
        }
        if draft.isFailed {
            return [SettingsChip(text: String(localized: "Document Draft Failed"), tone: .red)]
        }
        return []
    }

    private var documentDetail: String {
        let count = project.instructionsChars ?? 0
        return count == 0
            ? String(localized: "Not written yet")
            : String(localized: "\(String(count)) characters")
    }

    private func showDocument(reveal: Bool) {
        Task {
            guard let document = await store.loadProjectDocument(projectId: project.id) else { return }
            ProjectDocumentFile.show(document, in: store, reveal: reveal)
        }
    }
}

struct AddProjectButton: View {
    let store: K9Store
    let modalState: ProjectSettingsModalState

    var body: some View {
        SettingsActionButton(
            title: String(localized: "Add Project…"),
            symbolName: "plus",
            isEnabled: store.offlineReason == nil && !modalState.isBusy,
            disabledReason: store.offlineReason
        ) {
            modalState.projectEditor = ProjectEditorContext(project: nil)
        }
    }
}
