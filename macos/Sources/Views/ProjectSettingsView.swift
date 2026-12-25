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
    var showsOriginUpdate: Bool = false
    var rowErrors: [String: String] = [:]
    var isBusy: Bool = false

    func repoRowID(_ key: String) -> String {
        "repo:\(key)"
    }

    func projectRowID(_ id: String) -> String {
        "project:\(id)"
    }

    func openTaskCount(_ project: ProjectSummary) -> Int {
        project.repos.reduce(0) { $0 + ($1.openTaskCount ?? 0) }
    }

    private func archiveLine(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 open task will be archived.")
            : String(localized: "\(String(count)) open tasks will be archived.")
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

    func pausedAgo(_ project: ProjectSummary) -> String? {
        guard let since = K9Formatter.parseISO(project.pausedSince) else { return nil }
        return SettingsStaticMetadata.relativeDateFormatter.localizedString(fromTimeInterval: -max(1, Date().timeIntervalSince(since)))
    }

    func projectResumeMessage(_ project: ProjectSummary) -> String {
        let message = String(localized: "K9 continues what it held back and handles the PRs, issues and comments that came in during the pause. You can skip those; new commits on PRs K9 already tracks are screened either way.")
        guard let ago = pausedAgo(project) else { return message }
        return "\(String(localized: "Paused \(ago)."))\n\(message)"
    }

    func presentOriginUpdate(store: K9Store) {
        guard let update = store.pendingOriginUpdate else { return }
        store.pendingOriginUpdate = nil
        originUpdate = update
        showsOriginUpdate = true
    }

    func setPaused(_ paused: Bool, skipBacklog: Bool = false, for project: ProjectSummary, store: K9Store) {
        guard !isBusy else { return }
        let rowID = projectRowID(project.id)
        rowErrors[rowID] = nil
        isBusy = true
        var fields: [String: JSONValue] = ["paused": .bool(paused)]
        if skipBacklog {
            fields["skip_backlog"] = .bool(true)
        }
        Task {
            let ok = await store.upsertProject(id: project.id, create: false, fields: fields)
            isBusy = false
            if !ok {
                rowErrors[rowID] = settingsConsumeError(store, fallback: String(localized: "Failed to save project"))
                await store.loadSettings()
            }
        }
    }

    func removeRepo(_ repo: RepoSummary, archiveOpenTasks: Bool, store: K9Store) {
        guard !isBusy else { return }
        let rowID = repoRowID(repo.key)
        rowErrors[rowID] = nil
        isBusy = true
        Task {
            let ok = await store.removeRepo(key: repo.key, archiveOpenTasks: archiveOpenTasks)
            isBusy = false
            if !ok {
                rowErrors[rowID] = settingsConsumeError(store, fallback: String(localized: "Failed to remove repository"))
                await store.loadSettings()
            }
        }
    }

    func removeProject(_ project: ProjectSummary, archiveOpenTasks: Bool, store: K9Store) {
        guard !isBusy else { return }
        let rowID = projectRowID(project.id)
        rowErrors[rowID] = nil
        isBusy = true
        Task {
            let ok = await store.removeProject(id: project.id, archiveOpenTasks: archiveOpenTasks)
            isBusy = false
            if !ok {
                rowErrors[rowID] = settingsConsumeError(store, fallback: String(localized: "Failed to remove project"))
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
            .alert(
                String(localized: "The local clone still points to \(state.originUpdate?.origin ?? "")"),
                isPresented: $state.showsOriginUpdate,
                presenting: state.originUpdate
            ) { update in
                Button(String(localized: "Copy Command")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(update.command, forType: .string)
                }
                Button(String(localized: "Close"), role: .cancel) {}
            } message: { update in
                Text(String(localized: "K9 now uses \(update.repo). GitHub redirects the old name, so the clone keeps working. To update its origin, run:\n\n\(update.command)"))
            }
            .confirmationDialog(
                String(localized: "Remove \(state.repoRemoval?.key ?? "")?"),
                isPresented: $state.showsRepoRemoval,
                presenting: state.repoRemoval
            ) { repo in
                if (repo.openTaskCount ?? 0) > 0 {
                    Button(String(localized: "Archive Tasks and Remove"), role: .destructive) {
                        state.removeRepo(repo, archiveOpenTasks: true, store: store)
                    }
                    Button(String(localized: "Show Tasks")) {
                        store.showTasks(forRepoKey: repo.key)
                    }
                } else {
                    Button(String(localized: "Remove"), role: .destructive) {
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
                    Button(String(localized: "Archive Tasks and Remove"), role: .destructive) {
                        state.removeProject(project, archiveOpenTasks: true, store: store)
                    }
                } else {
                    Button(String(localized: "Remove"), role: .destructive) {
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

    private var isConnected: Bool {
        store.connectionState.isConnected
    }

    private var canWrite: Bool {
        isConnected && !modalState.isBusy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let settings = store.settings, let projects = settings.projects {
                if let problems = settings.configProblems, !problems.isEmpty {
                    problemsCard(problems)
                }
                if projects.isEmpty {
                    messageCard(String(localized: "No projects yet. Add a project, then add its repositories."))
                }
                ForEach(projects) { project in
                    projectCard(project)
                }
                SettingsActionButton(title: String(localized: "Add Project"), symbolName: "plus", isEnabled: canWrite) {
                    modalState.projectEditor = ProjectEditorContext(project: nil)
                }
            } else {
                messageCard(String(localized: "Restart the K9 server to manage projects."))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func messageCard(_ message: String) -> some View {
        SettingsCard(kind: .projects) {
            Text(message)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func problemsCard(_ problems: [String]) -> some View {
        K9SectionCard(title: String(localized: "Configuration Problems"), symbolName: "exclamationmark.triangle") {
            SettingsActionButton(title: String(localized: "Open"), symbolName: "doc", isEnabled: isConnected) {
                store.openConfigFile()
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                Text("K9 found these problems while loading config.toml. Fix them in the file.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(problems.enumerated()), id: \.offset) { _, problem in
                    HStack(alignment: .top, spacing: 7) {
                        K9LineAlignedIcon(
                            symbolName: "exclamationmark.triangle.fill",
                            color: K9Hue.amber.symbolColor,
                            iconSize: 12,
                            boxWidth: 15,
                            lineHeight: 16
                        )
                        Text(verbatim: problem)
                            .font(.k9(.caption))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func projectCard(_ project: ProjectSummary) -> some View {
        K9SectionCard(title: project.name, symbolName: "square.stack.3d.up") {
            K9MetaTag(text: project.id, monospaced: true)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if project.paused {
                    SettingsRow(
                        title: String(localized: "Status"),
                        detail: pausedDetail(project),
                        chips: [SettingsChip(text: String(localized: "Paused"), tone: .amber, style: .badge)]
                    ) {
                        SettingsActionButton(title: String(localized: "Resume…"), symbolName: "play.fill", isEnabled: canWrite) {
                            modalState.projectResume = project
                            modalState.showsProjectResume = true
                        }
                    }
                    Divider()
                        .padding(.leading, 14)
                }
                descriptionRow(project)
                let policy = policyChips(project)
                if !policy.isEmpty {
                    Divider()
                        .padding(.leading, 14)
                    SettingsRow(title: String(localized: "Project Policy"), chips: policy) {
                        EmptyView()
                    }
                }
                Divider()
                    .padding(.leading, 14)
                ProjectDocumentRow(
                    store: store,
                    project: project,
                    isConnected: isConnected,
                    canWrite: canWrite
                )
                ForEach(project.repos) { repo in
                    Divider()
                        .padding(.leading, 14)
                    repoRow(repo, in: project)
                }
                Divider()
                footerRow(project)
            }
        }
    }

    private func pausedDetail(_ project: ProjectSummary) -> String {
        guard let ago = modalState.pausedAgo(project) else {
            return String(localized: "K9 starts, fixes and merges nothing here by itself. Runs you start still run.")
        }
        return String(localized: "Paused \(ago). K9 starts, fixes and merges nothing here by itself. Runs you start still run.")
    }

    private func descriptionRow(_ project: ProjectSummary) -> some View {
        Text(
            project.description.isEmpty
                ? String(localized: "No description yet. Agents and triage read this line.")
                : project.description
        )
        .font(.k9(.caption))
        .foregroundStyle(project.description.isEmpty ? K9TextColor.tertiary : Color.primary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func policyChips(_ project: ProjectSummary) -> [SettingsChip] {
        var chips = overrideChips(autonomy: project.autonomyLevel, engine: project.engine)
        if let autoShip = project.autoShipAfterGates {
            let state = autoShip ? String(localized: "On") : String(localized: "Off")
            chips.append(SettingsChip(text: String(localized: "Auto-ship: \(state)"), tone: .purple))
        }
        return chips
    }

    private func overrideChips(autonomy: AutonomyLevel?, engine: String?) -> [SettingsChip] {
        var chips: [SettingsChip] = []
        if let autonomy {
            chips.append(SettingsChip(text: String(localized: "Autonomy: \(autonomy.displayLabel)"), tone: .purple))
        }
        if let engine {
            let name = K9HarnessMark.displayTitle(for: engine)
            chips.append(SettingsChip(text: String(localized: "Engine: \(name)"), tone: .purple))
        }
        return chips
    }

    private func repoRow(_ repo: RepoSummary, in project: ProjectSummary) -> some View {
        var chips = [
            SettingsChip(
                text: repo.isIOS ? "iOS" : (repo.isWeb ? String(localized: "Web") : String(localized: "Generic")),
                tone: repo.isIOS || repo.isWeb ? .blue : .gray,
                style: .badge
            )
        ]
        if !repo.githubSync {
            chips.append(SettingsChip(text: String(localized: "Local workflow"), tone: .gray))
        }
        if !repo.role.isEmpty {
            chips.append(SettingsChip(text: repo.role, tone: .gray))
        }
        chips += overrideChips(autonomy: repo.autonomyLevel, engine: repo.engine)
        let openTasks = repo.openTaskCount ?? 0
        if openTasks > 0 {
            chips.append(SettingsChip(
                text: openTasks == 1
                    ? String(localized: "1 open task")
                    : String(localized: "\(String(openTasks)) open tasks"),
                tone: .gray
            ))
        }
        let detail = [repo.repo, repo.baseBranch, repo.repoPath]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        let missingClone = repo.repoPathOk == false ? String(localized: "Local clone not found") : nil
        return SettingsRow(
            title: repo.key,
            detail: detail,
            chips: chips,
            error: modalState.rowErrors[modalState.repoRowID(repo.key)] ?? missingClone
        ) {
            SettingsActionButton(title: String(localized: "Edit…"), isEnabled: canWrite) {
                modalState.repoEditor = RepoEditorContext(project: project, repo: repo)
            }
            SettingsActionButton(title: String(localized: "Remove"), isEnabled: canWrite) {
                modalState.repoRemoval = repo
                modalState.showsRepoRemoval = true
            }
        }
    }

    private func footerRow(_ project: ProjectSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = modalState.rowErrors[modalState.projectRowID(project.id)] {
                Text(verbatim: error)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9Hue.red.textColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .center, spacing: 8) {
                SettingsActionButton(title: String(localized: "Add Repository"), symbolName: "plus", isEnabled: canWrite) {
                    modalState.repoEditor = RepoEditorContext(project: project, repo: nil)
                }
                Spacer(minLength: 8)
                if !project.paused {
                    SettingsActionButton(title: String(localized: "Pause Project"), isEnabled: canWrite) {
                        modalState.setPaused(true, for: project, store: store)
                    }
                    .help(String(localized: "K9 stops polling, fixing, merging and learning in this project until you resume it. Runs you start still run."))
                }
                SettingsActionButton(title: String(localized: "Edit Project"), isEnabled: canWrite) {
                    modalState.projectEditor = ProjectEditorContext(project: project)
                }
                SettingsActionButton(title: String(localized: "Remove Project"), isEnabled: canWrite) {
                    modalState.projectRemoval = project
                    modalState.showsProjectRemoval = true
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProjectDocumentRow: View {
    let store: K9Store
    let project: ProjectSummary
    let isConnected: Bool
    let canWrite: Bool

    var body: some View {
        let warning = project.instructionsError ?? ""
        let draft = store.projectDraft(for: project.id)
        SettingsRow(
            title: String(localized: "Shared Document"),
            detail: warning.isEmpty ? documentDetail : nil,
            chips: documentChips(draft)
        ) {
            if draft == nil, (project.instructionsChars ?? 0) == 0 {
                SettingsActionButton(title: String(localized: "Draft with Agent"), symbolName: "sparkles", isEnabled: canWrite) {
                    store.projectDraftCenter.openPanelRequest = project.id
                    store.editingDocumentProject = project
                }
            }
            SettingsActionButton(title: String(localized: "Edit Document"), isEnabled: canWrite) {
                store.editingDocumentProject = project
            }
            SettingsActionButton(
                title: String(localized: "Open in Editor"),
                symbolName: "arrow.up.forward.square",
                isEnabled: isConnected
            ) {
                showDocument(reveal: false)
            }
            .help(project.instructionsPath)
            SettingsActionButton(title: String(localized: "Reveal"), symbolName: "folder", isEnabled: isConnected) {
                showDocument(reveal: true)
            }
            .help(project.instructionsPath)
        } footer: {
            if !warning.isEmpty {
                Text(verbatim: warning)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9Hue.amber.textColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func documentChips(_ draft: ProjectDocumentDraft?) -> [SettingsChip] {
        guard let draft else { return [] }
        if draft.isRunning {
            return [SettingsChip(text: String(localized: "Drafting document…"), tone: .purple)]
        }
        if draft.isReady {
            return [SettingsChip(text: String(localized: "Document draft ready"), tone: .purple)]
        }
        if draft.isFailed {
            return [SettingsChip(text: String(localized: "Document draft failed"), tone: .amber)]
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
