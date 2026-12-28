import SwiftUI

struct SidebarScopeSwitcher: View {
    @Bindable var store: K9Store
    var onSelectNavigation: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPopoverPresented = false
    @State private var isCardHovered = false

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
        return String(localized: "\(0) repositories")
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
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            if store.scopeHasGitHubRepo && store.serverPaused == true {
                pausedPill
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
    }

    private var interactiveCard: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
        return HStack(alignment: .center, spacing: 4) {
            Button {
                isPopoverPresented.toggle()
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    monogramBadge
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .center, spacing: 6) {
                            Text(displayTitle)
                                .font(.k9(.caption, weight: .semibold))
                                .tracking(-0.15)
                                .foregroundStyle(K9TextColor.primary)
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
            .accessibilityValue(isPopoverPresented ? String(localized: "Expanded") : String(localized: "Collapsed"))

            if isRepoFiltered {
                K9RowHoverButton(
                    symbolName: "xmark",
                    help: String(localized: "Clear Repository Filter")
                ) {
                    store.setRepoFilter(nil)
                }
            }

            Button {
                isPopoverPresented.toggle()
            } label: {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(isCardHovered || isPopoverPresented ? K9TextColor.secondary : K9TextColor.tertiary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: K9TextScale.shared.scaled(42))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(isRepoFiltered ? K9Surface.toggledFill : K9Surface.subtleFill(colorScheme))
            shape.fill(isPopoverPresented || isCardHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
        }
        .overlay(
            shape.strokeBorder(
                isPopoverPresented ? K9Surface.strongBorder(colorScheme) : K9Surface.hairlineBorder(colorScheme),
                lineWidth: 0.5
            )
        )
        .contentShape(shape)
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

    private var subtitleLine: some View {
        (activeRepoSplit?.text ?? Text(unfilteredSubtitle))
            .font(.k9(.meta, weight: isRepoFiltered ? .medium : .regular))
            .monospacedDigit()
            .foregroundStyle(K9TextColor.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var monogramBadge: some View {
        let shape = RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
        return Group {
            if isAllProjects {
                Image(systemName: "square.stack.3d.up")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
            } else {
                Text(projectInitial)
                    .font(.k9(.micro, weight: .semibold))
            }
        }
        .foregroundStyle(K9TextColor.secondary)
        .k9IconSlot(24, height: 24)
        .background(shape.fill(K9Surface.subtleFill(colorScheme)))
        .overlay(shape.strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    private var pausedPill: some View {
        K9MiniTag(
            text: String(localized: "Paused"),
            symbolName: "pause.fill",
            hue: nil,
            inverted: false,
            colorScheme: colorScheme
        )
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var projectPillNamespace
    @State private var searchQuery = ""
    @State private var highlightedItem: ScopePopoverItem?
    @State private var listContentHeight: CGFloat = 160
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
            K9SearchField(
                prompt: String(localized: "Search projects or repositories"),
                text: $searchQuery,
                isFocused: $isSearchFocused,
                shortcut: "⌘K",
                onLeave: onDismiss
            )
            .onSubmit {
                activateHighlightedItem()
            }
            .padding(8)
            Divider()

            if store.showsProjectSwitcher {
                projectPillBar
                Divider()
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
                        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
                }
            }

            Divider()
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

    private var projectPillBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 4) {
                FilterPillView(
                    title: String(localized: "All"),
                    isActive: store.projectScopeId == nil,
                    count: store.allRepos.count,
                    namespace: projectPillNamespace,
                    colorScheme: colorScheme,
                    onSelect: { store.setProjectScope(nil) }
                )

                ForEach(store.projects) { project in
                    FilterPillView(
                        title: project.name,
                        isActive: store.projectScopeId == project.id,
                        count: project.repos.count,
                        namespace: projectPillNamespace,
                        colorScheme: colorScheme,
                        onSelect: { store.setProjectScope(project.id) }
                    )
                }
            }
            .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: store.projectScopeId)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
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
            K9PopoverMenuRow(
                title: String(localized: "All Repositories"),
                symbolName: "shippingbox",
                count: visibleCount(store.activeTaskCountInCurrentProjectScope),
                isSelected: store.repoFilterKey == nil,
                isHighlighted: highlightedItem == .allRepositories
            ) {
                store.setRepoFilter(nil)
                onDismiss()
            }
            .id(ScopePopoverItem.allRepositories)

            K9PopoverMenuDivider()
        }

        if groupedBrowseRepos.isEmpty {
            K9EmptyRow(String(localized: "This project has no repositories."))
        } else {
            Text(String(localized: "A repository filters tasks and previews. The Workbench still covers the whole project."))
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

            ForEach(Array(groupedBrowseRepos.enumerated()), id: \.offset) { _, group in
                if let project = group.project {
                    K9PopoverMenuSectionHeader(title: project.name)
                }
                let splits = RepoKeySplit.splits(for: group.repos.map(\.key))
                ForEach(group.repos) { repo in
                    repositoryRow(repo, split: splits[repo.key])
                }
            }
        }
    }

    @ViewBuilder
    private var searchResultsContent: some View {
        if matchingProjects.isEmpty && groupedSearchRepos.isEmpty {
            K9EmptyRow(String(localized: "No matching projects or repositories."))
        } else {
            if !matchingProjects.isEmpty {
                K9PopoverMenuSectionHeader(title: String(localized: "Projects"))
                ForEach(matchingProjects) { project in
                    let item = ScopePopoverItem.project(project.id)
                    K9PopoverMenuRow(
                        title: project.name,
                        symbolName: "square.stack.3d.up",
                        trailingText: String(localized: "\(project.repos.count) repositories"),
                        isSelected: store.projectScopeId == project.id,
                        isHighlighted: highlightedItem == item
                    ) {
                        store.setProjectScope(project.id)
                        searchQuery = ""
                    }
                    .id(item)
                }
                if !groupedSearchRepos.isEmpty {
                    K9PopoverMenuDivider()
                }
            }

            ForEach(Array(groupedSearchRepos.enumerated()), id: \.offset) { _, group in
                if let project = group.project {
                    K9PopoverMenuSectionHeader(title: project.name)
                }
                let splits = RepoKeySplit.splits(for: group.project?.repos.map(\.key) ?? store.scopeRepos.map(\.key))
                ForEach(group.repos) { repo in
                    repositoryRow(repo, split: splits[repo.key])
                }
            }
        }
    }

    private func repositoryRow(_ repo: RepoSummary, split: RepoKeySplit?) -> some View {
        let item = ScopePopoverItem.repo(repo.key)
        return K9PopoverMenuRow(
            title: repo.key,
            titleText: split?.text,
            symbolName: "shippingbox",
            count: visibleCount(store.activeTaskCount(forRepoKey: repo.key)),
            trailingText: platformText(repo),
            isSelected: isRepoSelected(repo),
            isHighlighted: highlightedItem == item
        ) {
            store.selectRepoScope(repo)
            onDismiss()
        }
        .help(repo.key)
        .id(item)
    }

    private func visibleCount(_ count: Int) -> Int? {
        count > 0 ? count : nil
    }

    private func platformText(_ repo: RepoSummary) -> String? {
        if repo.isIOS {
            return String(localized: "iOS")
        }
        return repo.isWeb ? String(localized: "Web") : nil
    }

    private func isRepoSelected(_ repo: RepoSummary) -> Bool {
        if let repoFilterKey = store.repoFilterKey {
            return repoFilterKey == repo.key
        }
        return store.scopeRepos.count == 1 && store.scopeRepos[0].key == repo.key
    }

    private var footerBar: some View {
        HStack(alignment: .center, spacing: 8) {
            K9PopoverMenuRow(title: String(localized: "Manage Projects"), symbolName: "gearshape") {
                store.openSettings(at: .section(.projects))
                onDismiss()
                onSelectNavigation?()
            }

            Text(verbatim: "↑↓ ⏎")
                .font(.k9(.micro, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .padding(.vertical, 4)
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

struct RepoKeySplit: Equatable {
    let prefixBody: String
    let suffix: String

    var text: Text {
        let suffixText = Text(verbatim: suffix)
        guard !prefixBody.isEmpty else { return suffixText }
        return Text(verbatim: "\(prefixBody)-").foregroundStyle(K9TextColor.tertiary) + suffixText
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
