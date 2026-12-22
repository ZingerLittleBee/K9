import SwiftUI

struct SidebarScopeSwitcher: View {
    @Bindable var store: K9Store
    var onSelectNavigation: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPopoverPresented = false
    @State private var isCardHovered = false
    @State private var isClearHovered = false

    private var isInteractive: Bool {
        store.canOpenScopeSwitcher
    }

    private var isAllProjects: Bool {
        store.showsProjectSwitcher && store.scopeProject == nil
    }

    private var isRepoFiltered: Bool {
        store.repoFilterKey != nil
    }

    private var displayTitle: String {
        store.scopeTitle ?? shortRepoName
    }

    private var shortRepoName: String {
        guard !store.repoName.isEmpty else {
            return "K9"
        }
        return store.repoName.split(separator: "/").last.map(String.init) ?? store.repoName
    }

    private var projectInitial: String {
        let trimmed = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "K" }
        return String(first).uppercased()
    }

    private var unfilteredSubtitle: String {
        let count = store.scopeRepos.count
        if count > 1 {
            return String(localized: "All \(String(count)) repositories")
        }
        if let single = store.scopeRepos.first {
            return single.key
        }
        return String(localized: "\(String(0)) repositories")
    }

    private var activeRepoSplit: RepoKeySplit? {
        guard let key = store.repoFilterKey else { return nil }
        let peerKeys: [String]
        if let repo = store.allRepos.first(where: { $0.key == key }),
           let project = store.projects.first(where: { $0.id == repo.projectId }) {
            peerKeys = project.repos.map(\.key)
        } else {
            peerKeys = store.scopeRepos.map(\.key)
        }
        return RepoKeySplit.split(key, among: peerKeys)
    }

    var body: some View {
        Group {
            if isInteractive {
                interactiveCard
            } else {
                staticSingleRepoRow
            }
        }
        .onAppear {
            if store.pendingScopeSwitcherOpen && isInteractive {
                store.pendingScopeSwitcherOpen = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    isPopoverPresented = true
                }
            }
        }
        .onChange(of: store.scopeSwitcherToggleRequestId) { _, _ in
            guard isInteractive else { return }
            if store.pendingScopeSwitcherOpen {
                store.pendingScopeSwitcherOpen = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                    isPopoverPresented = true
                }
            } else {
                isPopoverPresented.toggle()
            }
        }
    }

    private var staticSingleRepoRow: some View {
        HStack(alignment: .center, spacing: 8) {
            monogramBadge
            Text(displayTitle)
                .font(.k9(.caption, weight: .semibold))
                .tracking(-0.15)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            if store.scopeHasGitHubRepo && store.serverPaused == true {
                pausedPill
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var interactiveCard: some View {
        HStack(alignment: .center, spacing: 4) {
            Button {
                isPopoverPresented.toggle()
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    monogramBadge
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .center, spacing: 5) {
                            Text(displayTitle)
                                .font(.k9(.caption, weight: .semibold))
                                .tracking(-0.15)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if store.scopeHasGitHubRepo && store.serverPaused == true {
                                pausedPill
                            }
                        }
                        subtitleLine
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(K9PressableStyle(pressedScale: 0.99, pressedOpacity: 0.94))
            .accessibilityLabel(cardAccessibilityLabel)

            if isRepoFiltered {
                Button {
                    store.setRepoFilter(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.k9Icon(12, weight: .medium))
                        .foregroundStyle(isClearHovered ? Color.primary : K9TextColor.tertiary)
                        .frame(width: 18, height: 18, alignment: .center)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    withAnimation(K9Motion.hoverEase) {
                        isClearHovered = hovering
                    }
                }
                .help(String(localized: "Clear repository filter"))
                .accessibilityLabel(String(localized: "Clear repository filter"))
            }

            Button {
                isPopoverPresented.toggle()
            } label: {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(8, weight: .semibold))
                    .foregroundStyle(isCardHovered || isPopoverPresented ? K9TextColor.secondary : K9TextColor.tertiary)
                    .frame(width: 12, height: 20, alignment: .center)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .frame(height: 42)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(cardFillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(cardBorderColor, lineWidth: isRepoFiltered ? 0.75 : 0.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isCardHovered = hovering
            }
        }
        .help(store.repoFilterKey ?? displayTitle)
        .popover(
            isPresented: $isPopoverPresented,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .bottom
        ) {
            SidebarScopePopoverContent(
                store: store,
                onDismiss: { isPopoverPresented = false },
                onSelectNavigation: onSelectNavigation
            )
            .focusEffectDisabled()
        }
    }

    private var cardAccessibilityLabel: String {
        if let repoFilterKey = store.repoFilterKey {
            return "\(displayTitle), \(repoFilterKey)"
        }
        return "\(displayTitle), \(unfilteredSubtitle)"
    }

    @ViewBuilder
    private var subtitleLine: some View {
        if let split = activeRepoSplit {
            HStack(alignment: .center, spacing: 5) {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 5, height: 5)
                DimmedRepoKeyText(
                    split: split,
                    fontSize: 11.5,
                    weight: .medium
                )
            }
        } else {
            Text(unfilteredSubtitle)
                .font(.system(size: K9TextScale.shared.scaled(11.5), weight: .regular))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var monogramBadge: some View {
        Group {
            if isAllProjects {
                Image(systemName: "square.grid.2x2")
                    .font(.k9Icon(11, weight: .medium))
                    .foregroundStyle(isRepoFiltered ? Color.accentColor : K9TextColor.secondary)
            } else {
                Text(projectInitial)
                    .font(.k9(.micro, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(colorScheme == .dark ? K9Hue.blue.textColor : Color.accentColor)
            }
        }
        .frame(width: 24, height: 24, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(badgeFillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .strokeBorder(badgeBorderColor, lineWidth: 0.5)
        )
    }

    private var pausedPill: some View {
        Text("Paused")
            .font(.k9(.micro, weight: .medium))
            .foregroundStyle(K9Hue.amber.textColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(K9Hue.amber.softFillColor))
            .fixedSize()
    }

    private var cardFillColor: Color {
        if isRepoFiltered {
            if isPopoverPresented || isCardHovered {
                return Color.accentColor.opacity(colorScheme == .dark ? 0.11 : 0.09)
            }
            return Color.accentColor.opacity(colorScheme == .dark ? 0.07 : 0.06)
        }
        if isPopoverPresented || isCardHovered {
            return K9Surface.hoverFill(colorScheme)
        }
        return K9Surface.subtleFill(colorScheme)
    }

    private var cardBorderColor: Color {
        if isRepoFiltered {
            return Color.accentColor.opacity(isPopoverPresented ? 0.48 : 0.32)
        }
        if isPopoverPresented {
            return K9Surface.strongBorder(colorScheme)
        }
        return K9Surface.hairlineBorder(colorScheme)
    }

    private var badgeFillColor: Color {
        if isAllProjects {
            if isRepoFiltered {
                return Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12)
            }
            return K9Surface.subtleFill(colorScheme)
        }
        if isRepoFiltered {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.16)
        }
        return Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12)
    }

    private var badgeBorderColor: Color {
        if isAllProjects && !isRepoFiltered {
            return K9Surface.hairlineBorder(colorScheme)
        }
        return Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.24)
    }
}

private enum ScopePopoverItem: Hashable {
    case allRepositories
    case project(String)
    case repo(String)
}

private struct SidebarScopePopoverContent: View {
    @Bindable var store: K9Store
    let onDismiss: () -> Void
    var onSelectNavigation: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var searchQuery = ""
    @State private var highlightedItem: ScopePopoverItem?
    @State private var listContentHeight: CGFloat = 160
    @State private var isManageHovered = false
    @FocusState private var isSearchFocused: Bool

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    private var matchingProjects: [ProjectSummary] {
        guard isSearching, store.showsProjectSwitcher else { return [] }
        return store.projects.filter { project in
            project.name.localizedCaseInsensitiveContains(trimmedQuery)
                || project.id.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    private var groupedSearchRepos: [(project: ProjectSummary?, repos: [RepoSummary])] {
        guard isSearching else { return [] }
        if store.showsProjectSwitcher {
            return store.projects.compactMap { project in
                let projectMatches = project.name.localizedCaseInsensitiveContains(trimmedQuery)
                let matched = project.repos.filter { repo in
                    projectMatches
                        || repo.key.localizedCaseInsensitiveContains(trimmedQuery)
                        || repo.shortName.localizedCaseInsensitiveContains(trimmedQuery)
                        || repo.repo.localizedCaseInsensitiveContains(trimmedQuery)
                }
                return matched.isEmpty ? nil : (project, matched)
            }
        }
        let matched = store.scopeRepos.filter { repo in
            repo.key.localizedCaseInsensitiveContains(trimmedQuery)
                || repo.shortName.localizedCaseInsensitiveContains(trimmedQuery)
                || repo.repo.localizedCaseInsensitiveContains(trimmedQuery)
        }
        return matched.isEmpty ? [] : [(nil, matched)]
    }

    private var groupedBrowseRepos: [(project: ProjectSummary?, repos: [RepoSummary])] {
        if store.showsProjectSwitcher && store.scopeProject == nil {
            return store.projects
                .filter { !$0.repos.isEmpty }
                .map { ($0, $0.repos) }
        }
        return store.scopeRepos.isEmpty ? [] : [(nil, store.scopeRepos)]
    }

    private var showsAllRepositoriesRow: Bool {
        !isSearching && store.scopeRepos.count > 1
    }

    private var selectableItems: [ScopePopoverItem] {
        var items: [ScopePopoverItem] = []
        if isSearching {
            for project in matchingProjects {
                items.append(.project(project.id))
            }
            for group in groupedSearchRepos {
                for repo in group.repos {
                    items.append(.repo(repo.key))
                }
            }
        } else {
            if showsAllRepositoriesRow {
                items.append(.allRepositories)
            }
            for group in groupedBrowseRepos {
                for repo in group.repos {
                    items.append(.repo(repo.key))
                }
            }
        }
        return items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchBar
            hairlineDivider

            if store.showsProjectSwitcher {
                projectCapsuleBar
                hairlineDivider
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    listContent
                        .padding(6)
                        .onGeometryChange(for: CGFloat.self) { geo in
                            geo.size.height
                        } action: { newHeight in
                            if abs(newHeight - listContentHeight) >= 1 {
                                listContentHeight = newHeight
                            }
                        }
                }
                .frame(height: min(max(listContentHeight, 44), 300))
                .onChange(of: highlightedItem) { _, target in
                    if let target {
                        withAnimation(.easeOut(duration: 0.1)) {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
                }
            }

            hairlineDivider
            footerBar
        }
        .frame(width: 304)
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: searchQuery) { _, _ in
            highlightedItem = selectableItems.first
        }
        .onChange(of: store.projectScopeId) { _, _ in
            highlightedItem = nil
        }
        .onKeyPress(.downArrow) {
            moveHighlight(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveHighlight(by: -1)
            return .handled
        }
        .onKeyPress(.return) {
            activateHighlightedItem()
            return .handled
        }
        .onKeyPress(.escape) {
            if !searchQuery.isEmpty {
                searchQuery = ""
            } else {
                onDismiss()
            }
            return .handled
        }
    }

    private var searchBar: some View {
        HStack(alignment: .center, spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.k9Icon(11, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
            TextField(String(localized: "Search projects or repositories…"), text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.k9(.caption))
                .focused($isSearchFocused)
                .onSubmit {
                    activateHighlightedItem()
                }
                .onExitCommand {
                    if !searchQuery.isEmpty {
                        searchQuery = ""
                    } else {
                        onDismiss()
                    }
                }
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.k9Icon(11, weight: .medium))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Clear search"))
            } else {
                Text("⌘K")
                    .font(.system(size: K9TextScale.shared.scaled(10), weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(K9Surface.subtleFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                    )
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
    }

    private var projectCapsuleBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 4) {
                ScopeProjectCapsule(
                    title: String(localized: "All"),
                    count: store.allRepos.count,
                    isSelected: store.projectScopeId == nil,
                    colorScheme: colorScheme
                ) {
                    store.setProjectScope(nil)
                }

                ForEach(store.projects) { project in
                    ScopeProjectCapsule(
                        title: project.name,
                        count: project.repos.count,
                        isSelected: store.projectScopeId == project.id,
                        colorScheme: colorScheme
                    ) {
                        store.setProjectScope(project.id)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
        }
    }

    @ViewBuilder
    private var listContent: some View {
        VStack(alignment: .leading, spacing: 1) {
            if isSearching {
                searchResultsContent
            } else {
                browseContent
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var browseContent: some View {
        if showsAllRepositoriesRow {
            ScopeAllRepositoriesRow(
                activeCount: store.activeTaskCountInCurrentProjectScope,
                isSelected: store.repoFilterKey == nil,
                isHighlighted: highlightedItem == .allRepositories,
                colorScheme: colorScheme
            ) {
                store.setRepoFilter(nil)
                onDismiss()
            }
            .id(ScopePopoverItem.allRepositories)

            hairlineDivider
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
        }

        if groupedBrowseRepos.isEmpty {
            Text(String(localized: "No repositories in this project"))
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 16)
        } else {
            Text(String(localized: "Repositories · filters tasks & previews (Workbench stays project-scoped)"))
                .font(.system(size: K9TextScale.shared.scaled(10.5), weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.top, showsAllRepositoriesRow ? 2 : 4)
                .padding(.bottom, 4)

            ForEach(Array(groupedBrowseRepos.enumerated()), id: \.offset) { index, group in
                if let project = group.project {
                    projectSectionHeader(project.name, isFirst: index == 0)
                }
                let splits = RepoKeySplit.splits(for: group.repos.map(\.key))
                ForEach(group.repos) { repo in
                    let item = ScopePopoverItem.repo(repo.key)
                    ScopeRepositoryRow(
                        repo: repo,
                        split: splits[repo.key] ?? RepoKeySplit(prefixBody: "", suffix: repo.key),
                        activeTaskCount: store.activeTaskCount(forRepoKey: repo.key),
                        isSelected: isRepoSelected(repo),
                        isHighlighted: highlightedItem == item,
                        colorScheme: colorScheme
                    ) {
                        store.selectRepoScope(repo)
                        onDismiss()
                    }
                    .id(item)
                }
            }
        }
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        if matchingProjects.isEmpty && groupedSearchRepos.isEmpty {
            Text(String(localized: "No matching projects or repositories"))
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 20)
        } else {
            if !matchingProjects.isEmpty {
                projectSectionHeader(String(localized: "Projects"), isFirst: true)
                ForEach(matchingProjects) { project in
                    let item = ScopePopoverItem.project(project.id)
                    ScopeProjectSearchRow(
                        project: project,
                        isSelected: store.projectScopeId == project.id,
                        isHighlighted: highlightedItem == item,
                        colorScheme: colorScheme
                    ) {
                        store.setProjectScope(project.id)
                        searchQuery = ""
                    }
                    .id(item)
                }
                if !groupedSearchRepos.isEmpty {
                    hairlineDivider
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                }
            }

            ForEach(Array(groupedSearchRepos.enumerated()), id: \.offset) { index, group in
                if let project = group.project {
                    projectSectionHeader(project.name, isFirst: matchingProjects.isEmpty && index == 0)
                }
                let allPeerKeys = group.project?.repos.map(\.key) ?? store.scopeRepos.map(\.key)
                let splits = RepoKeySplit.splits(for: allPeerKeys)
                ForEach(group.repos) { repo in
                    let item = ScopePopoverItem.repo(repo.key)
                    ScopeRepositoryRow(
                        repo: repo,
                        split: splits[repo.key] ?? RepoKeySplit(prefixBody: "", suffix: repo.key),
                        activeTaskCount: store.activeTaskCount(forRepoKey: repo.key),
                        isSelected: isRepoSelected(repo),
                        isHighlighted: highlightedItem == item,
                        colorScheme: colorScheme
                    ) {
                        store.selectRepoScope(repo)
                        onDismiss()
                    }
                    .id(item)
                }
            }
        }
    }

    private func isRepoSelected(_ repo: RepoSummary) -> Bool {
        if let repoFilterKey = store.repoFilterKey {
            return repoFilterKey == repo.key
        }
        return store.scopeRepos.count == 1 && store.scopeRepos[0].key == repo.key
    }

    private func projectSectionHeader(_ title: String, isFirst: Bool) -> some View {
        Text(title)
            .font(.system(size: K9TextScale.shared.scaled(10.5), weight: .semibold))
            .foregroundStyle(K9TextColor.tertiary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.top, isFirst ? 2 : 7)
            .padding(.bottom, 2)
    }

    private var footerBar: some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                store.selectTab(.settings)
                onDismiss()
                onSelectNavigation?()
            } label: {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "gearshape")
                        .font(.k9Icon(11, weight: .medium))
                    Text(String(localized: "Manage Projects…"))
                        .font(.system(size: K9TextScale.shared.scaled(11.5), weight: .medium))
                }
                .foregroundStyle(isManageHovered ? Color.primary : K9TextColor.secondary)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                isManageHovered = hovering
            }

            Spacer(minLength: 8)

            Text("↑↓ ↩")
                .font(.system(size: K9TextScale.shared.scaled(10), weight: .regular))
                .tracking(0.5)
                .foregroundStyle(K9TextColor.tertiary)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(K9Surface.hairlineBorder(colorScheme))
            .frame(height: 0.5)
    }

    private func moveHighlight(by delta: Int) {
        let items = selectableItems
        guard !items.isEmpty else {
            highlightedItem = nil
            return
        }
        guard let current = highlightedItem, let idx = items.firstIndex(of: current) else {
            highlightedItem = delta > 0 ? items.first : items.last
            return
        }
        let nextIndex = (idx + delta + items.count) % items.count
        highlightedItem = items[nextIndex]
    }

    private func activateHighlightedItem() {
        let target = highlightedItem ?? selectableItems.first
        guard let target else { return }
        switch target {
        case .allRepositories:
            store.setRepoFilter(nil)
            onDismiss()
        case .project(let projectId):
            store.setProjectScope(projectId)
            searchQuery = ""
        case .repo(let repoKey):
            if let repo = store.allRepos.first(where: { $0.key == repoKey }) {
                store.selectRepoScope(repo)
                onDismiss()
            }
        }
    }
}

private struct ScopeProjectCapsule: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 4) {
                Text(title)
                    .font(.system(size: K9TextScale.shared.scaled(11.5), weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : (isHovered ? Color.primary : K9TextColor.secondary))
                    .lineLimit(1)
                Text(String(count))
                    .font(.system(size: K9TextScale.shared.scaled(10.5), weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(
                        isSelected
                            ? K9Surface.sidebarSelectedFill(colorScheme)
                            : (isHovered ? K9Surface.sidebarHoverFill(colorScheme) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ScopeAllRepositoriesRow: View {
    let activeCount: Int
    let isSelected: Bool
    let isHighlighted: Bool
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "square.grid.2x2")
                    .font(.k9Icon(11, weight: .medium))
                    .foregroundStyle(isSelected ? Color.primary : K9TextColor.secondary)
                    .frame(width: 14, height: 14, alignment: .center)

                Text(String(localized: "All Repositories"))
                    .font(.system(size: K9TextScale.shared.scaled(12.5), weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if activeCount > 0 {
                    Text(String(activeCount))
                        .font(.k9(.micro))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                }

                Image(systemName: "checkmark")
                    .font(.k9Icon(10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 14, height: 14, alignment: .center)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var rowFill: Color {
        if isHovered || isHighlighted {
            return K9Surface.hoverFill(colorScheme)
        }
        if isSelected {
            return K9Surface.sidebarHoverFill(colorScheme)
        }
        return Color.clear
    }
}

private struct ScopeProjectSearchRow: View {
    let project: ProjectSummary
    let isSelected: Bool
    let isHighlighted: Bool
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "folder")
                    .font(.k9Icon(11, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(width: 14, height: 14, alignment: .center)

                Text(project.name)
                    .font(.system(size: K9TextScale.shared.scaled(12.5), weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                Text(
                    project.repos.count == 1
                        ? String(localized: "1 repository")
                        : String(localized: "\(String(project.repos.count)) repositories")
                )
                .font(.k9(.micro))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)

                Image(systemName: "checkmark")
                    .font(.k9Icon(10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 14, height: 14, alignment: .center)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(isHovered || isHighlighted ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ScopeRepositoryRow: View {
    let repo: RepoSummary
    let split: RepoKeySplit
    let activeTaskCount: Int
    let isSelected: Bool
    let isHighlighted: Bool
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "shippingbox")
                    .font(.k9Icon(10.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : K9TextColor.tertiary)
                    .frame(width: 14, height: 14, alignment: .center)

                DimmedRepoKeyText(
                    split: split,
                    fontSize: 12.5,
                    weight: .medium
                )
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if repo.isIOS {
                    Image(systemName: "iphone")
                        .font(.k9Icon(10, weight: .regular))
                        .foregroundStyle(K9TextColor.tertiary.opacity(0.75))
                } else if repo.isWeb {
                    Image(systemName: "globe")
                        .font(.k9Icon(10, weight: .regular))
                        .foregroundStyle(K9TextColor.tertiary.opacity(0.75))
                }

                if activeTaskCount > 0 {
                    Text(String(activeTaskCount))
                        .font(.k9(.micro))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .frame(minWidth: 14, alignment: .trailing)
                }

                Image(systemName: "checkmark")
                    .font(.k9Icon(10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 14, height: 14, alignment: .center)
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(rowFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(repo.key)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var rowFill: Color {
        if isHovered || isHighlighted {
            return K9Surface.hoverFill(colorScheme)
        }
        if isSelected {
            return K9Surface.sidebarHoverFill(colorScheme)
        }
        return Color.clear
    }
}

struct RepoKeySplit: Equatable {
    let prefixBody: String
    let suffix: String

    var hasSharedPrefix: Bool {
        !prefixBody.isEmpty
    }

    static func split(_ key: String, among keys: [String]) -> RepoKeySplit {
        splits(for: keys)[key] ?? RepoKeySplit(prefixBody: "", suffix: key)
    }

    static func splits(for keys: [String]) -> [String: RepoKeySplit] {
        var prefixCounts: [String: Int] = [:]
        let segmented = keys.map { key -> (String, [Substring]) in
            (key, key.split(separator: "-", omittingEmptySubsequences: false))
        }
        for (_, parts) in segmented where parts.count >= 2 {
            var prefix = ""
            for idx in 0 ..< (parts.count - 1) {
                prefix = idx == 0 ? String(parts[idx]) : "\(prefix)-\(parts[idx])"
                prefixCounts[prefix, default: 0] += 1
            }
        }
        var result: [String: RepoKeySplit] = [:]
        result.reserveCapacity(keys.count)
        for (key, parts) in segmented {
            guard parts.count >= 2 else {
                result[key] = RepoKeySplit(prefixBody: "", suffix: key)
                continue
            }
            var longestShared = ""
            var matchedSegmentCount = 0
            var prefix = ""
            for idx in 0 ..< (parts.count - 1) {
                prefix = idx == 0 ? String(parts[idx]) : "\(prefix)-\(parts[idx])"
                if (prefixCounts[prefix] ?? 0) >= 2 {
                    longestShared = prefix
                    matchedSegmentCount = idx + 1
                }
            }
            if matchedSegmentCount > 0 {
                let suffix = parts[matchedSegmentCount...].joined(separator: "-")
                result[key] = RepoKeySplit(prefixBody: longestShared, suffix: suffix)
            } else {
                result[key] = RepoKeySplit(prefixBody: "", suffix: key)
            }
        }
        return result
    }
}

private struct DimmedRepoKeyText: View {
    let split: RepoKeySplit
    let fontSize: CGFloat
    let weight: Font.Weight

    var body: some View {
        let scaledSize = K9TextScale.shared.scaled(fontSize)
        if split.hasSharedPrefix {
            HStack(spacing: 0) {
                Text(split.prefixBody)
                    .font(.system(size: scaledSize, weight: .regular))
                    .foregroundStyle(K9TextColor.tertiary.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(0)
                Text("-")
                    .font(.system(size: scaledSize, weight: .regular))
                    .foregroundStyle(K9TextColor.tertiary.opacity(0.75))
                    .fixedSize()
                    .layoutPriority(1)
                Text(split.suffix)
                    .font(.system(size: scaledSize, weight: weight))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
            }
        } else {
            Text(split.suffix)
                .font(.system(size: scaledSize, weight: weight))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
